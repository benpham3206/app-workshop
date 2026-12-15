"""`make ci-local`: run the CI workflow's checks on this machine and record what ran.

For a check the workflow skips, a repository whose workflow cannot start, or a commit that
has to be checked before a push. It clones the commit into a temporary folder, so it tests
what is committed and nothing else, runs each selected step, and writes a record under
.ci-local/. The record names every step as passed, failed, or not run, counts the skipped
tests, and says how this machine differs from the workflow's. A step that did not run never
reads as passed. With --post it also leaves the record as a comment on the commit on GitHub.
It never sets a check, because the author's own run is not a review.
"""

import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

import check_python

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ".github/workflows/ci.yml"
RECORDS = ".ci-local"

# List the workflow's Make targets in order. Steps with `option` run only when requested.
# Steps with `tests` fail if they report zero tests.
STEPS = (
    {"command": "make verify", "tests": True},
    {"command": "make verify-xcode", "tests": True, "option": "xcode", "os": "darwin",
     "unsupported": "Xcode runs only on macOS. This machine runs {os}.",
     "unasked": "Pass XCODE=1 to run it. It needs Xcode and takes about five minutes."},
    {"command": "make specs", "option": "specs",
     "unasked": "Pass SPECS=1 to run it. It needs Java and tla2tools.jar."},
)

# The workflow file these steps were read from. A step list cannot show a changed `env`, Python
# version, or setup action, so tests/generation/test_ci_local.py fails on any edit to the
# workflow. Read the edit, bring STEPS and differences() in line with it, then put the new hash here.
WORKFLOW_SHA256 = "7f58c6a05ecc32f3ee2b4f16bbc994ec9b1a6b53f2aad500446ae9ed7e2df7c9"


def sha256(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def workflow_commands(text):
    """Return the workflow's single-line Make commands in order."""
    return [match.strip() for match in re.findall(r"(?m)^[ \t]*(?:- )?run: +(make [^\n]+)$", text)]


def counts(output):
    """unittest's totals, summed over every run in the output. None when there is none.

    An expected failure ran and proved nothing new, so it is counted with the skipped tests.
    """
    runs = re.findall(r"(?m)^Ran (\d+) tests? in [\d.]+s\n\n(OK|FAILED)(?: \(([^)]*)\))?$", output)
    if not runs:
        return None
    total = {"passed": 0, "failed": 0, "skipped": 0}
    for ran, _, detail in runs:
        named = {name.strip(): int(number) for name, number in re.findall(r"([\w ]+)=(\d+)", detail)}
        failed = named.get("failures", 0) + named.get("errors", 0) + named.get("unexpected successes", 0)
        skipped = named.get("skipped", 0) + named.get("expected failures", 0)
        total["failed"] += failed
        total["skipped"] += skipped
        total["passed"] += int(ran) - failed - skipped
    return total


def run(steps, asked, execute, machine_os=None):
    """Run the selected steps in order with execute(command), which returns (exit, output, seconds).

    A step unsupported on this OS, a step nobody asked for, and every step after a failure,
    is marked not run. A step that must run tests fails when none passed or failed.
    """
    results, stopped = [], False
    for step in steps:
        result = {"command": step["command"]}
        if step.get("os") and machine_os and not machine_os.startswith(step["os"] + " "):
            result.update(state="not run", reason=step["unsupported"].format(os=machine_os))
        elif step.get("option") and step["option"] not in asked:
            result.update(state="not run", reason=step["unasked"])
        elif stopped:
            result.update(state="not run", reason="An earlier step failed.")
        else:
            code, output, seconds = execute(step["command"])
            tests = counts(output)
            idle = bool(step.get("tests")) and not (tests and tests["passed"] + tests["failed"] > 0)
            unrun = re.search(r"(?m)^{}.*NOT RUN".format(re.escape(check_python.SUMMARY)), output) is not None
            failed = code != 0 or bool(tests and tests["failed"]) or idle or unrun
            result.update(state="failed" if failed else "passed")
            if idle and code == 0:
                result["reason"] = "It ran no tests, or printed no count of them."
            elif unrun:
                result["reason"] = "A Python check did not run, and ci-local requires it. The output above says how to install it."
            result.update(exit=code, seconds=round(seconds, 1))
            if tests:
                result["tests"] = tests
            stopped = failed
        results.append(result)
    return results


def differences(workflow, machine, has_make=True):
    """Describe the local OS when it differs from the workflow's Ubuntu jobs."""
    notes = []
    found = re.search(r"(?m)^\s*runs-on:\s*(\S+)", workflow)
    if found:
        runner = found.group(1)
        system = {"ubuntu": "linux", "macos": "darwin", "windows": "windows"}.get(runner.split("-")[0])
        if not machine["os"].startswith("{} ".format(system)):
            notes.append("The workflow runs `make verify` and `make specs` on {}. This run used {} with Python {}.".format(
                runner, machine["os"], machine["python"]))
    if not has_make:
        notes.append("GNU make is not installed on this machine, so `make verify` ran through `python tooling/run_tests.py tests/generation --mutants tests/generation/mutants.json --verify-repo`.")
    return notes


def record(commit, tree, uncommitted, machine, ran_at, steps, differs=()):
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
        "differs": list(differs),
        "steps": steps,
        "result": "passed" if passed else "failed",
    }


