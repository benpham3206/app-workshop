import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from test_scaffold import EXAMPLE, ROOT, invoke


class TrackedSecretScan(unittest.TestCase):
    def git(self, root, *args):
        subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True)

    def readiness(self, root, *args, env=None):
        return subprocess.run([sys.executable, root / "tools/readiness.py", *args],
                              cwd=root, env=env, capture_output=True, text=True)

    def generate(self, root):
        generated = invoke("generate", "--config", EXAMPLE, "--output", root)
        self.assertEqual(generated.returncode, 0, generated.stderr)

    def factory_scan(self, root):
        return subprocess.run(["bash", root / "scripts/security-check.sh"],
                              cwd=root, capture_output=True, text=True)

    def test_nested_app_and_factory_scan_only_their_tracked_subtree(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.git(root, "init", "--quiet")
            app = root / "apps" / "nested app"
            app.parent.mkdir()
            self.generate(app)
            for folder, file in (("scripts", "security-check.sh"), ("tooling", "readiness.py")):
                (app / folder).mkdir()
                shutil.copyfile(ROOT / folder / file, app / folder / file)
            (root / "outside.p12").write_text("A signing fixture outside the app.")
            self.git(root, "add", "--", ".")
            (app / ".env.local").write_text("Untracked local data stays outside the scan.")

            check = self.readiness(app)
            self.assertEqual(check.returncode, 0, check.stdout)
            self.assertIn("Tracked secret scan: clean", check.stdout)
            self.assertIn("Tracked secret scan: clean", self.factory_scan(app).stdout)

            filename = "local-signing.p12"
            marker = "sk_" + "fakeFixture1234567890"
            content = app / "private-data.txt"
            content.write_text(marker)
            (app / filename).write_text("A signing fixture.")
            self.git(root, "add", "--force", "--", app / filename, content)
            for result in (self.readiness(app), self.factory_scan(app)):
                with self.subTest(command=result.args):
                    messages = result.stdout + result.stderr
                    self.assertNotEqual(result.returncode, 0, messages)
                    self.assertIn("Tracked secret scan: findings", messages)
                    self.assertIn(filename, messages)
                    self.assertIn(content.name, messages)
                    self.assertNotIn(marker, messages)
                    self.assertNotIn("outside.p12", messages)
                    self.assertNotIn(".env.local", messages)

    def test_unavailable_scan_is_visible_and_blocks_release(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "export"
            self.generate(app)
            check = self.readiness(app)
            self.assertEqual(check.returncode, 0, check.stdout)
            self.assertIn("Tracked secret scan: not scanned", check.stdout)
            self.assertIn("Git worktree", check.stdout)
            self.assertNotIn("PASS", check.stdout)
            release = self.readiness(app, "--release")
            self.assertEqual(release.returncode, 1, release.stdout)
            self.assertIn("Complete the tracked secret scan before release", release.stdout)

            no_git = self.readiness(app, env={**os.environ, "PATH": ""})
            self.assertEqual(no_git.returncode, 0, no_git.stdout)
            self.assertIn("not scanned (Git executable is unavailable)", no_git.stdout)
            self.assertNotIn("PASS", no_git.stdout)

    def test_mac_system_python_can_start_the_checks(self):
        python = "/usr/bin/python3" if sys.platform == "darwin" else sys.executable
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "app"
            self.generate(app)
            for tool in (ROOT / "tooling/readiness.py", app / "tools/readiness.py"):
                with self.subTest(tool=tool):
                    result = subprocess.run([python, tool, "--help"], capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn("--scan-secrets", result.stdout)

    def test_scan_checks_both_versions_and_reports_missing_index_blobs(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "app"
            self.generate(app)
            self.git(app, "init", "--quiet")
            notes = app / "notes.txt"
            marker = "sk_" + "fakeFixture1234567890"
            for staged, working in ((marker, "safe"), ("safe", marker)):
                notes.write_text(staged)
                self.git(app, "add", "notes.txt")
                notes.write_text(working)
                with self.subTest(secret_staged=staged == marker):
                    result = self.readiness(app, "--scan-secrets")
                    self.assertEqual(result.returncode, 1, result.stdout)
                    self.assertIn("findings", result.stdout)
                    self.assertIn("notes.txt", result.stdout)
                    self.assertNotIn(marker, result.stdout)
            notes.write_text("safe")
            self.git(app, "update-index", "--cacheinfo", "100644", "1" * 40, "notes.txt")
            result = self.readiness(app, "--release")
            self.assertIn("not scanned", result.stdout)
            self.assertIn("notes.txt", result.stdout)
            self.assertIn("Complete the tracked secret scan", result.stdout)
