import { strict as assert } from "node:assert";
import { createClient } from "@supabase/supabase-js";
import { processDocument } from "./worker.ts";
import { handle } from "./index.ts";
Deno.test("document user and scheduled endpoints require backend authorization", async () => {
  for (const path of ["/", "/work"]) {
    assert.equal(
      (await handle(new Request("http://fixture" + path, { method: "POST" })))
        .status,
      401,
    );
  }
});
for (
  const scenario of [
    "success",
    "provider_timeout",
    "disabled",
    "no_key",
    "extract_timeout",
    "corrupt",
    "candidate_limit",
  ]
) {
  Deno.test("durable document worker: " + scenario, async () => {
    const original = globalThis.fetch;
    const actions: string[] = [];
    let providerCalls = 0;
    let errorData: Record<string, unknown> | undefined;
    const extract = scenario.startsWith("extract") || scenario === "corrupt";
    const bytes = new TextEncoder().encode("Shop hours 11 to 7");
    const sha = Array.from(
      new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
      (x) => x.toString(16).padStart(2, "0"),
    ).join("");
    globalThis.fetch = async (input, init) => {
      const req = new Request(input, init), url = new URL(req.url);
      if (url.pathname.endsWith("/rpc/ai_feature_authorization")) {
        return Response.json(0);
      }
      if (url.pathname.endsWith("/rpc/knowledge_document_worker")) {
        const body = await req.json();
        actions.push(body.p_action);
        if (body.p_action === "claim") {
          return Response.json({
            job: {
              id: crypto.randomUUID(),
              lease: crypto.randomUUID(),
              kind: extract ? "extract" : "generate",
              cursor: 0,
              agent_id: crypto.randomUUID(),
              organization_id: crypto.randomUUID(),
            },
            version: {
              path: "organizations/fake/knowledge/fixture.txt",
              sha256: scenario === "corrupt" ? "b".repeat(64) : sha,
              sections: [{
                ordinal: 1,
                label: "Section 1",
                text: "Shop hours 11 to 7",
              }],
            },
            document: { category: "Hours", branch: "" },
            questions: scenario === "candidate_limit"
              ? Array(50).fill("Already prepared")
              : [],
          });
        }
        if (
          body.p_action === "authorize_generation" && scenario === "disabled"
        ) return Response.json(null);
        if (body.p_action === "error") errorData = body.p_data;
        return Response.json({ ok: true });
      }
      if (url.pathname.endsWith("/agents")) {
        return Response.json({
          id: crypto.randomUUID(),
          organization_id: crypto.randomUUID(),
          extra: {
            api_url: "openai",
            protocol: "responses",
            api_key: scenario === "no_key" ? "" : "fake",
            mode: "inactive",
            tools: [{ name: "send_whatsapp" }],
          },
        });
      }
      if (url.pathname.endsWith("/costs")) return Response.json([]);
      if (url.pathname.endsWith("/ledger")) {
        return new Response(null, { status: 201 });
      }
      if (url.pathname.startsWith("/storage/v1/object/")) {
        if (scenario === "extract_timeout") {
          return Response.json({ error: "temporary" }, { status: 503 });
        }
        return new Response(bytes);
      }
      assert.equal(url.hostname, "api.openai.com");
      providerCalls++;
      const body = await req.json();
      assert.equal(body.tools, undefined);
      assert.equal(body.max_output_tokens, 1800);
      assert(!JSON.stringify(body).includes("send_whatsapp"));
      if (scenario === "provider_timeout") {
        throw new TypeError("mock network timeout");
      }
      return Response.json({
        output: [{
          type: "message",
          content: [{
            type: "output_text",
            text: JSON.stringify({
              items: [{
                question: "Shop hours?",
                answer: "11 to 7",
                sections: [1],
                quote: "Shop hours",
                aliases: [],
              }],
            }),
          }],
        }],
        usage: { input_tokens: 10, output_tokens: 10 },
      });
    };
    const existing = Deno.env.get("OPENAI_API_KEY");
    Deno.env.delete("OPENAI_API_KEY");
    try {
      const client = createClient("https://fixture.invalid", "fixture", {
        auth: { persistSession: false },
      });
      assert(await processDocument(client));
      if (scenario === "success") {
        assert.deepEqual(actions, [
          "claim",
          "authorize_generation",
          "generated",
        ]);
        assert.equal(providerCalls, 1);
      }
      if (scenario === "provider_timeout") {
        assert.equal(providerCalls, 1);
        assert.equal(errorData?.retry, false);
        assert.equal(actions.at(-1), "error");
      }
      if (scenario === "disabled") {
        assert.equal(providerCalls, 0);
        assert.deepEqual(actions, ["claim", "authorize_generation"]);
      }
      if (scenario === "no_key") {
        assert.equal(providerCalls, 0);
        assert.equal(errorData?.code, "provider_key_required");
      }
      if (scenario === "extract_timeout") {
        assert.equal(providerCalls, 0);
        assert.equal(errorData?.retry, true);
      }
      if (scenario === "candidate_limit") {
        assert.equal(providerCalls, 0);
        assert.equal(errorData?.code, "candidate_limit");
      }
      if (scenario === "corrupt") {
        assert.equal(providerCalls, 0);
        assert.equal(errorData?.retry, false);
      }
    } finally {
      globalThis.fetch = original;
      if (existing) Deno.env.set("OPENAI_API_KEY", existing);
    }
  });
}
