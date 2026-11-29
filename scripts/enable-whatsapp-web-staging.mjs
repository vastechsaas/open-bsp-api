import { readFileSync, writeFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { basename, join, resolve } from "node:path";
const project = "acifbsuxmpdtlhbsvhlj";
if (readFileSync("supabase/.temp/project-ref", "utf8").trim() !== project) {
  throw new Error("Refusing non-staging project");
}
const cli = resolve("node_modules/supabase/dist/supabase.js");
const script = execFileSync(process.execPath, [
  cli,
  "db",
  "dump",
  "--linked",
  "--dry-run",
  "--schema",
  "public",
], { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
const connection = {};
for (const key of ["PGHOST", "PGPORT", "PGUSER", "PGPASSWORD", "PGDATABASE"]) {
  const match = script.match(
    new RegExp("^export " + key + "=(['\\\"])(.*)\\1\\s*$", "m"),
  );
  if (!match || /[\r\n$`]/.test(match[2])) {
    throw new Error("Unexpected private connection script format");
  }
  connection[key] = match[2];
}
const direct = connection.PGHOST === "db." + project + ".supabase.co" &&
  connection.PGUSER === "cli_login_postgres";
const pooled = connection.PGUSER.endsWith("." + project) &&
  connection.PGHOST.endsWith(".pooler.supabase.com");
if (!direct && !pooled) throw new Error("Connection does not target staging");
// Hosted direct DB DNS may be IPv6-only; use this project's verified session pooler.
const pooler = new URL(
  readFileSync("supabase/.temp/pooler-url", "utf8").trim(),
);
if (
  !pooler.hostname.endsWith(".pooler.supabase.com") ||
  !decodeURIComponent(pooler.username).endsWith("." + project)
) throw new Error("Pooler does not target staging");
connection.PGHOST = pooler.hostname;
connection.PGPORT = pooler.port || "5432";
connection.PGUSER = "cli_login_postgres." + project;
const check = !process.argv.includes("--apply");
const verify = process.argv.includes("--verify-runtime");
const receiptDirectory = process.argv[process.argv.indexOf("--apply") + 1];
if (
  !check &&
  !basename(receiptDirectory ?? "").startsWith("whatsapp-web-staging-backup-")
) {
  throw new Error(
    "Apply requires the existing private staging backup directory for its operator receipt",
  );
}
const sql = verify
  ? "select json_build_object('internal_token',(select decrypted_secret from vault.decrypted_secrets where name='edge_functions_token'),'accounts',(select count(*) from public.whatsapp_web_accounts),'jobs',(select count(*) from public.whatsapp_web_dispatches));"
  : check
  ? "select json_build_object('organizations',(select count(*) from public.organizations),'enabled',(select count(*) from public.organization_integration_availability where integration_id='whatsapp_web' and enabled));"
  : readFileSync("scripts/enable-whatsapp-web-staging.sql", "utf8");
try {
  const output = execFileSync("docker", [
    "run",
    "--rm",
    "-i",
    ...Object.keys(connection).flatMap((key) => ["--env", key]),
    "--entrypoint",
    "psql",
    "public.ecr.aws/supabase/postgres:17.6.1.141",
    "-X",
    "-v",
    "ON_ERROR_STOP=1",
    "-At",
  ], {
    env: { ...process.env, ...connection },
    input: "set role postgres;\n" + sql,
    encoding: "utf8",
    stdio: ["pipe", "pipe", "pipe"],
  });
  const result = JSON.parse(
    output.split(/\r?\n/).find((line) => line.startsWith("{")) ?? "{}",
  );
  if (verify) {
    if (result.accounts || result.jobs || !result.internal_token) {
      throw new Error(
        "No-send verification requires an empty connector and a configured Vault token",
      );
    }
    const response = await fetch(
      "https://" + project +
        ".supabase.co/functions/v1/whatsapp-web-management/maintenance",
      {
        method: "POST",
        headers: {
          Authorization: "Bearer " + result.internal_token,
          "Content-Type": "application/json",
        },
        body: "{}",
        signal: AbortSignal.timeout(20000),
      },
    );
    await response.body?.cancel();
    if (response.status !== 200) {
      throw new Error(
        "Staging maintenance authorization failed: HTTP " + response.status,
      );
    }
    console.log(
      JSON.stringify({
        maintenance_http: response.status,
        accounts: result.accounts,
        jobs: result.jobs,
        messages_sent: 0,
      }),
    );
  } else if (!check) {
    writeFileSync(
      join(receiptDirectory, "availability-rollout.json"),
      JSON.stringify(result, null, 2),
      { mode: 0o600 },
    );
  }
  if (!verify) {
    console.log(
      JSON.stringify({
        organizations: result.organizations,
        enabled: result.enabled,
        default_enabled: result.default_enabled,
        changed: result.receipt?.changes?.length,
      }),
    );
  }
} catch (error) {
  const safe = String(error.stderr ?? "").replaceAll(
    connection.PGPASSWORD,
    "[redacted]",
  ).replace(/postgres(?:ql)?:\/\/\S+/g, "[redacted]");
  console.error(safe.slice(0, 1200));
  throw new Error(
    "Staging availability operation failed; no connection credentials are printed. Inspect the transaction safely before retrying.",
  );
}
