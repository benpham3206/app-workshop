#!/usr/bin/env python3
"""Run the tests, the repository check, and the linter side by side.

    python3 tooling/run_tests.py [--all]

Without --all this takes seconds, so run it after each change. It says what it left out: the sync rules, which compile
Swift, the long run of update histories, and the type check. GitHub runs --all, and so should you before a release.
Any failure in any part fails the run, and so does finding no test.
"""

import argparse
import io
import os
import subprocess
import sys
import time
import unittest
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TESTS = ROOT / "tests" / "generation"
SLOW = ("test_sync_core",)
ALL = "APP_WORKSHOP_ALL"


def _ids(suite):
    for test in suite:
        if isinstance(test, unittest.TestSuite):
            yield from _ids(test)
        else:
            yield test.id()


def _run(name):
    """Run one test in this process. Returns its name, what it printed, and how it ended."""
    stream = io.StringIO()
    result = unittest.TextTestRunner(stream=stream).run(unittest.defaultTestLoader.loadTestsFromName(name))
    return name, stream.getvalue(), "failed" if not result.wasSuccessful() else "skipped" if result.skipped else "passed"


def _start():
    """A test prints what the tools it calls print. Only a failure is worth reading, and it carries its own words."""
    os.dup2(os.open(os.devnull, os.O_WRONLY), 1)


def main(argv=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("--all", action="store_true", help="also run what takes minutes")
    every = parser.parse_args(argv).all
    if every:
        os.environ[ALL] = "1"
    started = time.monotonic()
    sys.path[:0] = [str(TESTS), str(ROOT / "tooling")]
    names = [name for name in _ids(unittest.defaultTestLoader.discover(str(TESTS))) if every or not name.startswith(SLOW)]
    if not names:
        print("NO TESTS RAN.")
        return 5
    beside = [subprocess.Popen([sys.executable, str(ROOT / "tooling" / tool), *arguments], cwd=ROOT, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, text=True)
              for tool, arguments in (("verify_repo.py", [str(ROOT)]), ("check_python.py", [] if every else ["--lint"]))]
    with ProcessPoolExecutor(initializer=_start) as pool:
        results = list(pool.map(_run, names))
    bad = False
    for name, text, state in results:
        if state == "failed":
            bad = True
            print(f"{'=' * 70}\nFAILED: {name}\n{text}")
        elif state == "skipped":
            print(f"SKIPPED: {name}\n{text}")
    for process in beside:
        output, _ = process.communicate()
        print(output, end="")
        bad = bad or process.returncode != 0
    states = [state for _, _, state in results]
    print(f"{states.count('passed')} tests passed, {states.count('failed')} failed, {states.count('skipped')} skipped, "
          f"in {time.monotonic() - started:.1f} seconds.")
    if not every:
        print("Not run: the sync rules in Swift, the long update histories, and the type check. `make verify ALL=1` runs them.")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
