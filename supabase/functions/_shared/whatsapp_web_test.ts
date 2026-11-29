import { assertEquals, assertRejects, assertThrows } from "jsr:@std/assert";
import {
  bearerMatches,
  boundedBody,
  BridgeError,
  bridgeRequest,
  directPeer,
} from "./whatsapp_web.ts";

Deno.test("WhatsApp Web bearer verification fails closed", async () => {
  const request = new Request("https://example.test", {
    headers: { Authorization: "Bearer test-secret" },
  });
  assertEquals(await bearerMatches(request, "test-secret"), true);
  assertEquals(await bearerMatches(request, "wrong-secret"), false);
  assertEquals(await bearerMatches(request), false);
});
Deno.test("only namespaced direct WhatsApp Web peers are dispatched", () => {
  assertEquals(directPeer("whatsapp-web:923001234567"), "923001234567");
  assertEquals(directPeer("whatsapp-web:123456789@lid"), "123456789@lid");
  for (
    const value of [
      "923001234567",
      "whatsapp-web:123@g.us",
      "whatsapp-web:status@broadcast",
      "instagram:1",
      "whatsapp-web:1@newsletter",
    ]
  ) assertThrows(() => directPeer(value));
});
Deno.test("body limits apply even when content-length is omitted", async () => {
  const bytes = await boundedBody(
    new Request("https://example.test", { method: "POST", body: "small" }),
    5,
  );
  assertEquals(new TextDecoder().decode(bytes), "small");
  await assertRejects(() =>
    boundedBody(
      new Request("https://example.test", {
        method: "POST",
        body: "too large",
      }),
      3,
    )
  );
});
Deno.test("a bridge send timeout or provider failure is never automatically retried", async () => {
  const original = globalThis.fetch;
  const previous = [
    "WHATSAPP_WEB_URL",
    "WHATSAPP_WEB_TOKEN",
    "WHATSAPP_WEB_RECEIVER_URL",
  ].map((key) => [key, Deno.env.get(key)] as const);
  Deno.env.set("WHATSAPP_WEB_URL", "https://bridge.example.test/staging");
  Deno.env.set("WHATSAPP_WEB_TOKEN", "a".repeat(64));
  Deno.env.set(
    "WHATSAPP_WEB_RECEIVER_URL",
    "https://staging.example.test/functions/v1/whatsapp-web-webhook/session",
  );
  let calls = 0;
  try {
    globalThis.fetch = () => {
      calls++;
      return Promise.reject(new Error("network failure"));
    };
    await assertRejects(
      () => bridgeRequest("/dispatch", "POST", { record: { id: "test" } }),
      BridgeError,
    );
    assertEquals(calls, 1);
    globalThis.fetch = () => {
      calls++;
      return Promise.resolve(
        new Response("secret response must not escape", { status: 503 }),
      );
    };
    const error = await assertRejects(
      () => bridgeRequest("/dispatch", "POST", {}),
      BridgeError,
    );
    assertEquals(error.message.includes("secret response"), false);
    assertEquals(calls, 2);
  } finally {
    globalThis.fetch = original;
    for (const [key, value] of previous) {
      if (value === undefined) Deno.env.delete(key);
      else Deno.env.set(key, value);
    }
  }
});
