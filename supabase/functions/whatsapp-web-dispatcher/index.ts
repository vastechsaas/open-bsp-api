import {
  createUnsecureClient,
  type Json,
  type MessageRow,
} from "../_shared/supabase.ts";
import {
  bearerMatches,
  BridgeError,
  bridgeRequest,
  directPeer,
  UUID,
} from "../_shared/whatsapp_web.ts";
import { createSignedUrl } from "../_shared/media.ts";
import { commitDispatchedMessage } from "../_shared/dispatch.ts";

export async function handleWhatsAppWebDispatch(request: Request) {
  if (
    !(await bearerMatches(request, Deno.env.get("EDGE_FUNCTIONS_TOKEN")) ||
      await bearerMatches(request, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")))
  ) {
    return new Response("Unauthorized", { status: 401 });
  }
  if (request.method !== "POST") return new Response(null, { status: 405 });
  const { record } = await request.json() as { record?: { id?: string } };
  if (!UUID.test(record?.id ?? "")) return new Response(null, { status: 400 });
  const client = createUnsecureClient();
  let started = false, owned = false;
  const { data: message } = await client.from("messages").select().eq(
    "id",
    record!.id!,
  ).maybeSingle().throwOnError();
  if (!message || message.service !== "whatsapp-web") {
    return new Response(null, { status: 202 });
  }
  try {
    if (message.group_address) {
      throw new Error("Only direct chats are supported");
    }
    if (message.direction === "incoming") {
      const { data: account } = await client.from("whatsapp_web_accounts")
        .select().eq("organization_id", message.organization_id).eq(
          "address",
          message.organization_address,
        ).single().throwOnError();
      const { data: active } = await client.rpc("is_organization_active", {
        p_organization_id: message.organization_id,
      });
      const { data: publicRow } = await client.from("organizations_addresses")
        .select("status").eq("organization_id", message.organization_id).eq(
          "address",
          message.organization_address,
        ).single();
      if (
        active && !account.logout_pending && publicRow?.status === "connected"
      ) {
        await bridgeRequest("/dispatch", "POST", {
          type: "status",
          record: {
            ...message,
            organization_address: account.phone_number,
            conversation_address: directPeer(message.contact_address!),
          },
        });
      }
      return new Response(null, { status: 202 });
    }
    const { data } = await client.rpc("claim_whatsapp_web_dispatch", {
      p_message_id: message.id,
    }).throwOnError();
    if (!data) return new Response(null, { status: 202 });
    owned = true;
    const job = data as { message: MessageRow; phone_number: string };
    const peer = directPeer(job.message.contact_address!);
    let health: { connected: boolean; logged_in: boolean };
    try {
      health = await bridgeRequest("/sessions/" + job.phone_number);
    } catch (error) {
      if (error instanceof BridgeError && !error.definitive) {
        await client.rpc("defer_whatsapp_web_dispatch", {
          p_message_id: message.id,
        }).throwOnError();
        return new Response(null, { status: 202 });
      }
      throw error;
    }
    if (!health.logged_in) throw new Error("Linked device is unavailable");
    if (!health.connected) {
      await client.rpc("defer_whatsapp_web_dispatch", {
        p_message_id: message.id,
      }).throwOnError();
      return new Response(null, { status: 202 });
    }
    const content = job.message.content;
    let media: string | undefined;
    if (
      content.type === "file" &&
      ["image", "audio", "video", "document"].includes(content.kind)
    ) {
      if (
        !content.file.uri.startsWith(
          `internal://media/organizations/${message.organization_id}/attachments/`,
        )
      ) throw new Error("Private organization media required");
      media = await createSignedUrl(client, content.file.uri);
    } else if (
      content.type !== "text" || content.kind !== "text" || !content.text.trim()
    ) {
      throw new Error("Unsupported WhatsApp Web message");
    }
    const { data: allowed } = await client.rpc("authorize_whatsapp_web_send", {
      p_message_id: message.id,
    }).throwOnError();
    if (!allowed) throw new Error("Sending no longer authorized");
    started = true;
    const result = await bridgeRequest<{ external_id?: string }>(
      "/dispatch",
      "POST",
      {
        type: "message",
        record: {
          ...job.message,
          organization_address: job.phone_number,
          conversation_address: peer,
        },
        ...(media ? { media_url: media } : {}),
      },
    );
    if (!result.external_id?.startsWith("wmw." + job.phone_number + ".")) {
      throw new BridgeError(502);
    }
    await client.from("whatsapp_web_dispatches").update({
      external_id: result.external_id,
    }).eq("message_id", message.id).throwOnError();
    await commitDispatchedMessage({
      client,
      messageId: message.id,
      externalId: result.external_id,
      status: { pending: null, sent: new Date().toISOString() },
    });
    await client.from("whatsapp_web_dispatches").update({ phase: "sent" }).eq(
      "message_id",
      message.id,
    ).throwOnError();
    return Response.json({ sent: true });
  } catch (error) {
    if (message.direction !== "outgoing") {
      return new Response(null, { status: 202 });
    }
    if (!owned) {
      // Duplicate/foreign message claims must not overwrite a worker's outcome.
      const { data: attempt } = await client.from("whatsapp_web_dispatches")
        .select("message_id,phase,lease_until").eq("message_id", message.id)
        .maybeSingle();
      if (attempt) {
        const { data: stopped } = await client.from("whatsapp_web_dispatches")
          .update({ phase: "failed" }).eq("message_id", message.id).in(
            "phase",
            ["prepared", "deferred"],
          ).lte("lease_until", new Date().toISOString()).select("message_id")
          .maybeSingle().throwOnError();
        if (!stopped) return new Response(null, { status: 202 });
      }
    }
    const uncertain = started &&
      !(error instanceof BridgeError && error.definitive);
    await client.from("whatsapp_web_dispatches").update({
      phase: uncertain ? "uncertain" : "failed",
    }).eq("message_id", message.id).neq("phase", "sent");
    await client.from("messages").update({
      status: {
        pending: null,
        failed: new Date().toISOString(),
        errors: [{
          code: 0,
          title: uncertain ? "Needs review" : "WhatsApp Web send failed",
          error_data: {
            details: uncertain
              ? "Sending outcome is unknown. Check WhatsApp before sending again."
              : "Check the linked device, account permissions and attachment before sending again.",
          },
        }],
      } as NonNullable<Json>,
    }).eq("id", message.id).is("status->>sent", null).throwOnError();
    return Response.json({ needs_review: uncertain });
  }
}
Deno.serve(handleWhatsAppWebDispatch);
