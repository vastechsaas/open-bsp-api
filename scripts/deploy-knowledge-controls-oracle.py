"""Scoped Oracle rollout. Fixtures run only in the separate no-network clone."""
import argparse, hashlib, json, os, shutil, subprocess, tarfile, time
from pathlib import Path
APP=Path("/home/ubuntu/wababase")
ROOT=APP/"backups/knowledge-controls-production-20261220"
RELEASE=APP/"local/knowledge-controls-production-20261220"
MIGRATIONS=["20261217095550_knowledge_ai.sql","20261217190847_knowledge_documents.sql","20261218192649_trello106_organization_feature_controls.sql","20261218193845_trello106_document_storage_guard.sql","20261218194621_trello106_failed_output_gate.sql"]
def sql(query):
 return subprocess.check_output(["docker","exec","supabase-db","psql","-X","-U","postgres","-d","postgres","-Atc",query],text=True).strip()
def execute(query,label):
 result=subprocess.run(["docker","exec","-i","supabase-db","psql","-X","-U","postgres","-d","postgres","-v","ON_ERROR_STOP=1"],input=query.encode(),capture_output=True)
 (ROOT/(label+".log")).write_bytes(result.stdout+result.stderr)
 if result.returncode:raise RuntimeError(label+" failed; inspect protected log")
def state():
 return json.loads(sql("""select json_build_object(
 'organizations',(select json_agg(json_build_object('id',id,'hash',md5(extra::text)) order by id) from public.organizations),
 'availability',(select json_agg(t order by organization_id,integration_id) from public.organization_integration_availability t),
 'settings',(select json_agg(t order by organization_id) from public.organization_integration_settings t),
 'agents',(select json_agg(json_build_object('id',id,'hash',md5(extra::text)) order by id) from public.agents),
 'bindings',(select json_agg(md5(to_jsonb(t)::text) order by organization_id,organization_address) from public.chatbot_node_bridges t),
 'sessions',(select json_agg(md5(to_jsonb(t)::text) order by organization_id,address) from public.whatsapp_web_accounts t));"""))
def inventory():
 assert (ROOT/"backup-complete.json").exists()
 before=state()
 if not (ROOT/"state-before.json").exists(): (ROOT/"state-before.json").write_text(json.dumps(before))
 manifest=json.loads((RELEASE/"edge-manifest.json").read_text())
 drift=[]
 for item in manifest:
  rel=item["path"].removeprefix("supabase/functions/")
  live=APP/"volumes/functions"/rel
  if live.exists():
   current=hashlib.sha256(live.read_bytes().replace(b"\r\n",b"\n")).hexdigest()
   if current not in [item["base"],item["current"],item.get("reviewed_live")] and rel!="_shared/db_types.ts":drift.append(rel)
 if drift:raise RuntimeError("Unreviewed live source drift: "+", ".join(drift))
 print("Source baseline verified; existing configuration fingerprints saved")
def migrate():
 validation=json.loads((ROOT/"validation.json").read_text())
 assert validation.get("new_failures")==[]
 assert all(validation.get("baseline_comparison",{}).values())
 assert all(n in validation["tests"] for n in ["knowledge_ai.sql","knowledge_documents.sql","organization_feature_controls.sql","chatbot_flows.sql"])
 if (ROOT/"migration-applied.json").exists():print("Migration evidence already exists; not replayed");return
 assert sql("select to_regclass('public.knowledge_entries') is null")=="t"
 with (ROOT/("immediate-predeploy-"+str(time.time_ns())+".dump")).open("xb") as out:
  subprocess.run(["docker","exec","supabase-db","pg_dump","-U","postgres","-d","postgres","-Fc"],stdout=out,check=True)
 execute("begin;\n"+"\n".join((RELEASE/"migrations"/n).read_text() for n in MIGRATIONS)+"\n"+(RELEASE/"knowledge-controls-production-acl.sql").read_text()+"\nselect cron.alter_job(jobid,active:=false) from cron.job where jobname='knowledge-documents-every-minute';\ncommit;","knowledge-schema")
 (ROOT/"migration-applied.json").write_text(json.dumps({n:hashlib.sha256((RELEASE/"migrations"/n).read_bytes()).hexdigest() for n in MIGRATIONS}))
 print("Five reviewed additive migrations applied; document scheduling held until functions are ready")
