#!/usr/bin/env python3
"""Run a unittest suite in parallel across worker processes with standard unittest totals."""

import argparse
from concurrent.futures import ProcessPoolExecutor, as_completed
import io
import os
import subprocess
import sys
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def _collect_tests(suite):
    """Yield every individual TestCase from a nested TestSuite."""
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from _collect_tests(item)
        else:
            yield item


def _run_suite(suite):
    """Run a suite with its output held back and return structured counts and details."""
    result = unittest.TestResult()
    buffer = io.StringIO()
    old_stdout, old_stderr = sys.stdout, sys.stderr
    try:
        sys.stdout = buffer
        sys.stderr = buffer
        suite.run(result)
    finally:
        sys.stdout = old_stdout
        sys.stderr = old_stderr
    return {
        "ran": result.testsRun,
        "failures": [(str(test), tb) for test, tb in result.failures],
        "errors": [(str(test), tb) for test, tb in result.errors],
        "skipped": [(str(test), reason) for test, reason in result.skipped],
        "expected_failures": [(str(test), tb) for test, tb in result.expectedFailures],
        "unexpected_successes": [str(test) for test in result.unexpectedSuccesses],
    }


def _load_target(start_dir, test_ids):
    """Run a batch of test ids in one worker process."""
    start = str(Path(start_dir).resolve())
    if start not in sys.path:
        sys.path.insert(0, start)
    loader = unittest.TestLoader()
    return _run_suite(unittest.TestSuite(loader.loadTestsFromName(test_id) for test_id in test_ids))


# Slowest test modules first (LPT scheduling) so long tasks start at t=0 and leave no tail.
SLOW_PREFIXES = (
    "test_release_encryption.",
    "test_secret_scan.",
    "test_format.",
    "test_cold_start.",
    "test_scaffold.",
    "test_contracts.",
    "test_apple_rules.",
    "test_design.",
)


def _priority(cls_key):
    for index, prefix in enumerate(SLOW_PREFIXES):
        if cls_key.startswith(prefix):
            return (0, index, cls_key)
    return (1, 0, cls_key)


def _batches(test_ids, workers):
    """Group test ids into balanced batches while keeping BuilderFiles isolated."""
    builder = [tid for tid in test_ids if tid.startswith("test_builder_files.")]
    others = [tid for tid in test_ids if not tid.startswith("test_builder_files.")]
    by_class = {}
    for tid in others:
        cls_key = tid.rsplit(".", 1)[0]
        by_class.setdefault(cls_key, []).append(tid)

    tasks = []
    if builder:
        tasks.append(builder)
    for cls_key in sorted(by_class, key=_priority):
        items = by_class[cls_key]
        chunk_size = 1 if cls_key.startswith(("test_release_encryption.", "test_secret_scan.", "test_cold_start.", "test_format.")) else (3 if len(items) > 6 else len(items))
        for index in range(0, len(items), chunk_size):
            tasks.append(items[index:index + chunk_size])
    return tasks


