"""The parallel runner and the repository check behind `make verify` fail when they should.

Each test plants one fault. A runner that loses a test, or a check that skips a file, prints OK.
"""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import verify_repo  # noqa: E402


class Runner(unittest.TestCase):
    def run_file(self, text):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "test_planted.py").write_text(text, encoding="utf-8")
            done = subprocess.run([sys.executable, str(ROOT / "tooling" / "run_tests.py"), folder, "--workers", "2"],
                                  check=False, cwd=ROOT, capture_output=True, encoding="utf-8", errors="replace", timeout=60)
        return done.returncode, done.stdout + done.stderr

    def test_a_folder_with_no_tests_fails(self):
        code, output = self.run_file("x = 1\n")
        self.assertEqual(code, 5, output)
        self.assertIn("NO TESTS RAN", output)

    def test_a_file_that_does_not_import_fails_and_says_why(self):
        code, output = self.run_file("import nothing_by_this_name\n")
        self.assertEqual(code, 1, output)
        self.assertIn("No module named 'nothing_by_this_name'", output)

    def test_a_worker_that_dies_fails_the_run(self):
        code, output = self.run_file(
            "import os, unittest\nclass A(unittest.TestCase):\n    def test_a(self): os._exit(0)\n")
        self.assertNotEqual(code, 0, output)

    def test_a_skip_is_counted_and_says_why(self):
        for text in ("import unittest\nclass A(unittest.TestCase):\n"
                     "    @unittest.skip('needs a thing')\n    def test_a(self): pass\n",
                     "import unittest\nraise unittest.SkipTest('needs a thing')\n"):
            with self.subTest(text):
                code, output = self.run_file(text + "class B(unittest.TestCase):\n    def test_b(self): pass\n"
                                             if "class A" in text else text)
                self.assertEqual(code, 0 if "class A" in text else 5, output)
                self.assertIn("skipped=1", output)
                self.assertIn("needs a thing", output)

    def test_a_run_in_which_every_test_was_skipped_is_not_a_pass(self):
        for text in ("import unittest\nclass A(unittest.TestCase):\n"
                     "    @unittest.skip('needs a thing')\n    def test_a(self): pass\n",
                     "import unittest\n@unittest.skip('needs a thing')\nclass A(unittest.TestCase):\n"
                     "    def test_a(self): pass\n    def test_b(self): pass\n",
                     "import unittest\nclass A(unittest.TestCase):\n    def test_a(self): self.skipTest('needs a thing')\n"):
            with self.subTest(text):
                code, output = self.run_file(text)
                self.assertEqual(code, 5, output)
                self.assertIn("NO TESTS RAN", output)
                self.assertIn("needs a thing", output)
                self.assertNotRegex(output, r"(?m)^OK")

    def test_one_pass_beside_skipped_tests_is_a_pass(self):
        skipped = "import unittest\n@unittest.skip('needs a thing')\nclass A(unittest.TestCase):\n    def test_a(self): pass\n"
        for body in ("self.assertTrue(True)",
                     "\n        with self.subTest(1): pass\n        with self.subTest(2): self.skipTest('needs it too')"):
            with self.subTest(body):
                code, output = self.run_file(skipped + "class B(unittest.TestCase):\n    def test_b(self): " + body + "\n")
                self.assertEqual(code, 0, output)
                self.assertIn("needs a thing", output)

    def test_a_failure_beside_the_tests_fails_the_run(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "test_planted.py").write_text(
                "import unittest\nclass A(unittest.TestCase):\n    def test_a(self): pass\n", encoding="utf-8")
            Path(folder, "mutants.json").write_text('{"test_command": ["{test}"], "mutants": []}', encoding="utf-8")
            done = subprocess.run([sys.executable, str(ROOT / "tooling" / "run_tests.py"), folder, "--workers", "1",
                                   "--mutants", str(Path(folder, "mutants.json"))],
                                  check=False, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", timeout=60)
        self.assertIn("OK", done.stdout)
        self.assertEqual(done.returncode, 1, done.stdout)


class TemplateTokens(unittest.TestCase):
    def test_a_token_is_found_in_a_file_whose_folder_starts_with_a_dot(self):
        with tempfile.TemporaryDirectory() as folder:
            for name in (".github/a.md", "b.md", "templates/c.md"):
                path = Path(folder, name)
                path.parent.mkdir(exist_ok=True)
                path.write_bytes(verify_repo.TOKENS[0])
            Path(folder, "clean.md").write_bytes(b"clean\n")
            for listed_by in ("a folder walk", "git"):
                if listed_by == "git":
                    subprocess.run(["git", "init", "-q", folder], check=True, timeout=60)
                with self.subTest(listed_by):
                    self.assertEqual(sorted(verify_repo.token_files(folder)), [".github/a.md", "b.md"])

    def test_a_folder_on_the_machine_that_wrote_a_file_is_found(self):
        # The repository is public. Such a path names a person and leads nowhere on any other machine.
        # Joined here so this file does not hold one.
        home, temporary, windows = "/".join(("", "Users", "somebody", "notes")), "/".join(("", "private", "tmp", "x")), "\\".join(("C:", "Users", "somebody", "x"))
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "docs").mkdir()
            (root / "docs" / "a.md").write_text("Fine.\nEvidence: `{}`\n".format(temporary))
            (root / "b.py").write_text('PATH = "{}"\n'.format(home))
            (root / "c.txt").write_text(windows + "\n")
            (root / "fine.md").write_text("Open ~/Library/Logs, https://example.org/Users/list, and /Users/ itself.\n")
            (root / "picture.png").write_bytes(b"\x89PNG\0" + home.encode() + b"/")
            self.assertEqual(sorted(verify_repo.machine_paths(root)), ["b.py:1", "c.txt:1", "docs/a.md:2"])
        self.assertEqual(verify_repo.machine_paths(ROOT), [])

    def test_a_merge_that_was_not_finished_is_refused(self):
        """The changelog once held both sides of a merge, and every other check passed."""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "a.md").write_text("Title\n=======\n" + "<" * 7 + " HEAD\nours\n=======\ntheirs\n" + ">" * 7 + " feature\n")
            (root / "b.py").write_text("print(1 <<" + "<" * 5 + " 2)\n")
            self.assertEqual(sorted(verify_repo.conflict_markers(root)), ["a.md:3", "a.md:7"])
        self.assertEqual(verify_repo.conflict_markers(ROOT), [])


if __name__ == "__main__":
    unittest.main()
