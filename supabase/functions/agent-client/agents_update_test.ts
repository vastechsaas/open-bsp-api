import { assert, assertEquals, assertRejects } from "jsr:@std/assert";
import type { SupabaseClient } from "@supabase/supabase-js";
import { agentBehavior, selectNativeAgent } from "./behavior.ts";
import { ResponsesHandler } from "./protocols/responses.ts";
import { ChatCompletionsHandler } from "./protocols/chat-completions.ts";
import type { RequestContext } from "./protocols/base.ts";
import type { MessageRow } from "../_shared/supabase.ts";
import { requestToolImplementation } from "./tools/http.ts";
import { initializeMcpServers } from "./tools/mcp_initialization.ts";
import { speaksLegacySSE } from "./tools/mcp.ts";
import { StreamableHTTPError } from "npm:@modelcontextprotocol/sdk/client/streamableHttp.js";
import {
  bulkInsertImplementation,
  createDBClient,
  executeSqlImplementation,
  quoteSQLIdentifier,
} from "./tools/sql.ts";

const context = (): RequestContext =>
  ({
    organization: { id: "org-one" },
    conversation: {
      id: "chat-one",
      organization_id: "org-one",
      organization_address: "123",
      contact_address: "456",
      service: "whatsapp",
    },
    agent: {
      id: "ai-one",
      extra: {
        api_url: "https://model.example.test/v1",
        api_key: "mock-key",
        model: "fixture",
        instructions: "Be helpful",
      },
    },
    messages: [],
  }) as unknown as RequestContext;
const unusedClient = {
  rpc: () => Promise.resolve({ data: 0, error: null }),
} as unknown as SupabaseClient;

Deno.test("MCP SSE fallback is limited to missing routes, never authentication failures", () => {
  for (const code of [400, 401, 403, 429, 500]) {
    assertEquals(
      speaksLegacySSE(new StreamableHTTPError(code, "fixture")),
      false,
    );
  }
  for (const code of [404, 405]) {
    assertEquals(
      speaksLegacySSE(new StreamableHTTPError(code, "fixture")),
      true,
    );
  }
});

