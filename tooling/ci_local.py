"""`make ci-local`: run the CI workflow's checks on this machine and record what ran.

For a check the workflow skips, a repository whose workflow cannot start, or a commit that
has to be checked before a push. It clones the commit into a temporary folder, so it tests
what is committed and nothing else, runs each selected step, and writes a record under
.ci-local/. The record names every step as passed, failed, or not run, and counts the
skipped tests. A step that did not run never reads as passed. With --post it also sets a
`ci-local` status on the commit on GitHub, beside the workflow's own.
"""

import argparse
import json
import platform
import re
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ".github/workflows/ci.yml"
RECORDS = ".ci-local"

# The workflow's commands in order, then the checks no workflow runs. tests/generation/test_ci_local.py
# fails when the workflow gains a command this list lacks. A step with `option` runs only when asked.
STEPS = (
    {"command": "make verify", "workflow": True},
    {"command": "make verify-xcode", "workflow": True, "option": "xcode",
     "unasked": "Pass XCODE=1 to run it. It needs Xcode and takes about five minutes."},
    {"command": "make specs", "workflow": False, "option": "specs",
     "unasked": "Pass SPECS=1 to run it. It needs Java and tla2tools.jar."},
)


def workflow_commands(text):
    """Every command a workflow file runs, in order."""
    return [match.strip() for match in re.findall(r"(?m)^\s*(?:- )?run:\s*(.+)$", text)]


def counts(output):
    """unittest's totals, summed over every run in the output. None when there is none."""
    runs = re.findall(r"(?m)^Ran (\d+) tests? in [\d.]+s\n\n(OK|FAILED)(?: \(([^)]*)\))?", output)
    if not runs:
        return None
    total = {"passed": 0, "failed": 0, "skipped": 0}
    for ran, _, detail in runs:
        named = {name.strip(): int(number) for name, number in re.findall(r"([\w ]+)=(\d+)", detail)}
        failed = named.get("failures", 0) + named.get("errors", 0) + named.get("unexpected successes", 0)
        skipped = named.get("skipped", 0)
        total["failed"] += failed
        total["skipped"] += skipped
        total["passed"] += int(ran) - failed - skipped
    return total


def run(steps, asked, execute):
    """Run the selected steps in order with execute(command), which returns (exit, output, seconds).

    A step nobody asked for, and every step after a failure, is marked not run.
    """
    results, stopped = [], False
    for step in steps:
        result = {"command": step["command"]}
        if step.get("option") and step["option"] not in asked:
            result.update(state="not run", reason=step["unasked"])
        elif stopped:
            result.update(state="not run", reason="An earlier step failed.")
        else:
            code, output, seconds = execute(step["command"])
            tests = counts(output)
            failed = code != 0 or bool(tests and tests["failed"])
            result.update(state="failed" if failed else "passed", exit=code, seconds=round(seconds, 1))
            if tests:
                result["tests"] = tests
            stopped = failed
        results.append(result)
    return results


def record(commit, tree, uncommitted, machine, ran_at, steps):
    """The record of one run. It passed only when no step failed and at least one step passed."""
    states = [step["state"] for step in steps]
    passed = "failed" not in states and "passed" in states
    return {
        "schema_version": 1,
        "workflow": WORKFLOW,
        "commit": commit,
        "tree": tree,
        "uncommitted": uncommitted,
        "ran_at": ran_at,
        "machine": machine,
        "steps": steps,
        "result": "passed" if passed else "failed",
    }


def _tally(tests):
    return "{passed} passed, {skipped} skipped, {failed} failed".format(**tests)


def markdown(made):
    """The record as Markdown, for a pull request or release notes."""
    machine = made["machine"]
    tools = "Python {}".format(machine["python"]) + (" and {}".format(machine["xcode"]) if machine.get("xcode") else "")
    lines = [
        "### Local CI: {}".format(made["result"]),
        "",
        "Commit `{}`, tree `{}`, run on {} (UTC) with {} on {}.".format(
            made["commit"][:7], made["tree"][:7], made["ran_at"][:10], tools, machine["os"]),
        "Each step ran in a fresh clone of the commit. GitHub did not run them.",
    ]
    if made["uncommitted"]:
        lines.append("The checkout had uncommitted changes. They were not tested.")
    lines += ["", "| Step | State | Time | Tests |", "| --- | --- | --- | --- |"]
    for step in made["steps"]:
        state = "{}. {}".format(step["state"], step["reason"]) if step.get("reason") else step["state"]
        seconds = "{} s".format(round(step["seconds"])) if "seconds" in step else ""
        lines.append("| `{}` | {} | {} | {} |".format(
            step["command"], state, seconds, _tally(step["tests"]) if step.get("tests") else ""))
    return "\n".join(lines) + "\n"


