"""What an Xcode check is, and what it has to work with. `make verify-xcode` runs the checks in this folder.

A check is a test with `@check`, which names the app it builds, whether it needs a simulator, and any file of this
repository that it reads besides Python. `tooling/xcode_checks.py` takes the digest of all of these, and it runs the check in a
folder that holds only the files it names and the code it imports, so that neither the check nor a process that it starts
can read another. A check that names `*` runs in the repository, and it does not keep a pass of one that opened a file that
the digest leaves out. It keeps none of a check that left part of itself out (`left_out`).
"""

import contextlib
import fcntl
import os
import time
import unittest
from pathlib import Path
from typing import NamedTuple, Optional

import apps
import run_limited
import xcode_simulators

ROOT = Path(__file__).resolve().parents[2]
# The folder of the run this check is part of. `tooling/xcode_checks.py` sets it.
RUN = "XCODE_CHECKS_RUN"
BUILDS = "XCODE_CHECKS_BUILDS"
# Seconds for one command. The slowest, the audit, takes five minutes on a Mac with 14 cores. On a slow GitHub Mac it passed
# in 9 minutes 48 seconds and was stopped at ten (2026-12-16). GitHub ends the step at 20 minutes, and copying the app and
# booting took three of them, so this ends first and the report names the command.
LIMIT = 900
BUNDLE = "com.example.neutral-preview"


class Check(NamedTuple):
    name: str
    part: str  # the GitHub job it runs in
    seconds: int  # about how long it takes on a Mac with 14 cores, so that the longest starts first
    app: Optional[str]
    simulator: bool
    reads: tuple
    configuration: str
    readings: bool


def check(name, *, part, seconds, app=None, simulator=False, reads=(), configuration="Debug", readings=False):
    """Mark a test as an Xcode check. `reads` are paths from the root, or "*" for every file in the repository."""
    if app is not None and app not in apps.EVERY_APP:
        raise ValueError(f"The check {name} asks for the app {app}, and apps.py has no such app.")

    def mark(method):
        method.check = Check(name, part, seconds, app, simulator, tuple(reads), configuration, readings)
        return method
    return mark


@contextlib.contextmanager
def alone(path):
    """Hold a lock that the other checks of this run also take."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


def failure(output):
    """What a failed command said: every compiler error line first, since a long build pushes them out of the tail, then
    the tail."""
    errors = list(dict.fromkeys(line.strip() for line in output.splitlines() if ": error:" in line))
    return ("\n".join(errors[:40]) + "\n...\n" if errors else "") + output[-9000:]

def build_app(check, run, environment):
    """Build an iPhone fixture once. On GitHub the build needs no device ID."""
    source = run / "apps" / check.app / "app"
    directory = Path(environment[BUILDS]) if BUILDS in environment else run / "built"
    built = directory / f"{check.app}-iphone-{check.configuration}"
    with alone(directory / f"{built.name}.lock"):
        if not built.exists():
            apps.clone(source, built)
            result = run_limited.run(["make", "build", "DEVICE=iphone", f"CONFIGURATION={check.configuration}",
                                      f"XCODE_BUILD_GENERIC={int(BUILDS in environment)}", f"READINGS_BEFORE_BUILD={int(check.readings)}"],
                                     cwd=built, limit=LIMIT, test=check.name, env=environment)
            if result.returncode:
                raise RuntimeError(f"Building {built.name} failed:\n{failure(result.stdout)}")
            (built / ".build" / "whole").touch()
        elif not (built / ".build" / "whole").is_file():
            raise RuntimeError(f"Another check of this run built {built.name} and it failed there.")
    return built


class XcodeTest(unittest.TestCase):
    """A check's own copy of its app, and the make targets it runs there."""

    booted_simulator = ""

    @contextlib.contextmanager
    def step(self, name):
        """Write down how long a part of the check took, for the line that says the check passed."""
        started = time.monotonic()
        try:
            yield
        finally:
            self.note(f"{name} {time.monotonic() - started:.0f}")

    def note(self, words):
        """Add a few words to the line that says the check passed."""
        if RUN in os.environ:
            with open(Path(os.environ[RUN]) / "checks" / self.check.name / "steps.txt", "a", encoding="utf-8") as file:
                file.write(f"{words}\n")

    def left_out(self, words):
        """Say that part of this check did not run, such as tests that skipped themselves. The check still passes when what
        ran passed, and then its pass is not kept: a pass that holds a skip says nothing about what was skipped, and on the
        next run it would stand for it."""
        self.note(words)
        if RUN in os.environ:
            (Path(os.environ[RUN]) / "checks" / self.check.name / "left-out.txt").write_text(f"{words}\n", encoding="utf-8")

    @property
    def check(self) -> Check:
        return getattr(getattr(self, self._testMethodName), "check")

    def app(self):
        """This check's copy of its app. The iPhone checks use a shared build of their fixture."""
        name, app, run = self.check.name, self.check.app, Path(os.environ[RUN])
        if app is None:
            self.fail(f"The check {name} names no app in its @check.")
        source, mine = run / "apps" / app / "app", run / "checks" / name / "app"
        if not self.check.simulator:
            apps.clone(source, mine)
            return mine
        if BUILDS in os.environ:
            built = Path(os.environ[BUILDS]) / f"{app}-iphone-{self.check.configuration}"
            if not (built / ".build" / "whole").is_file():
                self.fail(f"The build step did not finish {built.name}.")
        else:
            with self.step("built"):
                built = build_app(self.check, run, os.environ)
        apps.clone(built, mine)
        simulator = os.environ.get("SIMULATOR_ID")
        if simulator:
            # What an earlier check left in the app's folder on this simulator is not part of this one.
            with self.step("booted"):
                xcode_simulators.boot(simulator)
                xcode_simulators.simctl("uninstall", simulator, BUNDLE, check=False)
            self.booted_simulator = simulator
        return mine

    def make(self, app, *arguments, passes=True, **environment):
        """Run a make target in an app and return what it printed. It must pass, or must fail when `passes` is False."""
        with self.step(arguments[0]):
            result = run_limited.run(["make", *arguments], cwd=app, limit=LIMIT, test=self.id(),
                                     env={**os.environ, "BOOTED_SIMULATOR_ID": self.booted_simulator, **environment})
        for line in result.stdout.splitlines():
            if line.startswith("XCODE RETRY:"):
                self.note(line)
        said = " ".join(["make", *arguments, *(f"{key}={value}" for key, value in environment.items())])
        if passes:
            self.assertEqual(result.returncode, 0, f"{said} failed:\n{failure(result.stdout)}")
        else:
            self.assertNotEqual(result.returncode, 0, f"{said} passed, and it had to fail:\n{result.stdout[-9000:]}")
            self.assertNotEqual(result.returncode, run_limited.STOPPED, f"{said} reached its limit:\n{result.stdout[-9000:]}")
        return result.stdout
