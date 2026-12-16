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
    {},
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
  assertEquals(result.support_contact?.whatsapp, "+92 42 35694666");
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
