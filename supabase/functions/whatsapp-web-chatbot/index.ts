import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { Hono } from "@hono/hono";
import { HTTPException } from "jsr:@hono/hono/http-exception";
import { z } from "zod";
import { createUnsecureClient, type Json } from "../_shared/supabase.ts";
import { bearerMatches } from "../_shared/whatsapp_web.ts";
import {
  isLinkedDeviceMessageId,
  linkedDeviceAddress,
  linkedDeviceBotEnabled,
  linkedDevicePeer,
  linkedDeviceRevision,
} from "../_shared/chatbot/linked_device.ts";
import { nodeBridgeConnection } from "../_shared/chatbot/node_bridge_client.ts";
import { canonicalBridgeJson } from "../_shared/chatbot/node_bridge_translation.ts";
import { supportRequestSchema } from "../_shared/chatbot/support_request.ts";
import {
  episodeSchema,
  resolveConversationEpisode,
} from "../_shared/chatbot/conversation_episode.ts";

const identity = z.object({
  organization_id: z.uuid(),
  account_address: linkedDeviceAddress,
});
const outputSchema = identity.extend({
  version: z.literal(1),
  request_id: z.uuid(),
  node_dispatch_id: z.string().regex(/^\d+$/),
  node_conversation_id: z.string().regex(/^\d+$/),
  generation: z.uuid(),
  account_revision: linkedDeviceRevision,
  ownership_revision: z.string().regex(/^\d+$/),
  peer: linkedDevicePeer,
  text: z.string().trim().min(1).max(4096),
  reply_to_id: z.string().max(512).optional(),
  kind: z.enum(["reply", "takeover_notice"]).default("reply"),
}).strict();
const statusSchema = identity.extend({ request_id: z.uuid() }).strict();
const eligibilitySchema = identity.extend({
  generation: z.uuid(),
  account_revision: linkedDeviceRevision,
  node_conversation_id: z.string().regex(/^\d+$/),
  peer: linkedDevicePeer,
}).strict();
const eventSchema = identity.extend({
  event_id: z.uuid(),
  kind: z.enum(["handoff", "conversation_lifecycle"]),
  payload: z.object({
    recipient: linkedDevicePeer,
    conversation_id: z.string().regex(/^\d+$/),
    revision: z.string().regex(/^\d+$/),
    source_wamid: z.string().max(512).optional(),
    last_inbound_wamid: z.string().max(512).optional(),
    request_id: z.uuid().optional(),
    state: z.enum(["human_owned", "closed", "bot_ready", "bot_active"])
      .optional(),
    support_request: supportRequestSchema.optional(),
    episode: episodeSchema.optional(),
    target: z.union([
      z.object({ agent_id: z.uuid() }).strict(),
      z.object({ routing_queue_id: z.uuid() }).strict(),
    ]).optional(),
  }).strict(),
}).strict();

const app = new Hono();
app.onError((error, c) => {
  if (error instanceof HTTPException) {
    return c.json({ message: error.message }, error.status);
  }
  return c.json({
    message: error instanceof z.ZodError
      ? "Invalid linked-device request"
      : "Linked-device operation unavailable",
  }, error instanceof z.ZodError ? 422 : 503);
});

async function authorize(request: Request, body: z.infer<typeof identity>) {
  if (!linkedDeviceBotEnabled(body.organization_id, body.account_address)) {
    throw new HTTPException(403, { message: "QR chatbot route unavailable" });
  }
  const connection = nodeBridgeConnection(
    body.organization_id,
    body.account_address,
  );
  if (
    request.headers.get("x-tenant-id") !== connection.company_id ||
    !await bearerMatches(request, connection.credential)
  ) {
    throw new HTTPException(401, { message: "Unauthorized" });
  }
  const { data: binding } = await createUnsecureClient().from(
    "whatsapp_web_bot_accounts",
  )
    .select("node_company_id").eq("organization_id", body.organization_id).eq(
      "address",
      body.account_address,
    ).maybeSingle().throwOnError();
  if (!binding || binding.node_company_id !== connection.company_id) {
    throw new HTTPException(403, { message: "Account binding unavailable" });
  }
}

