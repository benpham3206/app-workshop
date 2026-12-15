import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from textwrap import dedent

from test_scaffold import ROOT
import limits


REPORT = ROOT / "tooling/report_apple_guidance.py"
WORKFLOW = ROOT / ".github/workflows/apple-guidance.yml"
HIG_CHANGE = (
    "  changed: https://developer.apple.com/design/human-interface-guidelines/alerts (read by: copy rules)\n"
    "hig-coverage: 1 of 166 pages differ from the ledger of 2026-12-13. "
    "Read each one, update what reads it, then run `make hig-coverage`.\n"
)
SDK_CHANGE = (
    "apple-deprecations: the committed rules are from Xcode 27.2 Build version 27B52; "
    "this Mac has Xcode 27.3 Build version 27C1.\n"
    "  + type-OldView\n"
    "Run `make apple-deprecations`, read the diff, and commit it.\n"
)


class AppleGuidanceWorkflow(unittest.TestCase):
    def test_only_hig_runs_on_the_monthly_schedule(self):
        workflow = WORKFLOW.read_text()
        triggers = workflow.split("\non:\n", 1)[1].split("\npermissions:\n", 1)[0]
        self.assertEqual(triggers.strip(), "schedule:\n    - cron: '17 8 1 * *'\n  workflow_dispatch:")
        self.assertIn("\npermissions:\n  contents: read\n  issues: write\n\n", workflow)
        self.assertIn("\nconcurrency:\n  group: apple-guidance\n  cancel-in-progress: true\n", workflow)
        hig, sdk = workflow.split("\n  sdk:\n", 1)
        self.assertIn("runs-on: ubuntu-latest", hig)
        self.assertIn("tooling/apple_hig.py --check", hig)
        self.assertIn("tooling/report_apple_guidance.py hig", hig)
        jobs = re.split(r"(?m)^  ([\w-]+): *$", workflow.split("\njobs:\n", 1)[1])
        scheduled = [name for name, job in zip(jobs[1::2], jobs[2::2], strict=True)
                     if "\n    if: github.event_name == 'workflow_dispatch'\n" not in job]
        self.assertEqual(scheduled, ["hig"], "only the guidelines job may run on the schedule")
        self.assertIn("runs-on: xcode-27", sdk)
        self.assertIn("DEVELOPER_DIR: /Applications/Xcode_27.2.app/Contents/Developer", sdk)
        self.assertIn("tooling/apple_sdk.py --check", sdk)
        self.assertIn("tooling/report_apple_guidance.py sdk", sdk)
        for job in (hig, sdk):
            self.assertRegex(job, r"(?m)^    timeout-minutes: [1-9][0-9]*$")


