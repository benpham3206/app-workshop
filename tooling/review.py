#!/usr/bin/env python3
"""Have a second model review the commits that are not pushed yet, and check that review before a push.

    python3 tooling/review.py run            # make review
    python3 tooling/review.py check [COMMIT] # make push-check, for HEAD when no commit is named
    python3 tooling/review.py install-hook   # make hooks

`run` sends docs/REVIEW-BRIEF.md, AGENTS.md, the commit messages, and the diff to the reviewer on stdin, and
writes what the reviewer prints to .reviews/<commit>.md. The reviewer is the command in REVIEWER, or else in
`git config workshop.reviewer`. A review that did not finish writes nothing, so it can never read as a pass.

Exit status: 0 for a passing review, 1 for a review that asks for changes or a failed check, and 2 when
nothing was sent or nothing was recorded.
"""

from __future__ import annotations

import argparse
import contextlib
import datetime
import fnmatch
import math
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

import readiness

BRIEF = "docs/REVIEW-BRIEF.md"
RULES = "AGENTS.md"
REVIEWS = ".reviews"
HOOK = "scripts/pre-push.sh"
HOOK_MARK = "# app-workshop review hook"
INTEGRATION = "origin/road-to-1.0"
TIMEOUT = 1200
# The two reviewers this Mac has. Codex's line is written from `codex exec --help` (codex-cli 0.177.4) and has
# not run here. Claude's ran on 2026-12-16 with claude 2.1.348, with --model haiku in place of opus. Its --safe-mode leaves out CLAUDE.md, hooks, and
# MCP servers, so the reviewer sees only what make review sends, and --tools lets it read files and change none.
REVIEWERS = {
    "codex": "codex exec -m gpt-6.2-sol -s read-only --ephemeral --color never -",
    "claude": "claude -p --safe-mode --model opus --no-session-persistence --tools=Read,Grep,Glob",
}
VERDICT = re.compile(r"[*_`\s]*verdict:[*_`\s]*(pass|changes requested)[*_`.\s]*", re.IGNORECASE)


class Stop(Exception):
    """A reason to stop with nothing sent or nothing recorded."""


def git(*args, check=True):
    done = subprocess.run(["git", *args], capture_output=True, check=False)
    if check and done.returncode:
        said = done.stderr.decode("utf-8", "replace").strip()
        raise Stop(f"`git {' '.join(args)}` failed: {said}")
    return done


def text(done):
    return done.stdout.decode("utf-8", "replace").strip()


def commit_of(name):
    done = git("rev-parse", "--verify", "--quiet", f"{name}^{{commit}}", check=False)
    return text(done) if done.returncode == 0 else None


def reviewer():
    command = os.environ.get("REVIEWER", "").strip()
    if command:
        return command
    command = text(git("config", "--get", "workshop.reviewer", check=False))
    if command:
        return command
    lines = ["No reviewer is set. A reviewer is a command that reads the review on stdin and prints its findings,",
             "ending with a Verdict line. Choose a model other than the one that made the change."]
    found = [name for name in REVIEWERS if shutil.which(name)]
    if found:
        lines.append("For this clone and its worktrees, run one of these:")
        lines += [f"  git config workshop.reviewer {shlex.quote(REVIEWERS[name])}" for name in found]
    else:
        lines.append("Neither codex nor claude is on PATH. Install one, or set any command that does the same.")
    lines.append("For one run, set REVIEWER in the environment: make review REVIEWER='...'")
    raise Stop("\n".join(lines))


def model_named(command):
    try:
        words = shlex.split(command)
    except ValueError:
        return None
    for index, word in enumerate(words):
        if word in ("-m", "--model") and index + 1 < len(words):
            return words[index + 1]
        if word.startswith("--model="):
            return word.split("=", 1)[1]
    return None


def base_of(head):
    """The branch to compare with and the commit where HEAD left it, from the first branch that lacks HEAD."""
    named = os.environ.get("REVIEW_BASE", "").strip()
    if named:
        candidates = [named]
    else:
        upstream = git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}", check=False)
        default = git("symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD", check=False)
        candidates = [text(upstream)] if upstream.returncode == 0 else []
        candidates.append(INTEGRATION)
        if default.returncode == 0:
            candidates.append(text(default))
    present = [name for name in dict.fromkeys(candidates) if commit_of(name)]
    if not present:
        raise Stop(f"No branch to compare with: none of {', '.join(candidates)} exists here. "
                   "Fetch, or name one with REVIEW_BASE.")
    for name in present:
        base = text(git("merge-base", name, head))
        if base != head:
            return name, base
    raise Stop(f"Nothing to review: {', '.join(present)} already holds HEAD.")


