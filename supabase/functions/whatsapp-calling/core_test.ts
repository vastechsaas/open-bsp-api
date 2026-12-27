import assert from "node:assert/strict";
import {
  callIceServers,
  callingEnabled,
  controlMetaCall,
  readCallingJson,
  requestSchema,
} from "./core.ts";
import { parseInboundCall } from "../whatsapp-webhook/calls.ts";

const id = "12800000-0000-4000-8000-000000000001";
Deno.test("calling is opt-in at runtime and cannot use a wildcard organization", () => {
  assert.equal(callingEnabled(id, {}), false);
  assert.equal(
    callingEnabled(id, {
      WHATSAPP_CALLING_ENABLED: "true",
      WHATSAPP_CALLING_ORGANIZATIONS: "*",
    }),
    false,
  );
  assert.equal(
    callingEnabled(id, {
      WHATSAPP_CALLING_ENABLED: "true",
      WHATSAPP_CALLING_ORGANIZATIONS: id,
    }),
    true,
  );
});
Deno.test("only inbound offer/termination events are accepted; no arbitrary JSON retention", () => {
  const event = {
    id: "wacid.test",
    event: "connect",
    from: "15555550101",
    timestamp: "1798240000",
    session: { sdp_type: "offer", sdp: "v=0\r\n" },
    secret: "not retained",
  };
  assert.deepEqual(parseInboundCall(event), {
    id: "wacid.test",
    event: "connect",
    contact: "15555550101",
    timestamp: new Date(1798240000_000).toISOString(),
    sdp: "v=0\r\n",
  });
  assert.equal(
    parseInboundCall({ ...event, direction: "BUSINESS_INITIATED" }),
    null,
  );
  assert.equal(
    parseInboundCall({ ...event, session: { sdp_type: "answer", sdp: "v=0" } }),
    null,
  );
  assert.equal(parseInboundCall({ ...event, timestamp: "invalid" }), null);
  assert.equal(parseInboundCall({ ...event, session: undefined }), null);
  assert.equal(parseInboundCall({ ...event, from: undefined }), null);
  assert.equal(
    parseInboundCall({
      ...event,
      session: { sdp_type: "offer", sdp: "v=0".padEnd(131073, "x") },
    }),
    null,
  );
  assert.equal(
    parseInboundCall({
      ...event,
      event: "terminate",
      session: undefined,
      from: undefined,
      from_user_id: "bsuid.test",
    })?.contact,
    "bsuid.test",
  );
});
Deno.test("request contract excludes outbound connect and rejects missing ownership identities", () => {
  assert.equal(
    requestSchema.safeParse({
      operation: "action",
      organization_id: id,
      call_id: id,
      session_id: id,
      request_id: id,
      action: "connect",
    }).success,
    false,
  );
  assert.equal(
    requestSchema.safeParse({
      operation: "claim",
      organization_id: id,
      call_id: id,
      revision: 1,
    }).success,
    false,
  );
  assert.equal(
    requestSchema.safeParse({
      operation: "history",
      organization_id: id,
      page_size: 100000,
    }).success,
    false,
  );
});
Deno.test("request reader bounds bytes and rejects malformed JSON", async () => {
  assert.deepEqual(
    await readCallingJson(
      new Request("https://test.local", {
        method: "POST",
        body: '{"ok":true}',
      }),
    ),
    { ok: true },
  );
  await assert.rejects(() =>
    readCallingJson(
      new Request("https://test.local", {
        method: "POST",
        body: "x".repeat(150001),
      }),
    )
  );
  await assert.rejects(() =>
    readCallingJson(
      new Request("https://test.local", { method: "POST", body: "{" }),
    )
  );
});
Deno.test("provider actions are scoped, preserve the SDP answer and never retry or expose provider errors", async () => {
  let calls = 0;
  const sent: unknown[] = [];
  const result = await controlMetaCall({
    phone: "1234567890",
    call: "wacid.test",
    action: "pre_accept",
    accessToken: "test-only",
    answer: "v=0\r\n",
  }, (url, options) => {
    calls++;
    assert.equal(url, "https://graph.facebook.com/v24.0/1234567890/calls");
    sent.push(JSON.parse(String(options?.body)));
    return Promise.resolve(Response.json({ success: true }));
  });
  assert.equal(result.result, "succeeded");
  assert.deepEqual(sent, [{
    messaging_product: "whatsapp",
    call_id: "wacid.test",
    action: "pre_accept",
    session: { sdp_type: "answer", sdp: "v=0\r\n" },
  }]);
  assert.equal(calls, 1);
  const failed = await controlMetaCall(
    {
      phone: "1234567890",
      call: "wacid.test",
      action: "reject",
      accessToken: "test-only",
    },
    () =>
      Promise.resolve(
        Response.json({ error: "private-provider-payload" }, { status: 401 }),
      ),
  );
  assert.deepEqual(failed, { result: "failed", category: "credentials" });
});
Deno.test("ambiguous provider/network responses remain uncertain", async () => {
  const input = {
    phone: "1234567890",
    call: "wacid.test",
    action: "terminate" as const,
    accessToken: "test-only",
  };
  assert.equal(
    (await controlMetaCall(
      input,
      () => Promise.resolve(Response.json({}, { status: 503 })),
    )).result,
    "uncertain",
  );
  assert.equal(
    (await controlMetaCall(input, () => Promise.resolve(Response.json({}))))
      .result,
    "uncertain",
  );
  assert.equal(
    (await controlMetaCall(input, () => Promise.reject(new Error("network"))))
      .result,
    "uncertain",
  );
});
Deno.test("TURN setup fails closed and issues short-lived credentials, never the shared secret", async () => {
  await assert.rejects(() => callIceServers(id, {}));
  const secret = "test-only-coturn-shared-secret";
  const servers = await callIceServers(id, {
    WHATSAPP_CALLING_ICE_URLS:
      "turn:relay.example.test:3478?transport=udp,turns:relay.example.test:5349?transport=tcp",
    WHATSAPP_CALLING_TURN_SECRET: secret,
  });
  assert.equal(servers.length, 1);
  assert.equal(servers[0].urls.length, 2);
  const expires = Number(servers[0].username.split(":")[0]);
  assert.ok(expires > Date.now() / 1000 && expires <= Date.now() / 1000 + 601);
  assert.notEqual(servers[0].credential, secret);
  await assert.rejects(() =>
    callIceServers(id, {
      WHATSAPP_CALLING_ICE_URLS: "https://not-turn.test",
      WHATSAPP_CALLING_TURN_SECRET: secret,
    })
  );
});
