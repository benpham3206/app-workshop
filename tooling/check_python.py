#!/usr/bin/env python3
"""Run the pinned type check and linters for Python, shell scripts, and Actions workflows.

    python3 tooling/check_python.py [--require] [--root FOLDER]

Each tool reports passed, failed, or NOT RUN with the reason. Missing tools fail the run with
--require or APP_WORKSHOP_REQUIRE_PYTHON_CHECKS=1. Python older than 3.11 lacks tomllib, so it
cannot read the tool pins. `make verify` can still run the factory tests on those interpreters.

Exit codes: 0 when every required check passed, 1 when a check failed or a required check did not
run, and 2 when the settings could not be read.
"""

import argparse
import importlib
import importlib.util
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import verify_repo

ROOT = Path(__file__).resolve().parents[1]
SETTINGS = "pyproject.toml"
REQUIRE = "APP_WORKSHOP_REQUIRE_PYTHON_CHECKS"
SECONDS = 300
# The line `make ci-local` looks for to say why a run failed. Its words are the contract.
SUMMARY = "Python checks: "
CHECKS = (
    ("pyright", "type check"), ("ruff", "lint"), ("shellcheck", "shell lint"),
    ("actionlint", "workflow lint"), ("zizmor", "workflow security"),
)
WRAPPER_PACKAGES = {"shellcheck": "shellcheck-py", "actionlint": "actionlint-py"}


class Unreadable(Exception):
    """The settings file cannot say which versions to run."""


def _toml():
    """The tomllib module, or None on a Python older than 3.11, which lacks it."""
    try:
        return importlib.import_module("tomllib")
    except ModuleNotFoundError:
        return None


def pins(root):
    """{tool: version} from the `check` group of pyproject.toml, as `pyright[nodejs]==1.1.414` names them."""
    reader = _toml()
    if reader is None:
        raise Unreadable(f"Python {platform.python_version()} has no tomllib.")
    try:
        settings = reader.loads((root / SETTINGS).read_text(encoding="utf-8"))
        group = settings["dependency-groups"]["check"]
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise Unreadable(f"{SETTINGS} has no [dependency-groups] check list ({error!r}).") from error
    found = {}
    for entry in group:
        named = re.fullmatch(r"([A-Za-z0-9_.-]+)(?:\[[^\]]*\])?==(\d+(?:\.\d+)+)", entry) if isinstance(entry, str) else None
        if not named:
            raise Unreadable(f"{SETTINGS} lists {entry!r} in `check`. Pin each tool as name==version.")
        found[named.group(1)] = named.group(2)
    missing = [package for name, _ in CHECKS if (package := WRAPPER_PACKAGES.get(name, name)) not in found]
    if missing:
        raise Unreadable(f"{SETTINGS} does not pin {', '.join(missing)} in `check`.")
    # These packages append their own release numbers to the upstream tools' versions.
    for name, package in WRAPPER_PACKAGES.items():
        found[name] = ".".join(found[package].split(".")[:3])
    return found


def find(name, search):
    """The command that starts a tool: its program in a folder of `search`, or its module in this Python."""
    program = shutil.which(name, path=os.pathsep.join(search))
    if program:
        return [program]
    if importlib.util.find_spec(name):
        return [sys.executable, "-m", name]
    return None


def _run(command, root, environment=None):
    return subprocess.run(command, cwd=root, capture_output=True, text=True, encoding="utf-8", errors="replace",
                          timeout=SECONDS, check=False, env={**os.environ, **(environment or {})})


def version_of(command, name, root):
    """The version the tool says it is, or None when it does not say."""
    try:
        said = _run([*command, "--version"], root, {"PYRIGHT_PYTHON_IGNORE_WARNINGS": "1"})
    except (OSError, subprocess.SubprocessError):
        return None
    prefixes = {"shellcheck": r"^version: ", "actionlint": "^", "zizmor": r"^zizmor "}
    found = re.search(rf"{prefixes.get(name, name + ' ')}(\d+(?:\.\d+)+)", said.stdout, re.MULTILINE)
    return found.group(1) if found else None