def secret_in(base, head, prompt):
    """Name the secret the review would send, or return None. A scan that cannot read a file stops the review."""
    kind = readiness.secret_kind(prompt.encode("utf-8"), "")
    if kind:
        return f"the diff or the commit messages hold {kind}"
    listed = git("diff", "--name-only", "-z", "--no-renames", base, head).stdout
    for path in (os.fsdecode(entry) for entry in listed.split(b"\0") if entry):
        name = path.rsplit("/", 1)[-1].lower()
        example = any(fnmatch.fnmatchcase(name, pattern) for pattern in readiness.SECRET_EXAMPLES)
        if not example and any(fnmatch.fnmatchcase(name, pattern) for pattern in readiness.SECRET_NAMES):
            return f"{path} is a secret or signing file"
        # The build-setting rule reads whole lines, which the diff marks with + and -, so read each side whole.
        if name.endswith(".xcconfig"):
            for commit in (base, head):
                if git("cat-file", "-e", f"{commit}:{path}", check=False).returncode == 0:
                    kind = readiness.secret_kind(git("cat-file", "blob", f"{commit}:{path}").stdout, name)
                    if kind:
                        return f"{path} holds {kind}"
    return None


def prompt_for(top, name, base, head):
    for document in (BRIEF, RULES):
        if not (top / document).is_file():
            raise Stop(f"{document} is missing, and a review needs it.")
    count = text(git("rev-list", "--count", f"{base}..{head}"))
    log = git("log", "--no-color", "--format=commit %H%n%n%B", f"{base}..{head}").stdout.decode("utf-8", "replace")
    diff = git("diff", "--no-ext-diff", "--no-textconv", "--no-color", base, head).stdout.decode("utf-8", "replace")
    return count, "\n\n".join((
        (top / BRIEF).read_text(encoding="utf-8").rstrip(),
        f"# The repository's rules: {RULES}\n\n" + (top / RULES).read_text(encoding="utf-8").rstrip(),
        f"# The commits: {count} on HEAD that {name} does not have\n\n{log.rstrip()}",
        f"# The diff: git diff {base} {head}\n\n{diff.rstrip()}\n",
    ))


def ask(command, prompt, top, seconds):
    """What the reviewer printed. Its own process group lets a timeout stop every process it started."""
    process = subprocess.Popen(["/bin/sh", "-c", command], cwd=top, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               start_new_session=True)
    try:
        output, _ = process.communicate(prompt.encode("utf-8"), timeout=seconds)
    except subprocess.TimeoutExpired:
        raise Stop(f"The reviewer gave no answer in {seconds:g} seconds and was stopped. Nothing was recorded. "
                   "REVIEW_TIMEOUT sets the limit in seconds.") from None
    finally:
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(process.pid, signal.SIGKILL)
        process.wait()
    if process.returncode:
        raise Stop(f"The reviewer exited with status {process.returncode}. Nothing was recorded.")
    return output.decode("utf-8", "replace")


def verdict_of(output):
    """The verdict on the reviewer's last line, and the findings above it. Only the last line counts."""
    lines = output.rstrip().splitlines()
    if not lines:
        raise Stop("The reviewer printed nothing. Nothing was recorded.")
    found = VERDICT.fullmatch(lines[-1])
    if not found:
        raise Stop(f"{output.rstrip()}\n\nThe reviewer's last line, above, is not 'Verdict: pass' or "
                   "'Verdict: changes requested'. Nothing was recorded.")
    return found.group(1).lower(), "\n".join(lines[:-1]).strip()


def write(top, head, record):
    """Write the record through a temporary file, so a stopped run leaves no half of one."""
    folder = top / REVIEWS
    folder.mkdir(exist_ok=True)
    ignore = folder / ".gitignore"
    if not ignore.exists():
        ignore.write_text("# make review writes these. Each names one commit, so they stay out of Git.\n*\n",
                          encoding="utf-8")
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=folder, prefix=".", suffix=".tmp",
                                     delete=False) as handle:
        handle.write(record)
    target = folder / f"{head}.md"
    os.replace(handle.name, target)
    return target


