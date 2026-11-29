import { Hono } from "jsr:@hono/hono";
import { cors } from "jsr:@hono/hono/cors";
import { HTTPException } from "jsr:@hono/hono/http-exception";
import {
  createApiClient,
  createClient,
  createUnsecureClient,
} from "../_shared/supabase.ts";
import { requireIntegrationAvailable } from "../_shared/integration_availability.ts";
import {
  authorizeURL,
  configuration,
  exchangeTikTokCode,
  TikTokError,
  tiktokRequest,
  tokenFields,
} from "../_shared/tiktok.ts";
import { tiktokCredential } from "../_shared/tiktok_credentials.ts";

const app = new Hono();
app.use("*", cors());
app.onError((error, c) => {
  if (error instanceof HTTPException) return error.getResponse();
  // Neither provider responses nor auth codes/tokens are logged or returned.
  return c.json({
    message: error instanceof TikTokError
      ? error.message
      : "TikTok operation could not be completed",
  }, 502);
});
async function owner(req: Request, organizationId: string) {
  if (!/^Bearer \S+$/.test(req.headers.get("Authorization") ?? "")) {
    throw new HTTPException(401, { message: "Authentication required" });
  }
  if (!organizationId) {
    throw new HTTPException(400, { message: "Organization required" });
  }
  const client = createClient(req);
  const { data: { user } } = await client.auth.getUser();
  const authorized = user ? client : createApiClient(req);
  const { data: role, error } = await authorized.rpc(
    "get_request_organization_role",
    { p_organization_id: organizationId },
  );
  if (error || role !== "owner") {
    throw new HTTPException(403, {
      message: "Accepted organization Owner access required",
    });
  }
  const service = createUnsecureClient();
  const { data: active, error: activeError } = await service.rpc(
    "is_organization_active",
    { p_organization_id: organizationId },
  );
  if (activeError || !active) {
    throw new HTTPException(403, { message: "Organization inactive" });
  }
  return { service, user };
}
app.post("/tiktok-management/authorize", async (c) => {
  const { organization_id } = await c.req.json();
  const { service, user } = await owner(c.req.raw, organization_id);
  if (!user) {
    throw new HTTPException(403, { message: "Sign in to connect TikTok" });
  }
  await requireIntegrationAvailable(service, organization_id, "tiktok");
  const config = configuration();
  const { data } = await service.from("tiktok_oauth_requests").insert({
    organization_id,
    user_id: user.id,
    redirect_uri: config.redirect,
  }).select("id").single().throwOnError();
  return c.json({ url: authorizeURL(data.id), state: data.id });
});
app.post("/tiktok-management/signup", async (c) => {
  const { organization_id, state, code } = await c.req.json();
  const { service, user } = await owner(c.req.raw, organization_id);
  if (!user || typeof code !== "string" || !code || typeof state !== "string") {
    throw new HTTPException(400, {
      message: "Authorization code and state required",
    });
  }
  const { data: request } = await service.from("tiktok_oauth_requests").select()
    .eq("id", state).eq("organization_id", organization_id).eq(
      "user_id",
      user.id,
    ).maybeSingle().throwOnError();
  if (!request || Date.parse(request.expires_at) <= Date.now()) {
    throw new HTTPException(400, {
      message: "TikTok authorization expired. Start again.",
    });
  }
  if (request.result_address) {
    return c.json({ address: request.result_address });
  }
  await requireIntegrationAvailable(service, organization_id, "tiktok");
  const { data: claimed } = await service.from("tiktok_oauth_requests").update({
    consumed_at: new Date().toISOString(),
  }).eq("id", state).is("consumed_at", null).select("id").maybeSingle()
    .throwOnError();
  if (!claimed) {
    throw new HTTPException(409, {
      message:
        "Authorization is already processing. Refresh to check the connection.",
    });
  }
  const token = await exchangeTikTokCode(code);
  const credentials = tokenFields(token);
  const profile = await tiktokRequest<
    { username?: string; display_name?: string; profile_image?: string }
  >("/business/get/", {
    token: token.access_token,
    query: {
      business_id: token.open_id,
      fields: ["username", "display_name", "profile_image"],
    },
  });
  const { data: address } = await service.rpc("complete_tiktok_connection", {
    p_request_id: state,
    p_user_id: user.id,
    p_open_id: token.open_id,
    p_credentials: credentials,
    p_profile: {
      username: profile.username ?? "",
      name: profile.display_name ?? "",
      profile_picture_url: profile.profile_image ?? "",
      scopes: Array.isArray(token.scope)
        ? token.scope
        : (token.scope ?? "").split(","),
      token_expires_at: credentials.expires_at,
    },
  }).throwOnError();
  return c.json({ address });
});
app.delete("/tiktok-management/signup", async (c) => {
  const { organization_id, address } = await c.req.json();
  const { service } = await owner(c.req.raw, organization_id);
  const { data: credential } = await service.from("tiktok_credentials").select()
    .eq("organization_id", organization_id).eq("address", address).single()
    .throwOnError();
  // Suspend locally before contacting TikTok. Never gate disconnect by availability.
  await service.from("organizations_addresses").update({
    status: "disconnected",
  }).eq("organization_id", organization_id).eq("service", "tiktok").eq(
    "address",
    address,
  ).throwOnError();
  // Incrementing revision invalidates any refresh already in flight.
  await service.from("tiktok_credentials").update({
    revision: credential.revision + 1,
  }).eq("organization_id", organization_id).eq("address", address).eq(
    "revision",
    credential.revision,
  ).throwOnError();
  const config = configuration();
  await tiktokRequest("/tt_user/oauth2/revoke/", {
    body: {
      client_id: config.appId,
      client_secret: config.secret,
      access_token: credential.access_token,
    },
  });
  return c.json({ address, status: "disconnected" });
});
app.post("/tiktok-management/refresh-tokens", async (c) => {
  const internal = Deno.env.get("EDGE_FUNCTIONS_TOKEN") ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!internal || c.req.header("Authorization") !== `Bearer ${internal}`) {
    throw new HTTPException(401);
  }
  const service = createUnsecureClient();
  const { data: rows } = await service.from("tiktok_credentials").select(
    "organization_id,address",
  ).lt("expires_at", new Date(Date.now() + 8 * 3600000).toISOString()).order(
    "refresh_lease_until",
  ).limit(50)
    .throwOnError();
  let refreshed = 0, failed = 0;
  for (const row of rows) {
    const { data: account } = await service.from("organizations_addresses")
      .select("status").eq("organization_id", row.organization_id).eq(
        "address",
        row.address,
      ).maybeSingle();
    const { data: active } = await service.rpc("is_organization_active", {
      p_organization_id: row.organization_id,
    });
    if (account?.status !== "connected" || !active) continue;
    try {
      await tiktokCredential(service, row.organization_id, row.address);
      refreshed++;
    } catch {
      failed++;
    }
  }
  return c.json({ refreshed, failed });
});
Deno.serve(app.fetch);
export default app;
