"""Oracle QR rollout: private backup and network-isolated schema validation.
Never run test fixtures against the live database. No credentials are printed.
"""
import argparse
import hashlib
import json
import os
import re
from pathlib import Path
import secrets
import subprocess
import time

ROOT = Path("/home/ubuntu/wababase/backups/knowledge-controls-production-20261220")
RELEASE = Path("/home/ubuntu/wababase/local/knowledge-controls-production-20261220")
CLONE = "openbsp-knowledge-production-validation-20261220"
BASELINE = False
MIGRATIONS = ["20261217095550_knowledge_ai.sql","20261217190847_knowledge_documents.sql","20261218192649_trello106_organization_feature_controls.sql","20261218193845_trello106_document_storage_guard.sql","20261218194621_trello106_failed_output_gate.sql"]
def run(args, **kwargs):
 return subprocess.run(args, check=True, **kwargs)
def sql(container, query):
 return subprocess.check_output(["docker","exec",container,"psql","-U","postgres","-d","postgres","-Atc",query],text=True).strip()
def psql_file(container, file, stop=True):
 if container != CLONE:
  raise RuntimeError("Fixtures and restore are limited to the named isolated clone")
 with file.open("rb") as source:
  result=subprocess.run(["docker","exec","-i",container,"psql","-X","-U",("supabase_admin" if file.name=="roles.clone.sql" else "postgres"),"-d","postgres","-v","ON_ERROR_STOP="+("1" if stop else "0")],stdin=source,capture_output=True)
 (ROOT/(("baseline-" if BASELINE else "")+file.name+".log")).write_bytes(result.stdout+result.stderr)
 if result.returncode: raise RuntimeError("Clone SQL failed: "+file.name+"; inspect private log")
def backup():
 if os.geteuid()!=0: raise RuntimeError("Run as root")
 ROOT.mkdir(mode=0o700,parents=True,exist_ok=True)
 ROOT.chmod(0o700)
 if (ROOT/"backup-complete.json").exists():
  print("Existing immutable backup retained");return
 for name,flags in [
  ("live.dump",["pg_dump","-U","postgres","-d","postgres","-Fc"]),
  ("schema.clone.sql",["pg_dump","-U","postgres","-d","postgres","--schema-only","--clean","--if-exists","--no-owner"]),
  ("roles.clone.sql",["pg_dumpall","-U","postgres","--roles-only","--no-role-passwords"]),
  ("catalogue.clone.sql",["pg_dump","-U","postgres","-d","postgres","--data-only","--column-inserts","--table=public.integration_catalogue","--table=billing.products","--table=billing.tiers","--table=billing.tiers_products","--table=billing.plans","--table=billing.plans_products","--table=billing.costs"]),
 ]:
  target=ROOT/name
  if target.exists(): raise RuntimeError("Incomplete backup exists; do not overwrite")
  with target.open("xb") as stream:
   target.chmod(0o600)
   run(["docker","exec","supabase-db",*flags],stdout=stream)
  print("Private backup saved: "+name)
 info={"host":"92.5.160.129","source_container":"supabase-db","files":{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in ROOT.iterdir() if p.is_file()}}
 (ROOT/"backup-complete.json").write_text(json.dumps(info,indent=2))
 for p in ROOT.iterdir():p.chmod(0o600)
 print("Backup manifest complete")
