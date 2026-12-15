"""`make audit` in a generated app: Apple's accessibility audit on the first screen, Settings, and the first-run questions.

The Xcode run itself is in `test_the_audit_finds_nothing_to_fix_on_the_iphone_simulator`, which `make verify-xcode` turns on.
"""

import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

import limits
from test_perf import generate
from test_run_limited import fake_xcodebuild

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "templates" / "starters" / "apple" / "AppUITests" / "AccessibilityAuditTests.swift"
FIRST_RUN = [{"id": "name", "title": "What should we call you?", "kind": "text", "optional": True}]


def run_audit(app, environment, *arguments):
    return subprocess.run(["make", "audit", *arguments], check=False, cwd=app, env=environment, capture_output=True, text=True, timeout=limits.TOOL)


@unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX sh")
class TheCommand(unittest.TestCase):
    def test_it_runs_only_the_audit_tests_one_at_a_time_and_says_where_the_log_is(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            arguments = Path(directory) / "arguments"
            environment = fake_xcodebuild(directory, f"printf '%s\\n' \"$@\" > '{arguments}'\n")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            passed = arguments.read_text().splitlines()
            self.assertIn("-only-testing:NeutralPreviewUITests/AccessibilityAuditTests", passed)
            self.assertEqual(passed[passed.index("-parallel-testing-enabled") + 1], "NO")
            self.assertEqual(passed[-1], "test")
            self.assertIn("The audit found nothing to fix on iphone.", result.stdout)

    def test_a_fault_the_audit_finds_fails_the_command_and_it_claims_nothing(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            environment = fake_xcodebuild(directory, "echo 'AUDIT the first screen: contrast Text is low in contrast'\nexit 65\n")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("nothing to fix", result.stdout)
            log = (app / "docs" / "quality" / "evidence" / "iphone-audit.log").read_text()
            self.assertIn("AUDIT the first screen: contrast", log, "the log names each issue")

    def test_it_needs_a_screen_to_read_so_a_mac_is_refused_before_xcode_starts(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios", "macos"], modules=[])
            started = Path(directory) / "started"
            environment = fake_xcodebuild(directory, f"touch '{started}'\n")
            result = run_audit(app, environment, "DEVICE=mac")
            self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
            self.assertIn("The audit runs on iphone or ipad, not mac.", result.stderr)
            self.assertFalse(started.exists(), "xcodebuild started for a device the audit cannot read")

    def test_make_perf_runs_the_measures_alone(self):
        """The audit tests share the UI test bundle, and a measure is no place to drive Settings."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            arguments = Path(directory) / "arguments"
            environment = fake_xcodebuild(directory, f"printf '%s\\n' \"$@\" > '{arguments}'\n")
            subprocess.run(["make", "perf", "DEVICE=iphone"], check=False, cwd=app, env=environment, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertIn("-only-testing:NeutralPreviewUITests/PerformanceTests", arguments.read_text().splitlines())

    def test_make_test_and_ci_leave_the_audit_out(self):
        with tempfile.TemporaryDirectory() as directory:
            run = (generate(directory, platforms=["ios", "macos"], modules=[]) / "scripts" / "run.sh").read_text()
        self.assertIn('-skip-testing:"${scheme}UITests"', run)
        self.assertIn('-skip-testing:"${app_scheme}UITests"', run)


class TheTests(unittest.TestCase):
    def test_the_iphone_bundle_holds_the_audit_and_the_first_run_questions_come_with_their_module(self):
        with tempfile.TemporaryDirectory() as plain, tempfile.TemporaryDirectory() as asked:
            few = generate(plain, platforms=["ios"], modules=[])
            many = generate(asked, platforms=["ios"], modules=["first-run"], first_run=FIRST_RUN)
            for app in (few, many):
                text = (app / "AppUITests" / "AccessibilityAuditTests.swift").read_text(encoding="utf-8")
                self.assertIn("performAccessibilityAudit(for: .all)", text)
                self.assertIn("func testFirstScreen", text)
                self.assertIn("func testSettings", text)
                self.assertRegex(text, r"#if MODULE_FIRST_RUN\n(?:.*\n)*?    /// Starts the first run again[^\n]*\n(?:.*\n)*?    @MainActor func testFirstRunQuestions")
            self.assertNotIn("MODULE_FIRST_RUN", (few / "App.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8"))
            self.assertIn("MODULE_FIRST_RUN", (many / "App.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8"))

    def test_no_audit_type_and_no_screen_is_filtered_until_an_element_and_a_reason_are_named(self):
        """A filter on a whole audit type hides the next fault of that type, so the starter ships with none."""
        text = SOURCE.read_text(encoding="utf-8")
        found = re.search(r"func isNotAFault\(.*?\) -> Bool \{(.*?)\n    \}", text, re.S)
        if found is None:
            self.fail(f"{SOURCE.name} has no func isNotAFault that ends the way this test reads it")
        self.assertEqual(found.group(1).strip(), "false")
        self.assertIn("for: .all", text)
        self.assertNotIn("for: .contrast", text)
        self.assertNotIn("for: [", text)


class OnTheSimulator(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build and test with Xcode")
    def test_the_audit_finds_nothing_to_fix_on_the_iphone_simulator(self):
        """The first screen, Settings, and each first-run question, on an app that has the first-run module."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=["first-run", "notifications", "mascot", "badges"], first_run=FIRST_RUN)
            result = limits.xcode(self, ["make", "audit", "DEVICE=iphone"], app)
            self.assertEqual(result.returncode, 0, result.stdout[-6000:] + result.stderr[-3000:])
            self.assertIn("The audit found nothing to fix on iphone.", result.stdout)
            log = (app / "docs" / "quality" / "evidence" / "iphone-audit.log").read_text()
            self.assertNotIn("AUDIT ", log)
            for test in ("testFirstScreen", "testSettings", "testFirstRunQuestions"):
                self.assertRegex(log, rf"Test case '.*{test}\(\)' passed", f"{test} ran and passed")


if __name__ == "__main__":
    unittest.main()
