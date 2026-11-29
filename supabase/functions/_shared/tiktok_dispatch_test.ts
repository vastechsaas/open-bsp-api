import { assert, assertEquals } from "jsr:@std/assert";
// Suppress only the entrypoint's listener; requests below exercise its real handler.
const originalServe = Deno.serve;
Deno.serve = (() => ({})) as unknown as typeof Deno.serve;
const { handleTikTokDispatch } = await import("../tiktok-dispatcher/index.ts");
Deno.serve = originalServe;

Deno.test("TikTok dispatcher rejects unauthenticated requests before database access", async () => {
  const response = await handleTikTokDispatch(
    new Request("https://edge.invalid/tiktok-dispatcher", {
      method: "POST",
      body: "{}",
    }),
  );
  assertEquals(response.status, 401);
});
for (const outcome of ["accepted", "timeout", "rejected"] as const) {
  Deno.test(`TikTok dispatch ${outcome}: one provider submission despite duplicate hooks`, async () => {
    const variables = [
      "EDGE_FUNCTIONS_TOKEN",
      "SUPABASE_URL",
      "SUPABASE_SERVICE_ROLE_KEY",
    ];
    const previous = variables.map((name) => Deno.env.get(name));
    Deno.env.set("EDGE_FUNCTIONS_TOKEN", "test-internal");
    Deno.env.set("SUPABASE_URL", "https://database.invalid");
    Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service");
    const originalFetch = globalThis.fetch;
    let sent = 0, claimed = false, credentialReads = 0;
    const writes: unknown[] = [];
    const message = {
      id: "15710000-0000-4000-8000-000000000001",
      organization_id: "15700000-0000-4000-8000-000000000001",
      organization_address: "tiktok:business",
      service: "tiktok",
      direction: "outgoing",
      content: { version: "1", type: "text", kind: "text", text: "test" },
      status: { pending: new Date().toISOString() },
    };
    globalThis.fetch = (async (input, init) => {
      const req = new Request(input, init);
      const url = new URL(req.url);
      if (url.hostname === "business-api.tiktok.com") {
        sent++;
        assertEquals(req.headers.get("Access-Token"), "private-token");
        const body = await req.json();
        assertEquals(body.recipient, "provider-conversation");
        assertEquals(body.text.body, "test");
        if (outcome === "timeout") {
          throw new DOMException("timeout", "TimeoutError");
        }
        return Response.json(
          outcome === "rejected" ? { code: 40105, message: "do-not-expose" } : {
            code: 0,
            data: { message: { message_id: "provider-message" } },
          },
        );
      }
      if (url.pathname.endsWith("/rpc/claim_tiktok_dispatch")) {
        if (claimed) return Response.json(null);
        claimed = true;
        return Response.json({
          open_id: "business",
          access_token: "private-token",
          provider_conversation_id: "provider-conversation",
        });
      }
      if (url.pathname.endsWith("/rpc/authorize_tiktok_send")) {
        return Response.json(true);
      }
      if (url.pathname.endsWith("/tiktok_credentials")) {
        assert(
          claimed,
          "The message must be claimed before any credential refresh",
        );
        credentialReads++;
        return Response.json({
          access_token: "private-token",
          expires_at: new Date(Date.now() + 86400000).toISOString(),
        });
      }
      if (url.pathname.endsWith("/messages") && req.method === "GET") {
        return Response.json(message);
      }
      if (req.method === "PATCH") {
        writes.push(await req.json());
        return new Response(null, { status: 204 });
      }
      throw new Error("Unexpected request " + url.pathname);
    }) as typeof fetch;
    try {
      const request = () =>
        new Request("https://edge.invalid/tiktok-dispatcher", {
          method: "POST",
          headers: {
            Authorization: "Bearer test-internal",
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            record: {
              id: message.id,
              content: { text: "untrusted hook content" },
            },
          }),
        });
      const first = await handleTikTokDispatch(request());
      const result = await first.json();
      assertEquals(sent, 1);
      assertEquals(
        credentialReads,
        1,
        "Duplicate hooks do not enter credential refresh",
      );
      if (outcome === "accepted") assertEquals(result.sent, true);
      else assertEquals(result.needs_review, outcome === "timeout");
      const duplicate = await handleTikTokDispatch(request());
      assertEquals(duplicate.status, 202);
      assertEquals(sent, 1);
      assert(!JSON.stringify(writes).includes("private-token"));
      assert(!JSON.stringify(result).includes("do-not-expose"));
    } finally {
      globalThis.fetch = originalFetch;
      variables.forEach((name, index) => {
        const value = previous[index];
        if (value === undefined) Deno.env.delete(name);
        else Deno.env.set(name, value);
      });
    }
  });
}
