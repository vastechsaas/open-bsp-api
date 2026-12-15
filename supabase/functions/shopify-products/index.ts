import { createClient } from "../_shared/supabase_client.ts";
import {
  lookupShopifyProducts,
  SHOPIFY_ORGANIZATION,
  SHOPIFY_PROJECT,
} from "../_shared/shopify_catalog.ts";

const headers = {
  "Access-Control-Allow-Origin": "https://vistagalaxy.vastech.biz",
  "Access-Control-Allow-Headers":
    "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const fail = (status: number, error: string) =>
  Response.json({ error }, { status, headers });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers });
  if (req.method !== "POST") return fail(405, "POST required");
  if (
    !Deno.env.get("SHOPIFY_STAGING_SECRET") ||
    Deno.env.get("SUPABASE_URL") !== SHOPIFY_PROJECT
  ) return fail(503, "Not configured");
  if (!/^Bearer \S+$/i.test(req.headers.get("authorization") ?? "")) {
    return fail(401, "Sign in required");
  }
  const input = await req.json().catch(() => null);
  if (input?.organization_id !== SHOPIFY_ORGANIZATION) {
    return fail(403, "Access denied");
  }
  const query = input.search ?? "";
  if (typeof query !== "string" || query.length > 100) {
    return fail(400, "Invalid search");
  }
  try {
    const db = createClient(req);
    const { data: { user }, error } = await db.auth.getUser();
    if (error || !user) return fail(401, "Sign in required");
    const role = await db.rpc("get_request_organization_role", {
      p_organization_id: SHOPIFY_ORGANIZATION,
    });
    if (role.error || role.data !== "owner") return fail(403, "Access denied");
    return Response.json(
      await lookupShopifyProducts(SHOPIFY_ORGANIZATION, query),
      { headers },
    );
  } catch {
    return fail(502, "Store connection unavailable");
  }
});
