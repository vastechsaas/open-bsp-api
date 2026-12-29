// Operational seed-data repair, NOT a schema migration or billing configuration.
// Default is read-only; --apply inserts just the missing canonical catalog row.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const project = "acifbsuxmpdtlhbsvhlj";
const root = fileURLToPath(new URL("../", import.meta.url));
const apply = process.argv.includes("--apply");
assert(process.argv.slice(2).every((arg) => arg === "--apply"));
const canonical = {
  id: "ai_credits",
  name: "AI Credits",
  unit: "usd",
  kind: "balance",
};
assert(
  /\('ai_credits',\s*'AI Credits',\s*'usd',\s*'balance'\)/.test(
    readFileSync(join(root, "supabase/seed.sql"), "utf8"),
  ),
  "Canonical seed changed; review before repair",
);
const cli = join(root, "node_modules/supabase/dist/supabase.js");
const key = JSON.parse(execFileSync(process.execPath, [
  cli,
  "projects",
  "api-keys",
  "--project-ref",
  project,
  "-o",
  "json",
], { stdio: ["ignore", "pipe", "pipe"], encoding: "utf8" }))
  .find((item) => item.name === "service_role")?.api_key;
assert(key, "Staging access unavailable");
const base = "https://" + project + ".supabase.co/rest/v1/";
const headers = { apikey: key, Authorization: "Bearer " + key };
const hash = (value) =>
  createHash("sha256").update(JSON.stringify(value)).digest("hex");
async function get(path, profile = "billing") {
  const response = await fetch(base + path, {
    headers: { ...headers, "Accept-Profile": profile, Prefer: "count=exact" },
    signal: AbortSignal.timeout(20000),
    redirect: "error",
  });
  assert(
    response.ok,
    "Staging read failed for " + path.split("?")[0] + ": " + response.status,
  );
  const data = await response.json();
  const total = Number(
    response.headers.get("content-range")?.split("/").at(-1),
  );
  assert(
    !Number.isFinite(total) || total === data.length,
    "Snapshot truncated",
  );
  return data;
}
async function protectedState() {
  const state = {};
  for (
    const [table, order] of [
      ["plans", "id"],
      ["tiers", "id"],
      ["plans_products", "plan_id,product_id"],
      ["tiers_products", "tier_id,product_id"],
      ["subscriptions", "organization_id"],
      ["usage", "organization_id,product_id,interval,period"],
    ]
  ) state[table] = await get(table + "?select=*&order=" + order);
  state.agents = await get("agents?select=*&order=id", "public");
  state.costs = await get("costs?select=*&order=provider,product,effective_at");
  return state;
}
try {
  const before = await protectedState();
  const product = await get("products?id=eq.ai_credits&select=*");
  const keyless = before.agents.filter((row) =>
    row.ai && row.extra?.mode === "active" && !row.extra?.api_key
  );
  console.log(JSON.stringify({
    project,
    apply,
    catalog_present: product.length === 1,
    active_agents_without_own_key: keyless.length,
  }));
  if (!apply) process.exit(0);
  // Staging's PSDF/existing flow-runtime identities are ai=true but have no
  // model/provider. Do not modify them. With no cost catalog they cannot reach
  // billable model calls (adapters reject missing pricing before limit checks).
  assert(
    keyless.every((row) =>
      ["external_chatbot", "chatbot_runtime"].includes(row.extra.kind) &&
      !row.extra.model && !row.extra.api_url
    ) && (keyless.length === 0 || before.costs.length === 0),
    "Active keyless AI agents need separate review",
  );
  assert(process.platform === "win32", "Encrypted Windows backup required");
  const backup = join(
    process.env.LOCALAPPDATA,
    "Codex/secure-backups/shopify-product-demo",
    "usage-before-" + new Date().toISOString().replace(/[:.]/g, "-") +
      ".dpapi",
  );
  const ps =
    "$ErrorActionPreference='Stop'; Add-Type -AssemblyName System.Security; " +
    "$data=[System.Text.Encoding]::UTF8.GetBytes([Console]::In.ReadToEnd()); " +
    "$backup='" + backup.replaceAll("'", "''") + "'; " +
    "New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null; " +
    "$encrypted=[System.Security.Cryptography.ProtectedData]::Protect($data,$null,[System.Security.Cryptography.DataProtectionScope]::CurrentUser); " +
    "$file=[System.IO.File]::Open($backup,[System.IO.FileMode]::CreateNew); " +
    "try { $file.Write($encrypted,0,$encrypted.Length) } finally { $file.Dispose() }";
  execFileSync("powershell.exe", ["-NoProfile", "-Command", ps], {
    input: JSON.stringify({
      project,
      at: new Date().toISOString(),
      product,
      before,
    }),
    stdio: ["pipe", "ignore", "pipe"],
  });
  if (!product.length) {
    const result = await fetch(base + "products?on_conflict=id", {
      method: "POST",
      headers: {
        ...headers,
        "Content-Profile": "billing",
        "Content-Type": "application/json",
        Prefer: "resolution=ignore-duplicates,return=minimal",
      },
      body: JSON.stringify(canonical),
      signal: AbortSignal.timeout(20000),
      redirect: "error",
    });
    assert(result.ok, "Catalog repair failed: " + result.status);
  }
  const afterProduct = await get(
    "products?id=eq.ai_credits&select=id,name,unit,kind",
  );
  assert.deepEqual(
    afterProduct,
    [canonical],
    "Unexpected existing product: no overwrite performed",
  );
  const after = await protectedState();
  assert.equal(
    hash(before),
    hash(after),
    "Protected data changed during repair; inspect backup",
  );
  console.log(JSON.stringify({
    repaired: true,
    inserted: product.length === 0,
    backup,
    plans_tiers_subscriptions_balances_agents_unchanged: true,
    credit_grants: 0,
    historical_usage_backfilled: 0,
  }));
} catch (error) {
  // Never print response bodies, credentials, or child-process stderr.
  console.error(
    JSON.stringify({
      repaired: false,
      error: error.status !== undefined
        ? "Encrypted backup helper failed before repair"
        : error.message?.split("\n")[0],
    }),
  );
  process.exitCode = 1;
}
