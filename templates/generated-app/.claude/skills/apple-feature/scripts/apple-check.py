#!/usr/bin/env python3
"""Type-check Swift targets and verify native Mac unit-test results."""

import argparse
import json
import subprocess
import sys
from pathlib import Path


def typecheck(args):
    sdk = subprocess.run(
        ["xcrun", "--sdk", args.sdk, "--show-sdk-path"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.strip()
    return subprocess.call([
        "xcrun", "--sdk", args.sdk, "swiftc", "-typecheck",
        "-sdk", sdk, "-target", args.target, "-module-name", args.module,
        *args.swift_flag, *args.sources,
    ])


def count(report):
    result = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", "summary",
         "--path", str(report), "--compact"],
        check=False, capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        print(result.stderr.strip(), file=sys.stderr)
        print(f"Cannot read test report at {report}", file=sys.stderr)
        return 1
    try:
        summary = json.loads(result.stdout)
        passed, failed, skipped = (
            summary.get(key) for key in ("passedTests", "failedTests", "skippedTests")
        )
    except (ValueError, AttributeError):
        print(f"Invalid test summary at {report}", file=sys.stderr)
        return 1
    if any(type(value) is not int or value < 0 for value in (passed, failed, skipped)):
        print(f"Missing or invalid test counts at {report}", file=sys.stderr)
        return 1
    print(f"{passed} passed, {failed} failed, {skipped} skipped.")
    if passed + failed == 0:
        print("No tests ran.", file=sys.stderr)
        return 1
    return int(failed > 0)


def test(args):
    output = args.output.resolve()
    output.mkdir()
    report = output / "Tests.xcresult"
    container = ["-project", args.project] if args.project else ["-workspace", args.workspace]
    status = subprocess.call([
        "xcodebuild", *container, "-scheme", args.scheme,
        "-destination", "platform=macOS", "-parallel-testing-enabled", "NO",
        "-derivedDataPath", str(output / "DerivedData"),
        "-resultBundlePath", str(report), "INFOPLIST_KEY_LSBackgroundOnly=YES",
        *(f"-only-testing:{selection}" for selection in args.only), "test",
    ])
    print(f"Xcode ended with code {status}. Result path is {report}.", flush=True)
    report_status = count(report)
    if status:
        return status if status > 0 else 1
    return report_status


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)

    compiler = modes.add_parser("typecheck", help="type-check the Swift files of one target")
    compiler.add_argument("--sdk", required=True, help="Xcode SDK name")
    compiler.add_argument("--target", required=True, help="Swift target triple")
    compiler.add_argument("--module", required=True, help="target's Swift module name")
    compiler.add_argument(
        "--swift-flag", action="append", default=[],
        help="one compiler argument, repeat for each argument",
    )
    compiler.add_argument("sources", nargs="+", help="Swift files in the target")

    runner = modes.add_parser("test", help="run selected native macOS unit tests")
    containers = runner.add_mutually_exclusive_group(required=True)
    containers.add_argument("--project")
    containers.add_argument("--workspace")
    runner.add_argument("--scheme", required=True)
    runner.add_argument("--only", action="append", required=True, metavar="TEST_ID",
                        help="unit-test target, suite, or test, repeat for more")
    runner.add_argument("--output", type=Path, required=True,
                        help="new folder for DerivedData and the result bundle")

    summary = modes.add_parser("count", help="check counts from an existing Xcode result bundle")
    summary.add_argument("report", type=Path)

    args = parser.parse_args()
    try:
        if args.mode == "typecheck":
            return typecheck(args)
        if args.mode == "test":
            return test(args)
        return count(args.report)
    except subprocess.CalledProcessError as error:
        print(error.stderr.strip() if error.stderr else str(error), file=sys.stderr)
        return 1
    except OSError as error:
        print(error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
