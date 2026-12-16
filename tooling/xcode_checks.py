#!/usr/bin/env python3
"""`make verify-xcode`: run the checks in tests/xcode, side by side, and none twice on the same inputs.

    python3 tooling/xcode_checks.py [--part NAME] [--again] [--list]

Each check builds an app and proves something about it with Xcode. Two checks that need the same build share it. A check
that needs a simulator runs in a lane, and each lane has a simulator of its own, so the checks of two lanes cannot
disturb each other. The whole run holds this user's turn with Xcode, as every Xcode run on this Mac does.

A check whose inputs are what they were when it last passed does not run. Its line says NOT RUN AGAIN and names the
commit at which it passed, and the totals count it apart from what passed. Its inputs are each file of its app, the code
of the check and of this tool, Xcode, macOS, Python, and the simulator. tooling/xcode_passes.py keeps the passes.
--again runs every check. A release does that, so that its evidence is a run.

A check can read no file of this repository that it does not name. It runs in a folder that holds only the files it names
and the code it imports, so that neither it nor a process it starts can read another, and its imports are watched too. A
check that names every file with `reads=["*"]` runs in the repository, and a file it opens that no digest covers fails it.

--part runs the checks of one job of .github/workflows/ci.yml, or the one check of that name. With no part, every check
runs but `factory`, which `make verify` already runs on this Mac. XCODE_SIMULATORS names the simulators to use in place of the ones these checks
own, with spaces between.
"""

import argparse
import ast
import contextlib
import datetime
import importlib
import json
import os
import platform
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import run_limited
import xcode_passes
import xcode_simulators

