"""make review must never leave a pass it did not earn, and must never send a secret."""

import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

from test_scaffold import ROOT
import limits

PASS = 'cat >/dev/null; printf "No findings.\\nVerdict: pass\\n"'
CHANGES = 'cat >/dev/null; printf "1. A bug.\\nVerdict: changes requested\\n"'
# Git and the tool read no setting of this machine's, so a reviewer set for the clone cannot answer instead.
QUIET = {"GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1", "REVIEWER": "", "REVIEW_BASE": "",
         "REVIEW_TIMEOUT": ""}


class Review(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name)
        self.git("init", "-q", "-b", "work")
        self.git("config", "user.email", "test@example.com")
        self.git("config", "user.name", "Test")
        (self.root / "docs").mkdir()
        shutil.copyfile(ROOT / "docs/REVIEW-BRIEF.md", self.root / "docs/REVIEW-BRIEF.md")
        (self.root / "AGENTS.md").write_text("# Rules\n", encoding="utf-8")
        self.commit("start.txt", "start\n")
        self.git("update-ref", "refs/remotes/origin/road-to-1.0", "HEAD")
        self.head = self.commit("change.txt", "a change\n")

    def tearDown(self):
        self.folder.cleanup()

    def git(self, *args):
        done = subprocess.run(["git", *args], cwd=self.root, env={**os.environ, **QUIET}, capture_output=True,
                              text=True, check=True, timeout=limits.GIT)
        return done.stdout.strip()

    def commit(self, name, content):
        (self.root / name).write_text(content, encoding="utf-8")
        self.git("add", name)
        self.git("commit", "-q", "-m", f"Add {name}")
        return self.git("rev-parse", "HEAD")

    def tool(self, *args, **settings):
        return subprocess.run([sys.executable, str(ROOT / "tooling/review.py"), *args], cwd=self.root,
                              env={**os.environ, **QUIET, **settings}, capture_output=True, text=True, check=False,
                              timeout=limits.TOOL)

    def record(self, sha=None):
        return self.root / ".reviews" / f"{sha or self.head}.md"

    def test_a_review_that_did_not_finish_records_nothing(self):
        for reviewer in ('cat >/dev/null; printf "Verdict: pass\\n"; exit 1',
                         "cat >/dev/null",
                         'cat >/dev/null; printf "Verdict: pass\\nOne more thought.\\n"',
                         'cat >/dev/null; printf "Verdict: passing\\n"',
                         'cat >/dev/null; printf "Verdict: pass\\n"; sleep 30'):
            with self.subTest(reviewer=reviewer):
                started = time.monotonic()
                run = self.tool("run", REVIEWER=reviewer, REVIEW_TIMEOUT="1")
                # A reviewer stopped at its limit takes the processes it started with it.
                self.assertLess(time.monotonic() - started, 20)
                self.assertEqual(run.returncode, 2, run.stdout + run.stderr)
                self.assertFalse(self.record().exists())
                self.assertEqual(self.tool("check").returncode, 1)

    def test_push_check_passes_only_a_passing_review_of_that_commit(self):
        asked = self.tool("run", REVIEWER=CHANGES)
        self.assertEqual(asked.returncode, 1, asked.stderr)
        self.assertEqual(self.record().read_text(encoding="utf-8").splitlines()[-1], "Verdict: changes requested")
        self.assertEqual(self.tool("check").returncode, 1)

        passed = self.tool("run", REVIEWER=PASS)
        self.assertEqual(passed.returncode, 0, passed.stderr)
        self.assertEqual(self.tool("check").returncode, 0)

        later = self.commit("later.txt", "after the review\n")
        self.assertEqual(self.tool("check").returncode, 1)
        self.assertFalse(self.record(later).exists())

    def test_push_check_fails_a_review_that_leaves_out_a_commit(self):
        first = self.head
        self.head = self.commit("second.txt", "second\n")
        partial = self.tool("run", REVIEWER=PASS, REVIEW_BASE=first)
        self.assertEqual(partial.returncode, 0, partial.stderr)
        left_out = self.tool("check")
        self.assertEqual(left_out.returncode, 1)
        self.assertEqual(self.tool("check", "--against", first).returncode, 0)
        # A push that creates road-to-1.0 has nothing to compare with, so the range is not checked and the check fails.
        self.assertEqual(self.tool("check", "--against", "").returncode, 1)

    def test_a_secret_is_never_sent(self):
        sent = self.root / "sent.txt"
        reviewer = f'cat > "{sent}"; printf "Verdict: pass\\n"'
        # The same reviewer receives a diff with no secret, so the refusal below is the scan's.
        self.assertEqual(self.tool("run", REVIEWER=reviewer).returncode, 0)
        self.assertTrue(sent.exists())
        sent.unlink()
        # Joined from parts, so this file holds no key shape for the repository's own scan to find.
        key = "sk_" + "live_" + "Zx9" * 14
        self.head = self.commit("settings.txt", f"key = {key}\n")
        run = self.tool("run", REVIEWER=reviewer)
        self.assertEqual(run.returncode, 2, run.stdout)
        self.assertFalse(sent.exists())
        self.assertFalse(self.record().exists())


if __name__ == "__main__":
    unittest.main()
