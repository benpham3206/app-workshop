"""`make merge-ready` says a pull request is ready only when every required check succeeded on its
head commit and it is not a draft. A check that was skipped, cancelled, or never ran is not a pass.

The two files under fixtures/ are GitHub's own answers, saved with `--save` on 2026-12-14. No test
calls GitHub.
"""

import io
import json
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from typing import Optional

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import merge_ready  # noqa: E402

FIXTURES = Path(__file__).resolve().parent / "fixtures"
SKIPPED = FIXTURES / "pull-request-only-check-skipped.json"
SUCCESS = FIXTURES / "pull-request-every-check-success.json"
HEAD, OLD = "a" * 40, "b" * 40


def run(name, conclusion: Optional[str] = "SUCCESS", status="COMPLETED", number=1, workflow="CI", app: Optional[int] = 15368):
    return {"__typename": "CheckRun", "name": name, "databaseId": number, "status": status, "conclusion": conclusion,
            "checkSuite": {"workflowRun": {"workflow": {"name": workflow}}, "app": app and {"databaseId": app}}}


def commit(oid, *checks, more=False):
    rollup = {"contexts": {"pageInfo": {"hasNextPage": more}, "nodes": list(checks)}} if checks else None
    return {"commit": {"oid": oid, "statusCheckRollup": rollup}}


def state(*commits, draft=False, required=("verify",), head=HEAD):
    rules = [{"type": "required_status_checks",
              "parameters": {"required_status_checks": [{"context": name} for name in required]}}]
    pull = {"number": 7, "isDraft": draft, "headRefOid": head, "baseRefName": "main", "commits": {"nodes": list(commits)}}
    return {"repository": "owner/name", "pull_request": pull, "rules": rules}


def command(*arguments):
    out = io.StringIO()
    with redirect_stdout(out):
        code = merge_ready.main(list(arguments))
    return code, out.getvalue()


class SavedCases(unittest.TestCase):
    def test_the_real_pull_request_whose_only_check_was_skipped_is_refused(self):
        saved = json.loads(SKIPPED.read_text(encoding="utf-8"))
        head = saved["pull_request"]["headRefOid"]
        checks = saved["pull_request"]["commits"]["nodes"][-1]["commit"]["statusCheckRollup"]["contexts"]["nodes"]
        self.assertEqual([check["conclusion"] for check in checks], ["SKIPPED"], "the saved case lost its subject")
        self.assertFalse(saved["pull_request"]["isDraft"], "a draft would hide which rule refused it")
        code, out = command("--state", str(SKIPPED))
        self.assertEqual(code, 1, out)
        self.assertRegex(out, r"(?m)^not run +verify +required +skipped$")
        self.assertRegex(out, rf"(?m)^NOT READY on {head[:7]}\.")
        self.assertNotRegex(out, r"(?m)^passed ")

    def test_the_real_pull_request_whose_every_check_succeeded_passes(self):
        saved = json.loads(SUCCESS.read_text(encoding="utf-8"))
        checks = saved["pull_request"]["commits"]["nodes"][-1]["commit"]["statusCheckRollup"]["contexts"]["nodes"]
        self.assertTrue(checks)
        self.assertEqual({check["conclusion"] for check in checks}, {"SUCCESS"})
        code, out = command("--state", str(SUCCESS))
        self.assertEqual(code, 0, out)
        self.assertRegex(out, r"(?m)^passed +verify +required$")
        self.assertRegex(out, rf"(?m)^READY on {saved['pull_request']['headRefOid'][:7]}\.")


