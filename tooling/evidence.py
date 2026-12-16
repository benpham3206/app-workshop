"""`make evidence`: write the check tables in RELEASE.md from committed records of runs.

A release claim rests on a record of a run, not on a sentence typed by hand. `save` reads a record
that `make ci-local` wrote, or the output of `gh run view`, and keeps its small form under
docs/release/records/CHECKPOINT/. `write` rewrites each marked block in RELEASE.md from those
files. Only a success reads as passed. A run that rested some checks on an earlier pass reads as
partial, and a checkpoint keeps only a run of every check unless `save` is told `--partial`. This
tool calls nothing over the network.

    python3 tooling/evidence.py save [--partial] CHECKPOINT FILE    FILE is a path, or - for standard input
    python3 tooling/evidence.py write

For a GitHub run, FILE is the output of:

    gh run view ID --json attempt,createdAt,databaseId,event,headSha,jobs,url,workflowName
"""

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RECORDS = "docs/release/records"
PAGE = "RELEASE.md"
PASSED, PARTIAL, FAILED, NOT_RUN = "passed", "partial", "failed", "not run"


class Refused(Exception):
    """The input cannot back a row of a table."""


def outcome(status, conclusion):
    """(passed, failed, or not run, and why) from a check's own words. Only success passes."""
    status, conclusion = (status or "").lower(), (conclusion or "").lower()
    if status != "completed":
        return NOT_RUN, "it has not finished, and its status is {}".format(status or "unknown")
    if conclusion == "success":
        return PASSED, ""
    if conclusion in ("skipped", "neutral", "cancelled", "stale"):
        return NOT_RUN, conclusion
    return FAILED, conclusion or "no conclusion"


def job_outcome(job):
    """The outcome of one job of a workflow run. An Xcode or TLC job can succeed with an earlier pass on the
    same inputs, so it counts as a run only when its name says that every check ran."""
    state, why = outcome(job["status"], job["conclusion"])
    if state == PASSED and job["name"].startswith(("verify-xcode (", "specs (")) and not job["name"].endswith(", every check)"):
        return NOT_RUN, "a check in it may rest on an earlier pass. Run the workflow with `again` on, or push the tag"
    return state, why


def record(source):
    """The small form of a ci-local record, a `gh run view --json` answer, or a saved record."""
    try:
        if "steps" in source:
            made = {
                "kind": "ci-local", "commit": source["commit"], "ran_at": source["ran_at"],
                "machine": {key: source["machine"][key] for key in ("os", "python", "xcode") if key in source["machine"]},
                "steps": [{key: step[key] for key in ("command", "state", "reason", "exit", "tests") if key in step}
                          for step in source["steps"]],
            }
        elif "headSha" in source:
            made = {
                "kind": "github-run", "commit": source["headSha"], "ran_at": source["createdAt"],
                "run": source["databaseId"], "attempt": source["attempt"], "event": source["event"],
                "workflow": source["workflowName"], "url": source["url"],
                "jobs": [{key: job[key] for key in ("name", "status", "conclusion")} for job in source["jobs"]],
            }
        else:
            made = source
        _check(made)
    except (KeyError, TypeError, AttributeError) as error:
        raise Refused("not a ci-local record or a `gh run view --json` answer: {!r}".format(error)) from error
    return made


def _check(made):
    if not re.fullmatch(r"[0-9a-f]{40}", made["commit"]):
        raise Refused("the commit is not a full commit id")
    if not isinstance(made["ran_at"], str):
        raise Refused("ran_at is not a time")
    if made["kind"] == "ci-local":
        if not made["steps"] or not made["machine"]["os"] or not made["machine"]["python"]:
            raise Refused("the record names no step or no machine")
        for step in made["steps"]:
            tests = step.get("tests")
            if tests and any(type(tests[key]) is not int or tests[key] < 0 for key in ("passed", "skipped", "failed")):
                raise Refused("{}: a test count is not a count".format(step["command"]))
            if tests and "unchanged" in tests and (type(tests["unchanged"]) is not int or tests["unchanged"] < 0):
                raise Refused("{}: a test count is not a count".format(step["command"]))
            if step["state"] not in (PASSED, PARTIAL, FAILED, NOT_RUN):
                raise Refused("{}: unknown state {!r}".format(step["command"], step["state"]))
            if step["state"] in (PASSED, PARTIAL) and (step.get("exit") != 0 or (tests and tests["failed"])):
                raise Refused("{}: it says {}, and its exit code or tests do not".format(step["command"], step["state"]))
            if step["state"] == PASSED and tests and not tests["passed"]:
                raise Refused("{}: it says passed, and no test passed".format(step["command"]))
            if step["state"] == PASSED and tests and tests.get("unchanged"):
                raise Refused("{}: it says passed, and {} of its checks were not run again".format(step["command"], tests["unchanged"]))
            if step["state"] == PARTIAL and not (tests and tests["passed"] and tests.get("unchanged")):
                raise Refused("{}: it says partial, and it has no check that ran and no check that did not".format(step["command"]))
    elif made["kind"] == "github-run":
        if type(made["run"]) is not int or not made["jobs"]:
            raise Refused("the run has no number or no job")
        if not re.fullmatch(r"https://github\.com/[\w.-]+/[\w.-]+/actions/runs/\d+(/attempts/\d+)?", made["url"]):
            raise Refused("the run's address is not a GitHub Actions run")
    else:
        raise Refused("unknown kind of record")


def _tests(tests):
    """The counts of a step. A check not run again is named, so a partly reused run does not read as a whole one."""
    return "{passed} passed, {skipped} skipped, {failed} failed".format(**tests) + (
        ", {} not run again".format(tests["unchanged"]) if tests.get("unchanged") else "")


