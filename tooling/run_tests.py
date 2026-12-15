#!/usr/bin/env python3
"""Run a unittest suite in parallel processes, with unittest's own totals.

    python3 tooling/run_tests.py tests/generation [--mutants FILE] [--verify-repo] [--check-python] [--workers N]

`make verify` passes all three options. --mutants also holds each test that reads a document to a mutant
in FILE, then runs the mutants. --verify-repo also runs tooling/verify_repo.py. --check-python also runs
tooling/check_python.py, which says NOT RUN for a tool that is not installed. Any failure in any
part fails the run, and so does finding no tests.
"""

import argparse
from concurrent.futures import ProcessPoolExecutor, as_completed
import io
import os
import subprocess
import sys
import time
import unittest
from pathlib import Path

import document_reads

ROOT = Path(__file__).resolve().parents[1]
DETAILS = ("failures", "errors", "skipped", "expected failures", "unexpected successes")

# The slowest files first, so a long test starts at once and does not end alone.
SLOWEST = ("test_builder_files.", "test_update_histories.", "test_release_encryption.", "test_secret_scan.",
           "test_format.", "test_cold_start.", "test_scaffold.", "test_contracts.", "test_apple_rules.", "test_design.")
# Files whose tests each take long enough to be a batch of their own.
ONE_BY_ONE = ("test_update_histories.", "test_release_encryption.", "test_secret_scan.", "test_cold_start.", "test_format.")
# test_builder_files.py starts processes of its own, as many as this variable says.
INNER_WORKERS = "APP_WORKSHOP_TEST_WORKERS"

_trace = None  # this process's note of which test reads which document


def _note_reads(start_dir):
    global _trace
    if _trace is None:
        _trace = document_reads.Trace(Path(start_dir).resolve())
        sys.addaudithook(_trace.audit)
    return _trace


def _tracing():
    """This process's trace, which _note_reads starts before any test runs."""
    if _trace is None:
        raise RuntimeError("No trace is running in this process. Call _note_reads first.")
    return _trace


class _Noted(unittest.TestResult):
    """A result that tells the trace which test is running, and counts what passed."""

    passed = 0

    def addSuccess(self, test):
        super().addSuccess(test)
        self.passed += 1

    def addSubTest(self, test, subtest, err):
        super().addSubTest(test, subtest, err)
        self.passed += err is None

    def startTest(self, test):
        _tracing().current = test.id()
        super().startTest(test)

    def stopTest(self, test):
        super().stopTest(test)
        _tracing().current = None


def _each_test(suite):
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from _each_test(item)
        else:
            yield item


def _run_suite(suite):
    """Run a suite with its output held back. Return what ran, each detail, and the documents read."""
    result, out, err = _Noted(), sys.stdout, sys.stderr
    sys.stdout = sys.stderr = io.StringIO()
    try:
        suite.run(result)
    finally:
        sys.stdout, sys.stderr = out, err
    trace = _tracing()
    reads, trace.reads = trace.reads, {}
    return {
        "ran": result.testsRun,
        "passed": result.passed,
        "failures": [(str(test), text) for test, text in result.failures],
        "errors": [(str(test), text) for test, text in result.errors],
        "skipped": [(str(test), reason) for test, reason in result.skipped],
        "expected failures": [(str(test), text) for test, text in result.expectedFailures],
        "unexpected successes": [(str(test), "") for test in result.unexpectedSuccesses],
        "reads": reads,
    }


def _run_batch(start_dir, test_ids):
    """Run the tests of these ids in a worker process."""
    _note_reads(start_dir)
    if start_dir not in sys.path:
        sys.path.insert(0, start_dir)
    loader = unittest.TestLoader()
    return _run_suite(unittest.TestSuite(loader.loadTestsFromName(test_id) for test_id in test_ids))


def _batches(test_ids):
    """The ids in groups of one class, the slowest first."""
    classes = {}
    for test_id in test_ids:
        classes.setdefault(test_id.rsplit(".", 1)[0], []).append(test_id)
    place = {prefix: index for index, prefix in enumerate(SLOWEST)}
    found = []
    for name in sorted(classes, key=lambda name: (place.get(name.split(".")[0] + ".", len(place)), name)):
        ids = classes[name]
        size = 1 if name.startswith(ONE_BY_ONE) else 3 if len(ids) > 6 else len(ids)
        if name.startswith("test_builder_files."):
            size = len(ids)  # its tests share one costly fixture
        found += [ids[index:index + size] for index in range(0, len(ids), size)]
    return found