def _format_summary(ran, failures, errors, skipped, expected_failures, unexpected_successes, seconds):
    parts = []
    if failures:
        parts.append(f"failures={failures}")
    if errors:
        parts.append(f"errors={errors}")
    if skipped:
        parts.append(f"skipped={skipped}")
    if expected_failures:
        parts.append(f"expected failures={expected_failures}")
    if unexpected_successes:
        parts.append(f"unexpected successes={unexpected_successes}")
    status = "FAILED" if (failures or errors or unexpected_successes) else "OK"
    detail = f" ({', '.join(parts)})" if parts else ""
    plural = "" if ran == 1 else "s"
    return (
        f"----------------------------------------------------------------------\n"
        f"Ran {ran} test{plural} in {seconds:.3f}s\n\n"
        f"{status}{detail}\n"
    )


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("start_dir", help="directory to discover unittest files in")
    parser.add_argument("--workers", type=int, default=None, help="worker process count")
    parser.add_argument("--verify-repo", action="store_true", help="run tooling/verify_repo.py in parallel")
    args = parser.parse_args(argv)

    start_dir = str(Path(args.start_dir).resolve())
    if start_dir not in sys.path:
        sys.path.insert(0, start_dir)

    started = time.monotonic()
    suite = unittest.TestLoader().discover(start_dir)
    tests = list(_collect_tests(suite))
    if not tests:
        # unittest exits 5 here too. A run that found nothing is not a pass.
        print(f"NO TESTS RAN. Found none in {start_dir}.")
        return 5
    # A module that fails to import, or skips itself, becomes a stand-in test that only this
    # process can run. Loading it again by name in a worker loses the reason.
    stand_ins = [test for test in tests if test.id().startswith("unittest.loader.")]
    test_ids = [test.id() for test in tests if test not in stand_ins]

    cpu = os.cpu_count() or 4
    workers = max(1, args.workers or int(os.environ.get("APP_WORKSHOP_TEST_WORKERS") or cpu))

    repo_proc = None
    if args.verify_repo:
        repo_proc = subprocess.Popen(
            [sys.executable, str(ROOT / "tooling" / "verify_repo.py"), str(ROOT)],
            cwd=ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
        )

    tasks = _batches(test_ids, workers)
    # Give BuilderFiles its own internal workers when running alongside other batches,
    # capped so total concurrency stays near CPU count without thrashing filesystem metadata.
    builder_tasks = [batch for batch in tasks if batch[0].startswith("test_builder_files.")]
    other_tasks = [batch for batch in tasks if not batch[0].startswith("test_builder_files.")]

    total_ran = 0
    all_failures = []
    all_errors = []
    all_skipped = []
    all_expected = []
    all_unexpected = []

    builder_proc = None
    builder_workers = max(1, min(6, cpu // 2))
    if builder_tasks:
        builder_env = {**os.environ, "APP_WORKSHOP_TEST_WORKERS": str(builder_workers)}
        builder_proc = subprocess.Popen(
            [sys.executable, "-m", "unittest", "tests/generation/test_builder_files.py"],
            cwd=ROOT,
            env=builder_env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
        )

    other_workers = max(1, workers - 2) if builder_tasks and workers > 3 else max(1, workers)
    if other_tasks or stand_ins:
        results = [_run_suite(unittest.TestSuite(stand_ins))] if stand_ins else []
        if other_workers == 1:
            results.extend(_load_target(start_dir, batch) for batch in other_tasks)
        elif other_tasks:
            with ProcessPoolExecutor(max_workers=other_workers) as pool:
                futures = {pool.submit(_load_target, start_dir, batch): batch for batch in other_tasks}
                for future in as_completed(futures):
                    results.append(future.result())
        for item in results:
            total_ran += item["ran"]
            all_failures.extend(item["failures"])
            all_errors.extend(item["errors"])
            all_skipped.extend(item["skipped"])
            all_expected.extend(item["expected_failures"])
            all_unexpected.extend(item["unexpected_successes"])

    builder_failed = False
    if builder_proc is not None:
        builder_out, _ = builder_proc.communicate()
        sys.stdout.write(builder_out)
        if builder_proc.returncode != 0:
            builder_failed = True

    elapsed = time.monotonic() - started
    for label, entries in (("ERROR", all_errors), ("FAIL", all_failures)):
        for test_name, tb in entries:
            print("=" * 70)
            print(f"{label}: {test_name}")
            print("-" * 70)
            print(tb)
    for test_name, reason in sorted(all_skipped):
        print(f"SKIPPED: {test_name}: {reason}")
    if all_unexpected:
        print("=" * 70)
        for test_name in all_unexpected:
            print(f"UNEXPECTED SUCCESS: {test_name}")

    if other_tasks or stand_ins:
        print(
            _format_summary(
                total_ran,
                len(all_failures),
                len(all_errors),
                len(all_skipped),
                len(all_expected),
                len(all_unexpected),
                elapsed,
            ),
            end="",
        )

    repo_failed = False
    if repo_proc is not None:
        repo_out, _ = repo_proc.communicate()
        sys.stdout.write(repo_out)
        if repo_proc.returncode != 0:
            repo_failed = True

    failed = builder_failed or repo_failed or bool(all_failures or all_errors or all_unexpected)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
