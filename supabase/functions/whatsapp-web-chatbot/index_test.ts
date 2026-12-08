import { assertEquals } from "jsr:@std/assert";
import app from "./index.ts";
const organization_id = "10000000-0000-4000-8000-000000000001",
  account_address = "whatsapp-web:923000000001",
  request_id = "10000000-0000-4000-8000-000000000002";
Deno.test("protected QR status rejects wrong tenant credentials before database access", async () => {
  const vars = {
    WHATSAPP_WEB_CHATBOT_ENABLED: "true",
    WHATSAPP_WEB_CHATBOT_ACCOUNTS: organization_id + ":" + account_address,
    NODE_CHATBOT_BRIDGE_ENABLED: "true",
    NODE_WHATSAPP_WEB_CONNECTIONS: JSON.stringify({
      [organization_id + ":" + account_address]: {
        url: "https://node.example.invalid",
        company_id: "159",
        credential: "test-only-private-credential-".repeat(2),
      },
    }),
  };
  const previous = Object.keys(vars).map((k) => Deno.env.get(k));
  try {
    for (const [k, v] of Object.entries(vars)) Deno.env.set(k, v);
    const response = await app.request("/whatsapp-web-chatbot/output-status", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Authorization": "Bearer not-valid",
        "x-tenant-id": "160",
      },
      body: JSON.stringify({ organization_id, account_address, request_id }),
    });
    assertEquals(response.status, 401);
    await response.body?.cancel();
  } finally {
    Object.keys(vars).forEach((k, i) =>
      previous[i] === undefined
        ? Deno.env.delete(k)
        : Deno.env.set(k, previous[i]!)
    );
  }
});
Deno.test("QR output contract rejects invented WABA credentials", async () => {
  const response = await app.request("/whatsapp-web-chatbot/outputs", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      organization_id,
      account_address,
      request_id,
      phone_number_id: "123",
      access_token: "should-not-be-accepted",
    }),
  });
  assertEquals(response.status, 422);
  await response.body?.cancel();
});
Deno.test("QR output reconciliation distinguishes stopped, uncertain and confirmed sends without resending", async () => {
  const credential = "test-only-private-credential-".repeat(2);
  const vars = {
    WHATSAPP_WEB_CHATBOT_ENABLED: "true",
    WHATSAPP_WEB_CHATBOT_ACCOUNTS: organization_id + ":" + account_address,
    NODE_CHATBOT_BRIDGE_ENABLED: "true",
    NODE_CHATBOT_CONNECTIONS: "{}",
    NODE_WHATSAPP_ACCOUNT_SYNC_ENABLED: "false",
    NODE_WHATSAPP_WEB_CONNECTIONS: JSON.stringify({
      [organization_id + ":" + account_address]: {
        url: "https://node.example.invalid",
        company_id: "159",
        credential,
      },
    }),
    SUPABASE_URL: "https://database.example.invalid",
    SUPABASE_SERVICE_ROLE_KEY: "test-only-service-key",
  };
  const previous = Object.keys(vars).map((k) => Deno.env.get(k)),
    before = globalThis.fetch;
  try {
    for (const [k, v] of Object.entries(vars)) Deno.env.set(k, v);
    for (
      const [dispatch, status, external_id, expected] of [
        [null, { failed: "2026-12-09T00:00:00Z" }, null, "failed"],
        [
          { phase: "uncertain", external_id: null },
          { failed: "2026-12-09T00:00:00Z" },
          null,
          "uncertain",
        ],
        [
          { phase: "submitting", external_id: "wmw.923000000001.accepted" },
          { sent: "2026-12-09T00:00:00Z" },
          "wmw.923000000001.accepted",
          "sent",
        ],
      ] as const
    ) {
      globalThis.fetch = (input, init) => {
        const request = new Request(input, init),
          path = new URL(request.url).pathname;
        assertEquals(request.method, "GET");
        const row = path.endsWith("/whatsapp_web_bot_accounts")
          ? { node_company_id: "159" }
          : path.endsWith("/whatsapp_web_bot_outputs")
          ? { message_id: request_id }
          : path.endsWith("/whatsapp_web_dispatches")
          ? dispatch
          : path.endsWith("/messages")
          ? { status, external_id }
          : undefined;
        if (row === undefined) throw Error("Unexpected database path");
        return Promise.resolve(
          new Response(JSON.stringify(row), {
            headers: { "Content-Type": "application/json" },
          }),
        );
      };
      const response = await app.request(
        "/whatsapp-web-chatbot/output-status",
        {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "Authorization": "Bearer " + credential,
            "x-tenant-id": "159",
          },
          body: JSON.stringify({
            organization_id,
            account_address,
            request_id,
          }),
        },
      );
      assertEquals(response.status, 200);
      assertEquals((await response.json()).phase, expected);
    }
  } finally {
    globalThis.fetch = before;
    Object.keys(vars).forEach((k, i) =>
      previous[i] === undefined
        ? Deno.env.delete(k)
        : Deno.env.set(k, previous[i]!)
    );
  }
});
