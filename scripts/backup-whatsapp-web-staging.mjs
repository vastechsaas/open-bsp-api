import { chmodSync, mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { execFileSync } from "node:child_process";
const staging = "acifbsuxmpdtlhbsvhlj";
if (readFileSync("supabase/.temp/project-ref", "utf8").trim() !== staging) {
  throw new Error("Refusing backup: linked project is not staging");
}
const directory = mkdtempSync(join(tmpdir(), "whatsapp-web-staging-backup-"));
if (process.platform === "win32") {
  const identity = execFileSync("whoami", [], { encoding: "utf8" }).trim();
  execFileSync("icacls", [
    directory,
    "/inheritance:r",
    "/grant:r",
    identity + ":(OI)(CI)F",
  ]);
} else chmodSync(directory, 0o700);
const cli = resolve("node_modules/supabase/dist/supabase.js");
const excluded = execFileSync("docker", [
  "exec",
  "supabase_db_open-bsp-api",
  "psql",
  "-U",
  "postgres",
  "-d",
  "postgres",
  "-Atc",
  "select string_agg('public.'||tablename,',') from pg_tables where schemaname='public' and tablename not in ('integration_catalogue','organization_integration_settings','organization_integration_availability')",
], { encoding: "utf8" }).trim();
if (!/^public\.[a-z0-9_,.]+$/.test(excluded)) {
  throw new Error("Unexpected local table list");
}
for (
  const [name, options] of [
    ["schema.sql", ["--schema", "public,storage,billing"]],
    ["integration-settings.sql", [
      "--data-only",
      "--schema",
      "public",
      "--exclude",
      excluded,
    ]],
  ]
) {
  execFileSync(process.execPath, [
    cli,
    "db",
    "dump",
    "--linked",
    ...options,
    "--file",
    join(directory, name),
  ], { stdio: ["ignore", "pipe", "pipe"] });
}
console.log(directory);
