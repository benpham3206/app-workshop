"""The evidence tables in RELEASE.md are what `make evidence` writes from the committed records.

A table typed by hand goes stale, and a row nobody ran reads like one that passed. These tests
hold each block to its records, and hold the records to what their source said.
"""

import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import evidence  # noqa: E402

COMMIT = "c" * 40
LOCAL = {
    "schema_version": 1, "commit": COMMIT, "ran_at": "2026-12-14T00:00:00+00:00",
    "machine": {"os": "darwin 27.3.0 arm64", "python": "3.15.2"},
    "steps": [
        {"command": "make verify", "state": "passed", "exit": 0, "seconds": 1.0,
         "tests": {"passed": 12, "failed": 0, "skipped": 3}},
        {"command": "make specs", "state": "not run", "reason": "Pass SPECS=1 to run it."},
    ],
}
GITHUB = {
    "databaseId": 123, "attempt": 1, "headSha": COMMIT, "createdAt": "2026-12-14T01:00:00Z", "event": "pull_request",
    "url": "https://github.com/owner/name/actions/runs/123", "workflowName": "CI",
    "jobs": [{"name": "verify", "status": "completed", "conclusion": "skipped", "steps": []},
             {"name": "specs", "status": "completed", "conclusion": "cancelled"},
             {"name": "lint", "status": "completed", "conclusion": "neutral"}],
}


PARTLY = {"command": "make verify-xcode", "state": "partial", "exit": 0, "seconds": 95.1,
          "reason": "7 of its 9 checks were not run again, because nothing they read changed since each passed, at abc1234. Pass AGAIN=1 to run them.",
          "tests": {"passed": 2, "failed": 0, "skipped": 0, "unchanged": 7}}


def rows(*sources):
    return evidence.table([evidence.record(source) for source in sources])


class Blocks(unittest.TestCase):
    def test_each_block_in_release_md_is_what_the_records_give(self):
        text = (ROOT / "RELEASE.md").read_text(encoding="utf-8")
        self.assertEqual(text, evidence.rewrite(text, ROOT / evidence.RECORDS),
                         "RELEASE.md differs from its records. Run `make evidence`.")

    def test_each_folder_of_records_has_a_block(self):
        folders = {path.name for path in (ROOT / evidence.RECORDS).iterdir() if path.is_dir()}
        self.assertIn("0.2.1", folders)
        text = (ROOT / "RELEASE.md").read_text(encoding="utf-8")
        self.assertEqual({name for name, _, _ in evidence.blocks(text)}, folders)


