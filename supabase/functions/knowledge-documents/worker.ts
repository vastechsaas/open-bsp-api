import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "../_shared/supabase.ts";
import { DocumentError, extractDocument, type Section } from "./parser.ts";
import { candidateInstructions, parseCandidateBatch } from "./candidates.ts";

export const BUCKET = "knowledge-documents";
type Client = SupabaseClient<Database>;
export async function processDocument(client: Client) {
  const call = async (
    action: string,
    job?: string,
    lease?: string,
    data: unknown = {},
  ) => {
    const result = await client.rpc("knowledge_document_worker", {
      p_action: action,
      p_job: job,
      p_lease: lease,
      p_data: data as Json,
    }).throwOnError();
    return result.data;
  };
  const claimed = await call("claim");
  if (!claimed) return false;
  const { job, version, document, questions = [] } = claimed as unknown as {
    questions: string[];
    job: {
      id: string;
      lease: string;
      kind: string;
      cursor: number;
      calls: number;
      agent_id: string;
      organization_id: string;
    };
    version: { path: string; sha256: string; sections: Section[] };
    document: { category: string; branch: string };
  };
  let generationStarted = false;
  try {
    if (job.kind === "extract") {
      const { data, error } = await client.storage.from(BUCKET).download(
        version.path,
      );
      if (error || !data) throw Error("storage_unavailable");
      const bytes = new Uint8Array(await data.arrayBuffer());
      const sha = Array.from(
        new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
        (x) => x.toString(16).padStart(2, "0"),
      ).join("");
      if (sha !== version.sha256) throw new DocumentError("checksum_mismatch");
      const sections = await extractDocument(
        bytes,
        version.path.split(".").pop()!,
      );
      await call("extracted", job.id, job.lease, { sections });
    } else {
      if ((job.calls ?? 0) >= 10) throw new DocumentError("generation_limit");
      const remaining = 50 - questions.length;
      if (remaining <= 0) throw new DocumentError("candidate_limit");
      const { data: agent } = await client.from("agents").select(
        "id,organization_id,extra",
      )
        .eq("id", job.agent_id).eq("organization_id", job.organization_id).eq(
          "ai",
          true,
        ).is("user_id", null).single().throwOnError();
      const extra = agent.extra as {
        api_url?: string;
        protocol?: string;
        api_key?: string;
      };
      if (
        !["openai", "groq", "google", "anthropic"].includes(
          extra.api_url ?? "openai",
        ) ||
        !["responses", "chat_completions"].includes(
          extra.protocol ?? "chat_completions",
        )
      ) throw new DocumentError("provider_unsupported");
      const fallbackKey = ({
        openai: "OPENAI_API_KEY",
        groq: "GROQ_API_KEY",
        google: "GOOGLE_API_KEY",
        anthropic: "ANTHROPIC_API_KEY",
      })[extra.api_url as "openai"] ?? "OPENAI_API_KEY";
      if (!extra.api_key && !Deno.env.get(fallbackKey)) {
        throw new DocumentError("provider_key_required");
      }
      const sections = version.sections.slice(job.cursor, job.cursor + 5);
      const { generatePreview } = await import("../knowledge-ai/preview.ts");
      const authorized = await call("authorize_generation", job.id, job.lease);
      if (!authorized) return true;
      generationStarted = true;
      const result = await generatePreview(
        client,
        agent,
        candidateInstructions(
          sections,
          document.category,
          document.branch,
          questions,
          Math.min(5, remaining),
        ),
        "Prepare reviewable FAQ drafts using only the provided passages. Return the specified JSON.",
        [],
        1800,
      );
      const batch = parseCandidateBatch(result.answer, sections);
      const items = batch.items.slice(0, remaining);
      const normalize = (s: string) =>
        s.trim().toLowerCase().replace(/\s+/g, " ");
      if (
        items.some((item) =>
          questions.some((q) => normalize(q) === normalize(item.question))
        )
      ) throw new DocumentError("generation_no_progress");
      await call("generated", job.id, job.lease, {
        items,
        has_more: batch.has_more,
      });
    }
  } catch (e) {
    const code = e instanceof DocumentError
      ? e.code
      : generationStarted
      ? "generation_review_required"
      : "processing_unavailable";
    // Never log raw provider errors, document text, signed URLs or credentials.
    try {
      await call("error", job.id, job.lease, {
        code,
        retry: !generationStarted && !(e instanceof DocumentError),
      });
    } catch { /* A stale/disabled job must not overwrite its newer state. */ }
  }
  return true;
}
