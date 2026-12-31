// Fixed-target operational safety: staging only, no providers or messaging APIs.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
const root = dirname(dirname(fileURLToPath(import.meta.url)));
const cli = join(root, "node_modules/supabase/dist/supabase.js");
const project = "acifbsuxmpdtlhbsvhlj",
  org = "e9e2f0d9-6ee9-437c-bc54-342d2b18b1a4",
  agent = "10310b93-0785-4b24-80a9-a60031f0e3bd",
  owner = "2416bd23-dd17-4d0a-abff-44b76a78d645";
assert.equal(
  JSON.parse(
    readFileSync(join(root, "supabase/.temp/linked-project.json"), "utf8"),
  ).ref,
  project,
  "Wrong linked project",
);
const dir = join(
  process.env.LOCALAPPDATA,
  "Codex",
  "secure-backups",
  "knowledge-reliability",
);
mkdirSync(dir, { recursive: true });
const action = process.argv[2] ?? "audit";
assert(["audit", "backup", "select-demo", "verify", "smoke"].includes(action));
function query(sql) {
  const path = join(dir, "operation.sql");
  writeFileSync(path, sql);
  const raw = execFileSync(process.execPath, [
    cli,
    "db",
    "query",
    "--linked",
    "--file",
    path,
    "--workdir",
    root,
    "-o",
    "json",
  ], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
    maxBuffer: 16 * 1024 * 1024,
  });
  return JSON.parse(raw).rows;
}
function snapshot() {
  return query(`begin read only;
 select jsonb_build_object(
 'organization', (select jsonb_build_object('id',o.id,'name',o.name) from public.organizations o where o.id='${org}'),
 'agent',(select to_jsonb(a) from public.agents a where a.id='${agent}' and a.organization_id='${org}' and a.ai),
 'agent_hashes',(select jsonb_object_agg(a.id,md5(coalesce(a.extra,'{}')::text)) from public.agents a),
 'organization_hashes',(select jsonb_object_agg(o.id,md5(coalesce(o.extra,'{}')::text)) from public.organizations o),
 'routing_hash',(select md5(coalesce(string_agg(to_jsonb(a)::text,'|' order by a.organization_id,a.service,a.address),'')) from public.organizations_addresses a),
 'entries',(select coalesce(jsonb_agg(to_jsonb(e) order by e.id),'[]') from public.knowledge_entries e),
 'revisions',(select coalesce(jsonb_agg(to_jsonb(r) order by r.entry_id,r.version),'[]') from public.knowledge_entry_revisions r),
 'documents',(select coalesce(jsonb_agg(to_jsonb(d) order by d.id),'[]') from public.knowledge_documents d),
 'document_versions',(select coalesce(jsonb_agg(to_jsonb(v) order by v.id),'[]') from public.knowledge_document_versions v),
 'document_answers',(select coalesce(jsonb_agg(to_jsonb(a) order by a.entry_id),'[]') from public.knowledge_document_answers a),
 'function_definitions',(select jsonb_object_agg(p.oid::text,pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('match_knowledge','require_knowledge_admin'))
 ) as snapshot; commit;`)[0].snapshot;
}
const snapshotHash = (s) =>
  JSON.stringify({
    agent_hashes: s.agent_hashes,
    organization_hashes: s.organization_hashes,
    routing_hash: s.routing_hash,
  });
