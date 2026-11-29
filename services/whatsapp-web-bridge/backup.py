"""Consistent, owner-only backup of this staging bridge's SQLite session store."""

from datetime import datetime, timezone
from contextlib import closing
import os
from pathlib import Path
import secrets
import shutil
import sqlite3


ROOT = Path("/opt/openbsp/whatsapp-web-staging")


def main():
    if os.geteuid() != 0 or Path.cwd().resolve() != ROOT:
        raise SystemExit("Run as root from the dedicated staging runtime directory")
    source = ROOT / "data/whatsmeow.db"
    if not source.is_file() or source.is_symlink():
        raise SystemExit("Expected private staging SQLite file is unavailable")
    destination = ROOT / "backups"
    if destination.is_symlink():
        raise SystemExit("Refusing a symlink for private backups")
    destination.mkdir(mode=0o700, exist_ok=True)
    destination.chmod(0o700)
    if shutil.disk_usage(destination).free < source.stat().st_size * 2 + 100_000_000:
        raise SystemExit("Insufficient disk headroom for backup")
    name = datetime.now(timezone.utc).strftime("sessions-%Y%m%dT%H%M%SZ-")
    target = destination / (name + secrets.token_hex(4) + ".db")
    partial = target.with_suffix(".partial")
    descriptor = os.open(partial, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    os.close(descriptor)
    with closing(sqlite3.connect(source.as_uri() + "?mode=ro", uri=True, timeout=5)) as live:
        with closing(sqlite3.connect(partial, timeout=5)) as copy:
            live.backup(copy, pages=256, sleep=0.1)
            if copy.execute("pragma integrity_check").fetchone() != ("ok",):
                raise SystemExit("Backup integrity check failed; do not restore it")
    partial.rename(target)
    print("Consistent owner-only staging session backup created: " + target.name)


if __name__ == "__main__":
    main()
