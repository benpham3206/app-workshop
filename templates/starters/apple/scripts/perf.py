#!/usr/bin/env python3
"""Write the record of one `make perf` run, print it as a table, and compare it with the last record.

scripts/run.sh perf runs the measures in AppUITests/PerformanceTests.swift and calls this script with
the result bundle. The record goes to docs/quality/evidence/perf-<device>-<time>.json. It holds each
number with its unit, every run's value, the mean and spread, the device model and OS, whether the
device was a simulator, the build configuration, and the commit.

A measure that produced no number is recorded and printed as not run, with the reason. A simulator
record says in its first line that it compares commits on one Mac and sets no budget.

The comparison reads the last record for the same device, model, and OS, made by the same
AppUITests/PerformanceTests.swift and Shared/MeasureFixture.swift, since a changed test or data set
measures something else. A change counts only past the margin: the larger of MARGIN standard errors of
the difference between the two means, which comes from the two records' own spread, and FLOOR of the
last mean, which covers what one run cannot see. STRICT=1 makes a change for the worse past the margin
fail the command.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import statistics
import subprocess
import sys
from pathlib import Path

SIMULATOR_NOTE = "Simulator run: this record compares commits on one Mac and sets no budget."
DEVICE_NOTE = "Device run: compare it with a run of the same journey on the same device and OS."
# Three standard errors of the difference between two means.
MARGIN = 3.0
# Two runs of one commit differ by more than the spread inside either. On 2026-12-14, two sets of three
# runs on an iPhone 17 simulator moved launch by as much as 11 percent and the memory at the end of the
# scroll by as much as 16 percent.
FLOOR = 0.20
# Each measure: its id, its name, the test that takes it, and which of that test's metrics are its own.
MEASURES = (
    ("launch", "Launch to first frame", "testLaunch()", lambda identifier: True),
    ("first-result", "Start to first result", "testFirstResult()", lambda identifier: True),
    ("scroll", "Scroll", "testScroll()", lambda identifier: "Memory" not in identifier),
    ("memory", "Memory by end of scroll", "testScroll()", lambda identifier: "Memory" in identifier),
)


def xcresult(bundle, *query):
    result = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", *query, "--path", str(bundle)],
                            check=False, capture_output=True, text=True)
    return json.loads(result.stdout) if result.returncode == 0 and result.stdout.strip() else None


def test_cases(tests):
    """{test name: (result, [failure message, ...])} from xcresulttool's `tests` report."""
    found = {}

    def walk(node):
        if node.get("nodeType") == "Test Case":
            failures = [child["name"] for child in node.get("children", ()) if child.get("nodeType") == "Failure Message"]
            found[node["name"]] = (node.get("result", "unknown"), failures)
        for child in node.get("children", ()):
            walk(child)

    for node in (tests or {}).get("testNodes", ()):
        walk(node)
    return found


def build_record(device, metrics, tests, summary, *, commit, host, dataset, measured_by, status, now, log_error=""):
    """The record of one run. `metrics`, `tests`, and `summary` are xcresulttool's reports, or None.

    `log_error` is the line of xcodebuild's log that says why tests did not run, if it has one.
    """
    destination = ((summary or {}).get("devicesAndConfigurations") or [{}])[0].get("device", {})
    simulator = destination.get("platform", "").endswith("Simulator") if destination else device != "mac"
    cases = test_cases(tests)
    by_test = {}
    for entry in metrics or ():
        name = entry["testIdentifier"].rsplit("/", 1)[-1]
        for run in entry.get("testRuns", ()):
            by_test.setdefault(name, []).extend(run.get("metrics", ()))
    rows = []
    for measure, title, test, owns in MEASURES:
        result, failures = cases.get(test, (None, []))
        found = [metric for metric in by_test.get(test, ()) if owns(metric["identifier"])]
        note = f"test failed: {failures[0]}" if failures else ""
        if not found:
            if result is None:
                reason = ("the test did not run: " + (log_error or f"xcodebuild exited with {status}; read the log")) if status else "the test did not run"
            elif failures and not by_test.get(test):
                reason = note
            else:
                reason = f"XCTest reported no value for it on {destination.get('platform', device)}"
            rows.append({"measure": measure, "title": title, "not_run": reason})
            continue
        for metric in sorted(found, key=lambda item: item["displayName"]):
            values = metric["measurements"]
            rows.append({
                "measure": measure, "title": title, "metric": metric["displayName"], "identifier": metric["identifier"],
                "unit": metric["unitOfMeasurement"], "prefers": metric.get("polarity", "prefers smaller"),
                "values": values, "runs": len(values), "mean": statistics.fmean(values),
                "sd": statistics.stdev(values) if len(values) > 1 else None,
                **({"note": note} if note else {}),
            })
        # A scroll can report its duration and no hitch count. The count is the measure of stutter,
        # so its absence is a row of its own, not a shorter table.
        if measure == "scroll" and not any("XCTMetric_Hitch" in metric["identifier"] for metric in found):
            rows.append({"measure": measure, "title": "Scroll hitches",
                         "not_run": f"XCTest reported no hitch count on {destination.get('platform', device)}"})
    return {
        "note": SIMULATOR_NOTE if simulator else DEVICE_NOTE,
        "device": device,
        "simulator": simulator,
        "model": destination.get("modelName", "unknown"),
        "os": f"{destination.get('platform', 'unknown')} {destination.get('osVersion', '')} ({destination.get('osBuildNumber', '')})".strip(),
        "host": host,
        "configuration": "Measure",
        "commit": commit,
        "dataset": dataset,
        "measured_by": measured_by,
        "date": now,
        "xcodebuild_status": status,
        "measures": rows,
    }


