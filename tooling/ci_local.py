"""`make ci-local`: run the CI workflow's checks on this machine and record what ran.

For a check the workflow skips, a repository whose workflow cannot start, or a commit that
has to be checked before a push. It clones the commit into a temporary folder, so it tests
what is committed and nothing else, runs each selected step, and writes a record under
.ci-local/. The record names every step as passed, partial, failed, or not run, counts the
skipped tests, and says how this machine differs from the workflow's. A step that did not run
never reads as passed, and a step that rested some checks on an earlier pass reads as partial. With --post it also leaves the record as a comment on the commit on GitHub.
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
    {"command": "make check-python"},
    {"command": "make verify ALL=1 LINT=0", "tests": True},
    {"command": "make verify-xcode", "tests": True, "option": "xcode", "os": "darwin",
     "unsupported": "Xcode runs only on macOS. This machine runs {os}.",
     "unasked": "Pass XCODE=1 to run it. It needs Xcode and takes about three minutes."},
    {"command": "make specs", "option": "specs",
     "unasked": "Pass SPECS=1 to run it. It needs Java and tla2tools.jar."},
)

# The workflow file these steps were read from. A step list cannot show a changed `env`, Python
# version, or setup action, so a run whose workflow has another hash says so.
# Read the edit, bring STEPS and differences() in line with it, then put the new hash here.
WORKFLOW_SHA256 = "de1a50c3dc6fa796df3c791877d7729b3ed1a0d822956bff7c21431fb4d426d2"


def sha256(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def workflow_commands(text):
    """Return the workflow's single-line Make commands in order.

    One job runs for each part of the Xcode checks. Without a part, the command runs the parts together."""
    return [match.strip().replace(" PART=${{ matrix.part }}", "") for match in re.findall(r"(?m)^[ \t]*(?:- )?run: +(make [^\n]+)$", text)]


def counts(output):
    """unittest's totals, summed over every run in the output. None when there is none.

    An expected failure ran and proved nothing new, so it is counted with the skipped tests. An Xcode check that did not
    run again, because nothing it reads changed since it passed, is counted as unchanged and never as passed.
    """
    quick = re.findall(r"(?m)^(\d+) tests passed, (\d+) failed, (\d+) skipped, in ", output)
    if quick:
        return {name: sum(int(run[place]) for run in quick) for place, name in enumerate(("passed", "failed", "skipped"))}
    if re.search(r"(?m)^NOT RUN AGAIN  specs-", output):
        return {"passed": 0, "failed": 0, "skipped": 0, "unchanged": 1}
    runs = re.findall(r"(?m)^Ran (\d+) tests? in [\d.]+s\n\n(OK|FAILED|NOTHING RAN)(?: \(([^)]*)\))?$", output)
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
        if "unchanged" in named:
            total["unchanged"] = total.get("unchanged", 0) + named["unchanged"]
    return total


def _passed_at(output):
    """The commits that the checks not run again passed at, as the Xcode run names them."""
    return sorted(set(re.findall(r"(?m)^NOT RUN AGAIN .* passed at ([0-9a-f]{7}(?: with uncommitted changes)?) on ", output)))


def unchanged(output, tests):
    """Why a step whose checks are all unchanged did not run, or an empty string when one ran."""
    if not tests or tests["passed"] + tests["failed"] or not tests.get("unchanged"):
        return ""
    commits = _passed_at(output)
    if tests["unchanged"] == 1 and commits:
        return f"Its inputs did not change since it passed at {commits[0]}. Pass AGAIN=1 to run it."
    return "Nothing that its {} checks read changed since each passed, at {}. Pass AGAIN=1 to run them.".format(
        tests["unchanged"], " and ".join(commits)) if commits else ""


def partly(output, tests):
    """Why a step that ran some of its checks and rested the others on an earlier pass is only partly a run.
    An empty string when it ran them all."""
    if not tests or not tests.get("unchanged") or not tests["passed"]:
        return ""
    commits = _passed_at(output)
    return "{} of its {} checks were not run again, because nothing they read changed since each passed{}. Pass AGAIN=1 to run them.".format(
        tests["unchanged"], sum(tests.values()), ", at " + " and ".join(commits) if commits else "")


def run(steps, asked, execute, machine_os=None):
    """Run the selected steps in order with execute(command), which returns (exit, output, seconds).

    A step unsupported on this OS, a step nobody asked for, and every step after a failure,
    is marked not run. A step that must run tests fails when none passed or failed. A step that
    passed and left some checks unchanged is marked partial: it is not a pass of every check.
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
            same = unchanged(output, tests) if code == 0 else ""
            if same:
                result.update(state="not run", reason=same, exit=code, seconds=round(seconds, 1), tests=tests)
                results.append(result)
                continue
            idle = bool(step.get("tests")) and not (tests and tests["passed"] + tests["failed"] > 0)
            unrun = re.search(r"(?m)^{}.*NOT RUN".format(re.escape(check_python.SUMMARY)), output) is not None
            failed = code != 0 or bool(tests and tests["failed"]) or idle or unrun
            result.update(state="failed" if failed else "passed")
            part = partly(output, tests) if not failed else ""
            if part:
                result.update(state="partial", reason=part)
            if idle and code == 0:
                result["reason"] = "It ran no tests, or printed no count of them."
            elif unrun:
                result["reason"] = "A lint or type check did not run, and ci-local requires it. The output above says how to install it."
            result.update(exit=code, seconds=round(seconds, 1))
            if tests:
                result["tests"] = tests
            stopped = failed
        results.append(result)
    return results


