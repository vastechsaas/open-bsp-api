import { createClient } from "@supabase/supabase-js";
import { issue, verify } from "../_shared/template-token.ts";
const url = Deno.env.get("SUPABASE_URL")!;
const issuer = url + "/functions/v1/template-auth";
const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const enc = new TextEncoder();
async function digest(s: string) {
  const bytes = new Uint8Array(
    await crypto.subtle.digest("SHA-256", enc.encode(s)),
  );
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}
function reply(status: number, data: unknown) {
  return Response.json(data, {
    status,
    headers: {
      "Cache-Control": "no-store",
      Pragma: "no-cache",
      ...(status === 429 ? { "Retry-After": "60" } : {}),
    },
  });
}
Deno.serve(async (req) => {
  try {
    const path = new URL(req.url).pathname.split("/").pop();
    if (req.method !== "POST" || !(path === "token" || path === "verify")) {
      return reply(404, { error: "not_found" });
    }
    const secret = Deno.env.get("TEMPLATE_API_JWT_KEY");
    if (!secret || !/^[a-f0-9]{64}$/.test(secret)) {
      return reply(503, { error: "unavailable" });
    }
    const key = enc.encode(secret);
    const ip = await digest(
      req.headers.get("x-forwarded-for")?.split(",").at(-1)?.trim() ||
        "unknown",
    );
    if (path === "verify") {
      const token = req.headers.get("authorization")?.match(
        /^Bearer ([\w.-]{1,2048})$/i,
      )?.[1];
      const p = token && await verify(key, issuer, token).catch(() => null);
      if (!p) return reply(401, { error: "invalid_token" });
      const { data, error } = await db.rpc("template_token_guard", {
        p_client: p.client,
        p_ip_hash: ip,
        p_version: p.version,
      });
      if (error) return reply(503, { error: "unavailable" });
      return data?.org === p.org
        ? reply(200, {
          client_id: p.client,
          organization_id: p.org,
          scope: "templates:send",
        })
        : reply(401, { error: "invalid_token" });
    }
    if (
      req.headers.get("content-type")?.split(";")[0] !==
        "application/x-www-form-urlencoded"
    ) return reply(415, { error: "invalid_request" });
    let raw = "";
    if (req.body) {
      for await (const chunk of req.body) {
        if (raw.length + chunk.length > 512) {
          return reply(413, { error: "invalid_request" });
        }
        raw += new TextDecoder().decode(chunk);
      }
    }
    const form = new URLSearchParams(raw);
    const client = form.get("client_id") ?? "";
    const password = form.get("client_secret") ?? "";
    if (
      form.size !== 3 || form.get("grant_type") !== "client_credentials" ||
      !/^([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})$/.test(
        client,
      ) || !/^[0-9a-f]{64}$/.test(password)
    ) return reply(400, { error: "invalid_request" });
    const { data, error } = await db.rpc("template_token_guard", {
      p_client: client,
      p_ip_hash: ip,
      p_digest: await digest(password),
    });
    if (error) return reply(503, { error: "unavailable" });
    if (data?.limited) return reply(429, { error: "rate_limited" });
    if (!data?.org || !data.version) {
      return reply(401, { error: "invalid_client" });
    }
    return reply(200, {
      access_token: await issue(key, issuer, client, data.org, data.version),
      token_type: "Bearer",
      expires_in: 300,
      scope: "templates:send",
    });
  } catch {
    return reply(503, { error: "unavailable" });
  }
});
