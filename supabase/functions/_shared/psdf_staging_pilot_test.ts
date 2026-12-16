import { assertEquals } from "jsr:@std/assert";
import { isPsdfStagingPilot } from "./psdf_staging_pilot.ts";
import { isShopifyOrganization } from "./shopify_catalog.ts";

Deno.test("PSDF pilot requires staging, exact app and explicit route", () => {
  const url = new URL(
    "https://example.test/?pilot=psdf&app_id=880608254784464",
  );
  const staging = () => "https://acifbsuxmpdtlhbsvhlj.supabase.co";
  assertEquals(isPsdfStagingPilot(url, staging), true);
  assertEquals(
    isPsdfStagingPilot(url, () => "https://production.example"),
    false,
  );
  assertEquals(
    isPsdfStagingPilot(
      new URL("https://example.test/?app_id=880608254784464"),
      staging,
    ),
    false,
  );
  assertEquals(
    isPsdfStagingPilot(
      new URL("https://example.test/?pilot=psdf&app_id=other"),
      staging,
    ),
    false,
  );
});

Deno.test("PSDF Shopify access is explicit, scoped and off by default", () => {
  const psdf = "e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4";
  assertEquals(isShopifyOrganization(psdf, () => undefined), false);
  assertEquals(isShopifyOrganization(psdf, () => "false"), false);
  assertEquals(isShopifyOrganization(psdf, () => "true"), true);
  assertEquals(
    isShopifyOrganization("another-organization", () => "true"),
    false,
  );
});
