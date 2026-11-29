// Narrow only a newly generated, unapplied WhatsApp Web migration. Declarative
// sources remain authoritative; never run this against an applied migration.
import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
const file = process.argv[2];
if (
  !/^supabase\/migrations\/\d+_whatsapp_web_direct_chats\.sql$/.test(file ?? "")
) throw new Error("Expected the new generated WhatsApp Web migration");
function statements(sql) {
  const result = [];
  let start = 0;
  for (let i = 0; i < sql.length; i++) {
    if (sql.slice(i, i + 2) === "--") {
      const end = sql.indexOf("\n", i);
      i = end < 0 ? sql.length : end;
      continue;
    }
    if (sql.slice(i, i + 2) === "/*") {
      const end = sql.indexOf("*/", i + 2);
      if (end < 0) throw new Error("Unclosed comment");
      i = end + 1;
      continue;
    }
    if (sql[i] === "'" || sql[i] === '"') {
      const quote = sql[i];
      for (i++; i < sql.length; i++) {
        if (sql[i] === quote) {
          if (sql[i + 1] === quote) i++;
          else break;
        }
      }
      continue;
    }
    const dollar = sql.slice(i).match(/^\$(?:[a-zA-Z_][a-zA-Z0-9_]*)?\$/)?.[0];
    if (dollar) {
      const end = sql.indexOf(dollar, i + dollar.length);
      if (end < 0) throw new Error("Unclosed function");
      i = end + dollar.length - 1;
      continue;
    }
    if (sql[i] === ";") {
      result.push(sql.slice(start, i + 1).trim());
      start = i + 1;
    }
  }
  if (sql.slice(start).trim()) throw new Error("Incomplete statement");
  return result;
}
const generated = statements(readFileSync(resolve(file), "utf8"));
const kept = generated.filter((sql) => {
  if (/^revoke .* on table /i.test(sql) && !sql.includes('"whatsapp_web_')) {
    return false;
  }
  if (
    /^alter type "public"\."service" rename/i.test(sql) ||
    /^create type "public"\."service" as enum/i.test(sql) ||
    /^drop type "public"\."service__old_version_to_be_dropped"/i.test(sql)
  ) return false;
  if (
    /^alter table "public"\."[^"]+" alter column (?:"service"|service) /i.test(
      sql,
    )
  ) return false;
  if (
    /whatsapp_web_/.test(sql) ||
    /^(?:drop trigger if exists|CREATE TRIGGER) "?(handle_incoming_message_to_agent|handle_mark_as_read_to_dispatcher|handle_message_to_media_preprocessor)\b/i
      .test(sql) ||
    /^set check_function_bodies/i.test(sql) ||
    /^CREATE OR REPLACE FUNCTION public.get_platform_integration_availability/i
      .test(sql)
  ) return true;
  throw new Error("Unexpected generated statement: " + sql.slice(0, 120));
});
if (
  !kept.some((sql) => /FUNCTION public.cancel_whatsapp_web_pairing/.test(sql))
) throw new Error("Regenerate after adding the cancellation fence");
const grants = [
  "supabase/schemas/03_models/03-58_whatsapp_web.sql",
  "supabase/schemas/04_functions_post_tables/04-58_whatsapp_web.sql",
].flatMap((path) =>
  statements(readFileSync(path, "utf8")).filter((sql) =>
    /^(revoke|grant)\b/i.test(sql)
  )
);
const prefix =
  "-- Generated schema diff; use append-only enum addition and omit known unrelated ACL revoke noise.\nalter type public.service add value if not exists 'whatsapp-web' before 'local';\n\n";
const seed =
  "insert into public.integration_catalogue(id,name,default_enabled) values ('whatsapp_web','WhatsApp Web',false) on conflict(id) do nothing;";
writeFileSync(
  file,
  prefix +
    [
      ...kept,
      ...grants,
      seed,
      readFileSync("supabase/schemas/07_cron/07-05_whatsapp_web.sql", "utf8"),
    ].join("\n\n") + "\n",
);
console.log(
  `Kept ${kept.length} generated statements and explicit worker-only grants in ${file}`,
);
