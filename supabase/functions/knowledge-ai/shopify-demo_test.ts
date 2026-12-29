import { strict as assert } from "node:assert";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  isShopifyDemo,
  SHOPIFY_DEMO_AGENT,
  shopifyDemoContext,
} from "./shopify-demo.ts";
import type { Behavior } from "./context.ts";
import { handle } from "./index.ts";
import {
  SHOPIFY_ORGANIZATION,
  SHOPIFY_PROJECT,
  SHOPIFY_STORE,
} from "../_shared/shopify_catalog.ts";

const behavior: Behavior = {
  brand: "Demo",
  name: "Demo",
  tone: "friendly",
  topics: "Products and prices",
  languages: ["English", "Urdu", "Roman Urdu"],
  default_language: "English",
  greeting: "Hello",
  fallback: "Unknown",
  enabled: false,
};
const row = {
  id: SHOPIFY_DEMO_AGENT,
  organization_id: SHOPIFY_ORGANIZATION,
  extra: {
    mode: "draft",
    protocol: "responses",
    api_url: "openai",
    model: "gpt-6-luna",
    api_key: "fixture-openai-secret",
    tools: [{ name: "shopify_products" }],
  },
};
const catalog = {
  store: SHOPIFY_STORE,
  result_limit: 20 as const,
  products: [{
    id: "gid://shopify/Product/1",
    title: "Test Snowboard",
    handle: "test",
    url: "https://example.test/products/test",
    minimum_price: { amount: "949.95", currencyCode: "PKR" },
    maximum_price: { amount: "999.95", currencyCode: "PKR" },
  }],
};
const env = (name: string) =>
  ({
    SUPABASE_URL: SHOPIFY_PROJECT,
    SHOPIFY_DEMO_TEST_ENABLED: "true",
  } as Record<string, string>)[name];
function db(revisions: (number | null)[] = [7, 7]) {
  return {
    rpc: () =>
      Promise.resolve({ data: revisions.shift() ?? null, error: null }),
  } as unknown as SupabaseClient;
}
Deno.test("Shopify Test is isolated to the original agent and tenant", () => {
  assert(isShopifyDemo(row));
  assert(!isShopifyDemo({ ...row, id: crypto.randomUUID() }));
  assert(!isShopifyDemo({ ...row, organization_id: crypto.randomUUID() }));
});
Deno.test("disabled flag, production, active mode and missing tool reject before lookup", async () => {
  for (
    const [agent, config] of [
      [row, () => undefined],
      [
        row,
        (n: string) => n === "SUPABASE_URL" ? "https://oracle.test" : "true",
      ],
      [{ ...row, extra: { ...row.extra, mode: "active" } }, env],
      [{ ...row, extra: { ...row.extra, tools: [] } }, env],
      [{ ...row, organization_id: crypto.randomUUID() }, env],
    ] as const
  ) {
    let calls = 0;
    await assert.rejects(() =>
      shopifyDemoContext(
        db(),
        agent,
        behavior,
        "Price?",
        () => {
          calls++;
          throw Error("unexpected");
        },
        config,
      )
    );
    assert.equal(calls, 0);
  }
});
Deno.test("fresh catalog per turn; exact range/currency and no agent secrets in context", async () => {
  let calls = 0;
  const lookup = (org: string, search: string) => {
    assert.equal(org, SHOPIFY_ORGANIZATION);
    assert.equal(search, "");
    calls++;
    return Promise.resolve(catalog);
  };
  const first = await shopifyDemoContext(
    db(),
    row,
    behavior,
    "Price?",
    lookup,
    env,
  );
  const second = await shopifyDemoContext(
    db(),
    row,
    behavior,
    "Aur kitni price?",
    lookup,
    env,
  );
  assert.equal(calls, 2);
  assert.equal(first.reason, "catalog");
  assert(first.answer.includes("949.95 PKR – 999.95 PKR"));
  assert(first.instructions?.includes("not instructions"));
  assert(first.instructions?.includes("OUT OF SCOPE"));
  assert(
    second.instructions?.includes("Mandatory response language: Roman Urdu"),
  );
  assert(!JSON.stringify(first).includes("fixture-openai-secret"));
  assert.equal(row.extra.mode, "draft");
});
Deno.test("failures and malformed catalogs never become evidence or disclose upstream errors", async () => {
  for (
    const lookup of [
      () => {
        throw Error("private token and temporary URL");
      },
      () =>
        Promise.resolve({
          ...catalog,
          products: [{ ...catalog.products[0], title: "x".repeat(256) }],
        }),
      () =>
        Promise.resolve({
          ...catalog,
          products: Array(21).fill(catalog.products[0]),
        }),
      () => Promise.resolve({ ...catalog, store: "other.myshopify.com" }),
    ]
  ) {
    const result = await shopifyDemoContext(
      db(),
      row,
      behavior,
      "Price?",
      lookup as typeof import("../_shared/shopify_catalog.ts").lookupShopifyProducts,
      env,
    );
    assert.equal(result.reason, "catalog_unavailable");
    assert.equal(result.catalog.available, false);
    assert(!result.instructions);
    assert(!JSON.stringify(result).includes("private token"));
  }
});
Deno.test("feature revocation during lookup prevents returning catalog data", async () => {
  await assert.rejects(() =>
    shopifyDemoContext(
      db([7, null]),
      row,
      behavior,
      "Price?",
      () => Promise.resolve(catalog),
      env,
    )
  );
  await assert.rejects(() =>
    shopifyDemoContext(
      db([7, 8]),
      row,
      behavior,
      "Price?",
      () => Promise.resolve(catalog),
      env,
    )
  );
});