def _tally(tests):
    return "{passed} passed, {skipped} skipped, {failed} failed".format(**tests)


def unrun(steps):
    """'2 of 3 steps not run', or an empty string when every step ran."""
    count = sum(1 for step in steps if step["state"] == "not run")
    return "{} of {} steps not run".format(count, len(steps)) if count else ""


def markdown(made):
    """The record as Markdown, for a pull request or release notes."""
    machine = made["machine"]
    tools = "Python {}".format(machine["python"]) + (" and {}".format(machine["xcode"]) if machine.get("xcode") else "")
    left = unrun(made["steps"])
    lines = [
        "### Local CI: {}{}".format(made["result"], ", " + left if left else ""),
        "",
        "Commit `{}`, tree `{}`, run on {} (UTC) with {} on {}.".format(
            made["commit"][:7], made["tree"][:7], made["ran_at"][:10], tools, machine["os"]),
        "Each step ran in a fresh clone of the commit. GitHub did not run them.",
    ]
    lines += made["differs"]
    if made["uncommitted"]:
        lines.append("The checkout had uncommitted changes. They were not tested.")
    lines += ["", "| Step | State | Time | Tests |", "| --- | --- | --- | --- |"]
    for step in made["steps"]:
        state = "{}. {}".format(step["state"], step["reason"]) if step.get("reason") else step["state"]
        seconds = "{} s".format(round(step["seconds"])) if "seconds" in step else ""
        lines.append("| `{}` | {} | {} | {} |".format(
            step["command"], state, seconds, _tally(step["tests"]) if step.get("tests") else ""))
    return "\n".join(lines) + "\n"


def posting(made, name):
    """The gh command that posts a record: a comment on its commit, holding the whole record.

    It sets no commit status and no check. A check named like CI would show a green tick that the
    author of the change gave themselves, and a rule could then be made to require it.
    """
    return ["gh", "api", "repos/{}/commits/{}/comments".format(name, made["commit"]), "-f", "body=" + markdown(made)]


def slug(remote):
    """The owner/name of a GitHub remote, or None. The address is never printed, because it can hold a token."""
    found = re.match(r"^(?:https://(?:[^@/]+@)?|ssh://git@|git@)github\.com[:/]([\w.-]+/[\w.-]+?)(?:\.git)?/?$", remote)
    return found.group(1) if found else None


