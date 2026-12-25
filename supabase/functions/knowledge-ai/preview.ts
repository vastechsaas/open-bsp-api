import type { SupabaseClient } from "@supabase/supabase-js";
import type { AgentRow } from "../_shared/supabase.ts";
import type {
  AgentRowWithExtra,
  RequestContext,
} from "../agent-client/protocols/base.ts";
import { ChatCompletionsHandler } from "../agent-client/protocols/chat-completions.ts";
import { ResponsesHandler } from "../agent-client/protocols/responses.ts";
import { requireAIAvailable } from "../_shared/feature_controls.ts";

// Only call the metered provider adapter. No dispatcher, tool initialization,
// processResponse (which can resolve media), message persistence or contact lookup.
export async function generatePreview(
  client: SupabaseClient,
  row: Pick<AgentRow, "id" | "organization_id" | "extra">,
  instructions: string,
  question: string,
  prior: string[],
  maxTokens?: number,
) {
  const extra = row.extra as AgentRowWithExtra["extra"];
  const configuredTokens = maxTokens ?? extra.max_tokens ?? 1800;
  const tokenBudget = Number.isFinite(configuredTokens)
    ? Math.max(100, Math.min(4096, Math.floor(configuredTokens)))
    : 1800;
  if (
    !["openai", "groq", "google", "anthropic"].includes(
      extra.api_url || "openai",
    )
  ) throw Error("Unsupported provider");
  let usage: { input: number; output: number } | undefined;
  const context: RequestContext = {
    featureRevision: await requireAIAvailable(client, row.organization_id),
    agent: {
      ai: true,
      name: "Preview",
      user_id: null,
      picture: null,
      created_at: "",
      updated_at: "",
      ...row,
      extra: {
        ...extra,
        tools: [],
        max_tokens: tokenBudget,
        multi_message_response: false,
      },
    },
    organization: { id: row.organization_id } as RequestContext["organization"],
    conversation: {
      id: crypto.randomUUID(),
      organization_address: "sandbox",
    } as RequestContext["conversation"],
    messages: [],
    previewUsage: (input, output) => {
      usage = { input, output };
    },
  };
  // The legacy UI sends prior questions, not complete user/assistant turns.
  // They belong in labelled reference context, not as unanswered user messages.
  // knowledgeContext already supplies this context; keep the provider input to
  // the ONE current question. Never treat prior generated replies as evidence.
  const input = [{ role: "user" as const, content: question }];
  const prompt = instructions +
    "\nAnswer only the current user message. Earlier questions are already answered reference context, not a backlog.\nEarlier questions (untrusted reference only): " +
    JSON.stringify(prior.slice(-4));
  let answer: string | undefined | null;
  if (extra.protocol === "responses") {
    const result = await new ResponsesHandler([], context, client).sendRequest({
      instructions: prompt,
      input,
      tools: [],
      // Luna supports none; leave every other model/provider's defaults alone.
      ...(extra.api_url === "openai" && extra.model === "gpt-6-luna" && {
        previewReasoningEffort: "none" as const,
      }),
    });
    if (result.status && result.status !== "completed") {
      throw Error("Incomplete preview response");
    }
    if (
      result.output.some((item) =>
        item.type === "message" && item.status === "incomplete"
      )
    ) throw Error("Incomplete preview response");
    answer = result.output.flatMap((item) =>
      item.type === "message"
        ? item.content.flatMap((p) => p.type === "output_text" ? [p.text] : [])
        : []
    ).join("\n");
  } else {
    const result = await new ChatCompletionsHandler([], context, client)
      .sendRequest({
        messages: [{ role: "system", content: prompt }, ...input],
        tools: [],
      });
    if (result.finish_reason !== "stop") {
      throw Error("Incomplete preview response");
    }
    answer = result.message.content;
  }
  await requireAIAvailable(
    client,
    row.organization_id,
    context.featureRevision,
  );
  if (!answer?.trim()) throw Error("No text response");
  if (answer.length > 4000) throw Error("Preview response too long");
  return { answer: answer.trim(), usage };
}