def _beside(*arguments):
    """Start another check in its own process, next to the tests."""
    return subprocess.Popen([sys.executable, *map(str, arguments)], cwd=ROOT, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace")


def main(argv=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("start_dir", help="the folder to find test files in")
    parser.add_argument("--workers", type=int, help="processes to use (default: one per core)")
    parser.add_argument("--owed", type=Path, metavar="FILE", help="fail a test that reads a document and has no mutant in FILE")
    parser.add_argument("--mutants", type=Path, metavar="FILE", help="the same, and run the mutants in FILE")
    parser.add_argument("--verify-repo", action="store_true", help="also run tooling/verify_repo.py")
    parser.add_argument("--check-python", action="store_true", help="also run tooling/check_python.py")
    options = parser.parse_args(argv)
    owed = options.mutants or options.owed

    started = time.monotonic()
    start_dir = str(Path(options.start_dir).resolve())
    sys.path.insert(0, start_dir)
    _note_reads(start_dir)
    tests = list(_each_test(unittest.TestLoader().discover(start_dir)))
    if not tests:
        # unittest exits 5 here too. A run that found nothing is not a pass.
        print(f"NO TESTS RAN. Found none in {start_dir}.")
        return 5
    # A file that fails to import, or skips itself, becomes a stand-in test that only this process
    # can run. Loading it again by name in a worker loses the reason.
    stand_ins = [test for test in tests if test.id().startswith("unittest.loader.")]
    test_ids = [test.id() for test in tests if test not in stand_ins]

    cores = os.cpu_count() or 4
    workers = max(1, options.workers or int(os.environ.get(INNER_WORKERS) or cores))
    os.environ[INNER_WORKERS] = str(max(1, min(6, workers // 2)))

    beside = [_beside("tooling/verify_repo.py", ROOT)] if options.verify_repo else []
    if options.check_python:
        beside.append(_beside("tooling/check_python.py"))
    if options.mutants:
        beside.append(_beside("tooling/mutants.py", options.mutants, "--jobs", max(1, workers // 4)))

    results = [_run_suite(unittest.TestSuite(stand_ins))]
    with ProcessPoolExecutor(max_workers=workers) as pool:
        for batch in as_completed([pool.submit(_run_batch, start_dir, ids) for ids in _batches(test_ids)]):
            results.append(batch.result())
    seconds = time.monotonic() - started

    total = {detail: sorted(entry for result in results for entry in result[detail]) for detail in DETAILS}
    for detail, label in (("errors", "ERROR"), ("failures", "FAIL"), ("unexpected successes", "UNEXPECTED SUCCESS")):
        for test, text in total[detail]:
            print(f"{'=' * 70}\n{label}: {test}\n{'-' * 70}\n{text}")
    for test, reason in total["skipped"]:
        print(f"SKIPPED: {test}: {reason}")

    ran = sum(result["ran"] for result in results)
    bad = bool(total["failures"] or total["errors"] or total["unexpected successes"])
    counts = ", ".join(f"{detail}={len(total[detail])}" for detail in DETAILS if total[detail])
    print(f"{'-' * 70}\nRan {ran} test{'' if ran == 1 else 's'} in {seconds:.3f}s\n")
    # A class that skips itself is one skip for many tests, so this asks what passed and compares no counts.
    skipped_all = not bad and not total["expected failures"] and not any(result["passed"] for result in results)
    if skipped_all:
        print(f"NO TESTS RAN. Every test was skipped ({counts}).")
    else:
        print(("FAILED" if bad else "OK") + (f" ({counts})" if counts else ""))

    if owed:
        reads = {}
        for result in results:
            for owner, documents in result["reads"].items():
                reads.setdefault(owner, set()).update(documents)
        missing = document_reads.unpaid(reads, test_ids, owed)
        if missing:
            bad = True
            print(f"FAILED: add a mutant to {owed} that breaks what each of these tests checks:\n  " + "\n  ".join(missing))
    for process in beside:
        output, _ = process.communicate()
        print(output, end="")
        bad = bad or process.returncode != 0
    return 1 if bad else 5 if skipped_all else 0


if __name__ == "__main__":
    sys.exit(main())