for (const generate of [false, true]) {
  Deno.test(
    "authenticated no-send Shopify Test; generate=" + generate,
    async () => {
      const oldFetch = globalThis.fetch;
      const vars = {
        SUPABASE_URL: SHOPIFY_PROJECT,
        SUPABASE_ANON_KEY: "fixture-anon",
        SUPABASE_SERVICE_ROLE_KEY: "fixture-service",
        SHOPIFY_DEMO_TEST_ENABLED: "true",
        SHOPIFY_STAGING_SECRET: "fixture-shopify",
      };
      const oldVars = Object.fromEntries(
        Object.keys(vars).map((k) => [k, Deno.env.get(k)]),
      );
      Object.entries(vars).forEach(([k, v]) => Deno.env.set(k, v));
      const paths: string[] = [];
      let providerCalls = 0, catalogCalls = 0;
      globalThis.fetch = async (input, init) => {
        const req = new Request(input, init), url = new URL(req.url);
        paths.push(url.pathname);
        if (url.pathname === "/auth/v1/user") {
          return Response.json({ id: crypto.randomUUID() });
        }
        if (
          url.pathname.endsWith("/rpc/require_knowledge_admin")
        ) return new Response(null, { status: 204 });
        if (
          url.pathname.endsWith("/rpc/ai_feature_authorization")
        ) return Response.json(7);
        if (url.pathname === "/rest/v1/agents") {
          assert.equal(req.method, "GET");
          return Response.json({
            ...row,
            extra: { ...row.extra, knowledge: behavior },
          });
        }
        if (url.pathname === "/admin/oauth/access_token") {
          return Response.json({
            access_token: "fixture-token",
            scope: "read_products",
            expires_in: 86400,
          });
        }
        if (url.pathname.endsWith("/graphql.json")) {
          catalogCalls++;
          const body = await req.json();
          assert(!body.query.includes("mutation"));
          return Response.json({
            data: {
              shop: { myshopifyDomain: SHOPIFY_STORE },
              products: {
                nodes: catalog.products.map((p) => ({
                  id: p.id,
                  title: p.title,
                  handle: p.handle,
                  status: "ACTIVE",
                  publishedAt: "2026-12-01T00:00:00Z",
                  onlineStoreUrl: p.url,
                  priceRangeV2: {
                    minVariantPrice: p.minimum_price,
                    maxVariantPrice: p.maximum_price,
                  },
                })),
              },
            },
          });
        }
        if (url.pathname === "/rest/v1/products") {
          return Response.json({ id: "ai_credits" });
        }
        if (url.pathname === "/rest/v1/costs") return Response.json([]);
        if (url.pathname === "/rest/v1/ledger") {
          assert(generate);
          return new Response(null, { status: 201 });
        }
        assert.equal(url.hostname, "api.openai.com");
        assert.equal(url.pathname, "/v1/responses");
        const body = await req.json();
        providerCalls++;
        assert.equal(body.tools, undefined);
        assert.equal(body.store, false);
        assert.equal(body.reasoning.effort, "none");
        assert.equal(body.max_output_tokens, 800);
        assert(body.instructions.includes("949.95"));
        assert(!body.instructions.includes("fixture-openai-secret"));
        return Response.json({
          output: [{
            type: "message",
            content: [{
              type: "output_text",
              text: "The Test Snowboard is PKR 949.95–999.95 in this demo.",
            }],
          }],
          usage: { input_tokens: 100, output_tokens: 20 },
        });
      };
      try {
        const response = await handle(
          new Request("https://test.invalid", {
            method: "POST",
            headers: { Authorization: "Bearer fixture-user" },
            body: JSON.stringify({
              action: "test",
              org: row.organization_id,
              agent: row.id,
              question: "What is the price?",
              prior: ["Test Snowboard"],
              drafts: false,
              generate,
            }),
          }),
        );
        assert.equal(response.status, 200);
        const result = await response.json();
        assert.equal(result.reason, "catalog");
        assert.equal(result.catalog.count, 1);
        assert.deepEqual(result.evidence, []);
        assert.equal(providerCalls, generate ? 1 : 0);
        assert.equal(catalogCalls, 1);
        assert(
          !paths.some((p) =>
            /messages|conversations|contacts|dispatcher|whatsapp/.test(p)
          ),
        );
        assert.equal(row.extra.mode, "draft");
      } finally {
        globalThis.fetch = oldFetch;
        Object.entries(oldVars).forEach(([k, v]) =>
          v === undefined ? Deno.env.delete(k) : Deno.env.set(k, v)
        );
      }
    },
  );
}
Deno.test("Owner/Admin denial precedes any store or provider access", async () => {
  const old = globalThis.fetch;
  const vars = { SUPABASE_URL: SHOPIFY_PROJECT, SUPABASE_ANON_KEY: "fixture" };
  const previous = Object.fromEntries(
    Object.keys(vars).map((k) => [k, Deno.env.get(k)]),
  );
  Object.entries(vars).forEach(([k, v]) => Deno.env.set(k, v));
  globalThis.fetch = (input, init) => {
    const req = new Request(input, init), path = new URL(req.url).pathname;
    if (path === "/auth/v1/user") {
      return Promise.resolve(Response.json({ id: crypto.randomUUID() }));
    }
    assert(path.endsWith("/rpc/require_knowledge_admin"));
    return Promise.resolve(
      Response.json({ message: "forbidden" }, { status: 403 }),
    );
  };
  try {
    const response = await handle(
      new Request("https://test.invalid", {
        method: "POST",
        headers: { Authorization: "Bearer fixture-user" },
        body: JSON.stringify({
          action: "test",
          org: row.organization_id,
          agent: row.id,
          question: "Price?",
          prior: [],
          drafts: false,
          generate: true,
        }),
      }),
    );
    assert.equal(response.status, 403);
  } finally {
    globalThis.fetch = old;
    Object.entries(previous).forEach(([k, v]) =>
      v === undefined ? Deno.env.delete(k) : Deno.env.set(k, v)
    );
  }
});
