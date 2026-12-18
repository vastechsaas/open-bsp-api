import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
const files = readdirSync("supabase/migrations").filter((x) =>
  x.endsWith("_trello106_organization_feature_controls.sql")
);
if (files.length !== 1) {
  throw Error("Expected one freshly generated feature migration");
}
const file = files[0], version = file.split("_")[0];
const check = spawnSync("docker", [
  "exec",
  "supabase_db_open-bsp-api",
  "psql",
  "-U",
  "postgres",
  "-Atc",
  `select count(*) from supabase_migrations.schema_migrations where version='${version}';`,
], { encoding: "utf8" });
if (check.status !== 0 || check.stdout.trim() !== "0") {
  throw Error("Refusing to edit an applied migration");
}
let sql = readFileSync("supabase/migrations/" + file, "utf8");
if (sql.includes("-- Trello 106 explicit ACLs and data backfill")) {
  throw Error("Already finalized");
}
// Known db-diff noise only; do not alter any generated function/table/policy DDL.
sql = sql.split(/\r?\n/).filter((line) =>
  !(/^revoke .+ on table /.test(line) &&
    !line.includes("ai_message_authorizations"))
).join("\n").replace(/\n{4,}/g, "\n\n");
const source = readFileSync(
  "supabase/schemas/04_functions_post_tables/04-36_feature_controls.sql",
  "utf8",
);
const acl = source.slice(
  source.lastIndexOf(
    "revoke all on function public.organization_feature_enabled",
  ),
);
if (!acl.includes("grant execute")) throw Error("Schema-source ACLs missing");
sql +=
  `\n-- Trello 106 explicit ACLs and data backfill (diff generators omit these).\n
revoke all on public.ai_message_authorizations from public,anon,authenticated;
grant all on public.ai_message_authorizations to service_role;
${acl}
-- Preserve existing organization access; future organization default stays off.
insert into public.integration_catalogue(id,name,default_enabled) values('ai','AI module',false) on conflict do nothing;
insert into public.organization_integration_settings(organization_id) select id from public.organizations on conflict do nothing;
insert into public.organization_integration_availability(organization_id,integration_id,enabled) select id,'ai',true from public.organizations on conflict do nothing;
`;
writeFileSync("supabase/migrations/" + file, sql);
console.log(
  "Finalized unapplied generated migration with schema-source ACLs and existing-organization backfill: " +
    file,
);
