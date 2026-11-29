import { assert, assertEquals } from "jsr:@std/assert";
import {
  normalizeTikTokEvent,
  parseTikTokJSON,
  TikTokError,
  tiktokRequest,
  verifyTikTokSignature,
} from "./tiktok.ts";

Deno.test("TikTok signature binds exact body, secret and timestamp", async () => {
  const raw = new TextEncoder().encode('{"event":"test","text":"hello"}');
  const time = 1800000000;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode("test-secret"),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const prefix = new TextEncoder().encode(time + ".");
  const bytes = new Uint8Array(prefix.length + raw.length);
  bytes.set(prefix);
  bytes.set(raw, prefix.length);
  const signature = new Uint8Array(
    await crypto.subtle.sign("HMAC", key, bytes),
  );
  const hex = Array.from(signature, (x) => x.toString(16).padStart(2, "0"))
    .join("");
  assert(
    await verifyTikTokSignature(
      raw,
      `t=${time},s=${hex}`,
      "test-secret",
      time * 1000,
    ),
  );
  assert(
    !await verifyTikTokSignature(
      raw,
      `t=${time},s=${hex}`,
      "wrong-secret",
      time * 1000,
    ),
  );
  assert(
    !await verifyTikTokSignature(
      raw,
      `t=${time},s=${hex}`,
      "test-secret",
      (time + 301) * 1000,
    ),
  );
  assert(
    !await verifyTikTokSignature(
      raw,
      `t=${time},t=${time},s=${hex}`,
      "test-secret",
      time * 1000,
    ),
  );
  assert(
    !await verifyTikTokSignature(
      new TextEncoder().encode("{}"),
      `t=${time},s=${hex}`,
      "test-secret",
      time * 1000,
    ),
  );
});
Deno.test("TikTok numeric comment IDs retain precision in nested content", () => {
  const data = parseTikTokJSON(
    '{"comment_id":7394567890123456789,"content":"{\\"video_id\\":7394567890123456788}"}',
  ) as { comment_id: string; content: string };
  assertEquals(data.comment_id, "7394567890123456789");
  assertEquals(
    (JSON.parse(data.content) as { video_id: string }).video_id,
    "7394567890123456788",
  );
});
Deno.test("TikTok normalizes DMs, echoes and public comments without mixing identities", () => {
  const base = { user_openid: "business", create_time: 1800000000 };
  const incoming = normalizeTikTokEvent({
    ...base,
    event: "im_receive_msg",
    content: {
      message_id: "m1",
      conversation_id: "c1",
      from_user: { id: "person", role: "personal_account" },
      text: { body: "hello" },
    },
  });
  assertEquals(incoming?.peer, "person");
  assertEquals(incoming?.outgoing, false);
  const echo = normalizeTikTokEvent({
    ...base,
    event: "im_send_msg",
    content: {
      message_id: "m2",
      conversation_id: "c1",
      to_user: { id: "person", role: "personal_account" },
      text: { body: "reply" },
    },
  });
  assertEquals(echo?.peer, "person");
  assertEquals(echo?.outgoing, true);
  const comment = normalizeTikTokEvent({
    ...base,
    event: "comment.update",
    content: {
      comment_id: "123",
      video_id: "456",
      unique_identifier: "person",
      comment_action: "insert",
      text: "nice",
    },
  });
  assertEquals(comment?.content.tiktok_comment, {
    comment_id: "123",
    video_id: "456",
  });
  assertEquals(normalizeTikTokEvent({ ...base, event: "unknown" }), null);
  assertEquals(
    normalizeTikTokEvent({
      ...base,
      event: "im_receive_msg",
      content: { message_id: "m" },
    }),
    null,
  );
});
Deno.test("TikTok API checks HTTP-200 error envelope and never retries a send", async () => {
  const original = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = (() => {
    calls++;
    return Promise.resolve(
      Response.json({
        code: 40105,
        message: "secret provider content",
        request_id: "req1",
      }),
    );
  }) as typeof fetch;
  try {
    await tiktokRequest("/business/message/send/", {
      token: "secret",
      body: {},
    });
    throw new Error("Expected rejection");
  } catch (error) {
    assert(error instanceof TikTokError);
    assertEquals(error.code, 40105);
    assert(!error.message.includes("secret"));
    assertEquals(calls, 1);
  } finally {
    globalThis.fetch = original;
  }
});
