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
  bearerMatches,
  bridgeConfiguration,
  BridgeError,
  bridgeRequest,
  PHONE,
  UUID,
} from "../_shared/whatsapp_web.ts";
import { commitDispatchedMessage } from "../_shared/dispatch.ts";

const app = new Hono();
app.use("*", cors());
app.use("*", async (c, next) => {
  c.header("Cache-Control", "no-store");
  await next();
});
app.onError((error, c) =>
  error instanceof HTTPException ? error.getResponse() : c.json({
    message:
      "WhatsApp Web operation could not be completed. Refresh to check its status.",
  }, 502)
);

async function owner(request: Request, organizationId: string) {
  if (!UUID.test(organizationId ?? "")) throw new HTTPException(400);
  const session = createClient(request);
  const { data: { user } } = await session.auth.getUser();
  const client = user ? session : createApiClient(request);
  const { data: role, error } = await client.rpc(
    "get_request_organization_role",
    { p_organization_id: organizationId },
  );
  if (error || role !== "owner") {
    throw new HTTPException(403, {
      message: "Accepted organization Owner access required",
    });
  }
  const service = createUnsecureClient();
  const { data: active } = await service.rpc("is_organization_active", {
    p_organization_id: organizationId,
  }).throwOnError();
  if (!active) {
    throw new HTTPException(403, { message: "Organization inactive" });
  }
  return { service, user };
}
type Pending = {
  session_id?: string;
  qr_code?: string;
  pairing_code?: string;
  status?: string;
  address?: string;
};

