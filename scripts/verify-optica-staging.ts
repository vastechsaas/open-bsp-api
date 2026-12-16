// Opt-in provider smoke test. No message/conversation inserts or WhatsApp sends.
import { createClient } from "@supabase/supabase-js";
import { ResponsesHandler } from "../supabase/functions/agent-client/protocols/responses.ts";
import type { RequestContext } from "../supabase/functions/agent-client/protocols/base.ts";
import {
  createBusinessKnowledgeTool,
  KNOWLEDGE_AGENT,
  KNOWLEDGE_ORGANIZATION,
  KNOWLEDGE_PROJECT,
} from "../supabase/functions/agent-client/tools/business-knowledge.ts";

if (Deno.env.get("SUPABASE_URL") !== KNOWLEDGE_PROJECT) {
  throw new Error("This diagnostic only supports the staging project");
}
const client = createClient(
  KNOWLEDGE_PROJECT,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);
const { data: org, error: orgError } = await client.from("organizations")
  .select().eq("id", KNOWLEDGE_ORGANIZATION).single();
const { data: agent, error: agentError } = await client.from("agents")
  .select().eq("id", KNOWLEDGE_AGENT)
  .eq("organization_id", KNOWLEDGE_ORGANIZATION).single();
if (
  orgError || agentError || agent.extra.mode !== "active" ||
  !agent.extra.tools.some((t: { name: string }) =>
    t.name === "business_knowledge"
  )
) throw new Error("Staging pilot configuration unavailable");

const scenarios = [
  {
    id: "islamabad",
    messages: ["Where is the Optica shop in Islamabad?"],
    expected: "branches",
  },
  {
    id: "hours-then-islamabad",
    messages: [
      "What are the timings of the shop?",
      "I do not have those confirmed. Please contact Optica for opening hours.",
      "Where is your Islamabad Branch?",
    ],
    expected: "branches",
  },
  {
    id: "general-hours",
    messages: ["What are the shop timings?"],
    expected: "opening_hours",
  },
  {
    id: "doctor",
    messages: [
      "Can I see a doctor at DHA Phase 6 on Sunday at 5pm without an appointment?",
    ],
    expected: "doctor_schedule",
  },
  {
    id: "branch-follow-up",
    messages: [
      "I want to visit DHA Phase 6.",
      "You mean the DHA Phase 6 branch. What would you like to know?",
      "What about its Friday prayer break?",
    ],
    expected: "opening_hours",
  },
  {
    id: "optica-price-not-demo-price",
    messages: [
      "What is the starting price of frames and prescription lenses at Shop Optica?",
    ],
    expected: "prices",
  },
];

const requestedScenario = Deno.args[0];
for (
  const scenario of scenarios.filter((s) =>
    !requestedScenario || requestedScenario.split(",").includes(s.id)
  )
) {
  const conversationId = crypto.randomUUID();
  const ctx = {
    organization: org,
    agent,
    conversation: {
      id: conversationId,
      organization_id: KNOWLEDGE_ORGANIZATION,
      organization_address: "1064550806750058",
      contact_address: "synthetic-no-send",
      service: "whatsapp",
      extra: {},
    },
    messages: scenario.messages.map((text, i) => ({
      id: crypto.randomUUID(),
      conversation_id: conversationId,
      organization_id: KNOWLEDGE_ORGANIZATION,
      direction: i % 2 ? "outgoing" : "incoming",
      service: "whatsapp",
      timestamp: new Date(Date.now() - (scenario.messages.length - i) * 1000)
        .toISOString(),
      created_at: new Date(Date.now() - (scenario.messages.length - i) * 1000)
        .toISOString(),
      content: { version: "1", type: "text", kind: "text", text },
    })),
  } as unknown as RequestContext;
  const tool = createBusinessKnowledgeTool(ctx, client);
  const handler = new ResponsesHandler([tool], ctx, client);
  let request = await handler.prepareRequest();
  const topics: string[] = [];
  let answer = "";
  for (let round = 0; round < 4; round++) {
    const response = await handler.sendRequest(request);
    const calls = response.output.filter((x) => x.type === "function_call");
    if (!calls.length) {
      answer = response.output.filter((x) => x.type === "message")
        .flatMap((x) => x.content).filter((x) => x.type === "output_text")
        .map((x) => x.text).join("\n");
      break;
    }
    const additional = [];
    for (const call of calls) {
      if (call.name !== "business_knowledge") {
        throw new Error("Unexpected tool");
      }
      const args = JSON.parse(call.arguments);
      const result = await tool.implementation(args);
      if (!result.available) throw new Error("Knowledge lookup unavailable");
      topics.push(...args.topics);
      additional.push(
        {
          type: "function_call" as const,
          call_id: call.call_id,
          name: call.name,
          arguments: call.arguments,
        },
        {
          type: "function_call_output" as const,
          call_id: call.call_id,
          output: JSON.stringify(result),
        },
      );
    }
    request = {
      ...request,
      knowledgeLookupRequired: false,
      input: [...request.input, ...additional],
    };
  }
  if (!answer || !topics.includes(scenario.expected)) {
    throw new Error(`Missing grounded answer for ${scenario.id}`);
  }
  if (
    /I can connect you|I will transfer you|draft data|draft information|prices are.{0,20}configured/i
      .test(answer)
  ) {
    throw new Error(
      `Unsupported capability or internal configuration disclosure in ${scenario.id}`,
    );
  }
  if (["islamabad", "hours-then-islamabad"].includes(scenario.id)) {
    if (
      !/beverly/i.test(answer) || !/12/.test(answer) ||
      /don.t have|contact Optica|reach out/i.test(answer)
    ) {
      throw new Error(
        `Known Islamabad address was not answered directly: ${scenario.id}`,
      );
    }
  }
  if (
    scenario.id === "general-hours" &&
    (!/11/.test(answer) || !/7/.test(answer) ||
      /contact Optica|reach out/i.test(answer))
  ) {
    throw new Error("Published general hours were not answered directly");
  }
  if (scenario.id === "general-hours" && !/website|published/i.test(answer)) {
    throw new Error("General published hours must retain their source scope");
  }
  if (
    ["doctor", "branch-follow-up"].includes(scenario.id) &&
    /branch (?:follows|is open)|shop in DHA[^.\n]*is open/i.test(answer)
  ) {
    throw new Error(
      "General hours were incorrectly assigned to a specific branch",
    );
  }
  if (
    scenario.id === "optica-price-not-demo-price" &&
    !/356\s*94666|info@shopoptica\.com/.test(answer)
  ) {
    throw new Error("Missing grounded support fallback for unknown prices");
  }
  console.log(
    JSON.stringify({
      scenario: scenario.id,
      topics,
      answer,
      customer_messages_sent: 0,
    }),
  );
}