def run(top):
    if text(git("status", "--porcelain", "--untracked-files=no")):
        raise Stop("A tracked file has uncommitted changes. A review names one commit, so commit them first.")
    command = reviewer()
    try:
        seconds = float(os.environ.get("REVIEW_TIMEOUT") or TIMEOUT)
    except ValueError:
        seconds = 0
    if not (math.isfinite(seconds) and 0 < seconds <= 86400):
        raise Stop("REVIEW_TIMEOUT is the limit in seconds, a number above 0 and at most 86400.")
    head = text(git("rev-parse", "HEAD"))
    name, base = base_of(head)
    count, prompt = prompt_for(top, name, base, head)
    secret = secret_in(base, head, prompt)
    if secret:
        raise Stop(f"Nothing was sent: {secret}. Take it out of the commits before a review.")
    print(f"Sending {count} commit(s) on HEAD that {name} does not have to: {command}", flush=True)
    verdict, findings = verdict_of(ask(command, prompt, top, seconds))
    stamp = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    target = write(top, head, "\n".join((
        f"# Review of {head}", "",
        f"Commit: {head}",
        f"Range: {base}..{head}, {count} commit(s) that {name} did not have",
        f"Reviewer: {command}",
        f"Model: {model_named(command) or 'not named in the command'}",
        f"Date: {stamp}", "",
        findings or "The reviewer gave no findings.", "",
        "Verdict: " + verdict, "",
    )))
    print(f"{target.relative_to(top)}: Verdict: {verdict}")
    return 0 if verdict == "pass" else 1


def check(top, head, against, unchecked=""):
    """Fail unless .reviews/ holds a passing review of this commit that covers what `against` lacks."""
    sha = commit_of(head)
    if not sha:
        raise Stop(f"{head} is not a commit here.")
    path = top / REVIEWS / f"{sha}.md"
    short = sha[:12]
    if not path.is_file():
        return f"No review of {short}. Run make review, and push when its verdict is pass."
    lines = path.read_text(encoding="utf-8", errors="replace").rstrip().splitlines()
    if f"Commit: {sha}" not in lines:
        return f"{REVIEWS}/{sha}.md does not name commit {sha}. Run make review again."
    if not lines or lines[-1] != "Verdict: pass":
        return f"The review of {short} asks for changes. Read {REVIEWS}/{sha}.md, fix, commit, and run make review."
    # A range that cannot be checked fails, so a check that did not run never reads as passed.
    if not against:
        return f"The review of {short} passed, but its range cannot be checked against road-to-1.0: {unchecked}."
    if not commit_of(against):
        return f"{against} is not in this clone, so the review's range cannot be checked. Fetch, then try again."
    reviewed = next((line[len("Range: "):].split("..", 1)[0] for line in lines if line.startswith("Range: ")), "")
    covered = reviewed and git("merge-base", "--is-ancestor", reviewed, against, check=False).returncode == 0
    if not covered:
        target = against[:12] if re.fullmatch(r"[0-9a-f]{40,64}", against) else against
        return (f"The review of {short} starts at {reviewed[:12] or 'no commit'}, so it leaves out commits that "
                f"{target} does not have. Run make review REVIEW_BASE={INTEGRATION}.")
    print(f"{short} has a passing review: {REVIEWS}/{sha}.md")
    return None


def install_hook(top):
    folder = Path(text(git("rev-parse", "--git-path", "hooks")))
    target = (folder if folder.is_absolute() else top / folder) / "pre-push"
    if target.exists() or target.is_symlink():
        current = target.read_text(encoding="utf-8", errors="replace") if target.is_file() else ""
        if HOOK_MARK not in current:
            raise Stop(f"{target} is another pre-push hook. Add the lines of {HOOK} to it by hand.")
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(top / HOOK, target)
    target.chmod(0o755)
    print(f"Installed {target}. Git runs it before a push from any worktree of this clone.")


def main(argv=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("run", help="review the commits that are not pushed yet")
    checking = commands.add_parser("check", help="fail unless the commit has a passing review")
    checking.add_argument("commit", nargs="?", default="HEAD")
    checking.add_argument("--against", help=f"the branch tip the push goes onto; {INTEGRATION} when it exists")
    commands.add_parser("install-hook", help=f"install {HOOK} as this clone's pre-push hook")
    options = parser.parse_args(argv)
    try:
        top = Path(text(git("rev-parse", "--show-toplevel")))
        os.chdir(top)
        if options.command == "run":
            return run(top)
        if options.command == "install-hook":
            install_hook(top)
            return 0
        if options.against is not None:
            against, unchecked = options.against, ("the push creates road-to-1.0 on the remote, so there is nothing to "
                                                   "compare with. Push with --no-verify if that is what you mean")
        else:
            against = INTEGRATION if commit_of(INTEGRATION) else ""
            unchecked = f"{INTEGRATION} is not in this clone. Run git fetch origin road-to-1.0, then try again"
        failure = check(top, options.commit, against, unchecked)
    except Stop as stop:
        print(stop, file=sys.stderr)
        return 2
    if failure:
        print(failure, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