app.post("/whatsapp-web-management/sessions", async (c) => {
  const input = await c.req.json();
  const { service, user } = await owner(c.req.raw, input.organization_id);
  if (
    !user || !UUID.test(input.request_id ?? "") ||
    !PHONE.test(input.phone_number ?? "") ||
    !["qr", "code"].includes(input.method)
  ) throw new HTTPException(400);
  const config = bridgeConfiguration();
  await requireIntegrationAvailable(
    service,
    input.organization_id,
    "whatsapp_web",
  );
  const { data } = await service.rpc("begin_whatsapp_web_pairing", {
    p_organization_id: input.organization_id,
    p_user_id: user.id,
    p_request_id: input.request_id,
    p_phone_number: input.phone_number,
    p_method: input.method,
  }).throwOnError();
  const operation = data as { start: boolean; phase: string };
  if (!operation.start) {
    return c.json({ id: input.request_id, status: operation.phase });
  }
  try {
    const result = await bridgeRequest<Pending>("/sessions", "POST", {
      organization_id: input.organization_id,
      ...(input.method === "code" ? { phone_number: input.phone_number } : {}),
      no_history: true,
      webhook_url: config.receiver + "/" + input.request_id,
    });
    if (!result.session_id) throw new BridgeError(502);
    await service.from("whatsapp_web_pairings").update({
      bridge_session_id: result.session_id,
      phase: "pairing",
    }).eq("id", input.request_id).eq("phase", "starting").throwOnError();
    return c.json({
      id: input.request_id,
      status: "pairing",
      qr_code: result.qr_code,
      pairing_code: result.pairing_code,
    });
  } catch (error) {
    const phase = error instanceof BridgeError && error.definitive
      ? "failed"
      : "unknown";
    await service.from("whatsapp_web_pairings").update({ phase }).eq(
      "id",
      input.request_id,
    ).eq("phase", "starting").throwOnError();
    return c.json({ id: input.request_id, status: phase });
  }
});
app.post("/whatsapp-web-management/sessions/status", async (c) => {
  const { organization_id, id } = await c.req.json();
  const { service, user } = await owner(c.req.raw, organization_id);
  if (!user || !UUID.test(id ?? "")) throw new HTTPException(400);
  const { data: row } = await service.from("whatsapp_web_pairings").select().eq(
    "id",
    id,
  ).eq("organization_id", organization_id).eq("user_id", user.id).single()
    .throwOnError();
  if (["paired", "cancelled", "failed", "expired"].includes(row.phase)) {
    return c.json({ id, status: row.phase });
  }
  if (Date.parse(row.expires_at) <= Date.now()) {
    await service.from("whatsapp_web_pairings").update({ phase: "expired" }).eq(
      "id",
      id,
    ).in("phase", ["starting", "pairing", "unknown"]).throwOnError();
    return c.json({ id, status: "expired" });
  }
  await requireIntegrationAvailable(service, organization_id, "whatsapp_web");
  if (!row.bridge_session_id) return c.json({ id, status: row.phase });
  const result = await bridgeRequest<Pending>(
    "/sessions/pending/" + encodeURIComponent(row.bridge_session_id),
  );
  if (result.status === "paired") {
    if (result.address !== row.phone_number) {
      await service.from("whatsapp_web_pairings").update({ phase: "failed" })
        .eq("id", id).in("phase", ["starting", "pairing", "unknown"])
        .throwOnError();
      throw new HTTPException(409, {
        message: "Pair only the number entered for this organization",
      });
    }
    await service.rpc("apply_whatsapp_web_session_event", {
      p_pairing_id: id,
      p_organization_id: organization_id,
      p_phone_number: row.phone_number,
      p_event: "connected",
    }).throwOnError();
    return c.json({ id, status: "paired" });
  }
  if (result.status === "error") {
    await service.from("whatsapp_web_pairings").update({ phase: "failed" }).eq(
      "id",
      id,
    ).in("phase", ["starting", "pairing", "unknown"]).throwOnError();
    return c.json({ id, status: "failed" });
  }
  return c.json({
    id,
    status: "pairing",
    qr_code: result.qr_code,
    pairing_code: result.pairing_code,
  });
});
app.post("/whatsapp-web-management/sessions/cancel", async (c) => {
  const { organization_id, id, phone_number, method } = await c.req.json();
  const { service, user } = await owner(c.req.raw, organization_id);
  if (
    !user || !UUID.test(id ?? "") || !PHONE.test(phone_number ?? "") ||
    !["qr", "code"].includes(method)
  ) throw new HTTPException(400);
  await service.rpc("cancel_whatsapp_web_pairing", {
    p_organization_id: organization_id,
    p_user_id: user.id,
    p_request_id: id,
    p_phone_number: phone_number,
    p_method: method,
  }).throwOnError();
  const { data: final } = await service.from("whatsapp_web_pairings").select(
    "phase",
  ).eq("id", id).eq("organization_id", organization_id).single().throwOnError();
  return c.json({ status: final.phase });
});
app.post("/whatsapp-web-management/health", async (c) => {
  const { organization_id, address } = await c.req.json();
  const { service } = await owner(c.req.raw, organization_id);
  const { data: account } = await service.from("whatsapp_web_accounts").select()
    .eq("organization_id", organization_id).eq("address", address).single()
    .throwOnError();
  const result = await bridgeRequest<
    { connected: boolean; logged_in: boolean }
  >("/sessions/" + encodeURIComponent(account.phone_number));
  return c.json({
    connected: result.connected && !account.logout_pending,
    logged_in: result.logged_in,
    disconnect_pending: account.logout_pending,
  });
});
app.delete("/whatsapp-web-management/sessions", async (c) => {
  const { organization_id, address } = await c.req.json();
  const { service } = await owner(c.req.raw, organization_id);
  await service.rpc("disconnect_whatsapp_web_account", {
    p_organization_id: organization_id,
    p_address: address,
  }).throwOnError();
  const { data: row } = await service.from("whatsapp_web_accounts").select().eq(
    "organization_id",
    organization_id,
  ).eq("address", address).single().throwOnError();
  await logout(row);
  return c.json({ status: "disconnected" });
});
async function logout(
  row: {
    organization_id: string;
    address: string;
    phone_number: string;
    control_revision: number;
    pairing_id: string;
  },
) {
  try {
    await bridgeRequest(
      "/sessions/" + encodeURIComponent(row.phone_number),
      "DELETE",
    );
  } catch (error) {
    if (!(error instanceof BridgeError && error.status === 404)) throw error;
  }
  await createUnsecureClient().from("whatsapp_web_accounts").update({
    logout_pending: false,
  }).eq("organization_id", row.organization_id).eq("address", row.address).eq(
    "control_revision",
    row.control_revision,
  ).eq("pairing_id", row.pairing_id).throwOnError();
}
app.post("/whatsapp-web-management/maintenance", async (c) => {
  const internal = Deno.env.get("EDGE_FUNCTIONS_TOKEN") ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (
    !(await bearerMatches(c.req.raw, Deno.env.get("EDGE_FUNCTIONS_TOKEN")) ||
      await bearerMatches(c.req.raw, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")))
  ) throw new HTTPException(401);
  const service = createUnsecureClient();
  const { data: logouts } = await service.from("whatsapp_web_accounts").select()
    .eq("logout_pending", true).limit(20).throwOnError();
  for (const row of logouts) {
    try {
      await logout(row);
    } catch { /* Retain durable pending state. */ }
  }
  const { data: known } = await service.from("whatsapp_web_dispatches").select(
    "message_id,external_id",
  ).in("phase", ["submitting", "uncertain"]).not("external_id", "is", null)
    .limit(20).throwOnError();
  for (const row of known) {
    await commitDispatchedMessage({
      client: service,
      messageId: row.message_id,
      externalId: row.external_id!,
      status: { pending: null, sent: new Date().toISOString() },
    });
    await service.from("whatsapp_web_dispatches").update({ phase: "sent" }).eq(
      "message_id",
      row.message_id,
    ).throwOnError();
  }
  const { data: due } = await service.rpc("recover_whatsapp_web_dispatches")
    .throwOnError();
  for (const id of due ?? []) {
    try {
      const response = await fetch(
        Deno.env.get("SUPABASE_URL") + "/functions/v1/whatsapp-web-dispatcher",
        {
          method: "POST",
          headers: {
            Authorization: "Bearer " + internal,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ record: { id } }),
          signal: AbortSignal.timeout(10000),
        },
      );
      await response.body?.cancel();
    } catch {
      /* The same durable job is reconciled next time; never repeat a send here. */
    }
  }
  return c.json({ checked: due?.length ?? 0 });
});
Deno.serve(app.fetch);
export default app;
