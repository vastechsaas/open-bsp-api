import { HTTPException } from "jsr:@hono/hono/http-exception";

export const PHONE = /^[1-9][0-9]{7,14}$/;
export const UUID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export class BridgeError extends Error {
  constructor(public status: number, public definitive = false) {
    super("WhatsApp Web service could not complete the operation");
  }
}
export function bridgeConfiguration() {
  const base = Deno.env.get("WHATSAPP_WEB_URL")?.replace(/\/$/, "");
  const token = Deno.env.get("WHATSAPP_WEB_TOKEN");
  const receiver = Deno.env.get("WHATSAPP_WEB_RECEIVER_URL")?.replace(
    /\/$/,
    "",
  );
  if (!base || !token || token.length < 32 || !receiver) {
    throw new HTTPException(503, { message: "WhatsApp Web is not configured" });
  }
  for (const value of [base, receiver]) {
    const url = new URL(value);
    if (
      url.protocol !== "https:" || url.username || url.password || url.search ||
      url.hash
    ) {
      throw new HTTPException(503, {
        message: "Invalid WhatsApp Web configuration",
      });
    }
  }
  return { base, token, receiver };
}
export async function bearerMatches(request: Request, token?: string) {
  if (!token) return false;
  const digest = async (value: string) =>
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)),
    );
  const actual = await digest(request.headers.get("Authorization") ?? "");
  const expected = await digest("Bearer " + token);
  let different = 0;
  for (let i = 0; i < expected.length; i++) {
    different |= actual[i] ^ expected[i];
  }
  return different === 0;
}
export async function bridgeRequest<T = Record<string, unknown>>(
  path: string,
  method = "GET",
  body?: unknown,
): Promise<T> {
  const { base, token } = bridgeConfiguration();
  let response: Response;
  try {
    response = await fetch(base + path, {
      method,
      headers: {
        Authorization: "Bearer " + token,
        ...(body ? { "Content-Type": "application/json" } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
      redirect: "error",
      signal: AbortSignal.timeout(method === "POST" ? 45000 : 12000),
    });
  } catch {
    throw new BridgeError(503);
  }
  if (!response.ok) {
    await response.body?.cancel();
    throw new BridgeError(
      response.status,
      response.status >= 400 && response.status < 500 &&
        response.status !== 408,
    );
  }
  // Provider error/response bodies never enter logs or generic error messages.
  try {
    return await response.json() as T;
  } catch {
    throw new BridgeError(502);
  }
}
export async function boundedBody(request: Request, limit: number) {
  if (Number(request.headers.get("content-length")) > limit) {
    throw new HTTPException(413);
  }
  const reader = request.body?.getReader();
  if (!reader) throw new HTTPException(400);
  const chunks: Uint8Array<ArrayBuffer>[] = [];
  let length = 0;
  while (true) {
    const { value, done } = await reader.read();
    if (done) break;
    length += value.length;
    if (length > limit) {
      await reader.cancel();
      throw new HTTPException(413);
    }
    chunks.push(value);
  }
  const result = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) {
    result.set(chunk, offset);
    offset += chunk.length;
  }
  return result;
}
export function directPeer(address: string) {
  if (!address.startsWith("whatsapp-web:")) {
    throw new Error("Invalid WhatsApp Web address");
  }
  const peer = address.slice("whatsapp-web:".length);
  if (!/^([1-9][0-9]{7,14}|[0-9]+@lid)$/.test(peer)) {
    throw new Error("Only direct chats are supported");
  }
  return peer;
}
