"""Promote the reviewed UI commit using existing Oracle frontend configuration."""
import fcntl
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import urllib.request

BASE = Path('/home/ubuntu/socialconnect-frontend')
OLD = BASE / 'releases/whatsapp-web-34e459681e74'
RELEASE = BASE / 'releases/knowledge-controls-aeb3c45'
REVISION = 'aeb3c45'
IMAGE = 'local/socialconnect-frontend:aeb3c45-knowledge-controls'

def command(args, label):
    with (RELEASE / (label + '.log')).open('wb') as log:
        result = subprocess.run(args, cwd=RELEASE, stdout=log, stderr=subprocess.STDOUT)
    if result.returncode:
        raise RuntimeError(label + ' failed; see private release log')

def compose(path):
    return ['docker', 'compose', '--project-name', 'socialconnect-frontend-candidate',
            '--env-file', str(path / 'deployment.env'), '-f', str(path / 'deploy/selfhost/compose.yaml')]

def main():
    assert os.geteuid() == 0
    assert RELEASE.is_dir() and (RELEASE / 'package-lock.json').is_file()
    lock = (BASE / '.knowledge-controls-rollout.lock').open('w')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    shutil.copy2(OLD / '.env.production.local', RELEASE / '.env.production.local')
    configuration = dict(line.split('=', 1) for line in (RELEASE / '.env.production.local').read_text().splitlines()
                         if '=' in line and not line.lstrip().startswith('#'))
    assert configuration['VITE_SUPABASE_URL'].strip('"\'').rstrip('/') == 'https://socialbase.socialconnect.vastech.biz'
    shutil.copytree(OLD / 'deploy/selfhost', RELEASE / 'deploy/selfhost', dirs_exist_ok=True)
    env = dict(line.split('=', 1) for line in (OLD / 'deployment.env').read_text().splitlines()
               if '=' in line and not line.lstrip().startswith('#'))
    env.update(FRONTEND_IMAGE=IMAGE, FRONTEND_SOURCE_REVISION=REVISION)
    (RELEASE / 'deployment.env').write_text('\n'.join(k + '=' + v for k, v in env.items()) + '\n')
    (RELEASE / 'deployment.env').chmod(0o600)
    (RELEASE / '.env.production.local').chmod(0o600)
    command(['docker', 'run', '--rm', '--memory', '2g', '--cpus', '1', '-v', str(RELEASE) + ':/app',
             '-w', '/app', 'node:22-alpine', 'sh', '-c', 'npm ci --no-audit --no-fund && npm run build'], 'frontend-build')
    assert (RELEASE / 'dist/index.html').is_file()
    command(compose(RELEASE) + ['build', 'frontend'], 'frontend-image')
    (RELEASE / 'previous-container.json').write_bytes(subprocess.check_output(['docker', 'inspect', 'socialconnect-frontend-candidate']))
    command(compose(RELEASE) + ['up', '-d', '--no-deps', '--no-build', 'frontend'], 'frontend-promote')
    for _ in range(30):
        try:
            if urllib.request.urlopen('http://127.0.0.1:8088/healthz', timeout=3).status == 200:
                break
        except Exception:
            pass
        time.sleep(2)
    else:
        command(compose(OLD) + ['up', '-d', '--no-deps', '--no-build', 'frontend'], 'frontend-rollback')
        raise RuntimeError('Frontend health failed; previous image restored')
    for path in ['/login', '/knowledge']:
        assert urllib.request.urlopen('http://127.0.0.1:8088' + path, timeout=5).status == 200
    image = subprocess.check_output(['docker', 'inspect', 'socialconnect-frontend-candidate', '--format', '{{.Image}}'], text=True).strip()
    (RELEASE / 'deployment-knowledge-controls.json').write_text(json.dumps({
        'revision': REVISION, 'image': image, 'previous_release': str(OLD),
        'health': 200, 'backend': 'Oracle', 'configuration': 'preserved'}, indent=2))
    print('Oracle frontend promoted; health/login/knowledge HTTP 200; existing configuration and previous image retained')

if __name__ == '__main__':
    os.umask(0o077)
    main()
