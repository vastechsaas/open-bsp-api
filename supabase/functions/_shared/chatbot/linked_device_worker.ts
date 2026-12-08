import { createUnsecureClient, type Json } from "../supabase.ts";
import {
  isLinkedDeviceMessageId,
  linkedDeviceBotEnabled,
} from "./linked_device.ts";
import {
  nodeBridgeConnection,
  nodeBridgeRequest,
} from "./node_bridge_client.ts";
import { boundedWork } from "./bounded_work.ts";

/** Controls are processed independently of inbound work; busy chats cannot
 * starve disconnect or ownership operations. All retries reuse the same ID. */
export async function processLinkedDeviceJob(id: string, signal?: AbortSignal) {
  const client = createUnsecureClient();
  const { data: job } = await client.rpc("claim_whatsapp_web_bot_job", {
    p_job_id: id,
  }).throwOnError();
  if (!job?.id) return;
  if (!linkedDeviceBotEnabled(job.organization_id, job.address)) {
    await client.from("whatsapp_web_bot_jobs").update({
      lease_until: null,
      next_attempt_at: new Date(Date.now() + 60_000).toISOString(),
    }).eq("id", id).eq("lease_until", job.lease_until!);
    return;
  }
  try {
    const connection = nodeBridgeConnection(job.organization_id, job.address);
    let result: Record<string, Json> | undefined;
    if (job.status === "reconciling") {
      const lookup = await nodeBridgeRequest(
        connection,
        `bridge/operations/${id}`,
        "GET",
        undefined,
        signal,
      );
      if (lookup.ok) result = (await lookup.json()).data;
      else if (lookup.status !== 404) {
        throw new Error("Node status unavailable");
      } else {
        if (job.attempts >= 5) {
          await client.from("whatsapp_web_bot_jobs").update({
            status: "failed",
            lease_until: null,
            last_error: "Routing retry limit reached",
          })
            .eq("id", id).eq("lease_until", job.lease_until!).throwOnError();
          return;
        }
        await client.from("whatsapp_web_bot_jobs").update({
          attempts: job.attempts + 1,
        })
          .eq("id", id).eq("lease_until", job.lease_until!).throwOnError();
      }
    }
    if (!result) {
      const account = {
        transport: "whatsapp-web",
        organization_id: job.organization_id,
        account_address: job.address,
        generation: job.generation,
        account_revision: String(job.revision),
      };
      let body: Record<string, unknown>;
      if (job.kind === "state") {
        body = {
          ...account,
          connected: job.connected,
          reset_session: job.reset_session,
        };
      } else {
        const { data: message } = await client.from("messages").select().eq(
          "id",
          job.source_message_id!,
        ).single().throwOnError();
        if (
          !message || message.organization_id !== job.organization_id ||
          message.organization_address !== job.address ||
          message.service !== "whatsapp-web" ||
          message.direction !== "incoming" ||
          !message.external_id ||
          !isLinkedDeviceMessageId(job.address, message.external_id) ||
          message.content.type !== "text" || message.content.kind !== "text" ||
          !message.conversation_id
        ) {
          throw new Error("Invalid canonical input");
        }
        body = {
          ...account,
          version: 1,
          job_id: id,
          message_id: message.id,
          conversation_id: message.conversation_id,
          peer: message.contact_address!.slice("whatsapp-web:".length),
          provider_id: message.external_id,
          timestamp: message.timestamp,
          text: message.content.text,
          origin: "customer",
        };
      }
      const response = await nodeBridgeRequest(
        connection,
        `bridge/linked-device/${
          job.kind === "state" ? "accounts" : "inbound"
        }/${id}`,
        "PUT",
        body,
        signal,
      );
      if (!response.ok) {
        if ([400, 401, 403, 422].includes(response.status)) {
          await client.from("whatsapp_web_bot_jobs").update({
            status: "failed",
            lease_until: null,
            last_error: "Node rejected routing or account contract",
          }).eq("id", id).eq("lease_until", job.lease_until!);
          return;
        }
        throw new Error("Node routing unavailable");
      }
      result = (await response.json()).data;
    }
    await client.rpc("complete_whatsapp_web_bot_job", {
      p_job_id: id,
      p_lease_until: job.lease_until!,
      p_result: result as Json,
    }).throwOnError();
  } catch {
    await client.from("whatsapp_web_bot_jobs").update({
      status: "reconciling",
      lease_until: null,
      next_attempt_at: new Date(Date.now() + 30_000).toISOString(),
      last_error: "Node acknowledgment pending",
    })
      .eq("id", id).eq("lease_until", job.lease_until!);
  }
}

export async function processLinkedDeviceControls(
  organizationId?: string,
  address?: string,
) {
  if (Deno.env.get("WHATSAPP_WEB_CHATBOT_ENABLED") !== "true") return;
  const client = createUnsecureClient();
  let accounts = client.from("whatsapp_web_bot_accounts").select(
    "organization_id,address",
  )
    .order("checked_at").limit(20);
  if (organizationId) accounts = accounts.eq("organization_id", organizationId);
  if (address) accounts = accounts.eq("address", address);
  for (const a of (await accounts.throwOnError()).data ?? []) {
    if (!linkedDeviceBotEnabled(a.organization_id, a.address)) continue;
    await client.rpc("refresh_whatsapp_web_bot_state", {
      p_organization_id: a.organization_id,
      p_address: a.address,
    }).throwOnError();
  }
  let jobs = client.from("whatsapp_web_bot_jobs").select(
    "id,organization_id,address",
  )
    .eq("kind", "state").in("status", ["pending", "processing", "reconciling"])
    .lte("next_attempt_at", new Date().toISOString()).order("created_at").limit(
      10,
    );
  if (organizationId) jobs = jobs.eq("organization_id", organizationId);
  if (address) jobs = jobs.eq("address", address);
  await boundedWork(
    (await jobs.throwOnError()).data ?? [],
    async (job, signal) => {
      if (
        linkedDeviceBotEnabled(job.organization_id, job.address)
      ) await processLinkedDeviceJob(job.id, signal);
    },
    15_000,
    3,
  );
}

export async function processLinkedDeviceInputs(messageIds?: string[]) {
  if (Deno.env.get("WHATSAPP_WEB_CHATBOT_ENABLED") !== "true") return;
  let query = createUnsecureClient().from("whatsapp_web_bot_jobs")
    .select("id,organization_id,address").eq("kind", "inbound")
    .in("status", ["pending", "processing", "reconciling"])
    .lte("next_attempt_at", new Date().toISOString()).order("created_at").limit(
      10,
    );
  if (messageIds) {
    if (!messageIds.length) return;
    query = query.in("source_message_id", messageIds);
  }
  const { data: jobs } = await query.throwOnError();
  await boundedWork(
    jobs ?? [],
    async (job, signal) => {
      if (
        linkedDeviceBotEnabled(job.organization_id, job.address)
      ) await processLinkedDeviceJob(job.id, signal);
    },
    15_000,
    3,
  );
}