def differences(workflow, machine, has_make=True):
    """Describe the local OS when it differs from the workflow's Ubuntu jobs. `make verify` also runs the factory's tests on
    a Mac here, which the workflow does in the Xcode job for the part `factory`. The shared Xcode runner uses local caches
    instead of GitHub's simulator, readings tools, and pass archives."""
    notes = []
    if sha256(workflow) != WORKFLOW_SHA256:
        notes.append("The workflow changed since the local steps were last checked against it.")
    notes.append(f"GitHub tests Linux with Python 3.9, 3.14, and 3.15. This run used Python {machine['python']}.")
    notes.append("The manual ci/expression workflow also builds the Watch starter. The local Xcode step follows the factory checks.")
    notes.append("GitHub checks the large TLC config and the remaining configs on separate runners. The local specs step checks both parts together.")
    found = re.search(r"(?m)^\s*runs-on:\s*(\S+)", workflow)
    if found:
        runner = found.group(1)
        system = {"ubuntu": "linux", "macos": "darwin", "windows": "windows"}.get(runner.split("-")[0])
        if not machine["os"].startswith("{} ".format(system)):
            notes.append(f"The workflow runs the Linux jobs on {runner}. This run used {machine['os']}.")
    if not has_make:
        notes.append("GNU make is not installed on this machine, so `make verify` ran through `python tooling/run_tests.py --all --no-lint`.")
    return notes


def record(commit, tree, uncommitted, machine, ran_at, steps, differs=()):
    """The record of one run. It passed only when no step failed and at least one step passed, and it is partial when a
    step rested some or all of its checks on an earlier pass. `make release-check` and `make record` take no partial run."""
    states = [step["state"] for step in steps]
    passed = "failed" not in states and "passed" in states
    rested = any((step.get("tests") or {}).get("unchanged") for step in steps)
    part = passed and rested or "failed" not in states and "partial" in states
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
        "result": "partial" if part else "passed" if passed else "failed",
    }


def _tally(tests):
    return "{passed} passed, {skipped} skipped, {failed} failed".format(**tests) + (
        ", {} unchanged and not run again".format(tests["unchanged"]) if tests.get("unchanged") else "")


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
    if command == "make check-python":
        return [sys.executable, str(Path(clone) / "tooling" / "check_python.py")], False
    if command == "make verify ALL=1 LINT=0":
        return [sys.executable, str(Path(clone) / "tooling" / "run_tests.py"), "--all", "--no-lint"], False
    return command, True


def _shell(cwd, has_make=None, again=False):
    # The workflow sets CI. Make's own variables are dropped so `make ci-local XCODE=1` does not
    # hand XCODE to the targets it runs. PART would leave checks out of a step that names them all. PYTHON is set so the steps use the interpreter the
    # record names. PYTHONUTF8 ensures UTF-8 file I/O on Windows. The workflow requires the type
    # check and the lint, so this does too.
    environment = {name: value for name, value in os.environ.items()
                   if name not in ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "PART", "AGAIN", "SPECS_PART", "GITHUB_OUTPUT")}
    if again:
        environment["AGAIN"] = "1"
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
    parser.add_argument("--again", action="store_true", help="run the Xcode checks whose inputs did not change too")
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
        steps = run(STEPS, asked, _shell(clone, has_make=has_make, again=options.again), machine_os=machine["os"])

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
    return 0 if made["result"] in ("passed", "partial") else 1


if __name__ == "__main__":
    sys.exit(main())
