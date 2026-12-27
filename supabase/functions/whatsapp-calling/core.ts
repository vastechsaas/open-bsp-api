import { z } from "zod";

export const CALL_BODY_LIMIT = 150_000;
export const uuid = z.string().uuid();
export const requestSchema = z.discriminatedUnion("operation", [
  z.object({ operation: z.literal("current"), organization_id: uuid }).strict(),
  z.object({
    operation: z.literal("history"),
    organization_id: uuid,
    conversation_id: uuid.optional(),
    page: z.number().int().min(1).max(10000).default(1),
    page_size: z.union([z.literal(10), z.literal(25), z.literal(50)]).default(
      10,
    ),
  }).strict(),
  z.object({
    operation: z.literal("claim"),
    organization_id: uuid,
    call_id: uuid,
    session_id: uuid,
    revision: z.number().int().min(0),
  }).strict(),
  z.object({
    operation: z.literal("heartbeat"),
    organization_id: uuid,
    call_id: uuid,
    session_id: uuid,
  }).strict(),
  z.object({
    operation: z.literal("action"),
    organization_id: uuid,
    call_id: uuid,
    session_id: uuid,
    request_id: uuid,
    action: z.enum(["pre_accept", "accept", "reject", "terminate"]),
    sdp: z.string().max(131072).startsWith("v=0").optional(),
  }).strict(),
]);

export function callingEnabled(
  organization: string,
  env = Deno.env.toObject(),
) {
  return env.WHATSAPP_CALLING_ENABLED === "true" &&
    (env.WHATSAPP_CALLING_ORGANIZATIONS ?? "").split(",").map((v) => v.trim())
      .includes(organization);
}

export async function readCallingJson(request: Request): Promise<unknown> {
  const reader = request.body?.getReader();
  if (!reader) throw new Error("Invalid request");
  const parts: Uint8Array[] = [];
  let length = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      length += value.length;
      if (length > CALL_BODY_LIMIT) throw new Error("Request too large");
      parts.push(value);
    }
    const bytes = new Uint8Array(length);
    let offset = 0;
    for (const part of parts) {
      bytes.set(part, offset);
      offset += part.length;
    }
    return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}

export type ProviderResult = {
  result: "succeeded" | "failed" | "uncertain";
  category?: "credentials" | "provider" | "timeout" | "network";
};

// Deliberately no connect/initiate operation. No automatic HTTP retries.
export async function controlMetaCall(input: {
  phone: string;
  call: string;
  action: "pre_accept" | "accept" | "reject" | "terminate";
  accessToken: string;
  answer?: string | null;
  messagingAccountId?: string;
}, fetcher: typeof fetch = fetch): Promise<ProviderResult> {
  if (!/^\d{5,32}$/.test(input.phone) || !input.accessToken) {
    return { result: "failed", category: "credentials" };
  }
  if (
    !["pre_accept", "accept", "reject", "terminate"].includes(input.action) ||
    (["pre_accept", "accept"].includes(input.action) && !input.answer)
  ) throw new Error("Invalid call action");
  try {
    const response = await fetcher(
      `https://graph.facebook.com/v24.0/${input.phone}/calls`,
      {
        method: "POST",
        redirect: "error",
        signal: AbortSignal.timeout(8000),
        headers: {
          Authorization: `Bearer ${input.accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          messaging_product: "whatsapp",
          call_id: input.call,
          action: input.action,
          ...(input.messagingAccountId
            ? { messaging_account_id: input.messagingAccountId }
            : {}),
          ...(["pre_accept", "accept"].includes(input.action)
            ? { session: { sdp_type: "answer", sdp: input.answer } }
            : {}),
        }),
      },
    );
    // Never return/log the provider payload: it may echo SDP or credentials.
    if (!response.ok) {
      await response.body?.cancel();
      return response.status >= 500 || response.status === 408
        ? { result: "uncertain", category: "provider" }
        : {
          result: "failed",
          category: [401, 403].includes(response.status)
            ? "credentials"
            : "provider",
        };
    }
    const data = await response.json().catch(() => null);
    return data?.success === true
      ? { result: "succeeded" }
      : { result: "uncertain", category: "provider" };
  } catch (error) {
    return {
      result: "uncertain",
      category: error instanceof DOMException && error.name === "TimeoutError"
        ? "timeout"
        : "network",
    };
  }
}

// Coturn REST credentials expire quickly. The shared secret stays server-side.
export async function callIceServers(
  userId: string,
  env = Deno.env.toObject(),
) {
  const urls = (env.WHATSAPP_CALLING_ICE_URLS ?? "").split(",").map((v) =>
    v.trim()
  ).filter(Boolean);
  const secret = env.WHATSAPP_CALLING_TURN_SECRET ?? "";
  if (
    !urls.length || secret.length < 16 ||
    urls.some((url) =>
      !/^turns?:[^\s@/]+(?::\d+)?(?:\?transport=(udp|tcp))?$/.test(url)
    )
  ) throw new Error("Calling relay is not configured");
  const expires = Math.floor(Date.now() / 1000) + 600;
  const username = `${expires}:${userId}`;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-1" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(username),
  );
  return [{
    urls,
    username,
    credential: btoa(String.fromCharCode(...new Uint8Array(signature))),
  }];
}