def same_destination(record, other):
    return all(record.get(key) == other.get(key) for key in ("device", "model", "os", "simulator", "measured_by"))


def compare(new, old):
    """{(measure, metric): (what the table says, got worse past the margin)} for each metric both records measured."""
    before = {(row["measure"], row.get("metric")): row for row in old.get("measures", ()) if "values" in row}
    changes = {}
    for row in new["measures"]:
        key = (row["measure"], row.get("metric"))
        if "values" not in row or key not in before:
            continue
        last = before[key]
        difference = row["mean"] - last["mean"]
        if row["runs"] < 2 or last["runs"] < 2:
            changes[key] = ("needs two runs in each record", False)
        elif row["identifier"].endswith(".physical"):
            # Memory gained while the test scrolled, near zero in a healthy app, so a share of it means nothing.
            changes[key] = (f"{difference:+,.0f} {row['unit']}, not judged", False)
        else:
            error = (row["sd"] ** 2 / row["runs"] + last["sd"] ** 2 / last["runs"]) ** 0.5
            past = abs(difference) > max(MARGIN * error, FLOOR * abs(last["mean"]))
            worse = past and (difference > 0) == (row["prefers"] == "prefers smaller")
            share = f"{difference / last['mean']:+.1%}" if last["mean"] else f"{difference:+.3g} {row['unit']}"
            word = "past the margin, " + ("worse" if worse else "better") if past else "within the margin"
            changes[key] = (f"{share}, {word}", worse)
    return changes


def _number(value):
    return f"{value:.3g}" if abs(value) < 1000 else f"{value:,.0f}"


def table(record, changes, compared_with):
    lines = [record["note"],
             f"{record['model']}, {record['os']}" + (f", on {record['host']}" if record["simulator"] else "")
             + (f", {record['host']}" if record["device"] == "mac" and not record["simulator"] else "")
             + f". {record['configuration']} build, commit {record['commit']}, {record['dataset']}."]
    header = ("Measure", "Metric", "Mean", "Spread (SD)", "Runs", "Change" + (f" from {compared_with}" if compared_with else ""))
    rows: list[tuple[str, ...]] = [header]
    for row in record["measures"]:
        if "not_run" in row:
            rows.append((row["title"], "not run", "", "", "", row["not_run"]))
            continue
        unit = row["unit"]
        change = "not in the last record" if compared_with else ""
        if (row["measure"], row["metric"]) in changes:
            change = changes[(row["measure"], row["metric"])][0]
        spread = f"{_number(row['sd'])} {unit}" if row["sd"] is not None else "one run"
        rows.append((row["title"], row["metric"], f"{_number(row['mean'])} {unit}", spread, str(row["runs"]),
                     change + (f"; {row['note']}" if row.get("note") else "")))
    widths = [max(len(line[column]) for line in rows) for column in range(len(header))]
    for line in rows:
        lines.append("  ".join(cell.ljust(width) for cell, width in zip(line, widths, strict=True)).rstrip())
    return "\n".join(lines)


