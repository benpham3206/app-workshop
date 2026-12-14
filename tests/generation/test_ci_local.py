"""`make ci-local` stands in for the CI workflow, so it has to run the same commands and tell
the truth about what ran. These tests use a stand-in for the shell; none runs a check."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import ci_local  # noqa: E402

PASSED = "Ran 171 tests in 12.300s\n\nOK (skipped=3)\n"
ABOUT = {
    "commit": "a" * 40, "tree": "b" * 40, "uncommitted": False, "ran_at": "2026-12-13T20:00:00+00:00",
    "machine": {"os": "darwin 27.3.0 arm64", "python": "3.15.2"},
}


def made(steps, **changes):
    return ci_local.record(steps=steps, **{**ABOUT, **changes})


class LocalCI(unittest.TestCase):
    def test_it_lists_every_command_the_workflow_runs_in_order(self):
        workflow = ci_local.workflow_commands((ROOT / ci_local.WORKFLOW).read_text())
        self.assertEqual(workflow, [step["command"] for step in ci_local.STEPS if step["workflow"]])
        self.assertTrue(any("option" not in step for step in ci_local.STEPS), "With no options, nothing would run.")
        makefile = (ROOT / "Makefile").read_text()
        for step in ci_local.STEPS:
            target = step["command"].split()[1]
            self.assertRegex(makefile, r"(?m)^{}:".format(target), "The Makefile has no such target.")

    def test_totals_come_from_every_unittest_run_in_the_output(self):
        self.assertEqual(ci_local.counts(PASSED), {"passed": 168, "failed": 0, "skipped": 3})
        failed = "Ran 10 tests in 0.5s\n\nFAILED (failures=1, errors=2, skipped=3)\n"
        self.assertEqual(ci_local.counts(failed), {"passed": 4, "failed": 3, "skipped": 3})
        self.assertEqual(ci_local.counts(PASSED + "noise\n" + failed), {"passed": 172, "failed": 3, "skipped": 6})
        self.assertEqual(ci_local.counts("Ran 1 test in 0.001s\n\nOK\n"), {"passed": 1, "failed": 0, "skipped": 0})
        self.assertIsNone(ci_local.counts("TLC finished"))

    def test_a_step_that_did_not_run_is_never_recorded_as_passed(self):
        seen = []

        def execute(command):
            seen.append(command)
            return (1 if command == "make verify-xcode" else 0), PASSED, 1.0

        steps = ci_local.run(ci_local.STEPS, {"xcode", "specs"}, execute)
        self.assertEqual(seen, ["make verify", "make verify-xcode"], "A step after a failure must not run.")
        self.assertEqual([step["state"] for step in steps], ["passed", "failed", "not run"])
        self.assertEqual(steps[2]["reason"], "An earlier step failed.")
        page = ci_local.markdown(made(steps))
        self.assertIn("### Local CI: failed", page)
        self.assertIn("| `make specs` | not run. An earlier step failed. |", page)
        self.assertEqual(ci_local.status(made(steps))["state"], "failure")

    def test_an_unasked_step_is_named_as_not_run_everywhere(self):
        steps = ci_local.run(ci_local.STEPS, set(), lambda command: (0, PASSED, 12.3))
        self.assertEqual([step["state"] for step in steps], ["passed", "not run", "not run"])
        record = made(steps)
        self.assertEqual(record["result"], "passed")
        page = ci_local.markdown(record)
        self.assertIn("| `make verify` | passed | 12 s | 168 passed, 3 skipped, 0 failed |", page)
        self.assertIn("| `make verify-xcode` | not run. Pass XCODE=1 to run it.", page)
        self.assertIn("GitHub did not run them.", page)
        self.assertNotIn("uncommitted", page)
        self.assertIn("uncommitted changes. They were not tested.", ci_local.markdown(made(steps, uncommitted=True)))
        line = ci_local.status(record)
        self.assertEqual((line["state"], line["context"]), ("success", "ci-local"))
        self.assertEqual(
            line["description"],
            "Not run by GitHub. make verify: 168 passed, 3 skipped, 0 failed. Not run: make verify-xcode, make specs.")
        self.assertLessEqual(len(line["description"]), 140)

    def test_a_run_in_which_nothing_ran_has_not_passed(self):
        only_options = [step for step in ci_local.STEPS if "option" in step]
        steps = ci_local.run(only_options, set(), lambda command: (0, "", 1.0))
        self.assertEqual(made(steps)["result"], "failed")

    def test_a_failed_test_fails_its_step_whatever_the_exit_code(self):
        steps = ci_local.run(ci_local.STEPS[:1], set(), lambda command: (0, "Ran 2 tests in 0.1s\n\nFAILED (errors=1)\n", 1.0))
        self.assertEqual(steps[0]["state"], "failed")
        self.assertEqual(made(steps)["result"], "failed")


if __name__ == "__main__":
    unittest.main()
