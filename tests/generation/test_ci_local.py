"""`make ci-local` stands in for the CI workflow, so it has to run the same commands and tell
the truth about what ran. These tests use a stand-in for the shell; none runs a check."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import ci_local  # noqa: E402
import evidence  # noqa: E402
import limits  # noqa: E402

PASSED = "Ran 171 tests in 12.300s\n\nOK (skipped=3)\n"
MACHINE = {"os": "darwin 27.3.0 arm64", "python": "3.15.2"}
ABOUT = {"commit": "a" * 40, "tree": "b" * 40, "uncommitted": False, "ran_at": "2026-12-13T20:00:00+00:00", "machine": MACHINE}


def made(steps, **changes):
    return ci_local.record(steps=steps, **{**ABOUT, **changes})


class LocalCI(unittest.TestCase):
    def test_it_was_read_against_the_workflow_as_it_is_now(self):
        workflow = (ROOT / ci_local.WORKFLOW).read_text()
        self.assertEqual(
            ci_local.sha256(workflow), ci_local.WORKFLOW_SHA256,
            "{} changed. A changed env, Python version, or setup step does not show in a list of commands. "
            "Read the change, bring STEPS and differences() in tooling/ci_local.py in line with it, "
            "then set WORKFLOW_SHA256 to the new hash.".format(ci_local.WORKFLOW))
        self.assertEqual(ci_local.workflow_commands(workflow), [step["command"] for step in ci_local.STEPS])
        self.assertTrue(any("option" not in step for step in ci_local.STEPS), "With no options, nothing would run.")
        makefile = (ROOT / "Makefile").read_text()
        for step in ci_local.STEPS:
            target = step["command"].split()[1]
            self.assertRegex(makefile, r"(?m)^{}:".format(target), "The Makefile has no such target.")
        self.assertIn("$(if $(filter 1,$(POST)),--post)", makefile, "POST=0 must not post.")

    def test_totals_come_from_every_unittest_run_in_the_output(self):
        self.assertEqual(ci_local.counts(PASSED), {"passed": 168, "failed": 0, "skipped": 3})
        failed = "Ran 10 tests in 0.5s\n\nFAILED (failures=1, errors=2, skipped=3)\n"
        self.assertEqual(ci_local.counts(failed), {"passed": 4, "failed": 3, "skipped": 3})
        self.assertEqual(ci_local.counts(PASSED + "noise\n" + failed), {"passed": 172, "failed": 3, "skipped": 6})
        self.assertEqual(ci_local.counts("Ran 1 test in 0.001s\n\nOK\n"), {"passed": 1, "failed": 0, "skipped": 0})
        self.assertIsNone(ci_local.counts("TLC finished"))
        # The real tail of `make verify`, with the lines unittest and the repository check print around it.
        real = ("test_update_reports_conflicts (test_scaffold.Update.test_update_reports_conflicts) ... ok\n\n"
                "----------------------------------------------------------------------\n"
                "Ran 177 tests in 85.630s\n\nOK (skipped=3)\nbash scripts/verify-repo.sh\nTracked secret scan: clean\nrepository contract: PASS\n")
        self.assertEqual(ci_local.counts(real), {"passed": 174, "failed": 0, "skipped": 3})

    def test_xcode_checks_that_did_not_run_again_are_never_counted_as_passed(self):
        line = "NOT RUN AGAIN  perf: nothing it reads changed since it passed at {} on 2026-12-15 at 10:41 UTC, in 87 s.\n"
        some = line.format("abc1234") + "PASSED         iphone, in 90 s.\nRan 2 tests in 95.1s\n\nOK (unchanged=7)\n"
        none = line.format("abc1234") + line.format("def5678 with uncommitted changes") + "Ran 0 tests in 1.900s\n\nNOTHING RAN (unchanged=9)\n"
        self.assertEqual(ci_local.counts(some), {"passed": 2, "failed": 0, "skipped": 0, "unchanged": 7})
        self.assertEqual(ci_local.counts(none), {"passed": 0, "failed": 0, "skipped": 0, "unchanged": 9})
        xcode = [step for step in ci_local.STEPS if step["command"] == "make verify-xcode"]
        ran = ci_local.run(xcode, {"xcode"}, lambda command: (0, some, 95.1))
        self.assertEqual(ran[0]["state"], "partial", "7 of its 9 checks rest on an earlier pass, so the step ran in part")
        self.assertEqual(ran[0]["reason"], "7 of its 9 checks were not run again, because nothing they read changed since each passed, at abc1234. "
                                           "Pass AGAIN=1 to run them.")
        self.assertEqual(made(ran)["result"], "partial")
        page = ci_local.markdown(made(ran))
        self.assertIn("### Local CI: partial\n", page)
        self.assertIn("| `make verify-xcode` | partial. 7 of its 9 checks were not run again", page)
        self.assertIn("2 passed, 0 skipped, 0 failed, 7 unchanged and not run again |", page)
        self.assertNotIn("passed.", page.split("| Step |")[0], "no headline reads it as a pass")
        unnamed_part = ci_local.run(xcode, {"xcode"}, lambda command: (0, "PASSED         iphone, in 90 s.\nRan 2 tests in 95.1s\n\nOK (unchanged=7)\n", 95.1))
        self.assertEqual(unnamed_part[0]["state"], "partial", "a run that does not name the earlier commit is still not a full pass")
        self.assertEqual(unnamed_part[0]["reason"], "7 of its 9 checks were not run again, because nothing they read changed since each passed. "
                                                    "Pass AGAIN=1 to run them.")
        failing = ci_local.run(xcode, {"xcode"}, lambda command: (1, some, 95.1))
        self.assertEqual(failing[0]["state"], "failed", "a failure outranks a partial run")
        same = ci_local.run(xcode, {"xcode"}, lambda command: (0, none, 1.9))
        self.assertEqual(same[0]["state"], "not run")
        self.assertEqual(same[0]["reason"], "Nothing that its 9 checks read changed since each passed, at abc1234 and def5678 with uncommitted changes. "
                                            "Pass AGAIN=1 to run them.")
        self.assertEqual(made(same)["result"], "failed", "a record in which nothing ran is not a pass")
        self.assertEqual(evidence.record(made(same))["steps"][0]["state"], "not run", "and no release table reads it as one")
        unnamed = ci_local.run(xcode, {"xcode"}, lambda command: (0, "Ran 0 tests in 1.9s\n\nNOTHING RAN (unchanged=9)\n", 1.9))
        self.assertEqual(unnamed[0]["state"], "failed", "with no commit named, nothing says what passed")
        failed = ci_local.run(xcode, {"xcode"}, lambda command: (1, none, 1.9))
        self.assertEqual(failed[0]["state"], "failed")

    def test_an_expected_failure_is_not_counted_as_passed(self):
        output = "Ran 5 tests in 0.1s\n\nOK (skipped=1, expected failures=2)\n"
        self.assertEqual(ci_local.counts(output), {"passed": 2, "failed": 0, "skipped": 3})
        output = "Ran 5 tests in 0.1s\n\nFAILED (unexpected successes=1)\n"
        self.assertEqual(ci_local.counts(output), {"passed": 4, "failed": 1, "skipped": 0})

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
        self.assertIn("### Local CI: failed, 1 of 3 steps not run\n", page)
        self.assertIn("| `make specs` | not run. An earlier step failed. |", page)

    def test_an_unasked_step_is_named_as_not_run_everywhere(self):
        steps = ci_local.run(ci_local.STEPS, set(), lambda command: (0, PASSED, 12.3))
        self.assertEqual([step["state"] for step in steps], ["passed", "not run", "not run"])
        differs = ci_local.differences("jobs:\n  verify:\n    runs-on: ubuntu-latest\n", MACHINE)
        self.assertEqual(differs, [
            "The workflow runs `make verify` and `make specs` on ubuntu-latest. "
            "This run used darwin 27.3.0 arm64 with Python 3.15.2."])
        self.assertEqual(ci_local.differences("    runs-on: ubuntu-latest\n", {"os": "linux 6.8.0 x86_64", "python": "3.12.3"}), [])
        record = made(steps, differs=differs)
        self.assertEqual(record["result"], "passed")
        page = ci_local.markdown(record)
        self.assertIn("### Local CI: passed, 2 of 3 steps not run\n", page)
        self.assertIn("| `make verify` | passed | 12 s | 168 passed, 3 skipped, 0 failed |", page)
        self.assertIn("| `make verify-xcode` | not run. Pass XCODE=1 to run it.", page)
        self.assertIn("GitHub did not run them.\nThe workflow runs `make verify` and `make specs` on ubuntu-latest.", page)
        self.assertNotIn("uncommitted", page)
        self.assertIn("uncommitted changes. They were not tested.", ci_local.markdown(made(steps, uncommitted=True)))

    def test_posting_leaves_a_comment_and_never_a_passing_check(self):
        # Rule: the author of a change does not certify it. A status named like CI would show a green tick.
        steps = ci_local.run(ci_local.STEPS, set(), lambda command: (0, PASSED, 12.3))
        record = made(steps)
        command = ci_local.posting(record, "owner/name")
        self.assertEqual(command[:3], ["gh", "api", "repos/owner/name/commits/{}/comments".format(record["commit"])])
        self.assertEqual(command[3:], ["-f", "body=" + ci_local.markdown(record)])
        self.assertIn("### Local CI: passed, 2 of 3 steps not run", command[-1])
        self.assertIn("GitHub did not run them.", command[-1])
        source = (ROOT / "tooling/ci_local.py").read_text()
        self.assertNotIn("/statuses/", source)
        self.assertNotIn("check-runs", source)
        self.assertFalse(hasattr(ci_local, "status"))

    def test_a_run_in_which_nothing_ran_has_not_passed(self):
        only_options = [step for step in ci_local.STEPS if "option" in step]
        steps = ci_local.run(only_options, set(), lambda command: (0, "", 1.0))
        self.assertEqual(made(steps)["result"], "failed")

    def test_a_failed_test_fails_its_step_whatever_the_exit_code(self):
        steps = ci_local.run(ci_local.STEPS[:1], set(), lambda command: (0, "Ran 2 tests in 0.1s\n\nFAILED (errors=1)\n", 1.0))
        self.assertEqual(steps[0]["state"], "failed")
        self.assertEqual(made(steps)["result"], "failed")

    def test_a_step_that_should_run_tests_fails_when_it_counts_none(self):
        for output in ("", "Ran 0 tests in 0.000s\n\nOK\n", "Ran 3 tests in 0.1s\n\nOK (skipped=3)\n"):
            with self.subTest(output=output):
                step = ci_local.run(ci_local.STEPS[:1], set(), lambda command, output=output: (0, output, 1.0))[0]
                self.assertEqual(step["state"], "failed")
                self.assertEqual(step["reason"], "It ran no tests, or printed no count of them.")
        specs = [step for step in ci_local.STEPS if step["command"] == "make specs"]
        step = ci_local.run(specs, {"specs"}, lambda command: (0, "Specs: every spec passed, and every mutant failed.", 5.0))[0]
        self.assertEqual(step["state"], "passed", "A step that runs no unit tests is judged by its exit code.")

    def test_a_record_goes_only_to_a_github_repository(self):
        for remote in ("https://github.com/owner/name.git", "git@github.com:owner/name.git",
                       "https://token@github.com/owner/name", "ssh://git@github.com/owner/name.git"):
            self.assertEqual(ci_local.slug(remote), "owner/name", remote)
        for remote in ("https://evilgithub.com/owner/name", "https://github.com.evil.example/owner/name",
                       "git@gitlab.com:owner/name.git", "/local/path", "https://github.com/owner"):
            self.assertIsNone(ci_local.slug(remote), remote)

    def test_xcode_step_is_always_not_run_on_windows_with_reason(self):
        win_machine = {"os": "windows 11 AMD64", "python": "3.14.0"}
        seen = []
        steps = ci_local.run(
            ci_local.STEPS,
            {"xcode"},
            lambda command: (seen.append(command), (0, PASSED, 1.0))[1],
            machine_os=win_machine["os"],
        )
        self.assertEqual(seen, ["make verify"])
        self.assertEqual(steps[1]["state"], "not run")
        self.assertIn("Xcode runs only on macOS", steps[1]["reason"])
        self.assertIn("windows 11 AMD64", steps[1]["reason"])
        page = ci_local.markdown(made(steps, machine=win_machine))
        self.assertIn("| `make verify-xcode` | not run. Xcode runs only on macOS. This machine runs windows 11 AMD64. |", page)

    def test_resolve_command_falls_back_to_python_runner_without_make(self):
        invocation, use_shell = ci_local.resolve_command("make verify", ROOT, has_make=False)
        self.assertFalse(use_shell)
        self.assertEqual(invocation[0], sys.executable)
        self.assertIn("run_tests.py", invocation[1])
        self.assertIn("--verify-repo", invocation)
        direct, direct_shell = ci_local.resolve_command("make verify", ROOT, has_make=True)
        self.assertTrue(direct_shell)
        self.assertEqual(direct, "make verify")
        differs = ci_local.differences("    runs-on: ubuntu-latest\n", {"os": "windows 11 AMD64", "python": "3.14.0"}, has_make=False)
        self.assertTrue(any("GNU make is not installed" in line for line in differs))

    def test_parallel_runner_reports_failure_when_a_test_fails(self):
        import subprocess
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            failing = Path(directory) / "test_boom.py"
            failing.write_text(
                "import unittest\n"
                "class Boom(unittest.TestCase):\n"
                "    def test_fails(self):\n"
                "        self.fail('planted failure')\n",
                encoding="utf-8",
            )
            proc = subprocess.run(
                [sys.executable, str(ROOT / "tooling/run_tests.py"), directory],
                capture_output=True,
                text=True,
                check=False, timeout=limits.TOOL
            )
            self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            self.assertEqual(ci_local.counts(proc.stdout), {"passed": 0, "failed": 1, "skipped": 0})


if __name__ == "__main__":
    unittest.main()
