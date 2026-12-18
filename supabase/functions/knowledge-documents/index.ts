import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { z } from "zod";
import {
  createClient,
  createUnsecureClient,
  type Json,
} from "../_shared/supabase.ts";
import { corsHeaders } from "../_shared/cors.ts";
import { publicDocumentUrl } from "./public-url.ts";
const BUCKET = "knowledge-documents";

const inputSchema = z.object({
  org: z.string().uuid(),
  action: z.enum([
    "upload",
    "confirm",
    "download",
    "generate",
    "manual",
    "retry",
    "disable",
    "enable",
    "cancel",
    "publish",
  ]),
  document: z.string().uuid().optional(),
  version: z.string().uuid().optional(),
  revision: z.number().int().positive().optional(),
  payload: z.record(z.string(), z.unknown()).default({}),
}).strict();
const reply = (body: unknown, status = 200) =>
  Response.json(body, {
    status,
    headers: { ...corsHeaders, "Cache-Control": "no-store" },
  });
const safeErrors = new Set([
  "documents_disabled",
  "invalid_file",
  "document_changed",
  "document_disabled",
  "not_ready",
  "retry_unavailable",
  "generation_limit",
  "confirm_cost",
  "invalid_sections",
  "review_conflicts",
  "confirm_replacement",
  "answer_changed",
  "request_required",
]);
export async function handle(req: Request) {
  let operation = "authentication";
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return reply({ error: "method" }, 405);
  try {
    if (new URL(req.url).pathname.endsWith("/work")) {
      const token = req.headers.get("Authorization");
      const keys = [
        Deno.env.get("EDGE_FUNCTIONS_TOKEN"),
        Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
      ].filter(Boolean);
      if (!keys.some((k) => token === `Bearer ${k}`)) {
        return reply({ error: "auth" }, 401);
      }
      const service = createUnsecureClient();
      const { processDocument } = await import("./worker.ts");
      const { data: orphans } = await service.rpc("knowledge_document_orphans")
        .throwOnError();
      if (orphans?.length) await service.storage.from(BUCKET).remove(orphans);
      return reply({ processed: await processDocument(service) });
    }
    if (!req.headers.get("Authorization")) return reply({ error: "auth" }, 401);
    const caller = createClient(req);
    const { data: { user }, error } = await caller.auth.getUser();
    if (error || !user) return reply({ error: "auth" }, 401);
    const reader = req.body?.getReader();
    if (!reader) return reply({ error: "invalid" }, 400);
    const chunks: Uint8Array[] = [];
    let size = 0;
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > 50000) {
        await reader.cancel();
        return reply({ error: "size" }, 413);
      }
      chunks.push(value);
    }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.length;
    }
    const raw = new TextDecoder().decode(bytes);
    const parsed = inputSchema.safeParse(JSON.parse(raw));
    if (!parsed.success) return reply({ error: "invalid" }, 400);
    const input = parsed.data;
    operation = "authorization";
    const { error: denied } = await caller.rpc("require_knowledge_admin", {
      p_organization_id: input.org,
    });
    if (denied) return reply({ error: "forbidden" }, 403);
    operation = "eligibility";
    const { data: active } = await caller.rpc("is_organization_active", {
      p_organization_id: input.org,
    }).throwOnError();
    if (!active) return reply({ error: "organization_inactive" }, 403);
    const service = createUnsecureClient();
    operation = input.action;
    if (input.action === "confirm" || input.action === "download") {
      if (!input.version) return reply({ error: "invalid" }, 400);
      const { data: v } = await caller.from("knowledge_document_versions")
        .select("id,path,state,bytes,sha256")
        .eq("id", input.version).eq("organization_id", input.org).maybeSingle()
        .throwOnError();
      if (!v) return reply({ error: "forbidden" }, 403);
      if (input.action === "download") {
        const { data, error } = await service.storage.from(BUCKET)
          .createSignedUrl(v.path, 120, { download: true });
        if (error) throw error;
        return reply({ url: publicDocumentUrl(data.signedUrl) });
      }
      if (v.state !== "uploading") return reply({ unchanged: true });
      const { data: blob, error: downloadError } = await service.storage.from(
        BUCKET,
      ).download(v.path);
      if (downloadError || !blob) {
        return reply({ error: "upload_incomplete" }, 409);
      }
      if (blob.size !== v.bytes) {
        return reply({ error: "checksum_mismatch" }, 409);
      }
      const digest = Array.from(
        new Uint8Array(
          await crypto.subtle.digest("SHA-256", await blob.arrayBuffer()),
        ),
        (x) => x.toString(16).padStart(2, "0"),
      ).join("");
      if (digest !== v.sha256) {
        return reply({ error: "checksum_mismatch" }, 409);
      }
      const { data } = await service.rpc("knowledge_document_worker", {
        p_action: "confirm",
        p_job: v.id,
        p_data: { bytes: blob.size, sha256: digest },
      }).throwOnError();
      return reply(data);
    }
    if (input.action === "upload") {
      const upload = z.object({
        title: z.string().trim().min(1).max(160),
        extension: z.enum(["pdf", "docx", "txt", "md"]),
        bytes: z.number().int().min(1).max(10485760),
        sha256: z.string().regex(/^[a-f0-9]{64}$/),
        category: z.string().max(80).optional(),
        branch: z.string().max(120).optional(),
        note: z.string().max(500).optional(),
      }).strict();
      if (!upload.safeParse(input.payload).success) {
        return reply({ error: "invalid_file" }, 400);
      }
    }
    operation = "save_intent";
    const { data } = await caller.rpc("manage_knowledge_document", {
      p_organization_id: input.org,
      p_action: input.action,
      p_document: input.document,
      p_version: input.version,
      p_revision: input.revision,
      p_payload: input.payload as Json,
    }).throwOnError();
    if (input.action === "upload") {
      operation = "sign_upload";
      const result = data as {
        version: string;
        path: string;
        state: string;
        duplicate: boolean;
      };
      if (result.state !== "uploading") return reply(result);
      const { data: signed, error } = await service.storage.from(BUCKET)
        .createSignedUploadUrl(result.path, { upsert: false });
      if (error) {
        // A prior upload can finish before confirmation/its response reaches the
        // browser. Never overwrite it: let confirm verify the stored size/hash.
        if (
          result.duplicate && "statusCode" in error &&
          String(error.statusCode) === "409"
        ) {
          return reply(result);
        }
        throw error;
      }
      return reply({ ...result, token: signed.token });
    }
    return reply(data);
  } catch (e) {
    if (e instanceof SyntaxError) return reply({ error: "invalid" }, 400);
    const code = typeof e === "object" && e !== null && "message" in e &&
        typeof e.message === "string" && safeErrors.has(e.message)
      ? e.message
      : "documents_unavailable";
    return reply(
      { error: code, operation },
      code === "documents_unavailable" ? 503 : 409,
    );
  }
}
if (import.meta.main) Deno.serve(handle);
