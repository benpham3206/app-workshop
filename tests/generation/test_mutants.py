"""Each check of this repository's documents and workflows is broken on purpose, and has to fail.

`tooling/mutants.py` makes the breaks listed in `mutants.json`. `tooling/run_tests.py` finds the tests
that owe one, with the reads `tooling/document_reads.py` notes. This file holds both to their promises.
"""

import json
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from textwrap import dedent
import limits

TESTS = Path(__file__).resolve().parent
ROOT = TESTS.parents[1]
RUNNER = ROOT / "tooling/mutants.py"
SUITE = ROOT / "tooling/run_tests.py"
NAMED = {"id": "m", "reason": "r", "file": "NOTES.md", "test": "alpha", "replace": "alpha", "with": "gone"}


def write(root, files):
    for name, text in files.items():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")


class Runner(unittest.TestCase):
    """The runner on a repository of one document, where `grep` is the test command."""

    def repository(self, mutants, command=("grep", "-q", "{test}", "NOTES.md")):
        root = self.temporary_folder()
        write(root, {
            "NOTES.md": "alpha\n## Start\nbeta\n## End\nbeta\n",
            "mutants.json": json.dumps({"test_command": list(command), "mutants": mutants}),
        })
        self.git(root, "init", "--quiet")
        self.git(root, "add", "--all")
        self.git(root, "commit", "--quiet", "--message", "one document")
        return root

    def git(self, root, *arguments):
        identity = ("-c", "user.name=test", "-c", "user.email=test@localhost", "-c", "commit.gpgsign=false",
                    "-c", "tag.gpgsign=false", "-c", "core.hooksPath=" + os.devnull)
        environment = {name: value for name, value in os.environ.items() if not name.startswith("GIT_")}
        return subprocess.run(["git", "-C", str(root), *identity, *arguments], env=environment, check=True,
                              capture_output=True, text=True, timeout=limits.GIT).stdout

    def temporary_folder(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        return Path(temporary.name).resolve()

    def run_mutants(self, root, *arguments, **environment):
        # The runner deletes folders in the temporary folder, so a broken one must never see the real one.
        environment = {**os.environ, "TMPDIR": str(self.temporary_folder()), **environment}
        return subprocess.run([sys.executable, str(RUNNER), str(root / "mutants.json"), *arguments],
                              check=False, env=environment, capture_output=True, text=True, timeout=limits.SUITE)

    def test_each_kind_of_edit_breaks_the_file_and_its_line_names_the_test(self):
        root = self.repository([
            {**NAMED, "id": "replaced"},
            {"id": "cut-to-the-end", "reason": "r", "file": "NOTES.md", "test": "End", "delete_from": "## Start"},
            {"id": "cut-between", "reason": "r", "file": "NOTES.md", "test": "Start",
             "delete_from": "## Start", "delete_to": "## End"},
            {"id": "rewritten", "reason": "r", "file": "NOTES.md", "test": "alpha", "content": "nothing\n"},
        ])
        done = self.run_mutants(root)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        for name, test in (("replaced", "alpha"), ("cut-to-the-end", "End"), ("cut-between", "Start"),
                           ("rewritten", "alpha")):
            self.assertRegex(done.stdout, rf"(?m)^killed +{name} +NOTES\.md +{test}$")
        self.assertRegex(done.stdout, r"(?m)^4 mutants: 4 killed, 0 survived, 0 not run, 0 stale, 0 with a wrong baseline")

    def test_a_delete_keeps_the_marker_it_stops_at(self):
        root = self.repository([{"id": "cut", "reason": "r", "file": "NOTES.md", "test": "## End",
                                 "delete_from": "## Start", "delete_to": "## End"}])
        done = self.run_mutants(root)
        self.assertRegex(done.stdout, r"(?m)^SURVIVED +cut ")

    def test_a_mutant_its_test_does_not_notice_fails_the_run(self):
        root = self.repository([{**NAMED, "id": "unnoticed", "test": "beta"}])
        done = self.run_mutants(root)
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertRegex(done.stdout, r"(?m)^SURVIVED +unnoticed +NOTES\.md +beta$")
        self.assertIn("1 mutants: 0 killed, 1 survived", done.stdout)

    def test_a_test_that_did_not_run_on_the_break_is_not_a_caught_break(self):
        # The command passes on the document as it is. On the broken one it exits as `ends` says.
        def command(ends):
            return ("sh", "-c", f'grep -q "$0" NOTES.md || {{ echo "the build failed"; {ends}; }}', "{test}")

        failed = self.run_mutants(self.repository([{**NAMED, "id": "caught"}], command("exit 1")))
        self.assertEqual(failed.returncode, 0, failed.stdout + failed.stderr)
        done = self.run_mutants(self.repository([{**NAMED, "id": "skipped"}], command("exit 75")))
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertRegex(done.stdout, r"(?m)^NOT RUN +skipped +NOTES\.md +alpha$")
        self.assertIn("the build failed", done.stdout)
        self.assertIn("1 mutants: 0 killed, 0 survived, 1 not run, 0 stale", done.stdout)

    def test_a_mutant_that_no_longer_matches_its_file_fails_the_run(self):
        cases = {
            "missing": {**NAMED, "replace": "gamma"},
            "twice": {**NAMED, "replace": "beta"},
            "no-such-marker": {"id": "m", "reason": "r", "file": "NOTES.md", "test": "alpha", "delete_from": "## Gone"},
            "backwards": {"id": "m", "reason": "r", "file": "NOTES.md", "test": "alpha",
                          "delete_from": "## End", "delete_to": "## Start"},
            "not-tracked": {**NAMED, "file": "OTHER.md"},
            "changes-nothing": {**NAMED, "with": "alpha"},
        }
        root = self.repository([{**mutant, "id": name} for name, mutant in cases.items()])
        done = self.run_mutants(root)
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        for name in cases:
            self.assertRegex(done.stdout, rf"(?m)^STALE +{name} ")
        self.assertIn("6 mutants: 0 killed, 0 survived, 0 not run, 6 stale", done.stdout)

    def test_a_test_that_fails_with_no_break_is_a_wrong_baseline(self):
        root = self.repository([{**NAMED, "id": "bad-name", "test": "gamma"}])
        done = self.run_mutants(root)
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertRegex(done.stdout, r"(?m)^BASELINE +bad-name ")
        self.assertIn("1 with a wrong baseline", done.stdout)

    def test_the_checkout_and_its_repository_are_left_as_they_were(self):
        root = self.repository([NAMED])
        (root / "untracked.txt").write_text("mine\n")
        head, status = self.git(root, "rev-parse", "HEAD"), self.git(root, "status", "--porcelain")
        # A Git hook sets GIT_DIR. The copy's own commit must not land in this repository.
        done = self.run_mutants(root, GIT_DIR=str(root / ".git"), GIT_WORK_TREE=str(root))
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual((root / "NOTES.md").read_text(), "alpha\n## Start\nbeta\n## End\nbeta\n")
        self.assertEqual((self.git(root, "rev-parse", "HEAD"), self.git(root, "status", "--porcelain")), (head, status))

    def test_the_edit_and_the_test_run_cannot_leave_the_copy(self):
        root = self.repository([NAMED])
        outside = {**NAMED, "file": str(root / "NOTES.md"), "content": "gone\n"}
        del outside["replace"], outside["with"]
        cases = {
            "file": {"test_command": ["true", "{test}"], "mutants": [outside]},
            "directory": {"test_command": ["touch", "{test}"], "directory": str(root), "mutants": [NAMED]},
        }
        for case, listed in cases.items():
            with self.subTest(case):
                write(root, {"mutants.json": json.dumps(listed)})
                done = self.run_mutants(root)
                self.assertEqual(done.returncode, 2, done.stdout + done.stderr)
                self.assertIn("is outside the repository", done.stderr)
                self.assertTrue((root / "NOTES.md").read_text().startswith("alpha\n"))
                self.assertFalse((root / "alpha").exists())

    def test_the_copy_holds_the_tracked_files_as_they_are_now_and_the_tags(self):
        root = self.repository([{**NAMED, "test": "delta", "replace": "delta"}], command=(
            "sh", "-c", "test ! -e untracked.txt && git tag --list | grep -qx v1.0.0 && grep -q {test} NOTES.md"))
        self.git(root, "tag", "v1.0.0")
        (root / "untracked.txt").write_text("mine\n")
        (root / "NOTES.md").write_text("delta, edited and not committed\n")
        done = self.run_mutants(root)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_a_folder_the_tests_need_and_git_does_not_track_is_linked_into_each_copy(self):
        """A Node test finds its packages in node_modules, which no repository tracks."""
        root = self.repository([NAMED], command=("sh", "-c", "cat packages/here >/dev/null && grep -q \"$0\" NOTES.md", "{test}"))
        (root / "packages").mkdir()
        (root / "packages" / "here").write_text("a package\n")
        without = self.run_mutants(root)
        self.assertIn("1 with a wrong baseline", without.stdout)
        data = json.loads((root / "mutants.json").read_text())
        (root / "mutants.json").write_text(json.dumps({**data, "needs": ["packages"]}))
        done = self.run_mutants(root)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual((root / "packages" / "here").read_text(), "a package\n")

    def test_a_needed_folder_that_is_missing_or_outside_the_repository_is_refused(self):
        for needs, said in (["packages"], "packages is not a folder here. Install what the tests need first"), (["../elsewhere"], "outside the repository"):
            with self.subTest(needs):
                root = self.repository([NAMED])
                data = json.loads((root / "mutants.json").read_text())
                (root / "mutants.json").write_text(json.dumps({**data, "needs": needs}))
                done = self.run_mutants(root)
                self.assertEqual(done.returncode, 2, done.stdout)
                self.assertIn(said, done.stderr)

    def test_a_copy_a_test_wrote_into_is_not_used_again(self):
        root = self.repository([{**NAMED, "id": name} for name in ("first", "second")], command=(
            "sh", "-c", "test ! -e left-over && touch left-over && grep -q {test} NOTES.md"))
        done = self.run_mutants(root, "--jobs", "1")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn("2 mutants: 2 killed", done.stdout)

    def test_a_copy_a_test_wrote_into_is_gone_before_the_next_one_is_made(self):
        """Each copy can hold a whole node_modules, so a run of 130 tests must not keep 130 of them."""
        root = self.repository([{**NAMED, "id": name} for name in ("first", "second")], command=(
            "sh", "-c", "test $(ls -d ../copy-* | wc -l) -eq 1 || exit 75; touch left-over; grep -q {test} NOTES.md"))
        done = self.run_mutants(root, "--jobs", "1")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_a_run_leaves_nothing_behind_and_keeps_what_its_copies_link_to(self):
        for case, mutants, code in (("passes", [NAMED], 0), ("fails", [{**NAMED, "test": "beta"}], 1),
                                    ("cannot start", [{**NAMED, "file": "../NOTES.md"}], 2)):
            with self.subTest(case):
                temporary = self.temporary_folder()
                root = self.repository(mutants, command=("sh", "-c", 'touch "$TMPDIR/left-over" && grep -q "$0" NOTES.md', "{test}"))
                write(root, {"packages/here": "a package\n"})
                data = json.loads((root / "mutants.json").read_text())
                (root / "mutants.json").write_text(json.dumps({**data, "needs": ["packages"]}))
                done = self.run_mutants(root, TMPDIR=str(temporary))
                self.assertEqual(done.returncode, code, done.stdout + done.stderr)
                self.assertEqual([path.name for path in temporary.rglob("*")], [f"mutants-{os.getuid()}"])
                self.assertEqual((root / "packages/here").read_text(), "a package\n")

    def test_the_next_run_removes_what_a_killed_run_left_once_its_tests_have_ended(self):
        temporary = self.temporary_folder()
        # The test's parent is the runner, so this run dies with its copies still there, and its test works on.
        killed = self.run_mutants(self.repository([NAMED], command=(
            "sh", "-c", 'kill -9 $PPID; sleep 3; cat NOTES.md > "$1"', "{test}", str(temporary / "still-there"))), "--jobs", "1", TMPDIR=str(temporary))
        self.assertEqual(killed.returncode, -signal.SIGKILL)
        self.assertEqual(self.run_mutants(self.repository([NAMED]), TMPDIR=str(temporary)).returncode, 0)
        self.assertEqual(len(list(temporary.glob("*/run-*/copy-0"))), 1, "its test still works in it")
        end = time.monotonic() + limits.GIT
        while not (temporary / "still-there").exists() and time.monotonic() < end:
            time.sleep(0.1)
        time.sleep(0.5)
        self.assertIn("alpha", (temporary / "still-there").read_text())
        self.assertEqual(self.run_mutants(self.repository([NAMED]), TMPDIR=str(temporary)).returncode, 0)
        self.assertEqual(list(temporary.glob("*/*")), [])

    def test_a_run_touches_nothing_it_did_not_make(self):
        temporary, outside = self.temporary_folder(), self.temporary_folder()
        parent = temporary / f"mutants-{os.getuid()}"
        parent.mkdir(mode=0o700)
        write(outside, {"mine": "x"})
        write(temporary, {"mutants-personal/owner": "x", "run-personal/data": "x", f"{parent.name}/personal/data": "x"})
        (parent / "run-link").symlink_to(outside, target_is_directory=True)
        done = self.run_mutants(self.repository([NAMED]), TMPDIR=str(temporary))
        self.assertEqual((done.returncode, done.stderr), (0, ""))
        for kept in ("mutants-personal/owner", "run-personal/data", f"{parent.name}/personal/data", f"{parent.name}/run-link/mine"):
            self.assertEqual((temporary / kept).read_text(), "x", kept)

    def test_a_folder_others_can_write_to_is_refused(self):
        for case in ("open to others", "a link"):
            with self.subTest(case):
                temporary, root = self.temporary_folder(), self.repository([NAMED])
                parent = temporary / f"mutants-{os.getuid()}"
                if case == "a link":
                    parent.symlink_to(self.temporary_folder(), target_is_directory=True)
                else:
                    parent.mkdir()
                    parent.chmod(0o777)
                done = self.run_mutants(root, TMPDIR=str(temporary))
                self.assertEqual(done.returncode, 2, done.stdout + done.stderr)
                self.assertIn("is not a folder that only you can use", done.stderr)

    def test_a_run_leaves_the_folder_of_one_still_going(self):
        other, temporary = self.repository([NAMED]) / "mutants.json", str(self.temporary_folder())
        # Each test of the outer run starts a whole run beside it, and then needs its own copy.
        root = self.repository([NAMED], command=(
            "sh", "-c", 'TMPDIR="$4" "$1" "$2" "$3" >/dev/null && grep -q "$0" NOTES.md', "{test}", "{python}", str(RUNNER), str(other), temporary))
        done = self.run_mutants(root, "--jobs", "1", TMPDIR=temporary)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_each_run_sees_only_its_own_break(self):
        root = self.repository([{**NAMED, "id": "first"},
                                {**NAMED, "id": "second", "replace": "## End", "with": "## Stop"}])
        done = self.run_mutants(root, "--jobs", "1")
        self.assertRegex(done.stdout, r"(?m)^killed +first ")
        self.assertRegex(done.stdout, r"(?m)^SURVIVED +second ")

    def test_a_file_that_cannot_be_used_is_refused(self):
        cases = {
            "no mutants": [],
            "two edits": [{**NAMED, "content": "x"}],
            "no edit": [{key: NAMED[key] for key in ("id", "reason", "file", "test")}],
            "no reason": [{key: value for key, value in NAMED.items() if key != "reason"}],
            "one id twice": [NAMED, NAMED],
        }
        for case, mutants in cases.items():
            with self.subTest(case):
                done = self.run_mutants(self.repository(mutants))
                self.assertEqual(done.returncode, 2, done.stdout + done.stderr)
                self.assertIn("mutants:", done.stderr)


class TheSuiteNotesWhatItsTestsRead(unittest.TestCase):
    """The suite's runner, on a small project of its own."""

    READS = dedent("""\
        import unittest
        from pathlib import Path

        ROOT = Path(__file__).resolve().parents[2]


        class New(unittest.TestCase):
            def test_reads(self):
                (ROOT / "NOTES.md").read_text()
        """)

    def suite(self, test, mutants=(), **files):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name).resolve()
        write(root, {"NOTES.md": "notes\n", "tests/generation/test_new.py": test,
                     "tests/generation/mutants.json": json.dumps({"mutants": list(mutants)}), **files})
        tests = root / "tests/generation"
        return subprocess.run([sys.executable, str(SUITE), str(tests), "--workers", "2", "--owed", str(tests / "mutants.json")],
                              check=False, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=limits.SUITE)

    def test_a_new_test_that_reads_a_document_with_no_mutant_fails_the_run_and_is_named(self):
        done = self.suite(self.READS)
        self.assertEqual(done.returncode, 1, done.stdout)
        self.assertIn("test_new.New.test_reads reads NOTES.md", done.stdout)

    def test_the_same_test_passes_once_a_mutant_names_it(self):
        done = self.suite(self.READS, mutants=[{"test": "test_new.New.test_reads"}])
        self.assertEqual(done.returncode, 0, done.stdout)
        self.assertRegex(done.stdout, r"(?m)^Ran 1 test in ")

    def test_a_read_in_a_class_body_is_owed_by_each_test_of_the_class(self):
        done = self.suite(dedent("""\
            import unittest
            from pathlib import Path


            class New(unittest.TestCase):
                text = (Path(__file__).resolve().parents[2] / "NOTES.md").read_text()

                def test_one(self):
                    pass

                def test_two(self):
                    pass
            """))
        self.assertEqual(done.returncode, 1, done.stdout)
        self.assertIn("test_new.New.test_one reads NOTES.md", done.stdout)
        self.assertIn("test_new.New.test_two reads NOTES.md", done.stdout)

    def test_workflows_and_dependabot_are_documents(self):
        names = (".github/workflows/x.yml", ".github/dependabot.yml")
        reads = "".join(f"\n    def test_{number}(self):\n        (ROOT / {name!r}).read_bytes()\n"
                        for number, name in enumerate(names))
        done = self.suite(self.READS.split("    def test_reads")[0] + reads.lstrip("\n"),
                          **{name: "on: {}\n" for name in names})
        for number, name in enumerate(names):
            self.assertIn(f"test_new.New.test_{number} reads {name}", done.stdout)

    def test_a_document_only_the_factory_reads_owes_no_mutant(self):
        done = self.suite(dedent("""\
            import sys
            import unittest
            from pathlib import Path

            sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tooling"))
            import factory


            class New(unittest.TestCase):
                def test_generates(self):
                    factory.generate()
            """), **{"tooling/factory.py": dedent("""\
            from pathlib import Path


            def generate():
                (Path(__file__).resolve().parents[1] / "NOTES.md").read_text()
            """)})
        self.assertEqual(done.returncode, 0, done.stdout)


class MakeVerify(unittest.TestCase):
    def test_make_verify_holds_each_document_test_to_a_mutant_and_runs_the_mutants(self):
        makefile = (ROOT / "Makefile").read_text(encoding="utf-8")
        found = re.search(r"(?m)^verify:\n((?:\t.*\n)+)", makefile)
        if found is None:
            self.fail("The Makefile has no verify target with a command")
        verify = found.group(1)
        self.assertIn("\t$(PYTHON) tooling/run_tests.py tests/generation --mutants tests/generation/mutants.json --verify-repo --check-python\n", verify)
        self.assertRegex(makefile, r"(?m)^mutants:\n\t\$\(PYTHON\) tooling/mutants\.py tests/generation/mutants\.json$")


if __name__ == "__main__":
    unittest.main()
