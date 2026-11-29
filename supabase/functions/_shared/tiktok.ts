/** TikTok API for Business adapter. Never include response bodies in errors. */
export const TIKTOK_API = "https://business-api.tiktok.com/open_api/v1.3";
export class TikTokError extends Error {
  constructor(
    public code: number,
    public requestId?: string,
    public definitive = false,
  ) {
    super(`TikTok request failed (${code})`);
  }
}
export function configuration() {
  const appId = Deno.env.get("TIKTOK_APP_ID");
  const secret = Deno.env.get("TIKTOK_APP_SECRET");
  const redirect = Deno.env.get("TIKTOK_REDIRECT_URI");
  const scopes = Deno.env.get("TIKTOK_SCOPES");
  if (!appId || !secret || !redirect || !scopes) {
    throw new Error("TikTok integration is not configured");
  }
  if (new URL(redirect).protocol !== "https:") {
    throw new Error("Invalid TikTok redirect configuration");
  }
  return { appId, secret, redirect, scopes };
}

// TikTok emits these identifiers as JSON integers larger than Number.MAX_SAFE_INTEGER.
// Preserve them both in the envelope and in its JSON-encoded content field.
export function parseTikTokJSON(value: string): unknown {
  return JSON.parse(
    value.replace(
      /(\\?")(comment_id|parent_comment_id|video_id|item_id)\1(\s*:\s*)(\d+)/g,
      "$1$2$1$3$1$4$1",
    ),
  );
}

export async function tiktokRequest<T>(path: string, options: {
  token?: string;
  body?: Record<string, unknown>;
  query?: Record<string, unknown>;
  form?: FormData;
} = {}): Promise<T> {
  const url = new URL(TIKTOK_API + path);
  for (const [key, value] of Object.entries(options.query ?? {})) {
    url.searchParams.set(
      key,
      typeof value === "string" ? value : JSON.stringify(value),
    );
  }
  const response = await fetch(url, {
    method: options.body || options.form ? "POST" : "GET",
    headers: {
      ...(options.token ? { "Access-Token": options.token } : {}),
      ...(options.body ? { "Content-Type": "application/json" } : {}),
    },
    body: options.form ??
      (options.body ? JSON.stringify(options.body) : undefined),
    signal: AbortSignal.timeout(20000),
    redirect: "error",
  });
  if (!response.ok) {
    throw new TikTokError(
      response.status,
      undefined,
      response.status >= 400 && response.status < 500 &&
        response.status !== 408,
    );
  }
  const payload = parseTikTokJSON(await response.text()) as {
    code?: number;
    request_id?: string;
    data?: T;
  };
  if (payload.code !== 0 || payload.data === undefined) {
    throw new TikTokError(
      payload.code ?? 502,
      payload.request_id,
      payload.code !== undefined,
    );
  }
  return payload.data;
}

export type TikTokToken = {
  open_id: string;
  access_token: string;
  refresh_token: string;
  expires_in: number;
  refresh_token_expires_in: number;
  scope?: string | string[];
};
export async function exchangeTikTokCode(code: string) {
  const config = configuration();
  return await tiktokRequest<TikTokToken>("/tt_user/oauth2/token/", {
    body: {
      client_id: config.appId,
      client_secret: config.secret,
      grant_type: "authorization_code",
      auth_code: code,
      redirect_uri: config.redirect,
    },
  });
}
export function tokenFields(token: TikTokToken) {
  if (
    !token.open_id || !token.access_token || !token.refresh_token ||
    !(token.expires_in > 0) || !(token.refresh_token_expires_in > 0)
  ) throw new Error("TikTok returned incomplete credentials");
  return {
    access_token: token.access_token,
    refresh_token: token.refresh_token,
    expires_at: new Date(Date.now() + token.expires_in * 1000).toISOString(),
    refresh_expires_at: new Date(
      Date.now() + token.refresh_token_expires_in * 1000,
    ).toISOString(),
  };
}
export function authorizeURL(state: string) {
  const config = configuration();
  const url = new URL("https://www.tiktok.com/v2/auth/authorize/");
  url.searchParams.set("client_key", config.appId);
  url.searchParams.set("redirect_uri", config.redirect);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("scope", config.scopes);
  url.searchParams.set("state", state);
  return url.toString();
}

/** Verify raw bytes, timestamp and all supplied signatures without timing leaks. */
export async function verifyTikTokSignature(
  body: Uint8Array,
  header: string | null,
  secret = Deno.env.get("TIKTOK_APP_SECRET"),
  now = Date.now(),
): Promise<boolean> {
  if (!header || !secret) return false;
  const fields = header.split(",").map((item) => item.trim().split("="));
  const times = fields.filter(([name]) => name === "t");
  if (times.length !== 1 || !/^\d+$/.test(times[0][1] ?? "")) return false;
  const timestamp = times[0][1];
  if (Math.abs(now / 1000 - Number(timestamp)) > 300) return false;
  const encoder = new TextEncoder();
  const prefix = encoder.encode(timestamp + ".");
  const signed = new Uint8Array(prefix.length + body.length);
  signed.set(prefix);
  signed.set(body, prefix.length);
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  for (const [name, value] of fields) {
    if (name !== "s" || !/^[a-f0-9]{64}$/i.test(value ?? "")) continue;
    const signature = new Uint8Array(
      value.match(/../g)!.map((part) => parseInt(part, 16)),
    );
    if (await crypto.subtle.verify("HMAC", key, signature, signed)) return true;
  }
  return false;
}

export type TikTokEnvelope = {
  client_key?: string;
  user_openid?: string;
  event?: string;
  create_time?: number;
  content?: string | Record<string, unknown>;
};
export type TikTokEvent = {
  account: string;
  peer: string;
  conversation: string;
  externalId: string;
  timestamp: string;
  outgoing: boolean;
  content: Record<string, unknown>;
  media?: {
    media_id: string;
    media_type: "IMAGE" | "VIDEO";
    message_id: string;
  };
};
export function normalizeTikTokEvent(
  payload: TikTokEnvelope,
): TikTokEvent | null {
  if (!payload.user_openid) return null;
  const data =
    (typeof payload.content === "string"
      ? parseTikTokJSON(payload.content)
      : payload.content ?? {}) as Record<string, unknown>;
  const outgoing = payload.event === "im_send_msg";
  const base = {
    account: payload.user_openid,
    outgoing,
    timestamp: new Date(
      Number(
        data.timestamp ?? (payload.create_time ?? Date.now() / 1000) * 1000,
      ),
    ).toISOString(),
  };
  if (payload.event === "comment.update") {
    if (!data.comment_id || !data.video_id || !data.unique_identifier) {
      return null;
    }
    if (data.comment_action !== "insert") return null;
    return {
      ...base,
      outgoing: data.business_authored === true,
      peer: String(data.unique_identifier),
      conversation: "",
      externalId: "comment:" + data.comment_id,
      content: {
        version: "1",
        type: "text",
        kind: "text",
        text: String(data.text ?? ""),
        tiktok_comment: {
          video_id: String(data.video_id),
          comment_id: String(data.comment_id),
        },
      },
    };
  }
  if (
    !["im_receive_msg", "im_send_msg", "im_receive_msg_eu"].includes(
      payload.event ?? "",
    )
  ) return null;
  const peer = (outgoing ? data.to_user : data.from_user) as {
    id?: string;
    role?: string;
  } | undefined;
  const peerId = peer?.role?.toLowerCase() === "personal_account"
    ? peer.id
    : data.unique_identifier;
  if (!peerId || !data.message_id || !data.conversation_id) return null;
  const event: TikTokEvent = {
    ...base,
    peer: String(peerId),
    conversation: String(data.conversation_id),
    externalId: String(data.message_id),
    content: { version: "1", type: "text", kind: "text", text: "" },
  };
  const text = (data.text as { body?: string } | undefined)?.body;
  if (text !== undefined) event.content.text = text;
  else if (payload.event === "im_receive_msg_eu") {
    event.content.text = "TikTok does not share this message in this region.";
  } else {
    const type = String(data.type).toUpperCase();
    const media = data[type.toLowerCase()] as { media_id?: string } | undefined;
    if ((type === "IMAGE" || type === "VIDEO") && media?.media_id) {
      event.media = {
        media_id: media.media_id,
        media_type: type,
        message_id: String(data.message_id),
      };
      event.content.text = "Getting TikTok attachment…";
    } else event.content.text = "Unsupported TikTok message (" + type + ")";
  }
  return event;
}