def status(made):
    """The commit status for a record: its state, and one line of at most 140 characters."""
    ran = ["{}: {}".format(step["command"], _tally(step["tests"]) if step.get("tests") else step["state"])
           for step in made["steps"] if step["state"] != "not run"]
    idle = [step["command"] for step in made["steps"] if step["state"] == "not run"]
    line = "Not run by GitHub. " + "; ".join(ran) + "."
    if idle:
        line += " Not run: {}.".format(", ".join(idle))
    return {"state": "success" if made["result"] == "passed" else "failure", "context": "ci-local", "description": line[:140]}


def _git(cwd, *arguments):
    return subprocess.run(["git", *arguments], cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()


def _shell(cwd):
    def execute(command):
        print("\n$ {}".format(command), flush=True)
        started = time.monotonic()
        output = []
        process = subprocess.Popen(command, shell=True, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        for line in process.stdout:
            sys.stdout.write(line)
            output.append(line)
        return process.wait(), "".join(output), time.monotonic() - started
    return execute


def _machine(asked):
    machine = {
        "os": "{} {} {}".format(platform.system().lower(), platform.release(), platform.machine()),
        "python": platform.python_version(),
    }
    if "xcode" in asked:
        found = subprocess.run(["xcodebuild", "-version"], capture_output=True, text=True)
        if found.returncode == 0:
            machine["xcode"] = " ".join(found.stdout.split("\n")[0:2]).replace("Build version ", "(") + ")"
    return machine


def _post(made):
    remote = _git(ROOT, "remote", "get-url", "origin")
    found = re.search(r"github\.com[:/]([^/]+/[^/]+?)(?:\.git)?$", remote)
    if not found:
        raise RuntimeError("The origin remote is {}, which is not a GitHub repository.".format(remote))
    line = status(made)
    subprocess.run(
        ["gh", "api", "repos/{}/statuses/{}".format(found.group(1), made["commit"]),
         "-f", "state=" + line["state"], "-f", "context=" + line["context"], "-f", "description=" + line["description"]],
        check=True, stdout=subprocess.DEVNULL)
    print("Posted the {} status ({}) on {}.".format(line["context"], line["state"], made["commit"][:7]))


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--xcode", action="store_true", help="also run make verify-xcode")
    parser.add_argument("--specs", action="store_true", help="also run make specs")
    parser.add_argument("--post", action="store_true", help="set a ci-local status on the commit on GitHub")
    options = parser.parse_args(arguments)
    asked = {name for name in ("xcode", "specs") if getattr(options, name)}

    try:
        commit = _git(ROOT, "rev-parse", "HEAD")
        tree = _git(ROOT, "rev-parse", "HEAD^{tree}")
    except (subprocess.CalledProcessError, FileNotFoundError):
        print("This folder is not a git checkout with a commit. ci-local tests a commit, so make one first.", file=sys.stderr)
        return 2
    uncommitted = _git(ROOT, "status", "--porcelain") != ""
    if uncommitted:
        print("This checkout has uncommitted changes. They are not tested; the commit is.")

    with tempfile.TemporaryDirectory(prefix="ci-local-") as folder:
        clone = Path(folder) / "checkout"
        _git(ROOT, "clone", "--quiet", "--no-hardlinks", str(ROOT), str(clone))
        _git(clone, "checkout", "--quiet", "--detach", commit)
        steps = run(STEPS, asked, _shell(clone))

    made = record(commit, tree, uncommitted, _machine(asked), datetime.now(timezone.utc).isoformat(timespec="seconds"), steps)
    records = ROOT / RECORDS
    records.mkdir(exist_ok=True)
    (records / (commit + ".json")).write_text(json.dumps(made, indent=2) + "\n")
    (records / (commit + ".md")).write_text(markdown(made))
    print("\n{}\nSaved as {}/{}.md and .json.".format(markdown(made), RECORDS, commit))
    if options.post:
        try:
            _post(made)
        except (RuntimeError, subprocess.CalledProcessError, FileNotFoundError) as error:
            print("The status was not posted. {} Push the commit and sign in with `gh auth login`, then run this again.".format(
                error if isinstance(error, RuntimeError) else "The gh command failed."), file=sys.stderr)
            return 2
    return 0 if made["result"] == "passed" else 1


if __name__ == "__main__":
    sys.exit(main())
