import { assert, assertEquals, assertRejects } from "jsr:@std/assert";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { RequestContext } from "./protocols/base.ts";
import { createShopifyProductTool } from "./tools/shopify.ts";
import { ResponsesHandler } from "./protocols/responses.ts";
import { ChatCompletionsHandler } from "./protocols/chat-completions.ts";
import {
  createShopifyCatalog,
  SHOPIFY_ORGANIZATION,
  SHOPIFY_PROJECT,
  SHOPIFY_STORE,
} from "../_shared/shopify_catalog.ts";

const env = (name: string) =>
  name === "SUPABASE_URL"
    ? SHOPIFY_PROJECT
    : name === "SHOPIFY_STAGING_SECRET"
    ? "fixture-secret"
    : undefined;
const product = {
  id: "gid://shopify/Product/1",
  title: "Test glasses",
  handle: "test-glasses",
  status: "ACTIVE",
  publishedAt: "2026-12-15T16:24:25Z",
  onlineStoreUrl: "https://example.test/products/test-glasses",
  priceRangeV2: {
    minVariantPrice: { amount: "5500.00", currencyCode: "PKR" },
    maxVariantPrice: { amount: "6500.00", currencyCode: "PKR" },
  },
};
function fakeShopify(
  options: {
    tokenStatus?: number;
    catalogStatus?: number;
    scope?: string;
    errors?: unknown;
    store?: string;
  } = {},
) {
  const calls: { url: string; init?: RequestInit }[] = [];
  const fetcher = ((url: string, init?: RequestInit) => {
    calls.push({ url, init });
    return Promise.resolve(
      url.endsWith("access_token")
        ? Response.json({
          access_token: "fixture-token",
          expires_in: 86400,
          scope: options.scope ?? "read_products",
        }, { status: options.tokenStatus ?? 200 })
        : Response.json({
          data: {
            shop: { myshopifyDomain: options.store ?? SHOPIFY_STORE },
            products: {
              nodes: [product, { ...product, status: "DRAFT" }, {
                ...product,
                publishedAt: null,
              }, {
                ...product,
                onlineStoreUrl: null,
              }],
            },
          },
          errors: options.errors,
        }, { status: options.catalogStatus ?? 200 }),
    );
  }) as typeof fetch;
  return { calls, fetcher };
}
const context = () =>
  ({
    messages: [],
    organization: { id: SHOPIFY_ORGANIZATION },
    conversation: { organization_id: SHOPIFY_ORGANIZATION },
    agent: {
      extra: { api_url: "openai", instructions: "Use the catalog." },
      id: "fixture-agent",
      organization_id: SHOPIFY_ORGANIZATION,
      ai: true,
    },
  }) as unknown as RequestContext;
function database(active = true, agent = true) {
  const query = {
    eq: () => query,
    select: () => query,
    maybeSingle: () =>
      Promise.resolve({
        data: agent ? { id: "fixture-agent" } : null,
        error: null,
      }),
  };
  return {
    rpc: (name: string) =>
      Promise.resolve({
        data: name === "ai_feature_authorization" ? 0 : active,
        error: null,
      }),
    from: () => query,
  } as unknown as SupabaseClient;
}

for (const Handler of [ResponsesHandler, ChatCompletionsHandler]) {
  Deno.test(`Shopify tool is advertised in ${Handler.name} without credentials`, async () => {
    const c = context();
    const tool = createShopifyProductTool(c, database());
    const request = await new Handler([tool], c, database()).prepareRequest();
    const serialized = JSON.stringify(request);
    assert(serialized.includes("shopify_products"));
    assert(serialized.includes("search"));
    assert(!serialized.includes("SHOPIFY_STAGING_SECRET"));
    assert(!serialized.includes("client_secret"));
  });
}

