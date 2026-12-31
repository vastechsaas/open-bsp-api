import { strict as assert } from "node:assert";
import { behaviorSchema, knowledgeContext } from "./context.ts";

Deno.test("every retrieval attempt carries the trusted agent scope", async () => {
  const calls: Record<string, unknown>[] = [];
  const client = {
    rpc: (_name: string, args: Record<string, unknown>) => {
      calls.push(args);
      return {
        throwOnError: () => ({
          data: [{
            entry_id: "entry",
            version: 1,
            question: "Hours",
            answer: "Known",
            branch: "",
            source: "",
            exact_match: false,
            score: 1,
          }],
        }),
      };
    },
  } as unknown as Parameters<typeof knowledgeContext>[0];
  const behavior = behaviorSchema.parse({
    brand: "Test",
    name: "FAQ",
    tone: "friendly",
    languages: ["English"],
    default_language: "English",
    greeting: "Hi",
    fallback: "Unknown",
    topics: "",
    enabled: false,
  });
  await knowledgeContext(
    client,
    "organization",
    behavior,
    "Hours and timing",
    [],
    false,
    "trusted-agent",
  );
  assert.equal(calls.length, 2);
  assert(
    calls.every((c) =>
      c.p_agent_id === "trusted-agent" &&
      c.p_organization_id === "organization" && c.p_drafts === false
    ),
  );
});
