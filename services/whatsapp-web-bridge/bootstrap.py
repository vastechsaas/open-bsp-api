"""Initialize only a new isolated staging runtime. Never print credentials."""

import argparse
import os
from pathlib import Path
import re
import secrets


ROOT = Path("/opt/openbsp/whatsapp-web-staging")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--image", required=True)
    args = parser.parse_args()
    if not re.fullmatch(r"sha256:[a-f0-9]{64}", args.image):
        raise SystemExit("Use the inspected immutable Docker image ID")
    if os.geteuid() != 0 or Path.cwd().resolve() != ROOT:
        raise SystemExit("Run as root from the dedicated staging runtime directory")
    data = ROOT / "data"
    if data.is_symlink():
        raise SystemExit("Refusing a symlink for session storage")
    data.mkdir(mode=0o700, exist_ok=True)
    os.chown(data, 65532, 65532)
    data.chmod(0o700)
    env = ROOT / "runtime.env"
    try:
        descriptor = os.open(env, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    except FileExistsError:
        if env.is_symlink() or env.stat().st_mode & 0o077:
            raise SystemExit("Existing credential file permissions require review")
        print("Existing staging credential retained; no rotation performed")
    else:
        with os.fdopen(descriptor, "w") as stream:
            stream.write("BRIDGE_TOKEN=" + secrets.token_hex(32) + "\n")
        print("Dedicated staging credential created with owner-only permissions")
    compose_env = ROOT / ".env"
    try:
        descriptor = os.open(compose_env, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    except FileExistsError:
        raise SystemExit("Existing release configuration retained; review upgrades separately")
    else:
        with os.fdopen(descriptor, "w") as stream:
            stream.write("BRIDGE_IMAGE=" + args.image + "\n")
        print("Immutable staging image configured")


if __name__ == "__main__":
    main()
