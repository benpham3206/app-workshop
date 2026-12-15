"""The checks on this repository's Python, and each place a type error showed that a tool hid a failure.

`tooling/check_python.py` runs pyright and ruff at the versions `pyproject.toml` pins. These tests
run it against stand-ins for both tools, so none needs either one installed, and they hold each
change the type check asked for. A tool that is not installed prints NOT RUN, and no stand-in here
reads as a pass.
"""

import contextlib
import io
import json
import os
import random
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import check_python  # noqa: E402
import ci_local  # noqa: E402
import limits  # noqa: E402
import readiness  # noqa: E402
import run_tests  # noqa: E402
import update_histories as histories  # noqa: E402

# Each tool that takes the first line of its own docstring for its help text.
HELP_FROM_DOCSTRING = ("tooling/run_tests.py", "tooling/mutants.py", "tooling/merge_ready.py", "tooling/ci_local.py",
                       "tooling/run_limited.py", "tooling/evidence.py", "templates/starters/apple/scripts/perf.py")


class WithoutDocstrings(unittest.TestCase):
    def test_a_tool_still_prints_its_help_when_python_strips_docstrings(self):
        """`python3 -OO` drops every docstring, and a tool that read its own help from one stopped with an AttributeError."""
        for tool in HELP_FROM_DOCSTRING:
            with self.subTest(tool):
                done = subprocess.run([sys.executable, "-OO", str(ROOT / tool), "--help"], capture_output=True, text=True,
                                      check=False, timeout=limits.TOOL)
                self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
                self.assertIn("usage:", done.stdout)


class WhereATypeCheckFoundAHole(unittest.TestCase):
    def test_a_record_whose_starter_is_not_a_name_is_a_finding_and_no_traceback(self):
        """The starter's files were looked up by whatever the record held, and a list there stopped the check with a TypeError."""
        with tempfile.TemporaryDirectory() as folder:
            record = {"selection": {"identity": "x", "platforms": ["ios"], "modules": []}, "starter": ["apple"]}
            (Path(folder) / ".apple-scaffold.json").write_text(json.dumps(record), encoding="utf-8")
            report = readiness.Report(readiness.CHECKS["check"])
            readiness.inspect(Path(folder), report)
        found = [item for item in report.findings if item.id == "scaffold-record"]
        self.assertEqual([item.problem for item in found], ["starter is not a name"])

    def test_the_trace_refuses_to_run_before_it_starts(self):
        with mock.patch.object(run_tests, "_trace", None):
            with self.assertRaisesRegex(RuntimeError, "_note_reads"):
                run_tests._tracing()

    def test_a_weighted_choice_from_nothing_says_so(self):
        """The loop never ran, and the function stopped on a name it had not set."""
        with self.assertRaisesRegex(ValueError, "at least one name"):
            histories.weighted(random.Random(1), {})
        self.assertEqual(histories.weighted(random.Random(1), {"only": 1}), "only")

    def test_a_history_that_breaks_nothing_has_no_failure_to_read(self):
        """Shrinking and printing took item 0 or 1 of whatever `replay` gave, which is None for a history that passes."""
        with mock.patch.object(histories, "replay", return_value=None):
            with self.assertRaisesRegex(ValueError, "breaks no check"):
                histories.replay_failure(None, {})
        with mock.patch.object(histories, "replay", return_value=(2, [("check", "detail")])):
            self.assertEqual(histories.replay_failure(None, {}), (2, [("check", "detail")]))


# A stand-in for pyright or ruff: a program that answers `--version` and prints what the test
# put in `<name>.json` beside it. It reads no Python file, so a test says what the tool found.
STAND_IN = """#!{python}
import json, sys
from pathlib import Path
said = json.loads(Path(__file__).with_name("{name}.json").read_text())
if "--version" in sys.argv:
    print(said["version"])
else:
    files = [argument for argument in sys.argv[1:] if argument.endswith(".py")]
    print(said["report"].replace("%FILES%", str(said.get("read", len(files)))))
sys.exit(said.get("exit", 0))
"""
PYRIGHT_PASSES = '{"generalDiagnostics": [], "summary": {"filesAnalyzed": %FILES%, "errorCount": 0, "warningCount": 0}}'
PYRIGHT_FINDS = ('{"generalDiagnostics": [{"file": "%ROOT%/a.py", "severity": "error", "message": "Type \\"str\\" is not assignable '
                 'to declared type \\"int\\"", "range": {"start": {"line": 0, "character": 9}}, "rule": "reportAssignmentType"}], '
                 '"summary": {"filesAnalyzed": %FILES%, "errorCount": 1, "warningCount": 0}}')
