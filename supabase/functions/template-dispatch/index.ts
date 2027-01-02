import { createClient } from "@supabase/supabase-js";
import { z } from "zod";
import { verify } from "../_shared/template-token.ts";
import { send } from "./send.ts";
import { buttonsSchema, checkMedia, headerSchema, pack } from "./parts.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const input = z.strictObject({
  event_id: z.string().regex(/^[A-Za-z0-9_.:-]{1,128}$/),
  sender: z.string().regex(/^\d{1,30}$/),
  template_id: z.uuid(),
  language: z.string().min(1).max(20),
  recipient: z.string().regex(/^\+[1-9]\d{6,14}$/),
  variables: z.record(z.string().regex(/^[1-9][0-9]?$/), z.string()),
  header: headerSchema.optional(),
  buttons: buttonsSchema.optional(),
});
function reply(status: number, data: unknown) {
  return Response.json(data, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}
Deno.serve(async (req) => {
  try {
    const path = new URL(req.url).pathname.split("/").pop();
    if (
      req.method !== "POST" ||
      Deno.env.get("TEMPLATE_DISPATCH_ENABLED") !== "true"
    ) return reply(404, { error: "disabled" });
    const token = req.headers.get("Authorization")?.match(
      /^Bearer ([\w.-]{1,2048})$/i,
    )?.[1];
    if (!token) return reply(401, { error: "invalid_token" });
    const worker = Deno.env.get("TEMPLATE_DISPATCH_WORKER_KEY");
    if (path === "lease" || path === "consume") {
      if (!worker || !/^[a-f0-9]{64}$/.test(worker) || token !== worker) {
        return reply(401, { error: "invalid_token" });
      }
      if (path === "lease") {
        const { data } = await db.rpc("api_lease_dispatch").throwOnError();
        return reply(200, { id: data });
      }
      const id = z.uuid().parse((await req.json()).id);
      const { data: job } = await db.rpc("api_claim_dispatch", { p_id: id })
        .throwOnError();
      if (!job) return reply(200, { status: "skipped" });
      const outcome = await send(
        job,
        id,
        Deno.env.get("META_SYSTEM_USER_ACCESS_TOKEN") || "",
        fetch,
        Deno.env.get("TEMPLATE_MEDIA_HOSTS") || "{}",
      );
      const { data } = await db.rpc("api_dispatch_result", {
        p_org: job.org,
        p_request: id,
        p_sender: job.sender,
        p_result: outcome.result,
        p_provider_id: outcome.mid,
      }).throwOnError();
      return reply(200, { status: data });
    }
    if (path !== "messages") return reply(404, { error: "not_found" });
    const key = Deno.env.get("TEMPLATE_API_JWT_KEY");
    if (!key || !/^[a-f0-9]{64}$/.test(key)) {
      return reply(503, { error: "unavailable" });
    }
    const identity = await verify(
      new TextEncoder().encode(key),
      url + "/functions/v1/template-auth",
      token,
    ).catch(() => null);
    if (!identity) return reply(401, { error: "invalid_token" });
    if (
      !req.body ||
      req.headers.get("content-type")?.split(";")[0] !== "application/json"
    ) return reply(415, { error: "invalid_request" });
    const buf = new Uint8Array(20000);
    let count = 0;
    for await (const chunk of req.body) {
      if (count + chunk.length > buf.length) {
        return reply(413, { error: "invalid_request" });
      }
      buf.set(chunk, count);
      count += chunk.length;
    }
    const v = input.parse(
      JSON.parse(new TextDecoder().decode(buf.subarray(0, count))),
    );
    const args = {
      p_client: identity.client,
      p_org: identity.org,
      p_version: identity.version,
      p_event: v.event_id,
      p_sender: v.sender,
      p_template: v.template_id,
      p_language: v.language,
      p_recipient: v.recipient,
      p_variables: pack(v.variables, v.header, v.buttons),
    };
    if (v.header) {
      const { data: info } = await db.rpc("api_media_preflight", args)
        .throwOnError();
      if (info.error) {
        return reply(
          info.error === "invalid_token"
            ? 401
            : info.error === "forbidden"
            ? 403
            : 400,
          { error: info.error },
        );
      }
      if (
        !info.replay &&
        !await checkMedia(
          v.header,
          identity.org,
          v.sender,
          info.token || Deno.env.get("META_SYSTEM_USER_ACCESS_TOKEN") || "",
          Deno.env.get("TEMPLATE_MEDIA_HOSTS") || "{}",
        )
      ) {
        return reply(400, { error: "invalid_media" });
      }
    }
    const { data } = await db.rpc("api_submit", args).throwOnError();
    const codes: Record<string, number> = {
      invalid_token: 401,
      invalid_request: 400,
      forbidden: 403,
      event_conflict: 409,
      not_found: 404,
      limit_exceeded: 429,
      insufficient_credits: 402,
    };
    return reply(data.error ? (codes[data.error] ?? 503) : 202, data);
  } catch (e) {
    if (e instanceof SyntaxError || e instanceof z.ZodError) {
      return reply(400, { error: "invalid_request" });
    }
    return reply(503, { error: "unavailable" });
  }
});