class Readiness(unittest.TestCase):
    def refused(self, saved, line, require=()):
        lines, ready = merge_ready.verdict(saved, require)
        out = "\n".join(lines)
        self.assertFalse(ready, out)
        self.assertRegex(out, "(?m)" + line)
        return out

    def test_every_conclusion_but_success_is_named_and_refused(self):
        for conclusion, word in (("SKIPPED", "not run"), ("NEUTRAL", "not run"), ("CANCELLED", "not run"),
                                 ("STALE", "not run"), ("FAILURE", "failed"), ("TIMED_OUT", "failed"),
                                 ("STARTUP_FAILURE", "failed"), ("ACTION_REQUIRED", "failed"), ("SOMETHING_NEW", "failed"),
                                 (None, "failed")):
            with self.subTest(conclusion):
                named = conclusion.lower() if conclusion else "no conclusion"
                self.refused(state(commit(HEAD, run("verify", conclusion))), rf"^{word} +verify +required +{named}$")

    def test_an_unfinished_check_has_not_run(self):
        self.refused(state(commit(HEAD, run("verify", None, status="IN_PROGRESS"))), r"^not run +verify .*in_progress")

    def test_a_missing_check_is_named_as_missing(self):
        self.refused(state(commit(HEAD, run("specs"))), r"^not run +verify +required +missing")
        self.refused(state(commit(HEAD)), r"^not run +verify +required +missing")

    def test_a_check_on_another_commit_than_the_head_does_not_count(self):
        saved = state(commit(OLD, run("verify")), commit(HEAD))
        self.refused(saved, rf"^not run +verify +required +missing.*passed on {OLD[:7]}, another commit than the head {HEAD[:7]}")
        moved = state(commit(OLD, run("verify")), head=HEAD)
        self.refused(moved, rf"^not run +verify .*on {OLD[:7]}, another commit than the head")

    def test_a_draft_is_refused_even_when_every_check_passed(self):
        self.refused(state(commit(HEAD, run("verify")), draft=True), r"^NOT READY .*draft")
        self.assertTrue(merge_ready.verdict(state(commit(HEAD, run("verify"))))[1])

    def test_no_required_check_is_never_ready(self):
        self.refused(state(commit(HEAD, run("verify")), required=()), r"^NOT READY .*No required check")

    def test_a_name_given_on_the_command_line_is_added_to_githubs_and_cannot_replace_them(self):
        saved = state(commit(HEAD, run("verify"), run("specs", "SKIPPED")))
        self.assertTrue(merge_ready.verdict(saved)[1])
        out = self.refused(saved, r"^not run +specs +required +skipped$", require=["specs"])
        self.assertRegex(out, r"(?m)^passed +verify +required$")
        self.refused(state(commit(HEAD, run("specs"))), r"^not run +verify +required +missing", require=["specs"])

    def test_a_check_that_is_not_required_is_shown_and_counted_in_the_last_line(self):
        lines, ready = merge_ready.verdict(state(commit(HEAD, run("verify"), run("verify-xcode", "SKIPPED"))))
        self.assertTrue(ready)
        self.assertRegex("\n".join(lines), r"(?m)^not run +verify-xcode +not required +skipped$")
        self.assertIn("Not required and not passed: verify-xcode.", lines[-1])

    def test_the_newest_run_of_a_check_decides(self):
        again = state(commit(HEAD, run("verify", "SKIPPED", number=1), run("verify", number=2)))
        self.assertTrue(merge_ready.verdict(again)[1])
        for conclusion in ("SKIPPED", "CANCELLED", "FAILURE"):
            with self.subTest(conclusion):
                self.refused(state(commit(HEAD, run("verify", number=1), run("verify", conclusion, number=2))),
                             rf"^(not run|failed) +verify +required +{conclusion.lower()}$")

    def test_a_second_check_of_the_same_name_cannot_hide_a_skipped_one(self):
        status = {"__typename": "StatusContext", "context": "verify", "state": "SUCCESS", "createdAt": "2026-12-14T00:00:00Z"}
        self.refused(state(commit(HEAD, run("verify", "SKIPPED"), status)), r"^not run +verify +required +skipped$")
        self.refused(state(commit(HEAD, run("verify", "SKIPPED"), run("verify", number=2, workflow="Other"))),
                     r"^not run +verify +required +skipped$")

    def test_a_check_the_rule_ties_to_an_app_counts_only_from_that_app(self):
        # "integration_id" in a ruleset names the app that has to report the check.
        status = {"__typename": "StatusContext", "context": "verify", "state": "SUCCESS", "createdAt": "2026-12-14T00:00:00Z"}

        def tied(*checks):
            saved = state(commit(HEAD, *checks))
            saved["rules"][0]["parameters"]["required_status_checks"] = [{"context": "verify", "integration_id": 17}]
            return saved

        self.assertTrue(merge_ready.verdict(tied(run("verify", app=17)))[1])
        for other in (status, run("verify", app=15368), run("verify", app=None)):
            with self.subTest(other["__typename"]):
                self.refused(tied(other), r"^not run +verify +required +missing: .*app 17")
        # An old saved file does not say which app reported a check, so it cannot show that the rule is met.
        unnamed = run("verify")
        del unnamed["checkSuite"]["app"]
        self.refused(tied(unnamed), r"^not run +verify +required +missing: .*app 17")
        # The other one is still shown, and it can block on its own name when it failed.
        self.refused(tied(run("verify", app=17), run("verify", "FAILURE", number=2, workflow="Other")), r"^failed +verify")

    def test_a_list_of_checks_that_was_cut_off_is_not_ready(self):
        self.refused(state(commit(HEAD, run("verify"), more=True)), r"^NOT READY .*more checks than")

    def test_a_state_that_cannot_be_read_exits_2(self):
        code, _ = command("--state", str(FIXTURES / "no-such-file.json"))
        self.assertEqual(code, 2)


if __name__ == "__main__":
    unittest.main()
