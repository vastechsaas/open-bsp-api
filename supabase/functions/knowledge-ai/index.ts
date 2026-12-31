import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { z } from "zod";
import {
  type AIAgentExtra,
  createClient,
  createUnsecureClient,
} from "../_shared/supabase.ts";
import { corsHeaders } from "../_shared/cors.ts";
import { behaviorSchema, knowledgeContext } from "./context.ts";
import { generatePreview } from "./preview.ts";
import { isShopifyDemo, shopifyDemoContext } from "./shopify-demo.ts";

const base = { org: z.string().uuid(), agent: z.string().uuid() };
export const agentSettings = z.object({
  kind: z.string().nullish(),
  protocol: z.string().nullish(),
  knowledge: z.unknown().optional(),
});
export const inputSchema = z.discriminatedUnion("action", [
  z.object({
    action: z.literal("save"),
    ...base,
    updated: z.string().datetime({ offset: true }),
    behavior: behaviorSchema,
  }).strict(),
  z.object({
    action: z.literal("test"),
    ...base,
    question: z.string().trim().min(1).max(1000),
    prior: z.array(z.string().max(1000)).max(4),
    drafts: z.boolean(),
    generate: z.boolean(),
  }).strict(),
]);
const reply = (body: unknown, status = 200) =>
  Response.json(body, {
    status,
    headers: { ...corsHeaders, "cache-control": "no-store" },
  });

export async function handle(req: Request) {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return reply({ error: "method" }, 405);
  if (!req.headers.get("Authorization")) return reply({ error: "auth" }, 401);
  try {
    const started = performance.now();
    const raw = await req.text();
    if (raw.length > 16000) return reply({ error: "size" }, 413);
    const parsed = inputSchema.safeParse(JSON.parse(raw));
    if (!parsed.success) return reply({ error: "invalid" }, 400);
    const input = parsed.data;
    const caller = createClient(req);
    const { data: { user }, error } = await caller.auth.getUser();
    if (error || !user) return reply({ error: "auth" }, 401);
    const { error: denied } = await caller.rpc("require_knowledge_admin", {
      p_organization_id: input.org,
    });
    if (denied) return reply({ error: "forbidden" }, 403);
    const service = createUnsecureClient();
    const { data: row } = await service.from("agents").select(
      "id,organization_id,extra",
    )
      .eq("id", input.agent).eq("organization_id", input.org).eq("ai", true).is(
        "user_id",
        null,
      ).maybeSingle().throwOnError();
    const extra = agentSettings.safeParse(row?.extra ?? {});
    if (
      !row || !extra.success ||
      ["chatbot_runtime", "external_chatbot"].includes(extra.data.kind ?? "") ||
      !["responses", "chat_completions"].includes(
        extra.data.protocol ?? "chat_completions",
      )
    ) return reply({ error: "agent" }, 404);

    if (input.action === "save") {
      // agents.set_extra merges this object. Never accept provider, key, tools or mode.
      const { data } = await caller.from("agents").update({
        extra: { knowledge: input.behavior } as AIAgentExtra & {
          knowledge: typeof input.behavior;
        },
      })
        .eq("organization_id", input.org).eq("id", input.agent).eq(
          "updated_at",
          input.updated,
        ).eq("ai", true)
        .select("updated_at").maybeSingle().throwOnError();
      return data ? reply(data) : reply({ error: "stale" }, 409);
    }
    const saved = behaviorSchema.safeParse(extra.data.knowledge);
    const behavior = saved.success ? saved.data : {
      brand: "Business",
      name: "Assistant",
      tone: "friendly" as const,
      languages: ["English" as const],
      default_language: "English" as const,
      greeting: "Hello!",
      topics: "",
      fallback: "I don’t have a confirmed answer for that yet.",
      enabled: false,
    };
    if (isShopifyDemo(row)) {
      const demo = await shopifyDemoContext(
        service,
        row,
        behavior,
        input.question,
      );
      const generated = input.generate && demo.instructions
        ? await generatePreview(
          service,
          row,
          demo.instructions,
          input.question,
          input.prior,
          800,
        )
        : { answer: demo.answer };
      return reply({
        ...generated,
        evidence: [],
        reason: demo.reason,
        catalog: demo.catalog,
        ms: Math.round(performance.now() - started),
      });
    }
    const { hits, reason, instructions, policyAnswer } = await knowledgeContext(
      caller,
      input.org,
      behavior,
      input.question,
      input.prior,
      input.drafts,
      input.agent,
    );
    const evidence = hits.map((
      { entry_id, version, question, source, branch },
    ) => ({ entry_id, version, question, source, branch }));
    const result = policyAnswer
      ? { answer: policyAnswer }
      : input.generate
      ? await generatePreview(
        service,
        row,
        instructions,
        input.question,
        input.prior,
      )
      : {
        answer: hits[0]?.answer ??
          (reason === "clarify"
            ? "Which branch or service do you mean?"
            : behavior.fallback),
      };
    return reply({
      ...result,
      evidence,
      reason,
      ms: Math.round(performance.now() - started),
    });
  } catch (error) {
    return error instanceof SyntaxError
      ? reply({ error: "invalid" }, 400)
      : reply({ error: "unavailable" }, 503);
  }
}
if (import.meta.main) Deno.serve(handle);