def functions():
 assert (ROOT/"migration-applied.json").exists()
 inventory()
 manifest=json.loads((RELEASE/"edge-manifest.json").read_text())
 destination=APP/"volumes/functions"
 if not (ROOT/"functions-before.tar.gz").exists():
  with tarfile.open(ROOT/"functions-before.tar.gz","x:gz") as archive:
   for item in manifest:
    rel=item["path"].removeprefix("supabase/functions/")
    if (destination/rel).exists():archive.add(destination/rel,arcname=rel)
   archive.add(destination/"main",arcname="main")
  shutil.copy2(APP/".env.openbsp",ROOT/"env.openbsp-before")
  (ROOT/"edge-before-inspect.json").write_bytes(subprocess.check_output(["docker","inspect","supabase-edge-functions"]))
 for item in manifest:
  rel=item["path"].removeprefix("supabase/functions/")
  live=destination/rel; source=RELEASE/"edge"/item["path"]
  assert hashlib.sha256(source.read_bytes().replace(b"\r\n",b"\n")).hexdigest()==item["current"]
  live.parent.mkdir(parents=True,exist_ok=True);tmp=live.with_suffix(live.suffix+".knowledge-release");shutil.copyfile(source,tmp);tmp.chmod(0o644);tmp.replace(live)
 router=destination/"main/index.ts"
 content=router.read_text()
 old="const importMapPath = `/home/deno/functions/deno.jsonc`"
 new="const importMapPath = service_name === 'knowledge-documents' ? `/home/deno/functions/knowledge-documents/deno.json` : `/home/deno/functions/deno.jsonc`"
 assert content.count(old)==1 or content.count(new)==1
 router.write_text(content.replace(old,new))
 env=APP/".env.openbsp";lines=env.read_text().splitlines()
 # Live knowledge remains owner-opt-in per active agent. Never activate saved latent bindings.
 assert sql("select count(*) from public.agents where ai and extra#>>'{knowledge,enabled}'='true'")=="0"
 updates={"KNOWLEDGE_DOCUMENTS_PUBLIC_URL":"https://socialbase.socialconnect.vastech.biz","KNOWLEDGE_AI_LIVE":"true"}
 env.write_text("\n".join(x for x in lines if x.split("=",1)[0] not in updates)+"\n"+"\n".join(k+"="+v for k,v in updates.items())+"\n");env.chmod(0o600)
 result=subprocess.run(["docker","compose","-f",str(APP/"docker-compose.yml"),"up","-d","--no-deps","--force-recreate","functions"],cwd=APP,capture_output=True)
 (ROOT/"edge-recreate.log").write_bytes(result.stdout+result.stderr)
 if result.returncode:raise RuntimeError("Edge recreation failed; inspect protected log")
 print("Scoped functions installed; existing router/auth/storage behavior retained")
def verify():
 with (ROOT/"live.dump").open("rb") as source:
  archive=subprocess.run(["docker","exec","-i","supabase-db","pg_restore","--list"],stdin=source,capture_output=True,check=True)
 assert len(archive.stdout)>1000
 (ROOT/"dump-archive-list.log").write_bytes(archive.stdout)
 before=json.loads((ROOT/"state-before.json").read_text());after=state()
 for key in ["organizations","agents","bindings","sessions"]:
  if before[key]!=after[key]:raise RuntimeError("Unexpected configuration change: "+key)
 old={(x["organization_id"],x["integration_id"]):x for x in before["availability"] or []}
 new={(x["organization_id"],x["integration_id"]):x for x in after["availability"] or []}
 if any(new.get(k)!=v for k,v in old.items()):raise RuntimeError("Existing availability changed")
 old_settings={x["organization_id"]:x for x in before["settings"] or []}
 new_settings={x["organization_id"]:x for x in after["settings"] or []}
 if any(new_settings.get(k)!=v for k,v in old_settings.items()):raise RuntimeError("Existing control revisions changed")
 assert sql("select count(*) from public.knowledge_document_jobs")=="0"
 execute("select cron.alter_job(jobid,active:=true) from cron.job where jobname='knowledge-documents-every-minute';","enable-document-schedule")
 (ROOT/"state-after.json").write_text(json.dumps(after))
 print("Preserved all organization settings, agents, bindings and linked sessions; document queue empty")
if __name__=="__main__":
 os.umask(0o077);assert os.geteuid()==0
 parser=argparse.ArgumentParser();parser.add_argument("phase",choices=["inventory","migrate","functions","verify"]);args=parser.parse_args()
 globals()[args.phase]()
