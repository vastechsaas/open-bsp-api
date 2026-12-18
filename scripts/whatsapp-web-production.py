"""Oracle QR rollout: private backup and network-isolated schema validation.
Never run test fixtures against the live database. No credentials are printed.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import time

ROOT = Path("/home/ubuntu/wababase/backups/whatsapp-web-production-20261218")
RELEASE = Path("/home/ubuntu/wababase/local/whatsapp-web-production-20261218")
CLONE = "openbsp-qr-production-validation-20261218"
MIGRATIONS = [
 "20261129221946_whatsapp_web_direct_chats.sql",
 "20261129225122_whatsapp_web_pairing_actor_retention.sql",
 "20261203195423_whatsapp_web_sender_direction.sql",
 "20261208201502_whatsapp_web_chatbots.sql",
]
def run(args, **kwargs):
 return subprocess.run(args, check=True, **kwargs)
def sql(container, query):
 return subprocess.check_output(["docker","exec",container,"psql","-U","postgres","-d","postgres","-Atc",query],text=True).strip()
def psql_file(container, file, stop=True):
 if container != CLONE:
  raise RuntimeError("Fixtures and restore are limited to the named isolated clone")
 with file.open("rb") as source:
  result=subprocess.run(["docker","exec","-i",container,"psql","-X","-U",("supabase_admin" if file.name=="roles.clone.sql" else "postgres"),"-d","postgres","-v","ON_ERROR_STOP="+("1" if stop else "0")],stdin=source,capture_output=True)
 (ROOT/(file.name+".log")).write_bytes(result.stdout+result.stderr)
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
  env=ROOT/"clone.env"
  env.write_text("POSTGRES_PASSWORD="+password+"\nPOSTGRES_DB=postgres\n")
  env.chmod(0o600)
  run(["docker","run","-d","--name",CLONE,"--network","none","--memory","1536m","--cpus","1","--env-file",str(env),"--tmpfs","/var/lib/postgresql/data:rw,size=768m",image],stdout=subprocess.DEVNULL)
 for _ in range(45):
  if subprocess.run(["docker","exec",CLONE,"pg_isready","-U","postgres"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0:break
  time.sleep(1)
 else:raise RuntimeError("Clone not ready")
 marker=ROOT/"clone-schema-ready"
 current_id=subprocess.check_output(["docker","inspect","--format","{{.Id}}",CLONE],text=True).strip()
 if not marker.exists() or marker.read_text()!=current_id:
  psql_file(CLONE,ROOT/"roles.clone.sql",False)
  run(["docker","exec",CLONE,"psql","-U","supabase_admin","-d","postgres","-c","alter role postgres superuser;"],stdout=subprocess.DEVNULL)
  sql(CLONE,"do $$ declare r record; begin for r in select evtname from pg_event_trigger e where not exists(select 1 from pg_depend d where d.classid='pg_event_trigger'::regclass and d.objid=e.oid and d.deptype='e') loop execute format('drop event trigger %I',r.evtname); end loop; end $$;")
  # The image initializes permissive defaults. pg_dump emits positive ACLs,
  # not revokes for those image defaults; clear them only in the disposable clone.
  sql(CLONE,"do $$ declare r record; begin for r in select defaclrole::regrole::text owner,defaclnamespace::regnamespace::text ns,defaclobjtype kind from pg_default_acl where defaclnamespace<>0 loop execute format('alter default privileges for role %I in schema %I revoke all on %s from public,anon,authenticated,service_role,postgres',r.owner,r.ns,case r.kind when 'r' then 'tables' when 'S' then 'sequences' when 'f' then 'functions' when 'T' then 'types' when 'n' then 'schemas' end); end loop; end $$;")
  psql_file(CLONE,ROOT/"schema.clone.sql")
  run(["docker","exec",CLONE,"psql","-U","supabase_admin","-d","postgres","-c","alter role postgres nosuperuser; create extension if not exists pgtap with schema extensions;"],stdout=subprocess.DEVNULL)
  psql_file(CLONE,ROOT/"catalogue.clone.sql")
  marker.write_text(current_id)
 if sql(CLONE,"select to_regclass('public.whatsapp_web_accounts') is null;")=="t":
  for name in MIGRATIONS:psql_file(CLONE,RELEASE/"migrations"/name)
 psql_file(CLONE,RELEASE/"whatsapp-web-production-acl.sql")
 # Only dummy fixture configuration exists in this no-network clone.
 sql(CLONE,"select vault.create_secret('https://example.invalid/functions/v1','edge_functions_url') where not exists(select 1 from vault.secrets where name='edge_functions_url'); select vault.create_secret('validation-only-token','edge_functions_token') where not exists(select 1 from vault.secrets where name='edge_functions_token');")
 results=[]
 failures=[]
 for test in sorted((RELEASE/"tests").glob("*.sql")):
  try: psql_file(CLONE,test)
  except RuntimeError:
   failures.append(test.name);print("FAIL "+test.name);continue
  log=(ROOT/(test.name+".log")).read_text(errors="replace")
  if any(line.startswith("not ok ") or line.lstrip().startswith("not ok ") for line in log.splitlines()):
   failures.append(test.name);print("FAIL "+test.name);continue
  results.append(test.name)
  print("PASS "+test.name)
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
if __name__=="__main__":
 os.umask(0o077)
 p=argparse.ArgumentParser();p.add_argument("mode",choices=["backup","validate"]);args=p.parse_args()
 (backup if args.mode=="backup" else validate)()