const safe = (s) => ({
  project,
  organization: s.organization?.name,
  agent_mode: s.agent?.extra?.mode,
  live_knowledge_enabled: s.agent?.extra?.knowledge?.enabled,
  entries:
    s.entries.filter((e) => e.organization_id === org && !e.disabled).length,
  documents: s.documents.filter((d) => d.organization_id === org).length,
});
if (action === "smoke") {
  const rows = query(`begin;
do $smoke$ declare s jsonb; begin
 perform set_config('request.jwt.claims','{"sub":"${owner}","role":"authenticated"}',true);
 s:=public.get_knowledge_agent_sources('${org}','${agent}');
 if s->>'mode'<>'selected' or jsonb_array_length(s->'entry_ids')<>15 then raise exception 'Unexpected demo selection'; end if;
 if has_function_privilege('anon','public.get_knowledge_agent_sources(uuid,uuid)','EXECUTE')
  or has_function_privilege('service_role','public.save_knowledge_agent_sources(uuid,uuid,integer,text,uuid[],uuid[])','EXECUTE')
  or has_table_privilege('authenticated','public.knowledge_agent_sources','SELECT') then raise exception 'Unexpected source privileges'; end if;
 perform public.save_knowledge_agent_sources('${org}','${agent}',(s->>'revision')::integer,'selected');
 if exists(select 1 from public.match_knowledge('${org}','shop timings',false,'${agent}')) then raise exception 'Empty selection widened'; end if;
 perform set_config('request.jwt.claims','{"role":"service_role"}',true);
 if exists(select 1 from public.match_knowledge('${org}','shop timings',false,'${agent}')) then raise exception 'Live selection widened'; end if;
 begin
  perform public.match_knowledge('${org}','shop timings',true,'${agent}');
  raise exception 'Live draft access allowed';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims','{"sub":"${owner}","role":"authenticated"}',true);
end; $smoke$;
select jsonb_build_object('source_scope_passed',true,'live_scope_passed',true,
 'privileges_passed',true,'rolled_back',true,
 'review_pairs',(select count(*) from public.list_knowledge_review_page('${org}')),
 'qa_total',(select max(total_count) from public.list_knowledge_sources_page('${org}','${agent}')),
 'agent_name',(select name from public.agents where id='${agent}')) as result;
rollback;`);
  console.log(JSON.stringify({ project, ...rows[0].result }));
} else if (action === "backup") {
  const data = snapshot();
  assert(data.organization && data.agent, "Demo not found");
  const path = join(
    dir,
    `before-${new Date().toISOString().replaceAll(/[:.]/g, "-")}.dpapi`,
  );
  const ps =
    `$ErrorActionPreference='Stop'; Add-Type -AssemblyName System.Security; [Console]::InputEncoding=[System.Text.Encoding]::UTF8; $text=[Console]::In.ReadToEnd(); $bytes=[System.Text.Encoding]::UTF8.GetBytes($text); $encoded=[System.Security.Cryptography.ProtectedData]::Protect($bytes,$null,[System.Security.Cryptography.DataProtectionScope]::CurrentUser); [System.IO.File]::WriteAllBytes('${
      path.replaceAll("'", "''")
    }',$encoded); $check=[System.Security.Cryptography.ProtectedData]::Unprotect([System.IO.File]::ReadAllBytes('${
      path.replaceAll("'", "''")
    }'),$null,[System.Security.Cryptography.DataProtectionScope]::CurrentUser); if([System.Text.Encoding]::UTF8.GetString($check) -cne $text) { throw 'Backup verification failed' }`;
  execFileSync("powershell.exe", ["-NoProfile", "-Command", ps], {
    input: JSON.stringify(data),
    encoding: "utf8",
    stdio: ["pipe", "pipe", "pipe"],
  });
  writeFileSync(
    join(dir, "safety-baseline.json"),
    JSON.stringify({
      project,
      config_hashes: snapshotHash(data),
      knowledge_hash: JSON.stringify([
        data.entries,
        data.revisions,
        data.documents,
        data.document_versions,
        data.document_answers,
      ]),
      backup: path,
    }),
  );
  console.log(JSON.stringify({ ...safe(data), backup: path, verified: true }));
} else if (action === "select-demo") {
  const before = snapshot();
  assert.equal(
    before.agent.extra.mode,
    "inactive",
    "Live demo must remain inactive",
  );
  assert.equal(
    before.agent.extra.knowledge.enabled,
    false,
    "Live knowledge must remain disabled",
  );
  const baseline = JSON.parse(
    readFileSync(join(dir, "safety-baseline.json"), "utf8"),
  );
  assert.equal(baseline.project, project);
  assert.equal(
    baseline.config_hashes,
    snapshotHash(before),
    "Configuration changed since backup; inspect before continuing",
  );
  const facts = JSON.parse(
    readFileSync(join(root, "docs/knowledge/optica-faq-baseline.json"), "utf8"),
  );
  const selected = facts.map((f) =>
    before.entries.find((e) =>
      e.organization_id === org && !e.disabled && e.published_version &&
      (e.source_key === f.key ||
        before.revisions.some((r) =>
          r.entry_id === e.id && r.version === e.published_version &&
          r.question === f.question
        ))
    )
  );
  assert.equal(
    selected.length,
    facts.length,
    "Expected complete existing FAQ set",
  );
  assert(selected.every(Boolean), "Missing published FAQ");
  const selectedIds = selected.map((e) => e.id);
  assert.equal(
    new Set(selectedIds).size,
    facts.length,
    "Ambiguous FAQ mapping",
  );
  const ids = "array[" + selectedIds.map((id) =>
    "'" + id + "'::uuid"
  ).join(",") + "]";
  const selection = query(
    `begin; do $identity$ begin perform set_config('request.jwt.claims','{"sub":"${owner}","role":"authenticated"}',true); end $identity$;
 select public.save_knowledge_agent_sources('${org}','${agent}',(public.get_knowledge_agent_sources('${org}','${agent}')->>'revision')::integer,'selected',${ids},'{}') as selection; commit;`,
  )[0].selection;
  const after = snapshot();
  assert.equal(
    snapshotHash(before),
    snapshotHash(after),
    "Unexpected agent or routing changes",
  );
  assert.equal(
    baseline.knowledge_hash,
    JSON.stringify([
      after.entries,
      after.revisions,
      after.documents,
      after.document_versions,
      after.document_answers,
    ]),
    "FAQ/document data changed",
  );
  console.log(
    JSON.stringify({
      ...safe(after),
      mode: selection.mode,
      selected_faqs: selection.entry_ids.length,
      other_settings_unchanged: true,
    }),
  );
} else if (action === "verify") {
  const data = snapshot(),
    baseline = JSON.parse(
      readFileSync(join(dir, "safety-baseline.json"), "utf8"),
    );
  assert.equal(baseline.config_hashes, snapshotHash(data));
  assert.equal(
    baseline.knowledge_hash,
    JSON.stringify([
      data.entries,
      data.revisions,
      data.documents,
      data.document_versions,
      data.document_answers,
    ]),
  );
  const selection = query(`begin read only;
do $identity$ begin perform set_config('request.jwt.claims','{"sub":"${owner}","role":"authenticated"}',true); end $identity$;
select public.get_knowledge_agent_sources('${org}','${agent}') as selection; commit;`)[
    0
  ].selection;
  assert.equal(selection.mode, "selected");
  assert.equal(selection.entry_ids.length, 15);
  assert.equal(selection.document_ids.length, 0);
  console.log(
    JSON.stringify({
      ...safe(data),
      agent_and_routing_settings_unchanged: true,
      faq_and_document_data_unchanged: true,
      selected_faqs: selection.entry_ids.length,
      selection_revision: selection.revision,
    }),
  );
} else console.log(JSON.stringify(safe(snapshot())));
