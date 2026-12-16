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
# Seconds for one command. The slowest takes two minutes on a Mac with 14 cores, and a GitHub runner has three.
LIMIT = 600
BUNDLE = "com.example.neutral-preview"


class Check(NamedTuple):
    name: str
    part: str  # the GitHub job it runs in
    seconds: int  # about how long it takes on a Mac with 14 cores, so that the longest starts first
    app: Optional[str]
    simulator: bool
    reads: tuple


def check(name, *, part, seconds, app=None, simulator=False, reads=()):
    """Mark a test as an Xcode check. `reads` are paths from the root, or "*" for every file in the repository."""
    if app is not None and app not in apps.EVERY_APP:
        raise ValueError(f"The check {name} asks for the app {app}, and apps.py has no such app.")

    def mark(method):
        method.check = Check(name, part, seconds, app, simulator, tuple(reads))
        return method
    return mark


@contextlib.contextmanager
def alone(path):
    """Hold a lock that the other checks of this run also take."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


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

    def app(self, device=None, configuration="Debug", readings=False):
        """This check's copy of its app. With `device`, the app and its tests are built in it, once for all the checks of
        a run that ask for the same build."""
        name, app, run = self.check.name, self.check.app, Path(os.environ[RUN])
        if app is None:
            self.fail(f"The check {name} names no app in its @check.")
        source, mine = run / "apps" / app / "app", run / "checks" / name / "app"
        if device is None:
            apps.clone(source, mine)
            return mine
        built = run / "built" / f"{app}-{device}-{configuration}"
        with self.step("built"), alone(built.parent / f"{built.name}.lock"):
            if not built.exists():
                apps.clone(source, built)
                self.make(built, "build", f"DEVICE={device}", f"CONFIGURATION={configuration}",
                          READINGS_BEFORE_BUILD="1" if readings else "")
                (built / ".build" / "whole").touch()
            elif not (built / ".build" / "whole").exists():
                self.fail(f"Another check of this run built {built.name} and it failed there.")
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
        with contextlib.nullcontext() if arguments[0] == "build" else self.step(arguments[0]):
            result = run_limited.run(["make", *arguments], cwd=app, limit=LIMIT, test=self.id(),
                                     env={**os.environ, "BOOTED_SIMULATOR_ID": self.booted_simulator, **environment})
        for line in result.stdout.splitlines():
            if line.startswith("XCODE RETRY:"):
                self.note(line)
        said = " ".join(["make", *arguments, *(f"{key}={value}" for key, value in environment.items())])
        if passes:
            self.assertEqual(result.returncode, 0, f"{said} failed:\n{result.stdout[-9000:]}")
        else:
            self.assertNotEqual(result.returncode, 0, f"{said} passed, and it had to fail:\n{result.stdout[-9000:]}")
            self.assertNotEqual(result.returncode, run_limited.STOPPED, f"{said} reached its limit:\n{result.stdout[-9000:]}")
        return result.stdout