def type_check(command, root, files):
    """(state, headline, details) for pyright over `files`. A report it cannot read is not run, never a pass."""
    # pyright skips any folder whose name starts with a dot below its settings file, even for a file named
    # here, and the skills a new app gets live in `.claude`. A settings file kept elsewhere skips nothing.
    with tempfile.TemporaryDirectory() as folder:
        settings = Path(folder) / "pyrightconfig.json"
        settings.write_text(json.dumps({"extends": str(Path(root).resolve() / SETTINGS), "exclude": []}), encoding="utf-8")
        done = _run([*command, "--outputjson", "--project", str(settings), *(str(Path(root).resolve() / file) for file in files)],
                    root, {"PYRIGHT_PYTHON_IGNORE_WARNINGS": "1"})
    try:
        report = json.loads(done.stdout[done.stdout.index("{"):])
        summary = report["summary"]
        errors, warnings, read = summary["errorCount"], summary["warningCount"], summary["filesAnalyzed"]
    except (ValueError, KeyError, TypeError):
        said = " ".join((done.stderr or done.stdout).split())[:300]
        return "not run", f"pyright started and gave no report. It said: {said or 'nothing'}", []
    found = [f"{_relative(item['file'], root)}:{item['range']['start']['line'] + 1}:{item['range']['start']['character'] + 1} - {item['severity']}: "
             f"{item['message'].splitlines()[0]}" + (f" ({item['rule']})" if item.get("rule") else "")
             for item in report.get("generalDiagnostics", []) if item["severity"] in ("error", "warning")]
    if read != len(files):
        return "failed", f"read {read} of the {len(files)} files it was given", found
    if errors or warnings:
        return "failed", f"{_count(errors, 'error')} and {_count(warnings, 'warning')} in {read} files", found
    return "passed", f"read {read} files and found 0 errors", []


def lint(command, root, files):
    """(state, headline, details) for ruff over `files`."""
    done = _run([*command, "check", "--no-cache", "--output-format", "json", *files], root)
    try:
        findings = json.loads(done.stdout)
        if not isinstance(findings, list):
            raise ValueError("not a list")
    except ValueError:
        said = " ".join((done.stderr or done.stdout).split())[:300]
        return "not run", f"ruff gave no report. It said: {said or 'nothing'}", []
    found = [f"{_relative(item['filename'], root)}:{item['location']['row']}:{item['location']['column']}: {item['code']} {item['message']}"
             for item in findings]
    if findings:
        return "failed", f"{_count(len(findings), 'finding')} in {len(files)} files", found
    return "passed", f"read {len(files)} files and found 0 findings", []


def lint_files(command, root, paths, options=(), finding_codes=(1,)):
    """Run a command-line linter and distinguish findings from a tool error."""
    if not paths:
        return "not run", "there are no files to check", []
    done = _run([*command, *options, *paths], root)
    if done.returncode == 0:
        return "passed", f"read {len(paths)} files and found 0 findings", []
    output = (done.stdout + done.stderr).splitlines()
    if done.returncode in finding_codes:
        return "failed", f"reported findings in {len(paths)} checked files", output
    return "not run", f"exited with code {done.returncode}", output


def _relative(path, root):
    """A file's path from the checked folder, or the path itself when it lies elsewhere."""
    try:
        return Path(path).relative_to(root).as_posix()
    except ValueError:
        return str(path)


def _count(number, noun):
    return f"{number} {noun}{'' if number == 1 else 's'}"


