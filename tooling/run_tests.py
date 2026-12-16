#!/usr/bin/env python3
"""Run the tests, the repository check, and the linter side by side.

    python3 tooling/run_tests.py [--all] [--no-lint]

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
SWIFT_CORE = "test_sync_core.TheSwiftCore"
ALL = "APP_WORKSHOP_ALL"


def _ids(suite):
    for test in suite:
        if isinstance(test, unittest.TestSuite):
            yield from _ids(test)
        else:
            yield test.id()


def _run(name):
    """Run a test or a class in this process and count its results."""
    stream = io.StringIO()
    result = unittest.TextTestRunner(stream=stream).run(unittest.defaultTestLoader.loadTestsFromName(name))
    skipped = [(test.id(), why) for test, why in result.skipped]
    failed = len(result.failures) + len(result.errors) + len(result.unexpectedSuccesses)
    passed = max(0, result.testsRun - failed - len(skipped))
    return name, stream.getvalue(), passed, failed, skipped


def _start():
    """A test prints what the tools it calls print. Only a failure is worth reading, and it carries its own words."""
    os.dup2(os.open(os.devnull, os.O_WRONLY), 1)


def main(argv=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("--all", action="store_true", help="also run what takes minutes")
    parser.add_argument("--no-lint", action="store_true", help="run tests and repository checks when lint runs in its own CI job")
    options = parser.parse_args(argv)
    every = options.all
    if every:
        os.environ[ALL] = "1"
    started = time.monotonic()
    sys.path[:0] = [str(TESTS), str(ROOT / "tooling")]
    names = [name for name in _ids(unittest.defaultTestLoader.discover(str(TESTS))) if not name.startswith(SWIFT_CORE + ".")]
    # These methods use the same Swift executable. Running the class lets its setup compile it once.
    if every:
        names.insert(0, SWIFT_CORE)
    if not names:
        print("NO TESTS RAN.")
        return 5
    commands = [("verify_repo.py", [str(ROOT)])]
    if not options.no_lint:
        commands.append(("check_python.py", [] if every else ["--lint"]))
    beside = [subprocess.Popen([sys.executable, str(ROOT / "tooling" / tool), *arguments], cwd=ROOT, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, text=True)
              for tool, arguments in commands]
    with ProcessPoolExecutor(initializer=_start) as pool:
        results = list(pool.map(_run, names))
    bad = False
    for name, text, _, failed, skipped in results:
        if failed:
            bad = True
            print(f"{'=' * 70}\nFAILED: {name}\n{text}")
        for test, why in skipped:
            print(f"SKIPPED: {test} ({why})")
    for process in beside:
        output, _ = process.communicate()
        print(output, end="")
        bad = bad or process.returncode != 0
    passed = sum(passed for _, _, passed, _, _ in results)
    failed = sum(failed for _, _, _, failed, _ in results)
    skipped_count = sum(len(skipped) for _, _, _, _, skipped in results)
    print(f"{passed} tests passed, {failed} failed, {skipped_count} skipped, "
          f"in {time.monotonic() - started:.1f} seconds.")
    if not every:
        print("Not run: the sync rules in Swift, the long update histories, and the type check. `make verify ALL=1` runs them.")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
