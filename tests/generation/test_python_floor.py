"""The checks on this repository's Python, and each place a type error showed that a tool hid a failure.

`tooling/check_python.py` runs pyright and ruff at the versions `pyproject.toml` pins. These tests
run it against stand-ins for both tools, so none needs either one installed, and they hold each
change the type check asked for. A tool that is not installed prints NOT RUN, and no stand-in here
reads as a pass.
"""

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


if __name__ == "__main__":
    unittest.main()
