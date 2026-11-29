import {
  createUnsecureClient,
  type Json,
  type MessageRow,
} from "../_shared/supabase.ts";
import { TikTokError, tiktokRequest } from "../_shared/tiktok.ts";
import { tiktokCredential } from "../_shared/tiktok_credentials.ts";
import { downloadFromStorage } from "../_shared/media.ts";
import { commitDispatchedMessage } from "../_shared/dispatch.ts";

export async function handleTikTokDispatch(request: Request) {
  const internal = Deno.env.get("EDGE_FUNCTIONS_TOKEN") ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (
    !internal || request.headers.get("Authorization") !== `Bearer ${internal}`
  ) return new Response("Unauthorized", { status: 401 });
  if (request.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  const { record } = await request.json() as { record?: { id?: string } };
  if (!record?.id) return new Response("Message required", { status: 400 });
  const client = createUnsecureClient();
  let started = false;
  try {
    // Never trust database-hook payload contents: load the authoritative row.
    const { data: row } = await client.from("messages").select().eq(
      "id",
      record.id,
    ).single().throwOnError();
    if (row.service !== "tiktok" || row.direction !== "outgoing") {
      return new Response(null, { status: 202 });
    }
    const { data: claimed } = await client.rpc("claim_tiktok_dispatch", {
      p_message_id: row.id,
    }).throwOnError();
    if (!claimed) return new Response(null, { status: 202 });
    const job = claimed as {
      message: MessageRow;
      open_id: string;
      access_token: string;
      provider_conversation_id?: string;
      comment?: { video_id: string; comment_id: string };
    };
    // Own the message before refresh: duplicate hooks must not fail a message
    // while its first dispatcher is holding the account's refresh lease.
    const credential = await tiktokCredential(
      client,
      row.organization_id,
      row.organization_address,
    );
    job.access_token = credential.access_token;
    const content = row.content;
    let body: Record<string, unknown>;
    if (job.comment) {
      if (
        content.type !== "text" || content.kind !== "text" ||
        !content.text.trim()
      ) throw new Error("TikTok public replies must contain text only");
      body = { business_id: job.open_id, ...job.comment, text: content.text };
    } else {
      if (!job.provider_conversation_id) {
        throw new Error(
          "Reply to a TikTok message before starting a conversation",
        );
      }
      body = {
        business_id: job.open_id,
        recipient_type: "CONVERSATION",
        recipient: job.provider_conversation_id,
      };
      if (
        content.type === "text" && content.kind === "text" &&
        content.text.trim()
      ) {
        body = { ...body, message_type: "TEXT", text: { body: content.text } };
      } else if (
        content.type === "file" && content.kind === "image" && !content.text
      ) {
        if (
          !content.file.uri.startsWith(
            `internal://media/organizations/${row.organization_id}/attachments/`,
          )
        ) throw new Error("A private organization image is required");
        const image = await downloadFromStorage(client, content.file.uri);
        if (
          image.size > 3 * 1024 * 1024 ||
          !["image/jpeg", "image/png"].includes(image.type)
        ) throw new Error("TikTok images must be JPG or PNG, up to 3 MB");
        const form = new FormData();
        form.append("business_id", job.open_id);
        form.append("media_type", "IMAGE");
        form.append("file", image, content.file.name ?? "image.jpg");
        const uploaded = await tiktokRequest<{ media_id?: string }>(
          "/business/message/media/upload/",
          { token: job.access_token, form },
        );
        if (!uploaded.media_id) {
          throw new Error("TikTok image preparation failed");
        }
        body = {
          ...body,
          message_type: "IMAGE",
          image: { media_id: uploaded.media_id },
        };
      } else {throw new Error(
          "TikTok supports a text reply or a JPG/PNG image without a caption",
        );}
    }
    const { data: allowed } = await client.rpc("authorize_tiktok_send", {
      p_message_id: row.id,
      p_comment: !!job.comment,
    }).throwOnError();
    if (!allowed) {
      throw new Error(
        "TikTok account is unavailable or this message was already submitted",
      );
    }
    started = true;
    // Exactly one HTTP send. A timeout is uncertain, never automatically resent.
    const response = await tiktokRequest<
      { message?: { message_id?: string }; comment_id?: string }
    >(
      job.comment
        ? "/business/comment/reply/create/"
        : "/business/message/send/",
      { token: job.access_token, body },
    );
    const providerId = response.message?.message_id ??
      (response.comment_id ? "comment:" + response.comment_id : undefined);
    if (!providerId) {
      throw new Error("TikTok did not return a message identifier");
    }
    await commitDispatchedMessage({
      client,
      messageId: row.id,
      externalId: `tiktok:${job.open_id}:${providerId}`,
      status: { pending: null, sent: new Date().toISOString() },
    });
    await client.from("tiktok_dispatch_attempts").update({ phase: "accepted" })
      .eq("message_id", row.id).throwOnError();
    return Response.json({ sent: true });
  } catch (error) {
    // Explicit provider rejection is definitive; transport/parse/persistence failures after sending are not.
    const uncertain = started &&
      !(error instanceof TikTokError && error.definitive);
    const description = uncertain
      ? "TikTok send outcome is unknown. Check TikTok before sending again."
      : error instanceof TikTokError
      ? error.message
      : error instanceof Error
      ? error.message
      : "TikTok sending failed";
    await client.from("tiktok_dispatch_attempts").update({
      phase: uncertain ? "uncertain" : "failed",
    }).eq("message_id", record.id);
    await client.from("messages").update({
      status: {
        pending: null,
        failed: new Date().toISOString(),
        errors: [{
          code: 0,
          title: uncertain ? "Needs review" : "TikTok send failed",
          error_data: { details: description },
        }],
      } as Json,
    }).eq("id", record.id).eq("service", "tiktok").eq("direction", "outgoing")
      .is("status->>sent", null);
    return Response.json({ message: description, needs_review: uncertain }, {
      status: 200,
    });
  }
}
Deno.serve(handleTikTokDispatch);
