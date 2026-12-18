import { assert, assertEquals, assertThrows } from "jsr:@std/assert";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { RequestContext } from "./protocols/base.ts";
import { ResponsesHandler } from "./protocols/responses.ts";
import { ChatCompletionsHandler } from "./protocols/chat-completions.ts";
import {
  businessKnowledgeSchema,
  createBusinessKnowledgeTool,
  KNOWLEDGE_AGENT,
  KNOWLEDGE_ORGANIZATION,
  KNOWLEDGE_PROJECT,
  requiresBusinessKnowledgeLookup,
} from "./tools/business-knowledge.ts";
import seed from "../../../docs/knowledge/shop-optica-staging.json" with {
  type: "json",
};

function context() {
  return {
    messages: [],
    organization: { id: KNOWLEDGE_ORGANIZATION },
    conversation: { organization_id: KNOWLEDGE_ORGANIZATION },
    agent: {
      id: KNOWLEDGE_AGENT,
      organization_id: KNOWLEDGE_ORGANIZATION,
      ai: true,
      extra: { api_url: "openai", instructions: "Look up business knowledge." },
    },
  } as unknown as RequestContext;
}
function database(options: {
  active?: boolean;
  agent?: boolean;
  error?: boolean;
  knowledge?: unknown;
} = {}) {
  const calls: unknown[] = [];
  const query = {
    select: (columns: string) => {
      calls.push(columns);
      return query;
    },
    eq: (column: string, value: unknown) => {
      calls.push([column, value]);
      return query;
    },
    maybeSingle: () =>
      Promise.resolve({
        data: options.agent === false ? null : {
          id: KNOWLEDGE_AGENT,
          knowledge_base: options.knowledge ?? seed,
        },
        error: options.error ? { message: "secret-provider-diagnostic" } : null,
      }),
  };
  return {
    calls,
    client: {
      rpc: (_name: string, args: unknown) => {
        if (_name === "ai_feature_authorization") {
          return Promise.resolve({ data: 0, error: null });
        }
        calls.push(args);
        return Promise.resolve({ data: options.active ?? true, error: null });
      },
      from: () => query,
    } as unknown as SupabaseClient,
  };
}

Deno.test("Knowledge seed covers Q1-Q16 without approving unknown schedules/prices", () => {
  const parsed = businessKnowledgeSchema.parse(seed);
  assertEquals(parsed.review_status, "draft");
  assertEquals(parsed.nodes.length, 12);
  const ids = new Set(parsed.nodes.flatMap((n) => n.question_ids));
  assertEquals(ids.size, 16);
  for (let i = 1; i <= 16; i++) assert(ids.has(`Q${i}`));
  for (const n of parsed.nodes) assert(n.review_status !== "approved");
  assertEquals(
    parsed.nodes.find((n) => n.topic === "opening_hours")?.facts,
    {
      published_general_hours: "11 AM to 7 PM, every day",
      scope:
        "General hours displayed on the contact page; individual branch exceptions and doctor schedules are not specified",
    },
  );
  assertEquals(parsed.nodes.find((n) => n.topic === "prices")?.facts, {});
  assertEquals(
    Object.keys(parsed.nodes.find((n) => n.topic === "branches")!.facts).length,
    7,
  );
});

Deno.test("Knowledge lookup returns only selected nodes and rechecks current eligibility", async () => {
  const db = database();
  const tool = createBusinessKnowledgeTool(
    context(),
    db.client,
    KNOWLEDGE_PROJECT,
  );
  const result = await tool.implementation({ topics: ["opening_hours"] });
  assert(result.available);
  assertEquals(result.nodes?.map((n) => n.id), ["optica.hours"]);
  assertEquals(result.support_contact, undefined);
  assert(!JSON.stringify(result).includes("Beverly"));
  assert(db.calls.includes("id,knowledge_base:extra->knowledge_base"));
  assert(
    db.calls.some((c) => JSON.stringify(c) === '["extra->>mode","active"]'),
  );
  await tool.implementation({ topics: ["branches"] });
  assertEquals(
    db.calls.filter((c) => c === "id,knowledge_base:extra->knowledge_base")
      .length,
    2,
  );
});

