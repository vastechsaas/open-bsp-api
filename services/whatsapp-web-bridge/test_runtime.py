"""Runtime tooling tests using disposable local files, not live bridge data."""

from contextlib import redirect_stdout
import io
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

import backup
import bootstrap


class RuntimeTests(unittest.TestCase):
    def test_online_backup_is_complete_and_private(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "data").mkdir()
            connection = sqlite3.connect(root / "data/whatsmeow.db")
            try:
                connection.execute("pragma journal_mode=WAL")
                connection.execute("create table fixture (value text)")
                connection.execute("insert into fixture values ('test-only')")
                connection.commit()
                with patch.object(backup, "ROOT", root), patch.object(Path, "cwd", return_value=root), patch.object(backup.os, "geteuid", return_value=0), redirect_stdout(io.StringIO()):
                    backup.main()
                files = list((root / "backups").glob("*.db"))
                self.assertEqual(len(files), 1)
                self.assertEqual(files[0].stat().st_mode & 0o077, 0)
                with sqlite3.connect(files[0]) as copy:
                    self.assertEqual(copy.execute("select value from fixture").fetchall(), [("test-only",)])
                    self.assertEqual(copy.execute("pragma integrity_check").fetchone(), ("ok",))
                self.assertEqual(list((root / "backups").glob("*.partial")), [])
            finally:
                connection.close()

    def test_bootstrap_does_not_print_or_rotate_credentials(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = io.StringIO()
            with patch.object(bootstrap, "ROOT", root), patch.object(Path, "cwd", return_value=root), patch.object(bootstrap.os, "geteuid", return_value=0), patch.object(bootstrap.os, "chown"), patch("sys.argv", ["bootstrap.py", "--image", "sha256:" + "a" * 64]), redirect_stdout(output):
                bootstrap.main()
                first = (root / "runtime.env").read_text()
                self.assertNotIn(first.strip(), output.getvalue())
                self.assertEqual((root / "runtime.env").stat().st_mode & 0o077, 0)
                self.assertEqual((root / ".env").stat().st_mode & 0o077, 0)
                with self.assertRaises(SystemExit):
                    bootstrap.main()
                self.assertEqual((root / "runtime.env").read_text(), first)

    def test_bootstrap_refuses_unpinned_image(self):
        with patch("sys.argv", ["bootstrap.py", "--image", "latest"]):
            with self.assertRaises(SystemExit):
                bootstrap.main()

    def test_backup_refuses_wrong_working_directory(self):
        with patch.object(Path, "cwd", return_value=Path("/tmp")), patch.object(backup.os, "geteuid", return_value=0):
            with self.assertRaises(SystemExit):
                backup.main()


if __name__ == "__main__":
    unittest.main()