class Rows(unittest.TestCase):
    def test_a_local_record_names_each_step_its_machine_its_counts_and_why_one_did_not_run(self):
        page = rows(LOCAL)
        self.assertIn("| `make verify` | `ccccccc` | darwin 27.3.0 arm64, Python 3.15.2 | passed "
                      "| 12 passed, 3 skipped, 0 failed |", page)
        self.assertIn("| `make specs` | `ccccccc` | darwin 27.3.0 arm64, Python 3.15.2 "
                      "| not run: Pass SPECS=1 to run it. |  |", page)

    def test_a_step_that_ran_in_part_reads_partial_with_the_number_that_did_not_run_again(self):
        page = rows({**LOCAL, "steps": [LOCAL["steps"][0], PARTLY]})
        self.assertIn("| `make verify-xcode` | `ccccccc` | darwin 27.3.0 arm64, Python 3.15.2 | partial: 7 of its 9 checks were not run again, "
                      "because nothing they read changed since each passed, at abc1234. Pass AGAIN=1 to run them. "
                      "| 2 passed, 0 skipped, 0 failed, 7 not run again |", page)
        self.assertNotIn("| passed | 2 passed", page, "the step is not a plain pass")
        self.assertIn("| 12 passed, 3 skipped, 0 failed |", page, "a record with nothing reused reads as it did")

    def test_a_record_cannot_call_a_partly_reused_step_passed_or_a_whole_one_partial(self):
        for change in ({"state": "passed"}, {"state": "partial", "tests": {"passed": 2, "failed": 0, "skipped": 0}},
                       {"tests": {"passed": 0, "failed": 0, "skipped": 0, "unchanged": 9}}, {"exit": 1},
                       {"tests": {"passed": 2, "failed": 1, "skipped": 0, "unchanged": 7}}, {"tests": {"passed": 2, "failed": 0, "skipped": 0, "unchanged": -1}}):
            with self.subTest(change):
                with self.assertRaises(evidence.Refused):
                    evidence.record({**LOCAL, "steps": [{**PARTLY, **change}]})

    def test_a_release_keeps_only_a_run_that_ran_every_check_unless_it_is_told_to_keep_a_partial_one(self):
        source = {**LOCAL, "steps": [LOCAL["steps"][0], PARTLY]}
        self.assertEqual(evidence.full(evidence.record(LOCAL)), [])
        self.assertEqual(evidence.full(evidence.record(source)), ["make verify-xcode: 7 of its 9 checks were not run again"])
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaisesRegex(evidence.Refused, "7 of its 9 checks were not run again.*AGAIN=1"):
                evidence.save(source, "9.9", Path(folder))
            self.assertFalse(list(Path(folder).rglob("*.json")), "nothing was kept")
            self.assertTrue(evidence.save(source, "9.9", Path(folder), partial=True).is_file())
            self.assertTrue(evidence.save(LOCAL, "9.9", Path(folder)).is_file())

    def test_each_record_kept_for_a_checkpoint_is_of_a_run_that_ran_every_check(self):
        for path in sorted((ROOT / evidence.RECORDS).rglob("*.json")):
            with self.subTest(path.name):
                self.assertEqual(evidence.full(evidence.record(json.loads(path.read_text(encoding="utf-8")))), [])

    def test_a_green_xcode_job_is_a_run_only_when_its_name_says_that_every_check_ran(self):
        """A job can pass because its checks passed earlier on the same inputs, and then nothing ran in it."""
        jobs = {"verify-xcode (perf, changed checks)": "not run", "verify-xcode (perf)": "not run", "verify-xcode (perf, every check)": "passed",
                "verify-xcode": "passed", "verify": "passed"}  # the last but one is the single job of 0.2 and 0.3, which ran every test
        for name, expected in jobs.items():
            with self.subTest(name):
                state, why = evidence.job_outcome({"name": name, "status": "completed", "conclusion": "success"})
                self.assertEqual(state, expected)
                self.assertEqual(bool(why), expected == "not run")
        self.assertEqual(evidence.job_outcome({"name": "verify-xcode (perf, every check)", "status": "completed", "conclusion": "failure"})[0], "failed")
        workflow = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        self.assertIn("    name: verify-xcode (${{ matrix.part }}, ${{ (github.event_name == 'push' || inputs.again) && 'every check' || 'changed checks' }})\n", workflow)

    def test_a_github_job_that_did_not_succeed_never_reads_as_passed(self):
        page = rows(GITHUB)
        where = "GitHub Actions, [run 123](https://github.com/owner/name/actions/runs/123)"
        for job, word in (("verify", "skipped"), ("specs", "cancelled"), ("lint", "neutral")):
            self.assertIn(f"| `CI / {job}` | `ccccccc` | {where} | not run: {word} |  |", page)
        self.assertNotIn("passed", page)
        succeeded = rows({**GITHUB, "jobs": [{"name": "verify", "status": "completed", "conclusion": "success"}]})
        self.assertIn(f"| {where} | passed | no count in the record |", succeeded)

    def test_a_record_that_claims_a_pass_it_cannot_show_is_refused(self):
        for change in ({"exit": 1}, {"exit": None}, {"tests": {"passed": 1, "failed": 1, "skipped": 0}},
                       {"tests": {"passed": 0, "failed": 0, "skipped": 3}}, {"tests": {"passed": 0, "failed": 0, "skipped": 0}},
                       {"state": "skipped"}):
            with self.subTest(change):
                steps = [{**LOCAL["steps"][0], **change}]
                with self.assertRaises(evidence.Refused):
                    evidence.record({**LOCAL, "steps": steps})

    def test_a_source_that_is_not_a_record_is_refused(self):
        for source in ({}, [], {**LOCAL, "commit": "abc"}, {**LOCAL, "steps": []}, {**GITHUB, "jobs": []},
                       {**GITHUB, "url": "javascript:alert(1)"}, {**GITHUB, "databaseId": "1/../.."}):
            with self.subTest(str(source)[:60]):
                with self.assertRaises(evidence.Refused):
                    evidence.record(source)

    def test_text_from_a_record_cannot_break_the_table_or_close_the_block(self):
        steps = [{"command": "make a|b", "state": "not run", "reason": "x\n<!-- /evidence: 0.2.1 -->\n| y"}]
        line = rows({**LOCAL, "steps": steps}).splitlines()[-1]
        self.assertNotIn("<!--", line)
        self.assertEqual(line.replace("\\|", "").count("|"), 6, line)


class Saving(unittest.TestCase):
    def test_a_saved_record_keeps_the_sources_words_and_the_block_is_written_from_it(self):
        with tempfile.TemporaryDirectory() as folder:
            records = Path(folder)
            path = evidence.save(GITHUB, "9.9", records)
            self.assertEqual(path, records / "9.9" / "github-run-123.json")
            kept = json.loads(path.read_text(encoding="utf-8"))
            self.assertEqual(kept["jobs"][0], {"name": "verify", "status": "completed", "conclusion": "skipped"})
            self.assertEqual(evidence.save(LOCAL, "9.9", records).name, "ci-local-cccccccccccc.json")
            text = "before\n<!-- evidence: 9.9 -->\nstale\n<!-- /evidence: 9.9 -->\nafter\n"
            written = evidence.rewrite(text, records)
            self.assertTrue(written.startswith("before\n<!-- evidence: 9.9 -->\n") and written.endswith(
                "<!-- /evidence: 9.9 -->\nafter\n"), written)
            self.assertNotIn("stale", written)
            self.assertIn("not run: skipped", written)
            self.assertEqual(written, evidence.rewrite(written, records))

    def test_a_block_with_no_records_or_no_end_is_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            for text in ("<!-- evidence: 9.9 -->\n<!-- /evidence: 9.9 -->\n", "<!-- evidence: 9.9 -->\n"):
                with self.subTest(text), self.assertRaises(evidence.Refused):
                    evidence.rewrite(text, Path(folder))

    def test_a_checkpoint_name_cannot_leave_the_records_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            records = Path(folder) / "release" / "records"  # a name that escapes stays inside `folder`
            for name in ("..", "../x", "9.9/..", ""):
                with self.subTest(name), self.assertRaises(evidence.Refused):
                    evidence.save(GITHUB, name, records)


if __name__ == "__main__":
    unittest.main()