def check_all(root, search, require, checks=CHECKS):
    """Run the selected checks, print what each did, and return the exit code."""
    if _toml() is None:
        why = (f"Python {platform.python_version()} has no tomllib, which reads the tool versions from {SETTINGS}. "
               "Run this with Python 3.11 or later")
        return _report([(label, "not run", why, []) for _, label in checks], None, require)
    try:
        pinned = pins(root)
    except Unreadable as error:
        print(f"{SUMMARY}NOT RUN. {error}", file=sys.stderr)
        return 2
    tracked = sorted(name for name in verify_repo.project_files(root) if (root / name).is_file())
    files = [name for name in tracked if name.endswith(".py")]
    if not files:
        print(f"{SUMMARY}NOT RUN. {root} holds no Python file to check.", file=sys.stderr)
        return 2
    shell = [name for name in tracked if name.endswith(".sh")]
    workflows = [name for name in tracked if "/.github/workflows/" in f"/{name}" and name.endswith((".yml", ".yaml"))]
    # actionlint can also lint shell snippets. Let it use our pinned ShellCheck when present.
    shellcheck = find("shellcheck", search)
    tools = {
        "pyright": lambda command: type_check(command, root, files),
        "ruff": lambda command: lint(command, root, files),
        "shellcheck": lambda command: lint_files(command, root, shell),
        "actionlint": lambda command: lint_files(command, root, workflows, (
            "-config-file", ".github/actionlint.yaml",
            "-shellcheck=" + (shellcheck[0] if shellcheck and len(shellcheck) == 1 else ""),
        )),
        "zizmor": lambda command: lint_files(command, root, [".github/dependabot.yml", *workflows],
                                             ("--offline",), (10, 11, 12, 13, 14)),
    }
    def run_check(check):
        name, label = check
        command = find(name, search)
        if command is None:
            return label, "not run", f"{name} is not installed", []
        found = version_of(command, name, root)
        if found != pinned[name]:
            said = f"{name} {found}" if found else f"a {name} that does not say its version"
            return label, "not run", f"{said} is installed, and this repository pins {name} {pinned[name]}", []
        try:
            state, headline, details = tools[name](command)
        except subprocess.TimeoutExpired:
            state, headline, details = "failed", f"did not finish in {SECONDS} seconds", []
        except OSError as error:
            state, headline, details = "not run", str(error), []
        return label, state, f"{name} {pinned[name]} {headline}" if state != "not run" else headline, details

    with ThreadPoolExecutor() as pool:
        results = list(pool.map(run_check, checks))
    return _report(results, pinned, require)


def _report(results, pinned, require):
    """Print each check's result and the count, and return the exit code. `pinned` is None when the pins were not read."""
    print("Python checks")
    for label, state, headline, details in results:
        for line in details:
            print(f"  {line}")
        print(f"  {label}: {state.upper() if state != 'passed' else 'passed'}. {headline}.")
    states = [state for _, state, _, _ in results]
    unrun = states.count("not run")
    if unrun and pinned:
        print("  Install the pinned tools with: python3 -m pip install --group check")
    counts = [f"{states.count('passed')} passed"]
    if states.count("failed"):
        counts.append(f"{states.count('failed')} FAILED")
    if unrun:
        counts.append(f"{unrun} NOT RUN")
    print(SUMMARY + ", ".join(counts) + ".")
    if "failed" in states:
        return 1
    if unrun and require:
        print(f"  {unrun} not run, and this run requires them ({REQUIRE}=1 or --require).")
        return 1
    return 0


def main(argv=None, search=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("--require", action="store_true", help="fail when a check did not run")
    parser.add_argument("--lint", action="store_true", help="run the linters without the type check")
    parser.add_argument("--root", type=Path, default=ROOT, help="the folder to check (default: this repository)")
    options = parser.parse_args(argv)
    require = options.require or os.environ.get(REQUIRE) == "1"
    if search is None:
        search = [str(Path(sys.executable).parent), *os.environ.get("PATH", "").split(os.pathsep)]
    return check_all(options.root.resolve(), search, require, tuple(check for check in CHECKS if check[0] != "pyright") if options.lint else CHECKS)


if __name__ == "__main__":
    sys.exit(main())
