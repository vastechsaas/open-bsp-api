// Isolated read-only pilot; neither the model nor HTTP callers select a store.
export const SHOPIFY_ORGANIZATION = "0354f8d0-5fcf-4e15-ae04-39789d3841f5";
export const SHOPIFY_PROJECT = "https://acifbsuxmpdtlhbsvhlj.supabase.co";
export const SHOPIFY_STORE = "social-connect-staging.myshopify.com";
const CLIENT_ID = "e37a6dcc3945c46048ba13021de55d36";

export function isShopifyOrganization(
  id: string,
  env = (name: string) => Deno.env.get(name),
) {
  return id === SHOPIFY_ORGANIZATION ||
    (id === "e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4" &&
      env("SHOPIFY_PSDF_STAGING_ENABLED") === "true");
}

export function createShopifyCatalog(
  env = (name: string) => Deno.env.get(name),
  fetcher: typeof fetch = fetch,
) {
  let cached: { token: string; until: number } | undefined;
  return async (organizationId: string, search: string) => {
    const secret = env("SHOPIFY_STAGING_SECRET");
    if (
      !isShopifyOrganization(organizationId, env) ||
      env("SUPABASE_URL") !== SHOPIFY_PROJECT || !secret
    ) {
      throw new Error("Store not configured");
    }
    if (typeof search !== "string" || search.length > 100) {
      throw new Error("Invalid search");
    }
    if (!cached || cached.until <= Date.now()) {
      const response = await fetcher(
        `https://${SHOPIFY_STORE}/admin/oauth/access_token`,
        {
          method: "POST",
          redirect: "error",
          signal: AbortSignal.timeout(8000),
          body: new URLSearchParams({
            client_id: CLIENT_ID,
            client_secret: secret,
            grant_type: "client_credentials",
          }),
        },
      );
      if (!response.ok) throw new Error("Store authorization unavailable");
      const data = await response.json();
      if (
        data.scope !== "read_products" ||
        typeof data.access_token !== "string" ||
        !Number.isFinite(data.expires_in) || data.expires_in <= 120
      ) {
        throw new Error("Invalid store authorization");
      }
      cached = {
        token: data.access_token,
        until: Date.now() + (data.expires_in - 120) * 1000,
      };
    }
    // Treat search as title text, not Shopify query syntax controlled by a model.
    const term = search.trim().replace(/[\\"]/g, " ");
    const result = await fetcher(
      `https://${SHOPIFY_STORE}/admin/api/2026-04/graphql.json`,
      {
        method: "POST",
        redirect: "error",
        signal: AbortSignal.timeout(10000),
        headers: {
          "Content-Type": "application/json",
          "X-Shopify-Access-Token": cached.token,
        },
        body: JSON.stringify({
          query: `query Catalog($search: String!) {
          shop { myshopifyDomain }
          products(first: 20, query: $search) {
            nodes { id title handle status publishedAt onlineStoreUrl
              priceRangeV2 { minVariantPrice { amount currencyCode } maxVariantPrice { amount currencyCode } }
            }
          }
        }`,
          variables: {
            search: "status:active AND published_status:published" +
              (term ? ' AND "' + term + '"' : ""),
          },
        }),
      },
    );
    if (result.status === 401) cached = undefined;
    if (!result.ok) throw new Error("Store unavailable");
    const { data, errors } = await result.json();
    if (
      errors?.length || data?.shop?.myshopifyDomain !== SHOPIFY_STORE ||
      !Array.isArray(data?.products?.nodes)
    ) throw new Error("Product lookup failed");
    // Return only known fields. Never return tokens or arbitrary provider errors.
    const products = data.products.nodes.filter(
      (p: { title: string; status?: string; publishedAt?: string | null }) =>
        p.status === "ACTIVE" && !!p.publishedAt &&
        (!term || p.title.toLowerCase().includes(term.toLowerCase())),
    ).slice(0, 20).map((p: {
      id: string;
      title: string;
      handle: string;
      onlineStoreUrl: string | null;
      priceRangeV2: { minVariantPrice: unknown; maxVariantPrice: unknown };
    }) => ({
      id: p.id,
      title: p.title,
      handle: p.handle,
      url: p.onlineStoreUrl?.startsWith("https://") ? p.onlineStoreUrl : null,
      minimum_price: p.priceRangeV2.minVariantPrice,
      maximum_price: p.priceRangeV2.maxVariantPrice,
    }));
    return { store: SHOPIFY_STORE, products, result_limit: 20 };
  };
}

export const lookupShopifyProducts = createShopifyCatalog();