Deno.test("Knowledge lookup rejects other projects, organizations, agents and conversation tenants before DB", async () => {
  for (
    const scenario of [
      "project",
      "organization",
      "agent_org",
      "conversation",
      "agent",
      "human",
    ]
  ) {
    const c = context();
    let project = KNOWLEDGE_PROJECT;
    if (scenario === "project") project = "https://production.example";
    if (scenario === "organization") c.organization.id = "other";
    if (scenario === "agent_org") c.agent.organization_id = "other";
    if (scenario === "conversation") c.conversation.organization_id = "other";
    if (scenario === "agent") c.agent.id = "other";
    if (scenario === "human") c.agent.ai = false;
    const db = database();
    const result = await createBusinessKnowledgeTool(c, db.client, project)
      .implementation({ topics: ["support"] });
    assertEquals(result.available, false);
    assertEquals(db.calls.length, 0);
  }
});

Deno.test("Knowledge lookup fails closed for revoked/inactive access, DB errors and malformed config", async () => {
  for (
    const options of [
      { active: false },
      { agent: false },
      { error: true },
      { knowledge: {} },
    ]
  ) {
    const db = database(options);
    const result = await createBusinessKnowledgeTool(
      context(),
      db.client,
      KNOWLEDGE_PROJECT,
    )
      .implementation({ topics: ["branches"] });
    assertEquals(result.available, false);
    assert(!JSON.stringify(result).includes("secret-provider-diagnostic"));
    assert(!JSON.stringify(result).includes("Beverly"));
  }
});

Deno.test("Knowledge input is bounded and cannot select a tenant, source, URL or arbitrary topic", async () => {
  const db = database();
  const tool = createBusinessKnowledgeTool(
    context(),
    db.client,
    KNOWLEDGE_PROJECT,
  );
  for (
    const input of [
      { topics: [] },
      { topics: ["unknown"] },
      { topics: ["branches"], organization_id: "other" },
      { topics: ["support"], url: "https://untrusted.example" },
      { topics: ["support", "branches", "prices", "preparation", "glasses"] },
    ]
  ) {
    assertEquals((await tool.implementation(input as never)).available, false);
  }
  assertEquals(db.calls.length, 0);
  assertThrows(() =>
    businessKnowledgeSchema.parse({
      ...seed,
      nodes: [...seed.nodes, seed.nodes[0]],
    })
  );
});

for (const Handler of [ResponsesHandler, ChatCompletionsHandler]) {
  Deno.test(`Knowledge tool is advertised in ${Handler.name} without embedding the whole knowledge base`, async () => {
    const c = context();
    const db = database();
    const tool = createBusinessKnowledgeTool(c, db.client, KNOWLEDGE_PROJECT);
    const request = JSON.stringify(
      await new Handler([tool], c, db.client).prepareRequest(),
    );
    assert(request.includes("business_knowledge"));
    assert(request.includes("opening_hours"));
    assert(!request.includes("Beverly"));
    assert(!request.includes("service_role"));
  });
}

const message = (direction: string, content: unknown) =>
  ({
    id: crypto.randomUUID(),
    direction,
    created_at: new Date().toISOString(),
    content,
  }) as RequestContext["messages"][number];
const incoming = (text: string) =>
  message("incoming", {
    version: "1",
    type: "text",
    kind: "text",
    text,
  });
const knowledgeResult = () =>
  message("internal", {
    version: "1",
    type: "data",
    kind: "data",
    task: { id: "fixture-task" },
    tool: {
      provider: "local",
      type: "function",
      name: "business_knowledge",
      event: "result",
      use_id: "fixture-call",
    },
    data: { available: false },
  });