class AppleGuidanceReports(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        directory = Path(temporary.name)
        self.output = directory / "check.log"
        self.posts = directory / "posts.jsonl"
        self.issues = directory / "issues.json"
        self.issues.write_text("[[]]")
        gh = directory / "gh"
        gh.write_text(f"#!{sys.executable}\n" + dedent("""\
            import json
            import sys
            from pathlib import Path

            directory = Path(__file__).parent
            args = sys.argv[1:]
            issues = directory / "issues.json"
            if args[0] == "api":
                assert args == [
                    "api", "--paginate", "--slurp",
                    "repos/example/workshop/issues?state=open&per_page=100",
                ]
                print(issues.read_text())
                sys.exit()
            assert args[-4:] == ["--repo", "example/workshop", "--body-file", "-"]
            body = sys.stdin.read()
            if args[:2] == ["issue", "create"]:
                pages = json.loads(issues.read_text())
                pages[-1].append({"number": 42, "body": body, "user": {"login": "github-actions[bot]"}})
                issues.write_text(json.dumps(pages))
            with (directory / "posts.jsonl").open("a") as log:
                log.write(json.dumps([args, body]) + "\\n")
            """))
        gh.chmod(0o755)
        self.gh = gh
        self.env = {**os.environ, "PATH": str(directory), "GITHUB_REPOSITORY": "example/workshop"}

    def report(self, check, status, output):
        self.output.write_text(output)
        if os.name == "nt":
            # Windows cannot execute extensionless shebang scripts, and cmd.exe splits `&` in URLs.
            launcher = (
                "import runpy, subprocess, sys\n"
                "real_run = subprocess.run\n"
                f"fake_gh = {str(self.gh)!r}\n"
                "def wrapped(cmd, *a, **kw):\n"
                "    if isinstance(cmd, list) and cmd and cmd[0] == 'gh':\n"
                "        cmd = [sys.executable, fake_gh, *cmd[1:]]\n"
                "    return real_run(cmd, *a, **kw)\n"
                "subprocess.run = wrapped\n"
                f"sys.argv = [{str(REPORT)!r}, {check!r}, {str(status)!r}, {str(self.output)!r}]\n"
                f"runpy.run_path({str(REPORT)!r}, run_name='__main__')\n"
            )
            return subprocess.run(
                [sys.executable, "-c", launcher],
                check=False, env=self.env, capture_output=True, text=True, timeout=limits.TOOL
            )
        return subprocess.run(
            [sys.executable, REPORT, check, str(status), self.output],
            check=False, env=self.env, capture_output=True, text=True, timeout=limits.TOOL
        )

    def test_matching_checks_leave_issues_alone(self):
        samples = {
            "hig": "hig-coverage: 0 of 166 pages differ from the ledger of 2026-12-13.\n",
            "sdk": "apple-deprecations: 80 rules match Xcode 27.2 Build version 27B52\n",
        }
        for check, output in samples.items():
            with self.subTest(check=check):
                result = self.report(check, 0, output)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(output.strip(), result.stdout)
        self.assertFalse(self.posts.exists())

    def test_check_errors_fail_without_posting(self):
        samples = (
            ("hig", 2, "hig-coverage: Cannot read the index from developer.apple.com.\n"),
            ("sdk", 2, "apple-deprecations: xcodebuild is not available.\n"),
            ("hig", 1, "Traceback (most recent call last):\nKeyError: 'topicSections'\n"),
            ("sdk", 1, "Traceback (most recent call last):\nValueError: Invalid SDK record.\n"),
        )
        for check, status, output in samples:
            with self.subTest(check=check, status=status):
                result = self.report(check, status, output)
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertIn(output.splitlines()[-1], result.stdout + result.stderr)
        self.assertFalse(self.posts.exists())

    def test_each_difference_opens_an_issue_and_a_repeat_comments(self):
        self.issues.write_text(json.dumps([[{"number": 1, "body": None, "user": None}], []]))
        for check, output in (("hig", HIG_CHANGE), ("sdk", SDK_CHANGE)):
            with self.subTest(check=check):
                for _ in range(2):
                    result = self.report(check, 1, output)
                    self.assertEqual(result.returncode, 0, result.stderr)
        posts = [json.loads(line) for line in self.posts.read_text().splitlines()]
        self.assertEqual([args[:2] for args, _ in posts], [["issue", "create"], ["issue", "comment"]] * 2)
        for index, output in ((0, HIG_CHANGE), (2, SDK_CHANGE)):
            self.assertEqual(posts[index + 1][0][2], "42")
            for _, body in posts[index:index + 2]:
                for line in output.splitlines():
                    self.assertIn(line, body)

    def test_a_different_report_opens_its_own_issue(self):
        for output in (HIG_CHANGE, HIG_CHANGE.replace("alerts", "buttons")):
            result = self.report("hig", 1, output)
            self.assertEqual(result.returncode, 0, result.stderr)
        posts = [json.loads(line) for line in self.posts.read_text().splitlines()]
        self.assertEqual([args[:2] for args, _ in posts], [["issue", "create"]] * 2)

    def test_an_issue_lookup_failure_prevents_posting(self):
        self.issues.unlink()
        result = self.report("hig", 1, HIG_CHANGE)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.posts.exists())