Deno.test("Shopify catalog uses fixed read-only requests and caches tokens, not product results", async () => {
  const { fetcher, calls } = fakeShopify();
  const lookup = createShopifyCatalog(env, fetcher);
  const first = await lookup(SHOPIFY_ORGANIZATION, "Test glasses");
  const second = await lookup(SHOPIFY_ORGANIZATION, "Another");
  assertEquals(first.products.length, 2);
  assertEquals(first.products[1].url, null);
  assertEquals(
    first.products[0].minimum_price,
    product.priceRangeV2.minVariantPrice,
  );
  assertEquals(
    first.products[0].maximum_price,
    product.priceRangeV2.maxVariantPrice,
  );
  assertEquals(second.store, SHOPIFY_STORE);
  assertEquals(second.products.length, 0);
  assertEquals(calls.length, 3);
  for (const c of calls) {
    assert(c.url.startsWith("https://" + SHOPIFY_STORE + "/admin/"));
    assertEquals(c.init?.redirect, "error");
    assertEquals(c.init?.method, "POST");
  }
  const payload = JSON.parse(calls[1].init!.body as string);
  assert(!payload.query.includes("mutation"));
  assert(
    payload.variables.search.includes(
      "status:active AND published_status:published",
    ),
  );
  assert(!JSON.stringify(first).includes("fixture-"));
});

Deno.test("Shopify fails closed for another tenant, production, missing secret and oversized input", async () => {
  const { fetcher, calls } = fakeShopify();
  await assertRejects(() =>
    createShopifyCatalog(env, fetcher)("another-org", "")
  );
  await assertRejects(() =>
    createShopifyCatalog(() => undefined, fetcher)(SHOPIFY_ORGANIZATION, "")
  );
  await assertRejects(() =>
    createShopifyCatalog(
      (n) => n === "SUPABASE_URL" ? "https://production.example" : env(n),
      fetcher,
    )(SHOPIFY_ORGANIZATION, "")
  );
  await assertRejects(() =>
    createShopifyCatalog(env, fetcher)(SHOPIFY_ORGANIZATION, "a".repeat(101))
  );
  assertEquals(calls.length, 0);
});

Deno.test("Shopify errors, wrong scopes, wrong store and rate limits never yield a partial catalog or retry", async () => {
  for (
    const options of [
      { scope: "write_products" },
      { tokenStatus: 401 },
      { catalogStatus: 429 },
      { catalogStatus: 500 },
      { errors: [{ message: "sensitive upstream error" }] },
      { store: "other.myshopify.com" },
    ]
  ) {
    const { fetcher, calls } = fakeShopify(options);
    await assertRejects(() =>
      createShopifyCatalog(env, fetcher)(SHOPIFY_ORGANIZATION, "")
    );
    assert(calls.length <= 2);
  }
});

Deno.test("Shopify expires a rejected token before the next independent lookup", async () => {
  const { calls, fetcher } = fakeShopify({ catalogStatus: 401 });
  const lookup = createShopifyCatalog(env, fetcher);
  await assertRejects(() => lookup(SHOPIFY_ORGANIZATION, ""));
  await assertRejects(() => lookup(SHOPIFY_ORGANIZATION, ""));
  assertEquals(calls.filter((c) => c.url.endsWith("access_token")).length, 2);
});

Deno.test("Shopify agent tool rechecks active tenant and agent and rejects mismatched context", async () => {
  let calls = 0;
  const lookup = () => {
    calls++;
    return Promise.resolve({
      store: SHOPIFY_STORE,
      products: [],
      result_limit: 20,
    });
  };
  const c = context();
  assertEquals(
    (await createShopifyProductTool(c, database(), lookup).implementation({
      search: "glasses",
    })).available,
    true,
  );
  for (const db of [database(false), database(true, false)]) {
    assertEquals(
      (await createShopifyProductTool(c, db, lookup).implementation({
        search: "",
      })).available,
      false,
    );
  }
  for (
    const changed of [
      { ...c, organization: { id: "other" } },
      { ...c, conversation: { organization_id: "other" } },
      { ...c, agent: { ...c.agent, organization_id: "other" } },
    ]
  ) {
    assertEquals(
      (await createShopifyProductTool(
        changed as RequestContext,
        database(),
        lookup,
      ).implementation({ search: "" })).available,
      false,
    );
  }
  assertEquals(calls, 1);
});

Deno.test("Shopify agent tool redacts failures and validates search before accessing a store", async () => {
  const tool = createShopifyProductTool(context(), database(), () => {
    throw new Error("fixture-secret provider details");
  });
  const result = await tool.implementation({ search: "" });
  assertEquals(result.available, false);
  assert(!JSON.stringify(result).includes("fixture-secret"));
  assertEquals(
    (await tool.implementation({ search: "x".repeat(101) })).available,
    false,
  );
});
