"""Reviewed, one-time Oracle QR rollout. Run as root; never print secrets.

Usage: deploy-whatsapp-web-oracle.py migrate|functions|enable
Requires the protected release, backup and source-hash manifest prepared by the operator.
"""
from pathlib import Path
import hashlib
import json
import os
import shutil
import subprocess
import tarfile

APP = Path('/home/ubuntu/wababase')
ROOT = APP / 'backups/whatsapp-web-production-20261218'
RELEASE = APP / 'local/whatsapp-web-production-20261218'
MIGRATIONS = [
    '20261129221946_whatsapp_web_direct_chats.sql',
    '20261129225122_whatsapp_web_pairing_actor_retention.sql',
    '20261203195423_whatsapp_web_sender_direction.sql',
    '20261208201502_whatsapp_web_chatbots.sql',
]

def query(sql):
    return subprocess.check_output(['docker', 'exec', 'supabase-db', 'psql', '-X', '-U', 'postgres', '-d', 'postgres', '-Atc', sql], text=True).strip()

def execute(sql, name):
    result = subprocess.run(['docker', 'exec', '-i', 'supabase-db', 'psql', '-X', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'], input=sql.encode(), capture_output=True)
    (ROOT / (name + '.log')).write_bytes(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Deployment SQL failed; inspect private ' + name + '.log')

def migrate():
    if (ROOT / 'migration-applied.json').exists():
        print('Recorded QR migrations retained; no replay')
        return
    if query("select to_regclass('public.whatsapp_web_accounts') is null") != 't':
        raise RuntimeError('Unexpected QR schema: reconcile instead of replaying')
    with (ROOT / 'immediate-predeploy.dump').open('xb') as out:
        subprocess.run(['docker', 'exec', 'supabase-db', 'pg_dump', '-U', 'postgres', '-d', 'postgres', '-Fc'], stdout=out, check=True)
    files = {name: (RELEASE / 'migrations' / name).read_text() for name in MIGRATIONS}
    # Commit the append-only enum before any SQL references its new label.
    first = files[MIGRATIONS[0]]
    enum = "alter type public.service add value if not exists 'whatsapp-web' before 'local';"
    assert first.count(enum) == 1
    execute(enum, 'enum-addition')
    files[MIGRATIONS[0]] = first.replace(enum, '')
    # Keep functions/tables/ACLs transactional. Availability remains disabled.
    execute('begin;\n' + '\n'.join(files.values()) + '\n' + (RELEASE / 'whatsapp-web-production-acl.sql').read_text() + '\ncommit;', 'qr-schema')
    (ROOT / 'migration-applied.json').write_text(json.dumps({
        'host': '92.5.160.129', 'database': 'supabase-db/postgres',
        'migrations': {n: hashlib.sha256((RELEASE / 'migrations' / n).read_bytes()).hexdigest() for n in MIGRATIONS},
        'source_acl_reapplied': True,
    }, indent=2))
    print('Four reviewed QR migrations applied with private table ACLs')

def functions():
    assert (ROOT / 'migration-applied.json').exists()
    manifest = json.loads((RELEASE / 'edge-manifest.json').read_text())
    destination = APP / 'volumes/functions'
    for item in manifest:
        relative = item['path'].removeprefix('supabase/functions/')
        live = destination / relative
        source = RELEASE / 'edge/supabase/functions' / relative
        assert source.is_file() and '..' not in Path(relative).parts
        normalized = lambda p: hashlib.sha256(p.read_bytes().replace(b'\r\n', b'\n')).hexdigest()
        assert normalized(source) == item['current']
        if live.exists() and normalized(live) not in [item['base'], item['current']] and relative != '_shared/db_types.ts':
            raise RuntimeError('Unreviewed Oracle source drift: ' + relative)
    backup = ROOT / 'functions-before.tar.gz'
    if not backup.exists():
        with tarfile.open(backup, 'x:gz') as archive:
            for item in manifest:
                relative = item['path'].removeprefix('supabase/functions/')
                live = destination / relative
                if live.exists(): archive.add(live, arcname=relative)
        shutil.copy2(APP / '.env.openbsp', ROOT / 'env.openbsp-before')
        (ROOT / 'edge-before-inspect.json').write_bytes(subprocess.check_output(['docker', 'inspect', 'supabase-edge-functions']))
    token_file = Path('/opt/openbsp/whatsapp-web-production/runtime.env')
    token = dict(line.split('=', 1) for line in token_file.read_text().splitlines() if '=' in line)['BRIDGE_TOKEN']
    assert len(token) == 64
    env = APP / '.env.openbsp'
    updates = {
        'WHATSAPP_WEB_URL': 'https://socialbase.socialconnect.vastech.biz/whatsapp-web-production',
        'WHATSAPP_WEB_RECEIVER_URL': 'https://socialbase.socialconnect.vastech.biz/functions/v1/whatsapp-web-webhook/session',
        'WHATSAPP_WEB_TOKEN': token,
        # Per-account chatbot enrollment remains explicit, not automatic.
        'WHATSAPP_WEB_CHATBOT_ENABLED': 'false',
        'WHATSAPP_WEB_CHATBOT_ACCOUNTS': '',
        'NODE_WHATSAPP_WEB_CONNECTIONS': '{}',
    }
    lines = [line for line in env.read_text().splitlines() if line.split('=', 1)[0] not in updates]
    env.write_text('\n'.join(lines) + '\n' + '\n'.join(k + '=' + v for k, v in updates.items()) + '\n')
    env.chmod(0o600)
    for item in manifest:
        relative = item['path'].removeprefix('supabase/functions/')
        live = destination / relative
        live.parent.mkdir(parents=True, exist_ok=True)
        temporary = live.with_suffix(live.suffix + '.qr-release')
        shutil.copyfile(RELEASE / 'edge/supabase/functions' / relative, temporary)
        temporary.chmod(0o644)
        temporary.replace(live)
    # Retain Oracle's existing router, storage URL fixes, imports and other services.
    result = subprocess.run(['docker', 'compose', '-f', str(APP / 'docker-compose.yml'), 'up', '-d', '--no-deps', '--force-recreate', 'functions'], cwd=APP, capture_output=True)
    (ROOT / 'edge-recreate.log').write_bytes(result.stdout + result.stderr)
    if result.returncode: raise RuntimeError('Edge recreate failed; inspect private log')
    print('Targeted QR Edge source and isolated bridge configuration installed')

def enable():
    assert (ROOT / 'migration-applied.json').exists()
    source = (RELEASE / 'enable-whatsapp-web-staging.sql').read_text().replace('User-approved Codex staging rollout', 'User-approved Codex Oracle production rollout')
    execute(source, 'availability-rollout')
    print(query("select json_build_object('organizations',(select count(*) from public.organizations),'qr_enabled',(select count(*) from public.organization_integration_availability where integration_id='whatsapp_web' and enabled),'future_default',(select default_enabled from public.integration_catalogue where id='whatsapp_web'),'paired_accounts',(select count(*) from public.whatsapp_web_accounts))"))

if __name__ == '__main__':
    import argparse
    os.umask(0o077)
    assert os.geteuid() == 0 and (ROOT / 'backup-complete.json').exists()
    parser = argparse.ArgumentParser()
    parser.add_argument('phase', choices=['migrate', 'functions', 'enable'])
    args = parser.parse_args()
    globals()[args.phase]()