RUFF_PASSES = "[]"
RUFF_FINDS = '[{"filename": "%ROOT%/a.py", "code": "F401", "message": "`os` imported but unused", "location": {"row": 1, "column": 8}}]'
# Python 3.9, which Xcode installs, has no tomllib to read the pins with, so these tests run on 3.11 or later.
NEEDS_TOMLLIB = unittest.skipIf(check_python._toml() is None, "This Python has no tomllib. Run with Python 3.11 or later.")


@NEEDS_TOMLLIB
class ThePythonChecks(unittest.TestCase):
    """`make verify` runs the type check and the lint, and says so plainly when one did not run."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name, "repo")
        self.bin = Path(folder.name, "bin")
        self.empty = Path(folder.name, "empty")
        for made in (self.root, self.bin, self.empty):
            made.mkdir()
        (self.root / "pyproject.toml").write_text(
            '[dependency-groups]\ncheck = ["pyright[nodejs]==1.1.414", "ruff==0.17.7"]\n', encoding="utf-8")
        (self.root / "a.py").write_text("x = 1\n", encoding="utf-8")
        (self.root / "b.py").write_text("y = 2\n", encoding="utf-8")
        (self.root / "notes.md").write_text("not Python\n", encoding="utf-8")
        self.stand_in("pyright", "pyright 1.1.414", PYRIGHT_PASSES)
        self.stand_in("ruff", "ruff 0.17.7", RUFF_PASSES)

    def stand_in(self, name, version, report, **more):
        program = self.bin / name
        program.write_text(STAND_IN.format(python=sys.executable, name=name), encoding="utf-8")
        program.chmod(0o755)
        said = {"version": version, "report": report.replace("%ROOT%", str(self.root.resolve())), **more}
        (self.bin / f"{name}.json").write_text(json.dumps(said), encoding="utf-8")

    def check(self, *arguments, installed=True, environment=None):
        """(exit code, what it printed) for one run, with the stand-ins on the search path or with no tool at all."""
        out, err = io.StringIO(), io.StringIO()
        search = [str(self.bin if installed else self.empty)]
        with (mock.patch.dict(os.environ, {check_python.REQUIRE: "0", **(environment or {})}),
              mock.patch.object(check_python.importlib.util, "find_spec", return_value=None),
              contextlib.redirect_stdout(out), contextlib.redirect_stderr(err)):
            code = check_python.main(["--root", str(self.root), *arguments], search=search)
        return code, out.getvalue() + err.getvalue()

    def test_both_checks_read_every_python_file_and_pass(self):
        code, said = self.check()
        self.assertEqual(code, 0, said)
        self.assertIn("type check: passed. pyright 1.1.414 read 2 files and found 0 errors.", said)
        self.assertIn("lint: passed. ruff 0.17.7 read 2 files and found 0 findings.", said)
        self.assertIn("Python checks: 2 passed.\n", said)

    def test_a_type_error_fails_the_run_and_names_the_line(self):
        self.stand_in("pyright", "pyright 1.1.414", PYRIGHT_FINDS)
        code, said = self.check()
        self.assertEqual(code, 1, said)
        self.assertIn('a.py:1:10 - error: Type "str" is not assignable to declared type "int" (reportAssignmentType)', said)
        self.assertIn("type check: FAILED.", said)
        self.assertIn("Python checks: 1 passed, 1 FAILED.", said)

    def test_a_lint_finding_fails_the_run_and_names_the_rule(self):
        self.stand_in("ruff", "ruff 0.17.7", RUFF_FINDS)
        code, said = self.check()
        self.assertEqual(code, 1, said)
        self.assertIn("a.py:1:8: F401 `os` imported but unused", said)
        self.assertIn("Python checks: 1 passed, 1 FAILED.", said)

    def test_a_check_that_read_fewer_files_than_it_was_given_has_not_passed(self):
        self.stand_in("pyright", "pyright 1.1.414", PYRIGHT_PASSES, read=1)
        code, said = self.check()
        self.assertEqual(code, 1, said)
        self.assertIn("read 1 of the 2 files it was given", said)

    def test_a_tool_that_is_not_installed_is_not_run_and_says_how_to_get_it(self):
        code, said = self.check(installed=False)
        self.assertEqual(code, 0, "Without --require a builder with only Python can still run make verify.")
        self.assertIn("type check: NOT RUN. pyright is not installed.", said)
        self.assertIn("lint: NOT RUN. ruff is not installed.", said)
        self.assertIn('python3 -m pip install "pyright[nodejs]==1.1.414" "ruff==0.17.7"', said)
        self.assertIn("Python checks: 0 passed, 2 NOT RUN.\n", said)
        self.assertNotIn("passed.", said.replace("0 passed", ""))

    def test_a_run_that_requires_the_checks_fails_when_one_did_not_run(self):
        for how in ({"arguments": ("--require",)}, {"environment": {check_python.REQUIRE: "1"}}):
            with self.subTest(how):
                code, said = self.check(*how.get("arguments", ()), installed=False, environment=how.get("environment"))
                self.assertEqual(code, 1, said)
                self.assertIn("this run requires them", said)

    def test_a_tool_at_another_version_is_not_run_and_names_both(self):
        self.stand_in("ruff", "ruff 0.1.0", RUFF_PASSES)
        code, said = self.check()
        self.assertEqual(code, 0, said)
        self.assertIn("lint: NOT RUN. ruff 0.1.0 is installed, and this repository pins ruff 0.17.7.", said)
        self.assertIn("Python checks: 1 passed, 1 NOT RUN.", said)

    def test_a_report_nobody_can_read_is_not_run_and_never_a_pass(self):
        self.stand_in("pyright", "pyright 1.1.414", "Traceback: node is missing", exit=1)
        code, said = self.check()
        self.assertEqual(code, 0, said)
        self.assertIn("type check: NOT RUN. pyright started and gave no report. It said: Traceback: node is missing", said)
        self.assertNotIn("type check: passed", said)
        required, _ = self.check("--require")
        self.assertEqual(required, 1)

    def test_settings_that_cannot_be_read_stop_the_run_with_a_reason(self):
        for text in ("", "[dependency-groups]\ncheck = []\n", '[dependency-groups]\ncheck = ["ruff>=0.17", "pyright==1.1.414"]\n'):
            with self.subTest(text):
                (self.root / "pyproject.toml").write_text(text, encoding="utf-8")
                code, said = self.check()
                self.assertEqual(code, 2, said)
                self.assertIn("Python checks: NOT RUN.", said)

    def test_the_files_are_every_python_file_and_no_other(self):
        (self.root / "sub").mkdir()
        (self.root / "sub" / "c.py").write_text("z = 3\n", encoding="utf-8")
        self.assertEqual(check_python.python_files(self.root), ["a.py", "b.py", "sub/c.py"])

    def test_the_pins_the_repository_names_are_the_ones_it_installs(self):
        self.assertEqual(check_python.pins(ROOT), {"pyright": "1.1.414", "ruff": "0.17.7"})
        self.assertEqual(check_python.install_command(check_python.pins(ROOT)),
                         'python3 -m pip install "pyright[nodejs]==1.1.414" "ruff==0.17.7"')


# One bad line for each rule pyproject.toml keeps, and the code ruff reports for it.
BAD_LINES = {
    "F401": "import os\n",
    "F541": 'x = f"plain"\n',
    "F811": "def a():\n    pass\n\n\ndef a():\n    pass\n",
    "F841": "def f():\n    unused = 1\n",
    "E402": "x = 1\nimport os\nprint(os, x)\n",
    "E722": "try:\n    pass\nexcept:\n    print(1)\n",
    "BLE001": "try:\n    pass\nexcept Exception:\n    print(1)\n",
    "S110": "try:\n    int('a')\nexcept Exception:\n    pass\n",
    "S112": "for n in range(3):\n    try:\n        int('a')\n    except Exception:\n        continue\n",
    "B006": "def f(x=[]):\n    return x\n",
    "B015": "x = 1\nx == 2\n",
    "B017": ("import unittest\n\n\nclass T(unittest.TestCase):\n    def test(self):\n"
             "        with self.assertRaises(Exception):\n            pass\n"),
    "B023": "fs = []\nfor i in range(3):\n    fs.append(lambda: i)\n",
    "B904": "try:\n    pass\nexcept ValueError:\n    raise KeyError('x')\n",
    "PLW1510": "import subprocess\nsubprocess.run(['ls'])\n",
    "RUF100": "x = 1  # noqa: E402\n",
}


def installed(name):
    """The command for the pinned tool, None when it is not installed at the pinned version."""
    command = check_python.find(name, [str(Path(sys.executable).parent), *os.environ.get("PATH", "").split(os.pathsep)])
    return command if command and check_python.version_of(command, name, ROOT) == check_python.pins(ROOT)[name] else None


@NEEDS_TOMLLIB
class TheRulesRejectTheirBadLine(unittest.TestCase):
    """Each kept rule is shown to reject a line it should. These need the pinned tools, and say so when they do not run."""

    def tool(self, name):
        command, pinned = installed(name), check_python.pins(ROOT)
        if command is None:
            if os.environ.get(check_python.REQUIRE) == "1":
                self.fail(f"{name} {pinned[name]} is not installed, and this run requires it. {check_python.install_command(pinned)}")
            self.skipTest(f"{name} {pinned[name]} is not installed. {check_python.install_command(pinned)}")
        return command

    def test_every_kept_rule_has_a_bad_line_here(self):
        kept = set(re.findall(r'"([A-Z]+[0-9]+)",', (ROOT / "pyproject.toml").read_text(encoding="utf-8").split("[tool.ruff.lint]")[1]))
        self.assertEqual(kept, set(BAD_LINES), "A rule kept in pyproject.toml needs a bad line here, and a bad line needs its rule kept.")

    def test_ruff_reports_each_bad_line_under_its_rule(self):
        command = self.tool("ruff")
        with tempfile.TemporaryDirectory() as folder:
            for code, text in BAD_LINES.items():
                with self.subTest(code):
                    scratch = Path(folder, f"bad_{code}.py")
                    scratch.write_text(text, encoding="utf-8")
                    done = subprocess.run([*command, "check", "--config", str(ROOT / "pyproject.toml"), "--no-cache",
                                           "--output-format", "json", str(scratch)],
                                          capture_output=True, text=True, check=False, timeout=limits.TOOL)
                    self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
                    self.assertIn(code, {item["code"] for item in json.loads(done.stdout)}, done.stdout)

    def test_ruff_passes_a_line_that_breaks_no_kept_rule(self):
        command = self.tool("ruff")
        with tempfile.TemporaryDirectory() as folder:
            scratch = Path(folder, "good.py")
            scratch.write_text("import os\n\nprint(os.name)\n", encoding="utf-8")
            done = subprocess.run([*command, "check", "--config", str(ROOT / "pyproject.toml"), "--no-cache", str(scratch)],
                                  capture_output=True, text=True, check=False, timeout=limits.TOOL)
            self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_pyright_rejects_a_value_of_the_wrong_type(self):
        command = self.tool("pyright")
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "pyproject.toml").write_text((ROOT / "pyproject.toml").read_text(encoding="utf-8").split("[[tool.pyright")[0],
                                                      encoding="utf-8")
            Path(folder, "bad.py").write_text('count: int = "three"\n', encoding="utf-8")
            Path(folder, "none.py").write_text("from typing import Optional\n\n\ndef f(path: Optional[str]) -> int:\n    return len(path)\n", encoding="utf-8")
            done = subprocess.run([*command, "--outputjson", "bad.py", "none.py"], cwd=folder, capture_output=True, text=True,
                                  check=False, timeout=limits.TOOL, env={**os.environ, "PYRIGHT_PYTHON_IGNORE_WARNINGS": "1"})
        report = json.loads(done.stdout[done.stdout.index("{"):])
        said = {item["message"].splitlines()[0] for item in report["generalDiagnostics"] if item["severity"] == "error"}
        self.assertEqual(report["summary"]["errorCount"], 2, said)
        self.assertTrue(any("is not assignable to declared type" in line for line in said), said)
        self.assertTrue(any("None" in line for line in said), said)

    def test_pyright_names_syntax_that_python_3_9_lacks(self):
        command = self.tool("pyright")
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "pyproject.toml").write_text((ROOT / "pyproject.toml").read_text(encoding="utf-8").split("[[tool.pyright")[0],
                                                      encoding="utf-8")
            Path(folder, "late.py").write_text("def f(path: str | None) -> None:\n    return None\n", encoding="utf-8")
            done = subprocess.run([*command, "late.py"], cwd=folder, capture_output=True, text=True, check=False,
                                  timeout=limits.TOOL, env={**os.environ, "PYRIGHT_PYTHON_IGNORE_WARNINGS": "1"})
        self.assertEqual(done.returncode, 1, done.stdout)
        self.assertIn("Alternative syntax for unions requires Python 3.10 or newer", done.stdout)

    def test_ruff_names_syntax_that_python_3_9_lacks(self):
        command = self.tool("ruff")
        with tempfile.TemporaryDirectory() as folder:
            scratch = Path(folder, "late.py")
            scratch.write_text("value = 1\nmatch value:\n    case 1:\n        pass\n", encoding="utf-8")
            done = subprocess.run([*command, "check", "--config", str(ROOT / "pyproject.toml"), "--no-cache", "--output-format", "json",
                                   str(scratch)], capture_output=True, text=True, check=False, timeout=limits.TOOL)
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn("Cannot use `match` statement on Python 3.9", done.stdout)


class WithoutTomllib(unittest.TestCase):
    """Python 3.9, which Xcode installs, has no tomllib. The checks cannot read their pins there, and say so."""

    def check(self, *arguments):
        out, err = io.StringIO(), io.StringIO()
        with (mock.patch.dict(os.environ, {check_python.REQUIRE: "0"}), mock.patch.object(check_python, "_toml", return_value=None),
              contextlib.redirect_stdout(out), contextlib.redirect_stderr(err)):
            code = check_python.main(["--root", str(ROOT), *arguments], search=[])
        return code, out.getvalue() + err.getvalue()

    def test_both_checks_are_not_run_and_say_why(self):
        code, said = self.check()
        self.assertEqual(code, 0, said)
        self.assertEqual(said.count("NOT RUN. Python "), 2, said)
        self.assertIn("has no tomllib", said)
        self.assertIn("Python checks: 0 passed, 2 NOT RUN.\n", said)

    def test_a_run_that_requires_them_fails(self):
        code, said = self.check("--require")
        self.assertEqual(code, 1, said)
        self.assertIn("this run requires them", said)


class TheChecksAreWiredIn(unittest.TestCase):
    def test_make_verify_and_make_check_python_run_them(self):
        makefile = (ROOT / "Makefile").read_text(encoding="utf-8")
        self.assertRegex(makefile, r"(?m)^verify:\n\t.*--check-python$")
        self.assertRegex(makefile, r"(?m)^check-python:\n\t\$\(PYTHON\) tooling/check_python\.py$")

    def test_the_test_runner_starts_the_check_beside_the_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "test_planted.py").write_text(
                "import unittest\nclass A(unittest.TestCase):\n    def test_a(self): pass\n", encoding="utf-8")
            done = subprocess.run([sys.executable, str(ROOT / "tooling" / "run_tests.py"), folder, "--workers", "1", "--check-python"],
                                  check=False, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8",
                                  timeout=limits.TOOL)
        self.assertRegex(done.stdout, r"(?m)^Python checks: .*(passed|NOT RUN|FAILED)", done.stdout)

    def test_ci_local_requires_the_checks_and_does_not_count_a_missing_one_as_passed(self):
        invocation, _ = ci_local.resolve_command("make verify", ROOT, has_make=False)
        self.assertIn("--check-python", invocation)
        unrun = "Ran 5 tests in 1.0s\n\nOK\nPython checks\n  lint: NOT RUN. ruff is not installed.\nPython checks: 1 passed, 1 NOT RUN.\n"
        for code in (0, 1):
            with self.subTest(code=code):
                step = ci_local.run(ci_local.STEPS[:1], set(), lambda command, code=code: (code, unrun, 1.0))[0]
                self.assertEqual(step["state"], "failed")
                self.assertIn("A Python check did not run", step["reason"])
        passed = "Ran 5 tests in 1.0s\n\nOK\nPython checks: 2 passed.\n"
        self.assertEqual(ci_local.run(ci_local.STEPS[:1], set(), lambda command: (0, passed, 1.0))[0]["state"], "passed")


if __name__ == "__main__":
    unittest.main()