Deno.test("agent overrides preserve legacy organization behavior and explicit zero/empty values", () => {
  assertEquals(
    agentBehavior(undefined, {
      response_delay_seconds: 60,
      welcome_message: "legacy",
    }),
    { delay: 60, welcome: "legacy" },
  );
  assertEquals(
    agentBehavior({ response_delay_seconds: 0, welcome_message: "" }, {
      response_delay_seconds: 5,
      welcome_message: "legacy",
    }),
    { delay: 0, welcome: "" },
  );
  assertEquals(agentBehavior({ response_delay_seconds: 999 }, {}).delay, 30);
  assertEquals(agentBehavior({ response_delay_seconds: NaN }, {}).delay, 3);
});
Deno.test("native selection preserves local overrides and excludes external chatbot personas", () => {
  const agents = [
    { id: "human", ai: false, created_at: "2020-01-01", extra: {} },
    {
      id: "external",
      ai: true,
      created_at: "2020-01-01",
      extra: { kind: "external_chatbot" },
    },
    { id: "oldest", ai: true, created_at: "2021-01-01", extra: {} },
    {
      id: "inactive",
      ai: true,
      created_at: "2022-01-01",
      extra: { mode: "inactive" },
    },
  ];
  assertEquals(selectNativeAgent(agents, "whatsapp", "inactive")?.id, "oldest");
  assertEquals(selectNativeAgent(agents, "local", "inactive")?.id, "inactive");
});
Deno.test("MCP initialization isolates failures and retries neither good nor failed clients in one turn", async () => {
  const servers = new Map<string, { label: string }>();
  const failed = new Set<string>();
  let calls = 0;
  const init = (tool: { label: string }) => {
    calls++;
    return tool.label === "bad"
      ? Promise.reject(new Error("secret URL"))
      : Promise.resolve(tool);
  };
  assertEquals(
    await initializeMcpServers(
      [{ label: "good" }, { label: "bad" }],
      servers,
      failed,
      init,
    ),
    ["bad"],
  );
  assertEquals(
    await initializeMcpServers(
      [{ label: "good" }, { label: "bad" }],
      servers,
      failed,
      init,
    ),
    [],
  );
  assertEquals(calls, 2);
  assert(servers.has("good"));
});
for (const Handler of [ResponsesHandler, ChatCompletionsHandler]) {
  Deno.test(`${Handler.name} preserves default multi-message behavior and allows one-message mode`, async () => {
    const ctx = context();
    ctx.unavailableTools = ["offline_tool"];
    let request = await new Handler([], ctx, unusedClient).prepareRequest();
    assert(JSON.stringify(request).includes("respond"));
    assert(JSON.stringify(request).includes("offline_tool"));
    ctx.agent.extra.multi_message_response = false;
    request = await new Handler([], ctx, unusedClient).prepareRequest();
    assertEquals(request.tools.length, 0);
  });
}
Deno.test("Responses reconstructs paired tool history and drops unfinished calls", async () => {
  const ctx = context();
  const row = (id: string, event: "use" | "result", call: string) =>
    ({
      id,
      agent_id: "ai-one",
      direction: "internal",
      content: {
        version: "1",
        type: "text",
        kind: "text",
        text: event === "use" ? "{}" : "done",
        task: { id: "task" },
        tool: {
          provider: "local",
          type: "http",
          label: "api",
          name: "request",
          event,
          use_id: call,
        },
      },
    }) as unknown as MessageRow;
  ctx.messages = [
    row("1", "use", "a"),
    row("2", "use", "unfinished"),
    row("3", "result", "a"),
  ];
  const request = await new ResponsesHandler([], ctx, unusedClient)
    .prepareRequest();
  assertEquals(request.input.map((x) => x.type), [
    "function_call",
    "function_call_output",
  ]);
  assertEquals(request.input.map((x) => "call_id" in x ? x.call_id : null), [
    "a",
    "a",
  ]);
});
Deno.test("Responses converts plain text and multiple replies without blank sends", async () => {
  const handler = new ResponsesHandler([], context(), unusedClient);
  const result = await handler.processResponse({
    output: [{
      type: "function_call",
      id: "r",
      call_id: "c",
      name: "respond",
      arguments: JSON.stringify({
        messages: [{ type: "text", text: " " }, {
          type: "text",
          text: "hello",
        }],
      }),
    }],
  });
  assertEquals(result.messages?.length, 1);
  assertEquals(result.messages?.[0].direction, "outgoing");
  assertEquals(
    (result.messages?.[0].content as { text: string }).text,
    "hello",
  );
});
Deno.test("Responses uses stateless provider requests and records usage without sending customer messages", async () => {
  const oldFetch = globalThis.fetch;
  const ledger: unknown[] = [];
  let requestBody: Record<string, unknown> = {};
  const query = {
    select() {
      return this;
    },
    eq() {
      return this;
    },
    lte() {
      return this;
    },
    order() {
      return this;
    },
    limit() {
      return this;
    },
    maybeSingle() {
      return this;
    },
    throwOnError() {
      return Promise.resolve({
        data: { pricing: { input: 2, output: 4 }, quantity: 1000 },
      });
    },
  };
  const client = {
    rpc: () => Promise.resolve({ data: 0, error: null }),
    schema: () => ({
      from: (table: string) =>
        table === "costs" ? query : {
          insert: (value: unknown) => {
            ledger.push(value);
            return { throwOnError: () => Promise.resolve({}) };
          },
        },
    }),
  } as unknown as SupabaseClient;
  globalThis.fetch = async (input, init) => {
    const req = input instanceof Request ? input : new Request(input, init);
    assertEquals(new URL(req.url).hostname, "model.example.test");
    assert(req.url.endsWith("/responses"));
    requestBody = await req.json();
    return Response.json({
      id: "resp_fixture",
      object: "response",
      output: [],
      usage: {
        input_tokens: 100,
        output_tokens: 20,
        input_tokens_details: { cached_tokens: 0 },
        output_tokens_details: { reasoning_tokens: 10 },
      },
    });
  };
  try {
    const handler = new ResponsesHandler([], context(), client);
    await handler.sendRequest(await handler.prepareRequest());
    assertEquals(requestBody.store, false);
    assertEquals(ledger.length, 1);
    assertEquals((ledger[0] as { quantity: number }).quantity, -0.28);
  } finally {
    globalThis.fetch = oldFetch;
  }
});
Deno.test("unsupported Responses providers fail before requests or billing", async () => {
  const ctx = context();
  ctx.agent.extra.api_url = "google";
  const handler = new ResponsesHandler([], ctx, unusedClient);
  await assertRejects(
    () => handler.sendRequest({ input: [], tools: [], instructions: "" }),
    Error,
    "does not support",
  );
});
Deno.test("HTTP origin/path restrictions reject lookalike hosts, traversal and sibling paths", async () => {
  for (
    const url of [
      "https://api.example.test.evil/x",
      "https://api.example.test@evil/x",
      "https://api.example.test/v1-admin",
      "https://api.example.test/v1/../secret",
    ]
  ) {
    const result = await requestToolImplementation({ url, method: "GET" }, {
      url: "https://api.example.test/v1/*",
    }, context());
    assert(result.isError);
    assert([400, 403].includes(result.status));
  }
});
Deno.test("HTTP redirects cannot leak configured headers outside the allowed URL", async () => {
  const oldFetch = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = () => {
    calls++;
    return Promise.resolve(
      new Response(null, {
        status: 302,
        headers: { location: "https://evil.example.test/" },
      }),
    );
  };
  try {
    const result = await requestToolImplementation({
      url: "https://api.example.test/v1/x",
      method: "GET",
    }, {
      url: "https://api.example.test/v1/*",
      headers: { authorization: "private" },
    }, context());
    assertEquals(result.status, 403);
    assertEquals(calls, 1);
  } finally {
    globalThis.fetch = oldFetch;
  }
});
Deno.test("unrestricted cross-origin HTTP redirects strip all authentication and context headers", async () => {
  const oldFetch = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = (input, init) => {
    const req = input instanceof Request ? input : new Request(input, init);
    calls++;
    if (calls === 1) {
      return Promise.resolve(
        new Response(null, {
          status: 302,
          headers: { location: "https://other.example.test/" },
        }),
      );
    }
    assertEquals(req.headers.get("authorization"), null);
    assertEquals(req.headers.get("organization-id"), null);
    return Promise.resolve(Response.json({ ok: true }));
  };
  try {
    assertEquals(
      (await requestToolImplementation(
        {
          url: "https://api.example.test/",
          method: "GET",
          headers: { authorization: "input-secret" },
        },
        { headers: { authorization: "configured-secret" } },
        context(),
      )).isError,
      false,
    );
    assertEquals(calls, 2);
  } finally {
    globalThis.fetch = oldFetch;
  }
});
Deno.test("HTTP tool does not automatically repeat failures", async () => {
  const oldFetch = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = () => {
    calls++;
    return Promise.resolve(new Response("failure", { status: 503 }));
  };
  try {
    await assertRejects(() =>
      requestToolImplementation(
        { url: "https://api.example.test/", method: "GET" },
        {},
        context(),
      )
    );
    assertEquals(calls, 1);
  } finally {
    globalThis.fetch = oldFetch;
  }
});
Deno.test("SQL bulk writes are refused before connecting or downloading when read-only", async () => {
  await assertRejects(
    () =>
      bulkInsertImplementation(
        { table: "fixture", file_uri: "internal://media/fixture" },
        { driver: "postgres", host: "must-not-connect", read_only: true },
        context(),
        unusedClient,
      ),
    Error,
    "read-only",
  );
});
Deno.test("SQL identifiers escape embedded quotes and Postgres binds numbered parameters", async () => {
  assertEquals(quoteSQLIdentifier("a`b", "mysql"), "`a``b`");
  for (const driver of ["postgres"] as const) {
    const client = createDBClient({ driver, host: "127.0.0.1" });
    try {
      assertEquals(
        client.quoteIdentifier('a"b'),
        '"a""b"',
      );
      assertEquals(client.placeholder(2), "$2");
    } finally {
      await client.close();
    }
  }
});
Deno.test("local Postgres read-only mode permits reads and blocks writes and stacked statements", async () => {
  const config = {
    driver: "postgres" as const,
    host: "127.0.0.1",
    port: 54322,
    user: "postgres",
    password: "postgres",
    database: "postgres",
    read_only: true,
  };
  assertEquals(
    [
      ...await executeSqlImplementation(
        { query: "select 1 as value" },
        config,
        context(),
      ),
    ],
    [{ value: 1 }],
  );
  await assertRejects(() =>
    executeSqlImplementation(
      { query: "update public.agents set name=name where false" },
      config,
      context(),
    )
  );
  await assertRejects(() =>
    executeSqlImplementation(
      { query: "COMMIT; update public.agents set name=name where false" },
      config,
      context(),
    )
  );
});