def _git(cwd, *arguments):
    return subprocess.run(["git", *arguments], cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()


def resolve_command(command, clone, has_make=None):
    """Return (invocation, use_shell) for one workflow step on this machine."""
    if has_make is None:
        has_make = shutil.which("make") is not None
    if has_make:
        return command, True
    if command == "make verify":
        return [sys.executable, str(Path(clone) / "tooling" / "run_tests.py"),
                str(Path(clone) / "tests" / "generation"),
                "--mutants", str(Path(clone) / "tests" / "generation" / "mutants.json"), "--verify-repo", "--check-python"], False
    return command, True


def _shell(cwd, has_make=None):
    # The workflow sets CI. Make's own variables are dropped so `make ci-local XCODE=1` does not
    # hand XCODE to the targets it runs. PYTHON is set so the steps use the interpreter the
    # record names. PYTHONUTF8 ensures UTF-8 file I/O on Windows. A record with no type check or
    # lint would say less than the workflow means to, so it requires both.
    environment = {name: value for name, value in os.environ.items() if name not in ("MAKEFLAGS", "MFLAGS", "MAKELEVEL")}
    environment.update(CI="true", PYTHON=sys.executable, PYTHONUTF8="1", **{check_python.REQUIRE: "1"})

    def execute(command):
        invocation, use_shell = resolve_command(command, cwd, has_make=has_make)
        print("\n$ {}".format(command), flush=True)
        started = time.monotonic()
        output = []
        process = subprocess.Popen(invocation, shell=use_shell, cwd=cwd, env=environment, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, encoding="utf-8", errors="replace")
        if process.stdout is None:
            raise RuntimeError("{} gave no output to read although a pipe was asked for.".format(command))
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
        try:
            found = subprocess.run(["xcodebuild", "-version"], check=False, capture_output=True, text=True)
        except FileNotFoundError:
            found = None
        if found and found.returncode == 0:
            machine["xcode"] = " ".join(found.stdout.split("\n")[0:2]).replace("Build version ", "(") + ")"
    return machine


def _post(made):
    name = slug(_git(ROOT, "remote", "get-url", "origin"))
    if not name:
        raise RuntimeError("The origin remote is not a GitHub repository.")
    subprocess.run(posting(made, name), check=True, stdout=subprocess.DEVNULL)
    print("Posted the record as a comment on {}. It sets no check.".format(made["commit"][:7]))


def main(arguments=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("--xcode", action="store_true", help="also run make verify-xcode")
    parser.add_argument("--specs", action="store_true", help="also run make specs")
    parser.add_argument("--post", action="store_true", help="leave the record as a comment on the commit on GitHub")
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

    has_make = shutil.which("make") is not None
    machine = _machine(asked)

    with tempfile.TemporaryDirectory(prefix="ci-local-") as folder:
        clone = Path(folder) / "checkout"
        _git(ROOT, "clone", "--quiet", "-c", "core.autocrlf=false", "--no-hardlinks", str(ROOT), str(clone))
        _git(clone, "checkout", "--quiet", "--detach", commit)
        workflow = (clone / WORKFLOW).read_text(encoding="utf-8")
        steps = run(STEPS, asked, _shell(clone, has_make=has_make), machine_os=machine["os"])

    made = record(commit, tree, uncommitted, machine, datetime.now(timezone.utc).isoformat(timespec="seconds"), steps,
                  differences(workflow, machine, has_make=has_make))
    records = ROOT / RECORDS
    records.mkdir(exist_ok=True)
    (records / (commit + ".json")).write_text(json.dumps(made, indent=2) + "\n", encoding="utf-8")
    (records / (commit + ".md")).write_text(markdown(made), encoding="utf-8")
    print("\n{}\nSaved as {}/{}.md and .json.".format(markdown(made), RECORDS, commit))
    if options.post:
        try:
            _post(made)
        except (RuntimeError, subprocess.CalledProcessError, FileNotFoundError) as error:
            print("The record was not posted. {} Push the commit and sign in with `gh auth login`, then run this again.".format(
                error if isinstance(error, RuntimeError) else "The gh command failed."), file=sys.stderr)
            return 2
    return 0 if made["result"] == "passed" else 1


if __name__ == "__main__":
    sys.exit(main())