async function outputStatus(
  organizationId: string,
  address: string,
  requestId: string,
) {
  const client = createUnsecureClient();
  const { data: output } = await client.from("whatsapp_web_bot_outputs").select(
    "message_id",
  )
    .eq("organization_id", organizationId).eq("address", address).eq(
      "request_id",
      requestId,
    ).maybeSingle().throwOnError();
  if (!output) return { phase: "absent" };
  const { data: dispatch } = await client.from("whatsapp_web_dispatches")
    .select("phase,external_id")
    .eq("message_id", output.message_id).maybeSingle().throwOnError();
  const { data: message } = await client.from("messages").select(
    "external_id,status",
  ).eq("id", output.message_id).single().throwOnError();
  const knownId = dispatch?.external_id ?? message.external_id;
  const status = message.status as Record<string, unknown>;
  const confirmed = !!(knownId && isLinkedDeviceMessageId(address, knownId) &&
    (status.sent || status.delivered || status.read));
  const phase = confirmed
    ? "sent"
    : dispatch?.phase === "uncertain"
    ? "uncertain"
    : status.failed
    ? "failed"
    : dispatch?.phase ?? "prepared";
  return {
    phase,
    ...(knownId ? { external_id: knownId } : {}),
    message_id: output.message_id,
  };
}

