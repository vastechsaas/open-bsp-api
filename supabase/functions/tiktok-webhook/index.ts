import { createUnsecureClient, type Json } from "../_shared/supabase.ts";
import {
  normalizeTikTokEvent,
  parseTikTokJSON,
  type TikTokEnvelope,
  tiktokRequest,
  verifyTikTokSignature,
} from "../_shared/tiktok.ts";
import { tiktokCredential } from "../_shared/tiktok_credentials.ts";
import { uploadToStorage } from "../_shared/media.ts";

export async function handleTikTokWebhook(request: Request) {
  if (request.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  if (Number(request.headers.get("content-length")) > 1024 * 1024) {
    return new Response("Payload too large", { status: 413 });
  }
  const body = new Uint8Array(await request.arrayBuffer());
  if (body.length > 1024 * 1024) {
    return new Response("Payload too large", { status: 413 });
  }
  if (
    !await verifyTikTokSignature(body, request.headers.get("TikTok-Signature"))
  ) return new Response("Invalid signature", { status: 403 });
  try {
    const payload = parseTikTokJSON(
      new TextDecoder().decode(body),
    ) as TikTokEnvelope;
    if (
      payload.client_key && payload.client_key !== Deno.env.get("TIKTOK_APP_ID")
    ) return new Response("Wrong app", { status: 403 });
    const client = createUnsecureClient();
    if (payload.event === "comment.update" && payload.user_openid) {
      const data = (typeof payload.content === "string"
        ? parseTikTokJSON(payload.content)
        : payload.content ?? {}) as Record<string, unknown>;
      const { data: credential } = await client.from("tiktok_credentials")
        .select("organization_id,address").eq("open_id", payload.user_openid)
        .maybeSingle().throwOnError();
      if (!credential) {
        return new Response();
      }
      const { data: account } = await client.from("organizations_addresses")
        .select("status").eq("organization_id", credential.organization_id).eq(
          "address",
          credential.address,
        ).maybeSingle().throwOnError();
      const { data: active } = await client.rpc("is_organization_active", {
        p_organization_id: credential.organization_id,
      });
      if (account?.status !== "connected" || !active) {
        return new Response();
      }
      if (data.comment_action === "delete" && data.comment_id) {
        await client.from("messages").update({
          status: { deleted: new Date().toISOString() },
        }).eq("organization_id", credential.organization_id).eq(
          "external_id",
          `tiktok:${payload.user_openid}:comment:${data.comment_id}`,
        ).throwOnError();
        return new Response();
      }
      if (
        data.comment_action === "insert" && data.comment_id && data.video_id
      ) {
        const { data: known } = await client.from("messages").select("id").eq(
          "organization_id",
          credential.organization_id,
        ).eq(
          "external_id",
          `tiktok:${payload.user_openid}:comment:${data.comment_id}`,
        ).maybeSingle().throwOnError();
        if (known) {
          return new Response();
        }
        const token = await tiktokCredential(
          client,
          credential.organization_id,
          credential.address,
        );
        const result = await tiktokRequest<
          {
            comments?: Array<
              {
                unique_identifier?: string;
                text?: string;
                owner?: boolean;
                parent_comment_id?: string;
              }
            >;
          }
        >("/business/comment/list/", {
          token: token.access_token,
          query: {
            business_id: payload.user_openid,
            video_id: data.video_id,
            comment_ids: [data.comment_id],
          },
        });
        const comment = result.comments?.[0];
        if (comment?.owner) {
          const { data: parent } = await client.from("messages").select(
            "contact_address",
          ).eq("organization_id", credential.organization_id).eq(
            "external_id",
            `tiktok:${payload.user_openid}:comment:${
              comment.parent_comment_id ?? data.parent_comment_id
            }`,
          ).maybeSingle().throwOnError();
          if (!parent?.contact_address) {
            return new Response();
          }
          data.unique_identifier = parent.contact_address.replace(
            /^tiktok:/,
            "",
          );
          data.business_authored = true;
        } else data.unique_identifier ??= comment?.unique_identifier;
        data.text = comment?.text ?? data.text;
        if (
          typeof data.text !== "string" || !data.unique_identifier
        ) {
          throw new Error("TikTok comment details unavailable");
        }
        payload.content = data;
      }
    }
    const event = normalizeTikTokEvent(payload);
    if (!event) return new Response();
    const { data: messageId } = await client.rpc("ingest_tiktok_message", {
      p_open_id: event.account,
      p_peer: event.peer,
      p_provider_conversation: event.conversation,
      p_external_id: event.externalId,
      p_content: event.content as Json,
      p_timestamp: event.timestamp,
      p_outgoing: event.outgoing,
    }).throwOnError();
    if (!messageId || !event.media) return new Response();
    const { data: message } = await client.from("messages").select(
      "organization_id,organization_address,content",
    ).eq("id", messageId).single().throwOnError();
    // Duplicate deliveries never replace a recovered attachment.
    if (message.content.type === "file") return new Response();
    const credential = await tiktokCredential(
      client,
      message.organization_id,
      message.organization_address,
    );
    const result = await tiktokRequest<{ download_url?: string }>(
      "/business/message/media/download/",
      {
        token: credential.access_token,
        body: {
          business_id: event.account,
          conversation_id: event.conversation,
          ...event.media,
        },
      },
    );
    const url = new URL(result.download_url ?? "");
    if (
      url.protocol !== "https:" ||
      ![
        "tiktok.com",
        "tiktokcdn.com",
        "tiktokcdn-us.com",
        "tiktokcdn-eu.com",
        "byteoversea.com",
        "ibytedtos.com",
      ].some((host) =>
        url.hostname === host || url.hostname.endsWith("." + host)
      )
    ) throw new Error("Untrusted TikTok media host");
    const response = await fetch(url, {
      headers: { "x-user": credential.access_token },
      redirect: "error",
      signal: AbortSignal.timeout(20000),
    });
    if (
      !response.ok ||
      Number(response.headers.get("content-length")) > 20 * 1024 * 1024
    ) throw new Error("TikTok media unavailable");
    const reader = response.body?.getReader();
    if (!reader) throw new Error("Empty TikTok media");
    const chunks: Uint8Array<ArrayBuffer>[] = [];
    let size = 0;
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > 20 * 1024 * 1024) {
        await reader.cancel();
        throw new Error("TikTok attachment exceeds size limit");
      }
      chunks.push(value);
    }
    const mime = response.headers.get("content-type")?.split(";")[0] ??
      "application/octet-stream";
    if (
      !mime.startsWith(event.media.media_type === "IMAGE" ? "image/" : "video/")
    ) throw new Error("Invalid TikTok attachment type");
    const file = new Blob(chunks, { type: mime });
    const uri = await uploadToStorage(client, message.organization_id, file);
    await client.from("messages").update({
      content: {
        version: "1",
        type: "file",
        kind: event.media.media_type.toLowerCase(),
        file: { uri, mime_type: mime, size },
      } as Json,
    })
      .eq("id", messageId).eq("organization_id", message.organization_id)
      .throwOnError();
    return new Response();
  } catch {
    // TikTok retries failed deliveries; message ingestion is transactional and idempotent.
    return new Response("TikTok event could not be persisted", { status: 503 });
  }
}
Deno.serve(handleTikTokWebhook);