def validate():
 if not (ROOT/"backup-complete.json").is_file():raise RuntimeError("Backup required")
 image=json.loads(subprocess.check_output(["docker","inspect","supabase-db"],text=True))[0]["Image"]
 present=subprocess.run(["docker","inspect",CLONE],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0
 if not present:
  password=secrets.token_hex(32)
  env=ROOT/("baseline-clone.env" if BASELINE else "clone.env")
  env.write_text("POSTGRES_PASSWORD="+password+"\nPOSTGRES_DB=postgres\n")
  env.chmod(0o600)
  run(["docker","run","-d","--name",CLONE,"--network","none","--memory","1536m","--cpus","1","--env-file",str(env),"--tmpfs","/var/lib/postgresql/data:rw,size=768m",image],stdout=subprocess.DEVNULL)
 elif subprocess.check_output(["docker","inspect","--format","{{.State.Running}}",CLONE],text=True).strip()!="true":
  run(["docker","start",CLONE],stdout=subprocess.DEVNULL)
 for _ in range(90):
  # pg_isready also succeeds during the image's temporary bootstrap server.
  # Restore only after the real PID 1 postgres process owns the instance.
  if subprocess.run(["docker","exec",CLONE,"pg_isready","-U","postgres"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0 and subprocess.check_output(["docker","exec",CLONE,"cat","/proc/1/comm"],text=True).strip() in ("postgres",".postgres-wrapp"):break
  time.sleep(1)
 else:raise RuntimeError("Clone not ready")
 marker=ROOT/("baseline-clone-schema-ready" if BASELINE else "clone-schema-ready")
 current_id=subprocess.check_output(["docker","inspect","--format","{{.Id}}",CLONE],text=True).strip()
 if not marker.exists() or marker.read_text()!=current_id or sql(CLONE,"select to_regclass('public.organizations') is not null;")!="t":
  psql_file(CLONE,ROOT/"roles.clone.sql",False)
  run(["docker","exec",CLONE,"psql","-U","supabase_admin","-d","postgres","-c","alter role postgres superuser;"],stdout=subprocess.DEVNULL)
  sql(CLONE,"do $$ declare r record; begin for r in select evtname from pg_event_trigger e loop begin execute format('drop event trigger %I',r.evtname); exception when dependent_objects_still_exist then null; end; end loop; end $$;")
  # The image initializes permissive defaults. pg_dump emits positive ACLs,
  # not revokes for those image defaults; clear them only in the disposable clone.
  sql(CLONE,"do $$ declare r record; begin for r in select defaclrole::regrole::text owner,defaclnamespace::regnamespace::text ns,defaclobjtype kind from pg_default_acl where defaclnamespace<>0 loop execute format('alter default privileges for role %I in schema %I revoke all on %s from public,anon,authenticated,service_role,postgres',r.owner,r.ns,case r.kind when 'r' then 'tables' when 'S' then 'sequences' when 'f' then 'functions' when 'T' then 'types' when 'n' then 'schemas' end); end loop; end $$;")
  psql_file(CLONE,ROOT/"schema.clone.sql")
  run(["docker","exec",CLONE,"psql","-U","supabase_admin","-d","postgres","-c","alter role postgres nosuperuser; create extension if not exists pgtap with schema extensions;"],stdout=subprocess.DEVNULL)
  psql_file(CLONE,ROOT/"catalogue.clone.sql")
  marker.write_text(current_id)
 if not BASELINE and sql(CLONE,"select to_regclass('public.ai_message_authorizations') is null;")=="t":
  for name in MIGRATIONS:psql_file(CLONE,RELEASE/"migrations"/name)
 if not BASELINE: psql_file(CLONE,RELEASE/"knowledge-controls-production-acl.sql")
 # Only dummy fixture configuration exists in this no-network clone.
 sql(CLONE,"select vault.create_secret('https://example.invalid/functions/v1','edge_functions_url') where not exists(select 1 from vault.secrets where name='edge_functions_url'); select vault.create_secret('validation-only-token','edge_functions_token') where not exists(select 1 from vault.secrets where name='edge_functions_token');")
 results=[]
 failures=[]
 for test in sorted((RELEASE/("baseline-tests" if BASELINE else "tests")).glob("*.sql")):
  try: psql_file(CLONE,test)
  except RuntimeError:
   failures.append(test.name);print("FAIL "+test.name);continue
  log=(ROOT/(("baseline-" if BASELINE else "")+test.name+".log")).read_text(errors="replace")
  if any(line.startswith("not ok ") or line.lstrip().startswith("not ok ") for line in log.splitlines()):
   failures.append(test.name);print("FAIL "+test.name);continue
  results.append(test.name)
  print("PASS "+test.name)
 if BASELINE:
  (ROOT/"baseline-validation.json").write_text(json.dumps({"tests":results,"failures":failures,"network":"none","customer_data":False},indent=2))
  print("Baseline validation recorded; no feature schema applied")
  return
 clone_password=dict(x.split("=",1) for x in (ROOT/"clone.env").read_text().splitlines())["POSTGRES_PASSWORD"]
 meta=ROOT/"typegen.env"
 meta.write_text("PG_META_DB_URL=postgresql://postgres:"+clone_password+"@127.0.0.1:5432/postgres?sslmode=disable\nPG_META_GENERATE_TYPES=typescript\nPG_META_GENERATE_TYPES_INCLUDED_SCHEMAS=billing,public,storage\nPG_META_GENERATE_TYPES_DETECT_ONE_TO_ONE_RELATIONSHIPS=true\n")
 meta.chmod(0o600)
 with (ROOT/"db_types.ts").open("wb") as out:
  run(["docker","run","--rm","--network","container:"+CLONE,"--memory","768m","--cpus","1","--env-file",str(meta),"supabase/postgres-meta:v0.100.0"],stdout=out)
 generated=(ROOT/"db_types.ts").read_text()
 if "export type Database" not in generated or any("  "+s+":" not in generated for s in ["billing","public","storage"]):raise RuntimeError("Invalid generated types")
 (ROOT/"validation.json").write_text(json.dumps({"tests":results,"failures":failures,"migrations":MIGRATIONS,"network":"none","customer_data":False,"types_sha256":hashlib.sha256(generated.encode()).hexdigest()},indent=2))
 print("Isolated validation and generated types complete")
 if failures: raise RuntimeError("Validation failures: "+", ".join(failures))

def recheck():
 results=json.loads((ROOT/"validation.json").read_text())
 for name in ["chatbot_flows.sql","knowledge_ai.sql","knowledge_documents.sql","organization_feature_controls.sql","integration_availability.sql"]:
  try:
   psql_file(CLONE,RELEASE/"tests"/name)
   log=(ROOT/(name+".log")).read_text(errors="replace")
   passed=not any(line.lstrip().startswith("not ok ") for line in log.splitlines())
  except RuntimeError: passed=False
  results["tests"]=[n for n in results["tests"] if n!=name]
  results["failures"]=[n for n in results["failures"] if n!=name]
  results["tests" if passed else "failures"].append(name)
  print(("PASS " if passed else "BASELINE CHECK ")+name)
 baseline=json.loads((ROOT/"baseline-validation.json").read_text())
 def problems(path):
  lines=path.read_text(errors="replace").splitlines()
  return sorted(re.sub(r'^not ok \d+ - ', '',line.strip().rstrip('+').strip()) for line in lines
    if line.lstrip().startswith('not ok ') or line.startswith('ERROR:'))
 unexpected=[]
 comparisons={}
 for name in results["failures"]:
  old=ROOT/("baseline-"+name+".log")
  same=name in baseline["failures"] and old.exists() and problems(old)==problems(ROOT/(name+".log"))
  comparisons[name]=same
  if not same:unexpected.append(name)
 results["new_failures"]=unexpected
 results["baseline_comparison"]=comparisons
 (ROOT/"validation.json").write_text(json.dumps(results,indent=2))
 print("Unchanged baseline failures: "+str(len(comparisons))+"; new failures: "+str(len(unexpected)))
 if unexpected:raise RuntimeError("New regression: "+", ".join(unexpected))

def tunnel():
 # Separate empty SQL-tool fixture: no production data or credentials. The
 # internal network has no external route and no port is published on the host.
 network="openbsp-knowledge-validation-20261220"
 fixture="openbsp-sql-tool-validation-20261220"
 image=json.loads(subprocess.check_output(["docker","inspect",CLONE],text=True))[0]["Image"]
 if subprocess.run(["docker","inspect",fixture],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode!=0:
  run(["docker","run","-d","--name",fixture,"--network",network,"--memory","768m","--cpus","0.5","-e","POSTGRES_PASSWORD=postgres","--tmpfs","/var/lib/postgresql/data:rw,size=512m",image],stdout=subprocess.DEVNULL)
 for _ in range(90):
  if subprocess.run(["docker","exec",fixture,"pg_isready","-U","postgres"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0 and subprocess.check_output(["docker","exec",fixture,"cat","/proc/1/comm"],text=True).strip() in ("postgres",".postgres-wrapp"):break
  time.sleep(1)
 else:raise RuntimeError("SQL tool fixture not ready")
 sql(fixture,"create table if not exists public.agents(id uuid,name text);")
 info=json.loads(subprocess.check_output(["docker","inspect",fixture],text=True))[0]
 print(info["NetworkSettings"]["Networks"][network]["IPAddress"])
if __name__=="__main__":
 os.umask(0o077)
 p=argparse.ArgumentParser();p.add_argument("mode",choices=["backup","validate","baseline","recheck","tunnel"]);args=p.parse_args()
 if args.mode=="baseline":
  BASELINE=True
  CLONE+="-baseline"
 (backup if args.mode=="backup" else recheck if args.mode=="recheck" else tunnel if args.mode=="tunnel" else validate)()