app.post("/whatsapp-web-chatbot/output-status", async (c) => {
  const body = statusSchema.parse(await c.req.json());
  await authorize(c.req.raw, body);
  return c.json(
    await outputStatus(
      body.organization_id,
      body.account_address,
      body.request_id,
    ),
  );
});
// Delayed flow/webhook execution must recheck canonical restrictions, not only
// the Node account snapshot. This endpoint never creates work or sends replies.
app.post("/whatsapp-web-chatbot/execution-eligibility", async (c) => {
  const body = eligibilitySchema.parse(await c.req.json());
  await authorize(c.req.raw, body);
  const client = createUnsecureClient();
  const [
    { data: account },
    { data: blocked },
    { data: bindings },
    { data: active },
  ] = await Promise.all([
    client.from("whatsapp_web_bot_accounts").select(
      "enabled,connected,generation,revision,acknowledged_revision",
    )
      .eq("organization_id", body.organization_id).eq(
        "address",
        body.account_address,
      ).maybeSingle().throwOnError(),
    client.from("contacts_addresses").select("status").eq(
      "organization_id",
      body.organization_id,
    )
      .eq("address", `whatsapp-web:${body.peer}`).maybeSingle().throwOnError(),
    client.from("chatbot_node_conversations").select(
      "conversation_id,human_owned,pending_request_id",
    )
      .eq("organization_id", body.organization_id).eq(
        "node_conversation_id",
        body.node_conversation_id,
      ).eq("organization_address", body.account_address).maybeSingle()
      .throwOnError(),
    client.rpc("is_organization_active", {
      p_organization_id: body.organization_id,
    }).throwOnError(),
  ]);
  const { data: conversation } = bindings
    ? await client.from("conversations").select(
      "status,organization_address,contact_address",
    )
      .eq("organization_id", body.organization_id).eq(
        "id",
        bindings.conversation_id,
      ).maybeSingle().throwOnError()
    : { data: null };
  const eligible = !!(active && account?.enabled && account.connected &&
    account.generation === body.generation &&
    String(account.revision) === body.account_revision &&
    account.acknowledged_revision === account.revision &&
    conversation?.organization_address === body.account_address &&
    conversation.contact_address === `whatsapp-web:${body.peer}` &&
    !["closed", "spam"].includes(conversation.status) &&
    blocked?.status !== "blocked" &&
    bindings && !bindings.human_owned && !bindings.pending_request_id);
  return c.json({ eligible });
});
app.post("/whatsapp-web-chatbot/outputs", async (c) => {
  const body = outputSchema.parse(await c.req.json());
  await authorize(c.req.raw, body);
  if (
    body.reply_to_id &&
    !isLinkedDeviceMessageId(body.account_address, body.reply_to_id)
  ) throw new HTTPException(422, { message: "Quoted message scope mismatch" });
  const hash = Array.from(
    new Uint8Array(
      await crypto.subtle.digest(
        "SHA-256",
        new TextEncoder().encode(canonicalBridgeJson(body)),
      ),
    ),
  )
    .map((v) => v.toString(16).padStart(2, "0")).join("");
  const { error } = await createUnsecureClient().rpc(
    "enqueue_whatsapp_web_bot_output",
    {
      p_request_id: body.request_id,
      p_organization_id: body.organization_id,
      p_address: body.account_address,
      p_node_dispatch_id: body.node_dispatch_id,
      p_node_conversation_id: body.node_conversation_id,
      p_revision: Number(body.account_revision),
      p_generation: body.generation,
      p_ownership_revision: body.ownership_revision,
      // PostgREST requires this argument even when SQL receives NULL (no quote).
      p_peer: body.peer,
      p_text: body.text,
      p_reply_to_id: body.reply_to_id ?? (null as unknown as string),
      p_payload_hash: hash,
      p_kind: body.kind,
    },
  );
  if (error) {
    throw new HTTPException(
      error.code === "42501" ? 409 : error.code === "22023" ? 422 : 503,
      { message: "Bot output not accepted" },
    );
  }
  return c.json(
    await outputStatus(
      body.organization_id,
      body.account_address,
      body.request_id,
    ),
  );
});
app.post("/whatsapp-web-chatbot/events", async (c) => {
  const body = eventSchema.parse(await c.req.json());
  await authorize(c.req.raw, body);
  const p = body.payload,
    client = createUnsecureClient(),
    recipient = `whatsapp-web:${p.recipient}`;
  for (
    const id of [
      p.source_wamid,
      p.last_inbound_wamid,
      p.support_request?.source_wamid,
    ]
  ) {
    if (id && !isLinkedDeviceMessageId(body.account_address, id)) {
      throw new HTTPException(422, { message: "Provider identity mismatch" });
    }
  }
  if (p.episode) {
    if (p.episode.node_conversation_id !== p.conversation_id) {
      throw new HTTPException(422, { message: "Episode identity mismatch" });
    }
    const { data: existingEpisode } = await client.from(
      "chatbot_node_conversations",
    ).select("conversation_id")
      .eq("organization_id", body.organization_id).eq(
        "organization_address",
        body.account_address,
      )
      .eq("node_conversation_id", p.conversation_id).maybeSingle()
      .throwOnError();
    if (!existingEpisode) {
      throw new HTTPException(503, {
        message: "Canonical QR intake acknowledgment pending",
      });
    }
    await resolveConversationEpisode(
      body.organization_id,
      body.account_address,
      recipient,
      p.episode,
    );
  }
  let error;
  if (body.kind === "conversation_lifecycle") {
    if (!p.state || !p.last_inbound_wamid) {
      throw new HTTPException(422, { message: "Lifecycle snapshot required" });
    }
    ({ error } = await client.rpc("apply_node_conversation_lifecycle", {
      p_organization_id: body.organization_id,
      p_address: body.account_address,
      p_node_conversation_id: p.conversation_id,
      p_recipient: recipient,
      p_revision: p.revision,
      p_state: p.state,
      p_last_inbound_wamid: p.last_inbound_wamid,
      p_source_wamid: p.source_wamid,
      p_request_id: p.request_id,
      p_support_request: p.support_request as Json,
    }));
  } else if (p.support_request) {
    ({ error } = await client.rpc("record_node_support_request", {
      p_organization_id: body.organization_id,
      p_address: body.account_address,
      p_node_conversation_id: p.conversation_id,
      p_recipient: recipient,
      p_event_id: body.event_id,
      p_revision: p.revision,
      p_support_request: p.support_request as Json,
    }));
  } else {
    if (!p.target || !p.source_wamid) {
      throw new HTTPException(422, { message: "Handoff source required" });
    }
    ({ error } = await client.rpc("record_node_chatbot_handoff", {
      p_organization_id: body.organization_id,
      p_organization_address: body.account_address,
      p_node_conversation_id: p.conversation_id,
      p_recipient: recipient,
      p_event_id: body.event_id,
      p_revision: p.revision,
      p_source_wamid: p.source_wamid,
      p_agent_id: "agent_id" in p.target ? p.target.agent_id : undefined,
      p_routing_queue_id: "routing_queue_id" in p.target
        ? p.target.routing_queue_id
        : undefined,
    }));
  }
  if (error) {
    throw new HTTPException(error.code === "42501" ? 403 : 503, {
      message: "Lifecycle acknowledgment pending",
    });
  }
  return c.json({ accepted: true });
});

if (import.meta.main) Deno.serve(app.fetch);
export default app;