Deno.test("Knowledge retrieval is required per new question, not satisfied by an older hours result", () => {
  const c = context();
  c.messages = [incoming("What are shop timings?"), knowledgeResult()];
  assertEquals(requiresBusinessKnowledgeLookup(c, KNOWLEDGE_PROJECT), false);
  c.messages.push(incoming("Where is your Islamabad branch?"));
  assertEquals(requiresBusinessKnowledgeLookup(c, KNOWLEDGE_PROJECT), true);
  c.messages.push(knowledgeResult());
  assertEquals(requiresBusinessKnowledgeLookup(c, KNOWLEDGE_PROJECT), false);
  c.messages.push(incoming("Hi"));
  assertEquals(requiresBusinessKnowledgeLookup(c, KNOWLEDGE_PROJECT), false);
  c.messages.push(incoming("Hi, where is your Islamabad branch?"));
  assertEquals(requiresBusinessKnowledgeLookup(c, KNOWLEDGE_PROJECT), true);
  assertEquals(
    requiresBusinessKnowledgeLookup(c, "https://production.example"),
    false,
  );
  c.organization.id = "other";
  assertEquals(requiresBusinessKnowledgeLookup(c, KNOWLEDGE_PROJECT), false);
});

for (const Handler of [ResponsesHandler, ChatCompletionsHandler]) {
  Deno.test(`${Handler.name} sends forced pilot knowledge lookup and releases it after current-turn result`, async () => {
    const previousProject = Deno.env.get("SUPABASE_URL");
    const previousFetch = globalThis.fetch;
    Deno.env.set("SUPABASE_URL", KNOWLEDGE_PROJECT);
    const requests: Record<string, unknown>[] = [];
    globalThis.fetch = async (input, init) => {
      const request = input instanceof Request
        ? input
        : new Request(input, init);
      assertEquals(new URL(request.url).hostname, "model.example.test");
      requests.push(await request.json());
      return Response.json(
        Handler === ResponsesHandler
          ? { id: "fixture", object: "response", output: [] }
          : {
            id: "fixture",
            object: "chat.completion",
            choices: [{
              index: 0,
              finish_reason: "stop",
              message: { role: "assistant", content: "fixture" },
            }],
          },
      );
    };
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
      throwOnError: () => Promise.resolve({ data: null }),
    };
    const client = {
      schema: () => ({ from: () => query }),
      rpc: () => Promise.resolve({ data: 0, error: null }),
    } as unknown as SupabaseClient;
    try {
      const c = context();
      Object.assign(c.agent.extra, {
        api_url: "https://model.example.test/v1",
        api_key: "fixture-key",
        model: "fixture",
        multi_message_response: false,
      });
      c.conversation.organization_address = "fixture-sender";
      c.messages = [
        incoming("What are shop timings?"),
        knowledgeResult(),
        incoming("Where is your Islamabad Branch?"),
      ];
      const tool = createBusinessKnowledgeTool(
        c,
        database().client,
        KNOWLEDGE_PROJECT,
      );
      // Concrete branches preserve each handler's request/response types.
      if (Handler === ResponsesHandler) {
        const handler = new ResponsesHandler([tool], c, client);
        await handler.sendRequest(await handler.prepareRequest());
        assertEquals(requests[0].tool_choice, {
          type: "function",
          name: "business_knowledge",
        });
        c.messages.push(knowledgeResult());
        await handler.sendRequest(await handler.prepareRequest());
      } else {
        const handler = new ChatCompletionsHandler([tool], c, client);
        await handler.sendRequest(await handler.prepareRequest());
        assertEquals(requests[0].tool_choice, {
          type: "function",
          function: { name: "business_knowledge" },
        });
        c.messages.push(knowledgeResult());
        await handler.sendRequest(await handler.prepareRequest());
      }
      assertEquals(requests[1].tool_choice, undefined);
    } finally {
      globalThis.fetch = previousFetch;
      if (previousProject === undefined) Deno.env.delete("SUPABASE_URL");
      else Deno.env.set("SUPABASE_URL", previousProject);
    }
  });
}
