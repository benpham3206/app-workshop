"""Each check of this repository's documents and workflows is broken on purpose, and has to fail.

`tooling/mutants.py` makes the breaks listed in `mutants.json`. This file holds that runner to its
promises and finds the tests that owe it a mutant. A test owes one when its own code reads a Markdown
file, a workflow, or dependabot.yml of this repository while it runs. A file the factory reads to
build an app is the factory's input, so it does not count.

`make verify` runs this file as a script. That runs the whole suite, notes each such read, and runs
this module's mutant check last. A plain `unittest` run notes nothing, and the check says so.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from textwrap import dedent

TESTS = Path(__file__).resolve().parent
ROOT = TESTS.parents[1]
RUNNER = ROOT / "tooling/mutants.py"
MUTANTS = "mutants.json"
NAMED = {"id": "m", "reason": "r", "file": "NOTES.md", "test": "alpha", "replace": "alpha", "with": "gone"}
TRACE = None  # set by main(), so it stays None when a plain `unittest` run loads this file


def is_document(path):
    """Whether a path in the repository is a Markdown file, a workflow, or dependabot.yml."""
    return path.endswith(".md") or path == ".github/dependabot.yml" or (
        path.startswith(".github/workflows/") and path.endswith((".yml", ".yaml")))


class Trace:
    """Which test reads which document, noted by an audit hook on every file the suite opens."""

    def __init__(self, tests):
        self.tests, self.root = tests, tests.parents[1]
        self.current, self.ids = None, []
        self.reads = {}  # a test id, or (module, name) for a read outside a test, to the documents

    def audit(self, event, arguments):
        if event != "open" or not isinstance(arguments[0], (str, bytes)):
            return
        path, mode, flags = os.fsdecode(arguments[0]), arguments[1], arguments[2]
        if not path.endswith((".md", ".yml", ".yaml")):
            return
        if mode is None:
            # os.open gives no mode, and its relative path can be relative to a folder it also passed.
            if not os.path.isabs(path) or flags & (os.O_WRONLY | os.O_RDWR):
                return
        elif set(mode) & set("wax+"):
            return
        relative = os.path.relpath(os.path.abspath(path), self.root).replace(os.sep, "/")
        if relative.startswith("../") or not is_document(relative):
            return
        # The nearest caller inside the repository did the reading. When that is the factory, it is
        # reading its own input, and no test is reading a document.
        frame = sys._getframe(1)
        while frame and not frame.f_code.co_filename.startswith(f"{self.root}{os.sep}"):
            frame = frame.f_back
        if not frame or not frame.f_code.co_filename.startswith(f"{self.tests}{os.sep}"):
            return
        code = frame.f_code
        owner = self.current or (Path(code.co_filename).stem, getattr(code, "co_qualname", code.co_name).split(".")[0])
        self.reads.setdefault(owner, set()).add(relative)

    def owed(self):
        """Each test that owes a mutant, with the documents it read.

        A read at import time or in a class fixture belongs to every test of that class, or of the
        module when it happens outside a test class.
        """
        owed = {}
        for owner, documents in self.reads.items():
            if isinstance(owner, str):
                tests = [owner]
            else:
                module, name = owner
                tests = ([test for test in self.ids if test.startswith(f"{module}.{name}.")]
                         or [test for test in self.ids if test.startswith(f"{module}.")]
                         or [f"{module}.{name}"])
            for test in tests:
                owed.setdefault(test, set()).update(documents)
        return owed


def each_test(suite):
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from each_test(item)
        else:
            yield item


def main(tests=TESTS):
    """Run the suite in `tests`, noting what each test reads, with the mutant check last."""
    global TRACE
    TRACE = Trace(tests)
    sys.addaudithook(TRACE.audit)
    loader = unittest.TestLoader()
    found = [test for test in each_test(loader.discover(str(tests)))
             if not isinstance(test, EveryDocumentTestHasAMutant)]
    TRACE.ids = [test.id() for test in found]
    found.extend(loader.loadTestsFromTestCase(EveryDocumentTestHasAMutant))

    class Noted(unittest.TextTestResult):
        def startTest(self, test):
            TRACE.current = test.id()
            super().startTest(test)

        def stopTest(self, test):
            super().stopTest(test)
            TRACE.current = None

    runner = unittest.TextTestRunner(verbosity=2, resultclass=Noted, warnings=None if sys.warnoptions else "default")
    return 0 if runner.run(unittest.TestSuite(found)).wasSuccessful() else 1


class EveryDocumentTestHasAMutant(unittest.TestCase):
    def test_each_test_that_reads_a_document_is_named_by_a_mutant(self):
        if TRACE is None:
            self.skipTest("run `make verify`: only this file run as a script notes what each test reads")
        mutants = json.loads((TRACE.tests / MUTANTS).read_text(encoding="utf-8"))["mutants"]
        named = {mutant["test"] for mutant in mutants}
        missing = [f"{test} reads {', '.join(sorted(documents)[:3])}"
                   for test, documents in sorted(TRACE.owed().items()) if test not in named]
        if missing:
            self.fail(f"Add a mutant to tests/generation/{MUTANTS} that breaks what each of these tests "
                      "checks:\n  " + "\n  ".join(missing))


def write(root, files):
    for name, text in files.items():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")


class Runner(unittest.TestCase):
    """The runner on a repository of one document, where `grep` is the test command."""

    def repository(self, mutants, command=("grep", "-q", "{test}", "NOTES.md")):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name).resolve()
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
                              capture_output=True, text=True).stdout

    def run_mutants(self, root, *arguments, **environment):
        return subprocess.run([sys.executable, str(RUNNER), str(root / "mutants.json"), *arguments],
                              env={**os.environ, **environment}, capture_output=True, text=True)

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
        self.assertRegex(done.stdout, r"(?m)^4 mutants: 4 killed, 0 survived, 0 stale, 0 with a wrong baseline")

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
        self.assertIn("6 mutants: 0 killed, 0 survived, 6 stale", done.stdout)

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

    def test_a_copy_a_test_wrote_into_is_not_used_again(self):
        root = self.repository([{**NAMED, "id": name} for name in ("first", "second")], command=(
            "sh", "-c", "test ! -e left-over && touch left-over && grep -q {test} NOTES.md"))
        done = self.run_mutants(root, "--jobs", "1")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn("2 mutants: 2 killed", done.stdout)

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
    """This file, run as a script on a small project of its own."""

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
        return subprocess.run([sys.executable, str(Path(__file__).resolve()), str(root / "tests/generation")],
                              capture_output=True, text=True)

    def test_a_new_test_that_reads_a_document_with_no_mutant_fails_the_run_and_is_named(self):
        done = self.suite(self.READS)
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn("test_new.New.test_reads reads NOTES.md", done.stderr)

    def test_the_same_test_passes_once_a_mutant_names_it(self):
        done = self.suite(self.READS, mutants=[{"test": "test_new.New.test_reads"}])
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertRegex(done.stderr, r"(?m)^Ran 2 tests in ")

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
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn("test_new.New.test_one reads NOTES.md", done.stderr)
        self.assertIn("test_new.New.test_two reads NOTES.md", done.stderr)

    def test_workflows_and_dependabot_are_documents(self):
        names = (".github/workflows/x.yml", ".github/dependabot.yml")
        reads = "".join(f"\n    def test_{number}(self):\n        (ROOT / {name!r}).read_bytes()\n"
                        for number, name in enumerate(names))
        done = self.suite(self.READS.split("    def test_reads")[0] + reads.lstrip("\n"),
                          **{name: "on: {}\n" for name in names})
        for number, name in enumerate(names):
            self.assertIn(f"test_new.New.test_{number} reads {name}", done.stderr)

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
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)


class MakeVerify(unittest.TestCase):
    def test_make_verify_notes_what_each_test_reads_and_then_runs_the_mutants(self):
        makefile = (ROOT / "Makefile").read_text(encoding="utf-8")
        verify = re.search(r"(?m)^verify:\n((?:\t.*\n)+)", makefile).group(1)
        self.assertIn("\t$(PYTHON) tests/generation/test_mutants.py\n", verify)
        self.assertIn("\t$(MAKE) mutants\n", verify)
        self.assertRegex(makefile, r"(?m)^mutants:\n\t\$\(PYTHON\) tooling/mutants\.py tests/generation/mutants\.json$")


if __name__ == "__main__":
    import test_mutants  # the module unittest loads, so the reads land where the check looks for them

    sys.exit(test_mutants.main(Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else TESTS))
