import { Hono } from "jsr:@hono/hono";
import { HTTPException } from "jsr:@hono/hono/http-exception";
import { createUnsecureClient, type Json } from "../_shared/supabase.ts";
import { MAX_STORAGE_UPLOAD_SIZE, uploadToStorage } from "../_shared/media.ts";
import { linkedDeviceBotEnabled } from "../_shared/chatbot/linked_device.ts";
import { processLinkedDeviceInputs } from "../_shared/chatbot/linked_device_worker.ts";

declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void };
import {
  bearerMatches,
  boundedBody,
  bridgeRequest,
  UUID,
} from "../_shared/whatsapp_web.ts";

const app = new Hono();
app.use("*", async (c, next) => {
  if (!await bearerMatches(c.req.raw, Deno.env.get("WHATSAPP_WEB_TOKEN"))) {
    throw new HTTPException(401);
  }
  await next();
});
app.onError((error, c) =>
  error instanceof HTTPException
    ? error.getResponse()
    : c.text("Event could not be persisted", 503)
);
const prefix = "/whatsapp-web-webhook/session/:id";
async function pairing(id: string | undefined) {
  if (!id || !UUID.test(id)) throw new HTTPException(403);
  const client = createUnsecureClient();
  const { data: row } = await client.from("whatsapp_web_pairings").select().eq(
    "id",
    id,
  ).maybeSingle().throwOnError();
  if (!row) throw new HTTPException(403);
  return row;
}
async function ready(id: string | undefined, phone: string) {
  const row = await pairing(id);
  id = row.id;
  if (phone !== row.phone_number) throw new HTTPException(403);
  const client = createUnsecureClient();
  const { error } = await client.rpc("apply_whatsapp_web_session_event", {
    p_pairing_id: id,
    p_organization_id: row.organization_id,
    p_phone_number: phone,
    p_event: "connected",
  });
  if (error) throw new HTTPException(error.code === "42501" ? 403 : 503);
  const { data: account } = await client.from("whatsapp_web_accounts").select()
    .eq("pairing_id", id).maybeSingle().throwOnError();
  const { data: publicRow } = await client.from("organizations_addresses")
    .select("status").eq("organization_id", row.organization_id).eq(
      "address",
      "whatsapp-web:" + phone,
    ).maybeSingle().throwOnError();
  const { data: active } = await client.rpc("is_organization_active", {
    p_organization_id: row.organization_id,
  }).throwOnError();
  if (
    !account || account.logout_pending || publicRow?.status !== "connected" ||
    !active
  ) throw new HTTPException(403);
  return row;
}
app.post(prefix + "/whatsapp-web-webhook", async (c) => {
  const batch = JSON.parse(
    new TextDecoder().decode(await boundedBody(c.req.raw, 4 * 1024 * 1024)),
  );
  const row = await pairing(c.req.param("id"));
  if (batch.organization_address !== row.phone_number) {
    throw new HTTPException(403);
  }
  if (batch.history === true) return c.json({ ignored: true });
  // Existing account receipts can be recorded after disconnection. A new pairing
  // may be completed by its first authenticated batch if the event was delayed.
  if (["starting", "pairing", "unknown"].includes(row.phase)) {
    await ready(row.id, row.phone_number);
  }
  await createUnsecureClient().rpc("ingest_whatsapp_web_batch", {
    p_pairing_id: row.id,
    p_batch: batch as Json,
  }).throwOnError();
  if (
    linkedDeviceBotEnabled(
      row.organization_id,
      `whatsapp-web:${row.phone_number}`,
    )
  ) {
    const ids = (batch.messages ?? []).map((m: { external_id?: string }) =>
      m.external_id
    ).filter((id: unknown): id is string => typeof id === "string").slice(
      0,
      50,
    );
    const wake = async () => {
      if (!ids.length) return;
      const { data } = await createUnsecureClient().from("messages").select(
        "id",
      )
        .eq("organization_id", row.organization_id).eq(
          "organization_address",
          `whatsapp-web:${row.phone_number}`,
        )
        .in("external_id", ids).limit(50).throwOnError();
      await processLinkedDeviceInputs((data ?? []).map((m) => m.id));
    };
    if (typeof EdgeRuntime !== "undefined") {
      EdgeRuntime.waitUntil(wake().catch(() => {}));
    } else await wake();
  }
  return c.json({ accepted: true });
});
app.post(prefix + "/whatsapp-web-webhook/media", async (c) => {
  const bytes = await boundedBody(c.req.raw, MAX_STORAGE_UPLOAD_SIZE + 65536);
  const form = await new Request("http://localhost", {
    method: "POST",
    headers: { "Content-Type": c.req.header("Content-Type") ?? "" },
    body: bytes,
  }).formData();
  const row = await ready(
    c.req.param("id"),
    String(form.get("organization_address") ?? ""),
  );
  const file = form.get("file");
  if (
    !(file instanceof File) || !file.size || file.size > MAX_STORAGE_UPLOAD_SIZE
  ) throw new HTTPException(413);
  const uri = await uploadToStorage(
    createUnsecureClient(),
    row.organization_id,
    file,
    file.name.slice(0, 180),
  );
  return c.json({ uri });
});
app.post(prefix + "/whatsapp-web-management/sessions/events", async (c) => {
  const event = JSON.parse(
    new TextDecoder().decode(await boundedBody(c.req.raw, 8192)),
  );
  const row = await pairing(c.req.param("id"));
  if (
    event.organization_id !== row.organization_id ||
    event.address !== row.phone_number || event.agent_id
  ) throw new HTTPException(403);
  if (
    !["connected", "disconnected", "logged_out", "temporary_ban"].includes(
      event.event,
    )
  ) return c.json({ ignored: true });
  const client = createUnsecureClient();
  const { error } = await client.rpc("apply_whatsapp_web_session_event", {
    p_pairing_id: row.id,
    p_organization_id: row.organization_id,
    p_phone_number: row.phone_number,
    p_event: event.event,
  });
  if (error?.code === "42501" && event.event === "connected") {
    // Clean up only a rejected orphan, never another organization's/newer device.
    const { data: account } = await client.from("whatsapp_web_accounts").select(
      "pairing_id",
    ).eq("phone_number", row.phone_number).maybeSingle().throwOnError();
    const { data: pending } = await client.from("whatsapp_web_pairings").select(
      "id",
    ).eq("phone_number", row.phone_number).neq("id", row.id).in("phase", [
      "starting",
      "pairing",
      "unknown",
    ]).gt("expires_at", new Date().toISOString()).limit(1).throwOnError();
    if (!account && !pending?.length) {
      try {
        await bridgeRequest("/sessions/" + row.phone_number, "DELETE");
      } catch { /* No stale callback can reconnect locally. */ }
    }
    return c.json({ ignored: true });
  }
  if (error) throw new HTTPException(503);
  return c.json({ accepted: true });
});
Deno.serve(app.fetch);
export default app;