ROOT = Path(__file__).resolve().parents[1]
CHECKS = ROOT / "tests" / "xcode"
# Where a check and the code it imports can be.
CODE = (CHECKS, ROOT / "tooling")
# Every check depends on these, though it does not import them.
TOOL = tuple(ROOT / "tooling" / name for name in ("xcode_checks.py", "xcode_passes.py", "xcode_simulators.py", "run_limited.py"))
# Where the log and the evidence of a failed check stay after the run.
KEPT = ROOT / ".build" / "xcode-checks"
# Left to `make verify` when no part is asked for.
ELSEWHERE = {"factory": "`make verify` runs the factory's tests on this Mac. GitHub's Mac runs them after the measurements in the part perf."}
# The whole environment of a check. A variable set in a shell, such as AUDIT_SCREENS, could make a check do less, and
# its pass would then stand for more than it did.
PASSED_ON = ("PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "LC_ALL", "DEVELOPER_DIR", "CI")
# What Xcode says when a UI test asked for the app and waited 60 seconds for it, though it was running (Xcode 27.3, seen on
# 2026-12-15 with a simulator that had just booted). It says nothing about the app, so the simulator is restarted and the
# whole check runs once more. An app that cannot start fails the second time too. The second try is only for a log in which
# nothing else failed: a test of the app that failed on its own is a failure, and a pass of the second try would hide it.
NEVER_STARTED = re.compile(r"(?:Failed to get matching snapshots?: )?Application '[^']+' does not have a process ID\.?|"
                           r"Failed to get background assertion for target app with pid \d+: .*")
# How XCTest writes what a failed test said, "File.swift:229: error: -[Suite test] : message", and the line that ends a test
# that failed, "Test Case '-[Suite test]' failed (60.1 seconds).". Not confirmed: there is no real Xcode log on this Mac, and
# the forms are those that tests/generation/test_xcode_checks.py and scripts/run.sh use.
TEST_SAID = re.compile(r"error: -\[(?P<test>[^\]]+)\] : ")
TEST_FAILED = re.compile(r"Test [Cc]ase '(?:-\[)?(?P<test>[^']+?)\]?' failed")
ERROR = re.compile(r"(?:^|\s)error:")
# Settings for every build, through the file that XCODE_XCCONFIG_FILE names. Xcode then keeps what it compiled by the digest
# of everything that went in, the compiler too, and one app takes the SDK's modules and the files it shares from another.
# The paths of the files go into that digest too, so every run builds in the same folder. At the same path a build that has
# nothing new to compile took 8 seconds of processor time in place of 51 (Xcode 27.3, one app with four modules).
CACHE = Path.home() / ".cache" / "app-workshop"
BUILD_SETTINGS = """COMPILATION_CACHE_ENABLE_CACHING = YES
COMPILATION_CACHE_CAS_PATH = {cache}
COMPILATION_CACHE_LIMIT_SIZE = 4G
"""


class Unusable(RuntimeError):
    """The checks cannot run here, and the message says why."""


# The checks and what they read


def load(files="check_*.py"):
    """Every check in tests/xcode, or in one file of it, by name, with the test that runs it."""
    if str(CHECKS) not in sys.path:
        sys.path.insert(0, str(CHECKS))
    found = {}
    for path in sorted(CHECKS.glob(files)):
        module = importlib.import_module(path.stem)
        for case in vars(module).values():
            if not (isinstance(case, type) and issubclass(case, unittest.TestCase) and case.__module__ == path.stem):
                continue
            for name in unittest.TestLoader().getTestCaseNames(case):
                check = getattr(getattr(case, name), "check", None)
                if check is None:
                    raise Unusable(f"{path.name}: {name} has no @check, so nothing says what it reads.")
                if check.name in found:
                    raise Unusable(f"Two checks have the name {check.name}.")
                found[check.name] = (check, case(name))
    return found


def sources(path, seen=None):
    """A Python file and every file of this repository that it imports, directly or not."""
    seen = set() if seen is None else seen
    if path in seen:
        return seen
    seen.add(path)
    for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
        names = [alias.name for alias in node.names] if isinstance(node, ast.Import) else [node.module or ""] if isinstance(node, ast.ImportFrom) else []
        for name in names:
            for folder in CODE:
                base = folder / name.replace(".", os.sep)
                for file in (base.with_suffix(".py"), base / "__init__.py"):
                    if file.is_file():
                        sources(file, seen)
                if base.is_dir():
                    for file in base.rglob("*.py"):
                        sources(file, seen)
    return seen


def files_of(check, test):
    """The files of this repository whose bytes are inputs of a check, besides its app."""
    if check.reads == ("*",):
        listed = _command("git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", cwd=ROOT).split("\0")
        return {ROOT / name for name in listed if name and (ROOT / name).is_file()}
    module = sys.modules[type(test).__module__]
    return sources(Path(str(module.__file__)).resolve()) | set(TOOL) | {ROOT / name for name in check.reads}


def _command(*arguments, cwd=None):
    """What a command prints, or an error that says it did not."""
    try:
        result = subprocess.run(arguments, check=False, cwd=cwd, capture_output=True, text=True, timeout=120)
    except FileNotFoundError:
        raise Unusable(f"{arguments[0]} is not installed.") from None
    if result.returncode or not result.stdout.strip():
        raise Unusable(f"{' '.join(arguments[:3])} failed: {(result.stderr or 'it printed nothing').strip()[-500:]}")
    return result.stdout.strip()


def machine():
    """What every check depends on besides the repository."""
    return {
        "Xcode": " ".join(_command("xcodebuild", "-version").replace("Build version ", "").split()[1:]),
        "macOS": f"{_command('sw_vers', '-productVersion')} {_command('sw_vers', '-buildVersion')} {platform.machine()}",
        # The checks run in this Python, and the scripts of an app run in the `python3` that the shell finds.
        "Python": f"{platform.python_version()} and {_command('python3', '--version')}",
    }


def tags():
    """The names and object ids of the version tags, and the commits they point at, in one text. A check that runs every test
    of the repository has other tests to skip, and other answers, in a checkout that has no tags or has other ones."""
    result = subprocess.run(["git", "for-each-ref", "--format=%(refname) %(objectname) %(*objectname)", "refs/tags"], check=False, cwd=ROOT,
                            capture_output=True, text=True, timeout=120)
    if result.returncode:
        raise Unusable(f"git for-each-ref failed: {result.stderr.strip()[-500:]}")
    return result.stdout.strip() or "no tags"


def inputs_of(check, files, app, facts, simulator):
    """Everything that can change what a check says, by name."""
    inputs = {**facts, "the check": xcode_passes.digest_of_files(files, ROOT)}
    if check.reads == ("*",):
        inputs["the version tags"] = tags()
    if app:
        inputs["its app"] = xcode_passes.digest_of_tree(app)
    if check.simulator:
        inputs["the simulator"] = simulator
    return inputs


# One check, in a process of its own


def run_one(file, name, report):
    """Run one check and write what happened to `report`, with each file of this repository that it opened, by its path from
    the root. The hook is in place before the check is imported, because a module can read a file when it is imported."""
    opened = set()
    inside = f"{ROOT}{os.sep}"

    def audit(event, arguments):
        if event == "open" and isinstance(arguments[0], (str, bytes)):
            path = os.path.abspath(os.fsdecode(arguments[0]))
            if path.startswith(inside) and "__pycache__" not in path and not path.startswith(f"{inside}.build{os.sep}"):
                opened.add(path)

    sys.addaudithook(audit)
    _, test = load(file)[name]
    _end_with_the_runner()
    result = unittest.TestResult()
    test.run(result)
    # A module can be loaded from a compiled file, which the hook sees under another name.
    loaded = {str(Path(str(module.__file__)).resolve()) for module in list(sys.modules.values()) if getattr(module, "__file__", None)}
    opened |= {path for path in loaded if path.startswith(inside) and path.endswith(".py")}
    trouble = [text for _, text in result.failures + result.errors] + [f"skipped: {reason}" for _, reason in result.skipped]
    if result.expectedFailures or result.unexpectedSuccesses or result.testsRun != 1:
        trouble.append("The check did not run as one plain test.")
    seen = sorted(Path(path).relative_to(ROOT).as_posix() for path in opened)
    Path(report).write_text(json.dumps({"passed": not trouble, "trouble": trouble, "opened": seen}), encoding="utf-8")
    return 0 if not trouble else 1


def _end_with_the_runner():
    """Stop when the process that started this one is gone, so that no build outlives a run that was killed."""
    parent = os.getppid()

    def watch():
        while os.getppid() == parent:
            time.sleep(1)
        os.kill(os.getpid(), signal.SIGTERM)
    threading.Thread(target=watch, daemon=True).start()


# The run


class Run:
    """The checks that have to run, the lanes they run in, and what they said."""

    def __init__(self, folder, stopping):
        self.folder, self.stopping = folder, stopping
        self.speak, self.lock = threading.Lock(), threading.Lock()
        self.processes = set()
        self.left_booted = 0

    @contextlib.contextmanager
    def in_its_place(self):
        """Move the run to the folder that every run builds in. Only the run that has the turn with Xcode may do this."""
        place = CACHE / "run"
        shutil.rmtree(place, ignore_errors=True)  # what a run that was killed left
        place.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(self.folder), str(place))
        self.folder = place
        (place / ".metadata_never_index").touch()  # Spotlight reads every app it finds
        (place / "build.xcconfig").write_text(BUILD_SETTINGS.format(cache=CACHE / "compiled"), encoding="utf-8")
        try:
            yield
        finally:
            shutil.rmtree(place, ignore_errors=True)

    def say(self, text):
        with self.speak:
            print(text, flush=True)

    def stage(self, check, files):
        """A folder that holds the files of `files` at their paths from the root, and nothing else of this repository. They are
        copies, because a link would show the repository to a file that looks up where it is. Returns its root.

        It is no wall: a program that a check starts can read any path it is given. Nothing gives a check the path of this
        repository, so a file that it does not name is missing, and the check fails."""
        root = self.folder / "roots" / check.name
        shutil.rmtree(root, ignore_errors=True)
        for path in files:
            target = root / path.relative_to(ROOT)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, target)
        return root

    def start(self, check, file, lane, simulator, files=None):
        """Run one check in its own process. Returns its report, or why there is none. With `files`, it runs in a folder that has
        only these, and with none it runs in this repository."""
        root = self.stage(check, files) if files else ROOT
        folder = self.folder / "checks" / check.name
        if folder.exists():
            # A second try starts from nothing, as the first did.
            folder.rename(folder.with_name(f"{check.name}-first-try"))
        folder.mkdir(parents=True)
        report, log = folder / "report.json", folder / "log.txt"
        environment = {name: os.environ[name] for name in PASSED_ON if name in os.environ}
        environment.update(XCODE_CHECKS_RUN=str(self.folder), XCODE_LOCK=str(self.folder / f"lane-{lane}.lock"), PYTHONUTF8="1",
                           XCODE_XCCONFIG_FILE=str(self.folder / "build.xcconfig"))
        if simulator:
            environment["SIMULATOR_ID"] = simulator
        with open(log, "w", encoding="utf-8") as output:
            with self.lock:
                if self.stopping:
                    return {"passed": False, "trouble": ["stopped before it started"], "opened": []}
                process = subprocess.Popen([sys.executable, "-B", str(root / "tooling" / "xcode_checks.py"), "--one", file, check.name, str(report)],
                                           cwd=root, env=environment, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
                self.processes.add(process)
            process.wait()
        with self.lock:
            self.processes.discard(process)
        try:
            found = json.loads(report.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            ending = log.read_text(encoding="utf-8", errors="replace")[-3000:]
            return {"passed": False, "trouble": [f"It ended with {process.returncode} and wrote no report.\n{ending}"], "opened": []}
        # The report is the worker's own word, written before it ended. A worker that is killed or exits with an error after
        # writing it did not end as a check that passed does.
        if found["passed"] and process.returncode != 0:
            found = {**found, "passed": False, "trouble": [
                f"It wrote a report that says it passed, and then ended with {process.returncode}, so the report is not taken for a pass.\n"
                + log.read_text(encoding="utf-8", errors="replace")[-1500:]]}
        return found

    def never_started(self, check):
        """The line in which Xcode says that it could not start the app of a check, when that is the only thing its logs say
        went wrong, or nothing. Each test that failed needs such a line of its own, and an assertion that holds the same words is
        not one. Anything else is a failure of the app."""
        said, failed, launch, other = set(), set(), "", False
        for log in (self.folder / "checks" / check.name).glob("app/docs/quality/evidence/*.log"):
            for line in log.read_text(encoding="utf-8", errors="replace").splitlines():
                match = TEST_SAID.search(line)
                message = line[match.end():].strip() if match else ""
                if match and NEVER_STARTED.fullmatch(message):
                    launch = launch or message
                    said.add(match["test"])
                elif ERROR.search(line):
                    other = True
                if match := TEST_FAILED.search(line):
                    failed.add(match["test"])
        return launch if failed and not other and failed <= said else ""

    def stop(self):
        with self.lock:
            running = list(self.processes)
        for process in running:
            run_limited.stop(process)


def _in_lanes(run, waiting, simulators, plan, judge):
    """Run every waiting check, the longest first. Each simulator has a lane, and the checks that need none share one."""
    needs = sorted((check for check in waiting if check.simulator), key=lambda check: -check.seconds)
    plain = sorted((check for check in waiting if not check.simulator), key=lambda check: -check.seconds)
    lock = threading.Lock()

    def lane(number, simulator):
        while not run.stopping:
            with lock:
                queue = needs if simulator and needs else plain
                if not queue:
                    return
                check = queue.pop(0)
            started = time.monotonic()
            judge.begin(check)
            report = run.start(check, plan.file_of[check.name], number, simulator, plan.staged(check))
            # A simulator that you named is shut down by no one but you, so its check is not tried again on it.
            why = run.never_started(check) if simulator in xcode_simulators.registered() and not report["passed"] else ""
            if why and not run.stopping:
                run.say(f"SECOND TRY     {check.name}: Xcode could not start the app ({why}). Restarted the simulator, and the whole check runs again.")
                xcode_simulators.restart(simulator)
                first = report
                report = {**run.start(check, plan.file_of[check.name], number, simulator, plan.staged(check)), "second_try": {"because": why, "first": first["trouble"]}}
            judge(check, report, time.monotonic() - started)

    lanes = [*simulators, *([None] if plain else [])]
    with ThreadPoolExecutor(max_workers=max(1, len(lanes))) as pool:
        for found in [pool.submit(lane, number, simulator) for number, simulator in enumerate(lanes)]:
            found.result()


def _copy_logs(folder, target):
    target.mkdir(parents=True, exist_ok=True)
    for name in ("log.txt", "report.json"):
        with contextlib.suppress(OSError):
            shutil.copy(folder / name, target)
    with contextlib.suppress(OSError):
        shutil.copytree(folder / "app" / "docs" / "quality" / "evidence", target / "evidence")


def _keep_evidence(run, check, twice=False):
    """Copy the log and the evidence of a check out of the run's folder, which is about to go. After a second try, the first
    try's go too, in first-try."""
    folder = run.folder / "checks" / check.name
    target = KEPT / f"{check.name}-{datetime.datetime.now():%Y%m%dT%H%M%S}"
    _copy_logs(folder, target)
    if twice:
        _copy_logs(folder.with_name(f"{check.name}-first-try"), target / "first-try")
    return target.relative_to(ROOT)


def _tell_github(line):
    """Put a line on the page of a GitHub run, beside the green tick that a job gets though this check did not run."""
    page = os.environ.get("GITHUB_STEP_SUMMARY")
    if page:
        print(f"::notice title=An Xcode check did not run again::{line}", flush=True)
        with open(page, "a", encoding="utf-8") as summary:
            summary.write(f"- {line}\n")


def _commit():
    """The commit that is checked out, and whether a file differs from it."""
    return _command("git", "rev-parse", "HEAD", cwd=ROOT), bool(subprocess.run(
        ["git", "status", "--porcelain"], check=True, cwd=ROOT, capture_output=True, text=True, timeout=60).stdout.strip())


def _at(record):
    changes = " with uncommitted changes" if record["uncommitted"] else ""
    return f"{record['commit'][:7]}{changes}"


class Plan:
    """The checks that were asked for, and the inputs of each."""

    def __init__(self, part, run):
        self.part = part
        everything = load()
        apps = importlib.import_module("apps")  # in tests/xcode, which load() put on the path
        parts = sorted({check.part for check, _ in everything.values()})
        if part and part not in parts and part not in everything:
            raise Unusable(f"There is no part or check {part}. The parts are {', '.join(parts)}, and the checks are {', '.join(sorted(everything))}.")
        chosen = {name: found for name, found in everything.items() if (part in (name, found[0].part) if part else name not in ELSEWHERE)}
        self.checks = [check for check, _ in chosen.values()]
        self.file_of = {name: f"{type(test).__module__}.py" for name, (_, test) in chosen.items()}

        def generate(name):
            (run.folder / "apps" / name).mkdir(parents=True)
            return apps.EVERY_APP[name](run.folder / "apps" / name)

        wanted = sorted({check.app for check in self.checks if check.app})
        with ThreadPoolExecutor(max_workers=8) as pool:
            listing = pool.submit(xcode_simulators.listed) if any(check.simulator for check in self.checks) else None
            facts = pool.submit(machine)
            made = dict(zip(wanted, pool.map(generate, wanted)))
        self.facts = facts.result()
        self.listing = listing.result() if listing else None
        # Simulators that XCODE_SIMULATORS names, in place of the ones these checks own.
        self.named = os.environ.get("XCODE_SIMULATORS", "").split()
        self.kind = None
        if self.listing:
            self.kind = xcode_simulators.chosen(self.listing, self.named) if self.named else xcode_simulators.newest(self.listing)
        simulator = f"{self.kind}, {'named in XCODE_SIMULATORS' if self.named else 'owned by these checks'}"
        self.files = {name: files_of(check, test) for name, (check, test) in chosen.items()}
        self.inputs = {check.name: inputs_of(check, self.files[check.name], made.get(check.app), self.facts, simulator) for check in self.checks}

    def staged(self, check):
        """The files that a check may read, when it runs in a folder of its own. A check that reads every file runs in the
        repository, where its own hook is what says it read one that no digest covers."""
        return None if check.reads == ("*",) else self.files[check.name]

    def say(self):
        print(", ".join([f"Xcode {self.facts['Xcode']}", f"macOS {self.facts['macOS']}", *([str(self.kind)] if self.kind else [])]), flush=True)
        if not self.part:
            for name, reason in ELSEWHERE.items():
                print(f"NOT RUN        {name}: {reason}", flush=True)

    def left_to_run(self, again):
        """The checks with no pass on these inputs. Names each one, and each one that does not run again."""
        waiting = []
        for check in self.checks:
            record = None if again else xcode_passes.find(check.name, self.inputs[check.name])
            if record:
                line = (f"NOT RUN AGAIN  {check.name}: nothing it reads changed since it passed at {_at(record)} on "
                        f"{record['passed_at'][:16].replace('T', ' at ')} UTC, in {record['seconds']:.0f} s.")
                print(line, flush=True)
                _tell_github(line)
            else:
                waiting.append(check)
                print(f"TO RUN         {check.name}: {'asked to run again' if again else xcode_passes.why(check.name, self.inputs[check.name])}.", flush=True)
        return waiting


class Judge:
    """What each report means, and which passes are kept."""

    def __init__(self, plan, run):
        self.plan, self.run, self.failed, self.blocked, self.partial = plan, run, [], [], []
        self.commit, self.uncommitted = _commit()

    def begin(self, check):
        """Forget that this check passed on these inputs, because it is about to run on them. This is under the run's turn
        with Xcode. A run that is killed before the check ends then leaves no pass, and a pass is written again only after a
        whole one."""
        xcode_passes.drop(check.name, self.plan.inputs[check.name])

    def __call__(self, check, report, seconds):
        inputs, files = self.plan.inputs[check.name], self.plan.files[check.name]
        second = report.get("second_try")
        if not report["passed"]:
            said = "\n".join(report["trouble"])
            if second:
                said = (f"The first try failed because Xcode could not start the app ({second['because']}). What each try said:\n"
                        f"{'-' * 30} first try\n{chr(10).join(second['first'])}\n{'-' * 30} second try\n{said}")
            self._fail(check, f", after {seconds:.0f} s. Its logs are in {_keep_evidence(self.run, check, bool(second))}.\n{'-' * 70}\n{said}{self._hint(check, said)}")
            return
        unnamed = [path for path in report["opened"] if ROOT / path not in files]
        if unnamed:
            self._fail(check, f": it passed, and it read {', '.join(unnamed[:5])}, which is not among its inputs. "
                       "Name each in `reads` in its @check, so that a change to one runs it again.")
            return
        steps = self.run.folder / "checks" / check.name / "steps.txt"
        spent = f": {', '.join(steps.read_text(encoding='utf-8').splitlines())}" if steps.exists() else ""
        self.run.say(f"PASSED         {check.name}, in {seconds:.0f} s{spent}.")
        if (self.run.folder / "checks" / check.name / "left-out.txt").exists():
            # What ran passed, and what was left out is not shown by it. The totals count the check as skipped.
            self.partial.append(check.name)
            self.run.say(f"               {check.name}: it ran with part of it left out, so this pass is not kept.")
            return
        if second:
            # The same inputs failed once. Then they do not stand for a pass, and the first try's reports are not lost.
            self.run.say(f"               {check.name}: it needed a second try, so this pass is not kept. The first try failed with: {second['because']}.\n"
                         f"               Both tries' logs are in {_keep_evidence(self.run, check, True)}.")
            return
        if xcode_passes.digest_of_files(files, ROOT) != inputs["the check"]:
            self.run.say(f"               {check.name}: a file it reads changed while it ran, so this pass is not kept.")
            return
        xcode_passes.keep(check.name, inputs, self.commit, self.uncommitted, f"{datetime.datetime.now(datetime.timezone.utc):%Y-%m-%dT%H:%M:%S}", seconds)

    def _hint(self, check, said):
        """What a check that read a file it did not name needs to do, for a failure that says so."""
        missing = sorted(set(re.findall(rf"FileNotFoundError:[^\n]*?roots[/\\]{re.escape(check.name)}[/\\]([^'\"\s]+)", said)))
        if not missing:
            return ""
        return (f"\n{'-' * 70}\nThe check runs where only the files it names are, and it looked for {', '.join(missing[:5])}. "
                "If that is a file of this repository, name it in `reads` in its @check, so that a change to it runs the check again.")

    def _fail(self, check, why):
        self.failed.append(check.name)
        self.run.say(f"{'=' * 70}\nFAILED         {check.name}{why}")

    def block(self, checks, why):
        """Name checks that cannot run now. They fail the run, because nothing was proved about them."""
        for check in checks:
            self.blocked.append(check.name)
            self.run.say(f"NOT RUN        {check.name}: {why}")


def screen_is_locked():
    """Whether this Mac's screen is locked. A Mac app cannot open its protected files then, so its tests cannot all run."""
    try:
        said = subprocess.run(["ioreg", "-n", "Root", "-d1"], check=False, capture_output=True, text=True, errors="replace", timeout=30).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    return '"CGSSessionScreenIsLocked"=Yes' in said


def verify(part, again, stopping):
    """Run what has to run. Returns the exit status."""
    started = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="xcode-checks-") as folder:
        run = Run(Path(folder).resolve() / "run", stopping)
        run.folder.mkdir()
        plan = Plan(part, run)
        plan.say()
        judge = Judge(plan, run)
        waiting = plan.left_to_run(again)
        unchanged = len(plan.checks) - len(waiting)
        on_the_mac = [check for check in waiting if check.app and not check.simulator]
        if on_the_mac and screen_is_locked():
            judge.block(on_the_mac, "this Mac's screen is locked, so the app could not open its protected files. Unlock it and run this again.")
            waiting = [check for check in waiting if check not in on_the_mac]
        if waiting:
            run_in_turn(run, plan, waiting, judge)
        if stopping:
            print("STOPPED. A check above without a line that says PASSED did not finish.", flush=True)
            return 128 + stopping[0]
    counts = ", ".join(f"{name}={count}" for name, count in
                       (("failures", len(judge.failed)), ("skipped", len(judge.blocked) + len(judge.partial)), ("unchanged", unchanged)) if count)
    bad = judge.failed or judge.blocked
    ran = len(plan.checks) - unchanged
    print(f"{'-' * 70}\nRan {ran} test{'' if ran == 1 else 's'} in {time.monotonic() - started:.3f}s\n")
    print(("FAILED" if bad else "OK" if ran else "NOTHING RAN") + (f" ({counts})" if counts else ""))
    if run.left_booted:
        print(f"Left {run.left_booted} simulators of these checks running for the next run. `python3 tooling/xcode_simulators.py stop` shuts them down.")
    return 1 if bad else 0


def run_in_turn(run, plan, waiting, judge):
    """Take this user's turn with Xcode and run the checks."""
    with run_limited.xcode_lock("make verify-xcode", folder=str(ROOT), stop=run.stopping):
        if run.stopping:
            return
        with run.in_its_place():
            if plan.part == "perf":
                # The factory tests keep every core busy. Run them once the performance measurements are done.
                _run_waiting(run, plan, [check for check in waiting if check.simulator], judge)
                _run_waiting(run, plan, [check for check in waiting if not check.simulator], judge)
            else:
                _run_waiting(run, plan, waiting, judge)


def _run_waiting(run, plan, waiting, judge):
    """Make the simulators ready and run the checks on them."""
    simulators = []
    needing = sum(check.simulator for check in waiting)
    if needing:
        count = min(needing, xcode_simulators.how_many())
        simulators = plan.named[:needing] or xcode_simulators.prepare(count, plan.listing, plan.kind, run.say)
        run.left_booted = 0 if plan.named else len(simulators)
    # They start while the first apps build, or they are still running from the last run. They stay up when this one ends:
    # a shutdown kills services that do not stop in time, each one leaves a crash report, and in the minutes after that
    # Xcode could not start an app in five of eleven runs on 2026-12-15.
    booting = [subprocess.Popen(["xcrun", "simctl", "boot", simulator], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) for simulator in simulators]
    done = threading.Event()

    def stop_when_asked():
        while not done.wait(0.2):
            if run.stopping:
                run.stop()
                return
    watcher = threading.Thread(target=stop_when_asked)
    watcher.start()
    try:
        _in_lanes(run, waiting, simulators, plan, judge)
    finally:
        done.set()
        watcher.join()
        for process in booting:
            process.wait()


def main(argv=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("--part", default="", help="run the checks of one job of the workflow, or one check by its name")
    parser.add_argument("--again", action="store_true", help="run every check, the unchanged ones too")
    parser.add_argument("--list", action="store_true", help="name each check and its part, and run nothing")
    parser.add_argument("--one", nargs=3, metavar=("FILE", "CHECK", "REPORT"), help=argparse.SUPPRESS)
    options = parser.parse_args(argv)
    if options.one:
        return run_one(*options.one)
    if options.list:
        for check, test in load().values():
            print(f"{check.part:<15} {check.name:<22} {(test.shortDescription() or test._testMethodName)}")
        return 0
    stopping = []
    old = {number: signal.signal(number, lambda number, frame: stopping.append(number)) for number in run_limited.SIGNALS}
    try:
        return verify(options.part, options.again, stopping)
    except (Unusable, RuntimeError, OSError, subprocess.SubprocessError) as error:
        print(f"NOT RUN: the Xcode checks did not run, so they say nothing. {error}", file=sys.stderr)
        return 2
    finally:
        for number, handler in old.items():
            signal.signal(number, handler)


if __name__ == "__main__":
    sys.exit(main())