def full(made):
    """Why a record is not of a run of every check: one line for each step that rested checks on an earlier pass.
    An empty list when every check ran."""
    if made["kind"] != "ci-local":
        return [job["name"] + " may rest on an earlier pass" for job in made["jobs"]
                if job["name"].startswith("specs (") and job["conclusion"] == "success" and job_outcome(job)[0] == NOT_RUN]
    return ["{}: {} of its {} checks were not run again".format(step["command"], step["tests"]["unchanged"], sum(step["tests"].values()))
            for step in made["steps"] if step.get("tests", {}).get("unchanged")]


def _rows(made):
    commit = "`{}`".format(made["commit"][:7])
    if made["kind"] == "ci-local":
        machine = made["machine"]
        where = "{}, Python {}".format(machine["os"], machine["python"])
        if machine.get("xcode"):
            where += ", " + machine["xcode"]
        for step in made["steps"]:
            result = step["state"] + (": " + step["reason"] if step.get("reason") else "")
            tests = step.get("tests")
            yield ("`{}`".format(step["command"]), commit, where, result, _tests(tests) if tests else "")
    else:
        where = "GitHub Actions, [run {}]({})".format(made["run"], made["url"])
        for job in made["jobs"]:
            state, why = job_outcome(job)
            yield ("`{} / {}`".format(made["workflow"], job["name"]), commit, where,
                   state + (": " + why if why else ""), "" if state == NOT_RUN else "no count in the record")


def _cell(value):
    """A record's text on one line that cannot end a cell or open a comment."""
    text = " ".join(str(value).split())
    return text.replace("\\", "\\\\").replace("|", "\\|").replace("<", "&lt;")


def table(records):
    lines = ["| Check | Commit | Where it ran | Result | Tests |", "| --- | --- | --- | --- | --- |"]
    for made in sorted(records, key=lambda made: (made["ran_at"], made["kind"], made["commit"])):
        lines += ["| {} |".format(" | ".join(_cell(value) for value in row)) for row in _rows(made)]
    return "\n".join(lines)


def _folder(records, checkpoint):
    if not re.fullmatch(r"\d+(\.\d+)+", checkpoint):
        raise Refused("a checkpoint is a version such as 0.2.1, not {!r}".format(checkpoint))
    return records / checkpoint


def save(source, checkpoint, records, partial=False):
    """Keep the small form of `source` for a checkpoint, and return its path. A checkpoint is of a run of every check,
    so a record that rested some on an earlier pass is refused unless `partial` says that is meant."""
    made = record(source)
    left = full(made)
    if left and not partial:
        raise Refused("{}. A checkpoint rests on a run of every check. Run it again with AGAIN=1, or keep this record on purpose with --partial.".format(
            "; ".join(left)))
    folder = _folder(records, checkpoint)
    name = "ci-local-{}".format(made["commit"][:12]) if made["kind"] == "ci-local" else "github-run-{}".format(made["run"])
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / (name + ".json")
    path.write_text(json.dumps(made, indent=2) + "\n", encoding="utf-8")
    return path


def blocks(text):
    """(checkpoint, start, end) of the body of each marked block."""
    found = []
    for opening in re.finditer(r"(?m)^<!-- evidence: (\S+) -->\n", text):
        checkpoint = opening.group(1)
        end = text.find("<!-- /evidence: {} -->".format(checkpoint), opening.end())
        if end < 0:
            raise Refused("the block for {} has no end marker".format(checkpoint))
        found.append((checkpoint, opening.end(), end))
    return found


def rewrite(text, records):
    """The page with each block written again from its checkpoint's records."""
    for checkpoint, start, end in reversed(blocks(text)):
        paths = sorted(_folder(records, checkpoint).glob("*.json"))
        if not paths:
            raise Refused("{} has a block and no records, and an empty table reads as nothing failed".format(checkpoint))
        made = [record(json.loads(path.read_text(encoding="utf-8"))) for path in paths]
        note = ("`make evidence` wrote this block from `{}/{}/`. Do not edit it by hand. "
                "Each row holds for the commit it names and for no other.").format(RECORDS, checkpoint)
        text = "{}\n{}\n\n{}\n\n{}".format(text[:start], note, table(made), text[end:])
    return text


def main(arguments=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("write", help="rewrite the blocks in RELEASE.md")
    saving = commands.add_parser("save", help="keep a record for a checkpoint")
    saving.add_argument("--partial", action="store_true", help="keep a record in which some checks were not run again")
    saving.add_argument("checkpoint")
    saving.add_argument("file", help="a ci-local record or a `gh run view --json` answer, or - for standard input")
    options = parser.parse_args(arguments)
    try:
        if options.command == "save":
            text = sys.stdin.read() if options.file == "-" else Path(options.file).read_text(encoding="utf-8")
            path = save(json.loads(text), options.checkpoint, ROOT / RECORDS, partial=options.partial)
            print("Saved {}. Run `make evidence`, then commit both.".format(path.relative_to(ROOT)))
        else:
            page = ROOT / PAGE
            text = page.read_text(encoding="utf-8")
            found = [checkpoint for checkpoint, _, _ in blocks(text)]
            if not found:
                raise Refused("{} has no evidence block".format(PAGE))
            page.write_text(rewrite(text, ROOT / RECORDS), encoding="utf-8")
            print("Wrote the evidence blocks in {} for {}.".format(PAGE, ", ".join(found)))
    except (Refused, OSError, ValueError) as error:
        print("evidence: {}".format(error), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