def _run(*command):
    result = subprocess.run(command, check=False, capture_output=True, text=True)
    return result.stdout.strip() if result.returncode == 0 else ""


def commit():
    head = _run("git", "rev-parse", "--short", "HEAD")
    if not head:
        return "none (not a git repository, or no commit yet)"
    # The evidence folder changes on every run, so it does not count as a change to the app.
    changed = _run("git", "status", "--porcelain", "--", ".", ":(exclude)docs/quality/evidence")
    return head + (" with uncommitted changes" if changed else "")


def host():
    """The Mac a simulator runs on, which sets its speed."""
    return ", ".join(part for part in (_run("sysctl", "-n", "hw.model"), _run("sysctl", "-n", "machdep.cpu.brand_string")) if part) or "unknown Mac"


TESTS = Path("AppUITests/PerformanceTests.swift")
DATA = Path("Shared/MeasureFixture.swift")


def dataset():
    match = re.search(r"static let entries = ([0-9_]+)", TESTS.read_text(encoding="utf-8")) if TESTS.is_file() else None
    return f"{int(match.group(1).replace('_', '')):,} entries" if match else f"the entries in {TESTS}"


def measured_by():
    """The tests and the data they load, each with a hash: two records compare only when both match."""
    return ", ".join(f"{path} {hashlib.sha256(path.read_bytes()).hexdigest()[:12] if path.is_file() else 'missing'}"
                     for path in (TESTS, DATA))


def log_error(log):
    """The line of xcodebuild's log that says why the tests did not run, or an empty string."""
    try:
        lines = Path(log).read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return ""
    found = [line.strip() for line in lines if "encountered an error" in line or re.search(r"\berror:", line)]
    return found[-1][:400] if found else ""


def main():
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("--device", required=True)
    parser.add_argument("--result", required=True, help="the .xcresult bundle")
    parser.add_argument("--log", required=True)
    parser.add_argument("--status", type=int, required=True, help="xcodebuild's exit status")
    parser.add_argument("--evidence", default="docs/quality/evidence")
    args = parser.parse_args()

    bundle = Path(args.result)
    reports = [xcresult(bundle, query) if bundle.exists() else None for query in ("metrics", "tests", "summary")]
    now = datetime.datetime.now(datetime.timezone.utc)
    record = build_record(args.device, *reports, commit=commit(), host=host(), dataset=dataset(), measured_by=measured_by(),
                          status=args.status, now=now.isoformat(timespec="seconds"), log_error=log_error(args.log))
    evidence = Path(args.evidence)
    evidence.mkdir(parents=True, exist_ok=True)
    earlier = []
    for path in sorted(evidence.glob(f"perf-{args.device}-*.json")):
        try:
            earlier.append((path, json.loads(path.read_text(encoding="utf-8"))))
        except (OSError, ValueError):
            continue
    last = next(((path, old) for path, old in reversed(earlier) if same_destination(record, old)), None)
    path = evidence / f"perf-{args.device}-{now.strftime('%Y%m%dT%H%M%S')}{now.microsecond // 1000:03d}Z.json"
    path.write_text(json.dumps(record, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    changes = compare(record, last[1]) if last else {}
    print(table(record, changes, last[0].name if last else ""))
    print(f"Record: {path}")
    if not last:
        print("No earlier record for this device, model, and OS from the same tests and data, so nothing to compare.")
    failed = False
    if not any("values" in row for row in record["measures"]):
        print("Nothing was measured.")
        failed = True
    if args.status:
        print(f"xcodebuild exited with {args.status}, so a test failed or did not run. Log: {args.log}")
        failed = True
    if any("enabling automation mode" in row.get("not_run", "") for row in record["measures"]):
        # The prompt stays open after xcodebuild gives up. On 2026-12-14 macOS test runs stalled until it was closed.
        print("macOS may still show its password prompt. Close it: while it is open, later test runs on this Mac can stall.")
    worse = [key for key, (_, is_worse) in changes.items() if is_worse]
    if worse and os.environ.get("STRICT") == "1":
        print("STRICT=1: " + ", ".join(f"{measure} {metric}" for measure, metric in worse) + " got worse past the margin.")
        failed = True
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
