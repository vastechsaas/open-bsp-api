"""Pin a reviewed bridge image without rotating credentials or replacing data."""

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

ROOT = Path("/opt/openbsp/whatsapp-web-staging")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--image", required=True)
    args = parser.parse_args()
    if os.geteuid() != 0 or Path.cwd().resolve() != ROOT or not re.fullmatch(r"sha256:[a-f0-9]{64}", args.image):
        raise SystemExit("Use a reviewed immutable image from the dedicated runtime directory")
    info = json.loads(subprocess.check_output(["docker", "image", "inspect", args.image], text=True))[0]
    if info["Architecture"] != "arm64" or info["Config"]["Labels"].get("biz.vastech.openbsp.policy") != "direct-only-v1":
        raise SystemExit("Image does not implement the reviewed ARM64 direct-chat policy")
    env = ROOT / ".env"
    if env.is_symlink() or not env.is_file():
        raise SystemExit("Expected existing release configuration")
    target = ROOT / "backups" / datetime.now(timezone.utc).strftime("release-%Y%m%dT%H%M%SZ.env")
    shutil.copyfile(env, target)
    target.chmod(0o600)
    replacement = ROOT / ".env.next"
    descriptor = os.open(replacement, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(descriptor, "w") as stream:
        stream.write("BRIDGE_IMAGE=" + args.image + "\n")
    replacement.replace(env)
    print("Reviewed image pinned; previous release, staging token and session data retained")


if __name__ == "__main__":
    main()
