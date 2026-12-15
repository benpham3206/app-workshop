"""`make perf` in a generated app: the UI test bundle, the Measure configuration, the data hook, and the record.

The Xcode run itself is in `test_perf_runs_on_the_iphone_simulator`, which `make verify-xcode` turns on.
"""

import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
import limits

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tooling" / "scaffold.py"
EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"


def generate(directory, **changes):
    """Generate the example with the starter. `changes` replace keys of the selection."""
    selection = Path(directory) / "selection.json"
    selection.write_text(json.dumps({**json.loads(EXAMPLE.read_text()), **changes}))
    output = Path(directory) / "generated"
    result = subprocess.run([sys.executable, str(TOOL), "generate", "--config", selection, "--output", output, "--starter", "apple"],
                            check=False, cwd=ROOT, capture_output=True, text=True, timeout=limits.TOOL)
    if result.returncode:
        raise AssertionError(result.stderr)
    return output


def configurations(project):
    """{configuration name: build settings text} for the project-level configurations."""
    return dict(re.findall(r"/\* project App (\w+) \*/ = \{.*?buildSettings = \{(.*?)\n\t\t\t\};", project, re.S))


def target_settings(project, target, configuration="Release"):
    match = re.search(rf"/\* target {target} {configuration} \*/ = \{{(.*?)\n\t\t\}};", project, re.S)
    if not match:
        raise AssertionError(f"no {configuration} configuration for {target}")
    return match.group(1)


class UITestBundle(unittest.TestCase):
    def test_each_app_target_has_a_ui_test_bundle_that_runs_it(self):
        """iPhone, iPad, and Mac share the app's bundle. The watch app gets its own, because it is its own target."""
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, platforms=["ios", "ipados", "macos", "watchos"], modules=[])
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertEqual(project.count("productType = \"com.apple.product-type.bundle.ui-testing\";"), 2)
            for host in ("NeutralPreview", "NeutralPreviewWatch"):
                settings = target_settings(project, host + "UITests")
                self.assertIn(f"TEST_TARGET_NAME = {host};", settings)
                self.assertNotIn("TEST_HOST", settings, "a UI test drives the app from outside, so nothing loads it")
            self.assertIn('SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx";', target_settings(project, "NeutralPreviewUITests"))
            self.assertIn('SUPPORTED_PLATFORMS = "watchos watchsimulator";', target_settings(project, "NeutralPreviewWatchUITests"))
            self.assertTrue((output / "AppUITests" / "PerformanceTests.swift").is_file())

    def test_a_watch_only_app_has_one_ui_test_bundle(self):
        with tempfile.TemporaryDirectory() as directory:
            project = (generate(directory, platforms=["watchos"], modules=[]) / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertEqual(project.count("com.apple.product-type.bundle.ui-testing"), 1)
            self.assertIn("TEST_TARGET_NAME = NeutralPreviewWatch;", target_settings(project, "NeutralPreviewWatchUITests"))

    def test_the_measure_configuration_is_release_plus_the_hook(self):
        """Apple says to build performance tests with the Release configuration. Measure is Release with one condition added."""
        with tempfile.TemporaryDirectory() as directory:
            project = (generate(directory, platforms=["ios"], modules=[]) / "App.xcodeproj" / "project.pbxproj").read_text()
            found = configurations(project)
            self.assertEqual(set(found), {"Debug", "Release", "Measure"})
            self.assertNotIn("MEASURE", found["Release"])
            self.assertNotRegex(found["Release"], r"SWIFT_ACTIVE_COMPILATION_CONDITIONS = [^;]*DEBUG")
            self.assertIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS = \"MEASURE $(inherited)\";", found["Measure"])
            def without_conditions(text):
                return re.sub(r"\n\t+SWIFT_ACTIVE_COMPILATION_CONDITIONS = [^;]*;", "", text)
            self.assertEqual(without_conditions(found["Measure"]), without_conditions(found["Release"]))


class DataHook(unittest.TestCase):
    """The data hook reads launch arguments, which `make check` allows only where a release build cannot compile it."""

    def check(self, app):
        return subprocess.run([sys.executable, str(app / "tools" / "readiness.py")], check=False, cwd=app, capture_output=True, text=True, timeout=limits.TOOL)

    def test_the_starter_hook_sits_inside_the_measure_condition_and_passes_the_check(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios", "watchos"], modules=[])
            hook = (app / "Shared" / "MeasureFixture.swift").read_text()
            self.assertTrue(hook.startswith("#if MEASURE\n"), "the whole file compiles only in the Measure configuration")
            self.assertTrue(hook.rstrip().endswith("#endif"))
            self.assertIn(".measuring()", hook, "the hook builds the store a measuring launch uses")
            for main in ("App/AppMain.swift", "Watch/WatchMain.swift"):
                self.assertIn("AppResults.launching", (app / main).read_text(), main)
            result = self.check(app)
            self.assertEqual(result.returncode, 0, result.stdout)

    def test_the_check_still_fails_a_hook_a_release_build_could_read(self):
        read = "let fixture = ProcessInfo.processInfo.arguments.contains(\"-measure-entries\")\n"
        cases = {
            "no condition": read,
            "the opposite condition": "#if !MEASURE\n" + read + "#endif\n",
            "the else of the condition": "#if MEASURE\nlet a = 1\n#else\n" + read + "#endif\n",
            "a condition with a longer name": "#if MEASUREMENTS\n" + read + "#endif\n",
            "an or that a release build meets": "#if MEASURE || os(iOS)\n" + read + "#endif\n",
            "the same after elseif": "#if DEBUG\nlet a = 1\n#elseif os(iOS) || MEASURE\n" + read + "#endif\n",
        }
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            probe = app / "Shared" / "Probe.swift"
            for label, text in cases.items():
                with self.subTest(label):
                    probe.write_text(text)
                    result = self.check(app)
                    self.assertNotEqual(result.returncode, 0, result.stdout)
                    self.assertIn("Shared/Probe.swift", result.stdout)
                    self.assertIn("read launch arguments or environment only inside #if DEBUG or #if MEASURE", result.stdout)
            # DEBUG_MENU passed before MEASURE existed, so an update must not start failing it.
            for label, text in {"debug": "#if DEBUG\n" + read + "#endif\n", "measure": "#if MEASURE\n" + read + "#endif\n",
                                "either": "#if DEBUG || MEASURE\n" + read + "#endif\n",
                                "a debug condition of the app's own": "#if DEBUG_MENU\n" + read + "#endif\n"}.items():
                with self.subTest(label):
                    probe.write_text(text)
                    result = self.check(app)
                    self.assertEqual(result.returncode, 0, result.stdout)


class Commands(unittest.TestCase):
    def test_unit_test_commands_leave_the_measures_out_and_ci_builds_them(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios", "macos", "watchos"], modules=[])
            run = (app / "scripts" / "run.sh").read_text()
            self.assertIn('-parallel-testing-enabled NO -skip-testing:"${scheme}UITests"', run,
                          "make test runs the unit tests alone, on the simulator it booted and not a clone of it")
            self.assertIn('-skip-testing:"${app_scheme}UITests"', run, "the Mac CI test leaves the measures out")
            self.assertIn('"$watch_scheme" "generic/platform=watchOS Simulator" "$evidence/ci-watch-build.log" build-for-testing', run)
            self.assertIn("perf:", (app / "starter.mk").read_text())

    def test_perf_measures_an_uninstrumented_build_on_the_one_simulator(self):
        """Apple's page on performance tests says to disable code coverage. A cloned simulator boots
        while the measures run, so perf also keeps the tests on the simulator that is already booted."""
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            arguments = Path(bin_folder) / "arguments"
            fake = Path(bin_folder) / "xcodebuild"
            fake.write_text(f"#!/bin/sh\n[ \"$1\" = -version ] && exit 0\nprintf '%s\\n' \"$@\" > '{arguments}'\n")
            fake.chmod(0o755)
            stand_in = Path(bin_folder) / "xcrun"
            stand_in.write_text("#!/bin/sh\nexit 1\n")
            stand_in.chmod(0o755)
            subprocess.run(["make", "perf", "DEVICE=iphone"], check=False, cwd=app, capture_output=True, text=True,
                           env={**os.environ, "PATH": f"{bin_folder}:{os.environ['PATH']}", "DEVICE_ID": "stand-in",
                                "XCODE_LOCK": f"{bin_folder}/xcode.lock"}, timeout=limits.TOOL)
            passed = arguments.read_text().splitlines()
            for flag, value in (("-enableCodeCoverage", "NO"), ("-parallel-testing-enabled", "NO"), ("-configuration", "Measure")):
                self.assertIn(flag, passed)
                self.assertEqual(passed[passed.index(flag) + 1], value, flag)

    def test_an_older_app_gains_the_measures_through_update_with_no_conflict(self):
        """An app made before the UI test bundle: its unedited files take the new ones, and nothing conflicts."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios", "watchos"], modules=[])
            manifest_path = app / ".apple-scaffold.json"
            manifest = json.loads(manifest_path.read_text())
            new = ["AppUITests/PerformanceTests.swift", "Shared/MeasureFixture.swift", "scripts/perf.py"]
            for path in new:
                (app / path).unlink()
                manifest["files"].pop(path)
            older = {"App/AppMain.swift": "struct Old {}\n", "Watch/WatchMain.swift": "struct OldWatch {}\n",
                     "starter.mk": "test:\n\t./scripts/run.sh test\n", "scripts/run.sh": "#!/bin/sh\n",
                     "App.xcodeproj/project.pbxproj": "// an older project\n"}
            for path, text in older.items():
                (app / path).write_text(text)
                manifest["files"][path] = hashlib.sha256(text.encode()).hexdigest()
            manifest_path.write_text(json.dumps(manifest))
            applied = subprocess.run([sys.executable, str(TOOL), "update", "--project", app, "--apply"], check=False, cwd=ROOT,
                                     capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(applied.returncode, 0, applied.stderr)
            self.assertNotRegex(applied.stdout, r"(?m)^conflict")
            self.assertIn("0 conflict(s)", applied.stdout)
            for path in new:
                self.assertIn(f"add       {path}", applied.stdout)
                self.assertTrue((app / path).is_file(), path)
            self.assertIn("NeutralPreviewUITests", (app / "App.xcodeproj" / "project.pbxproj").read_text())


def metric(name, identifier, unit, values):
    return {"displayName": name, "identifier": identifier, "unitOfMeasurement": unit, "polarity": "prefers smaller",
            "measurements": values}


def reports(launch, *, platform="iOS Simulator", failures=(), scroll=()):
    """xcresulttool's metrics, tests, and summary reports for one run, as `make perf` reads them."""
    tests = {"testLaunch()": [metric("Duration (AppLaunch)", "com.apple.dt.XCTMetric_ApplicationLaunch-AppLaunch.duration", "s", launch)],
             "testFirstResult()": [metric("Clock Monotonic Time", "com.apple.dt.XCTMetric_Clock.time.monotonic", "s", [2.0, 2.1, 1.9])],
             "testScroll()": [*scroll, metric("Memory Peak Physical (app)", "com.apple.dt.XCTMetric_Memory-app.physical_peak", "kB", [50000, 50100, 49900])]}
    metrics = [{"testIdentifier": f"PerformanceTests/{name}", "testRuns": [{"metrics": found}]} for name, found in tests.items()]
    cases = [{"nodeType": "Test Case", "name": name, "result": "Failed" if name in failures else "Passed",
              "children": [{"nodeType": "Failure Message", "name": failures[name]}] if name in failures else []} for name in tests]
    device = {"modelName": "iPhone 17", "osVersion": "27.2", "osBuildNumber": "24B8117", "platform": platform}
    return metrics, {"testNodes": cases}, {"devicesAndConfigurations": [{"device": device}]}


class Record(unittest.TestCase):
    """scripts/perf.py, run with a stand-in for xcresulttool so it needs no Xcode."""

    def run_perf(self, app, bin_folder, launch, status=0, strict=False, platform="iOS Simulator", scroll=()):
        folder = Path(bin_folder)
        for name, report in zip(("metrics", "tests", "summary"), reports(launch, platform=platform, scroll=scroll)):
            (folder / f"{name}.json").write_text(json.dumps(report))
        xcrun = folder / "xcrun"
        xcrun.write_text(f"#!/bin/sh\nfor query in metrics tests summary; do\n"
                         f"  case \" $* \" in *\" $query \"*) cat '{folder}'/$query.json; exit 0;; esac\ndone\nexit 1\n")
        xcrun.chmod(0o755)
        (app / ".build").mkdir(exist_ok=True)
        (app / ".build" / "run.xcresult").mkdir(exist_ok=True)
        environment = {**os.environ, "PATH": f"{folder}:{os.environ['PATH']}", "STRICT": "1" if strict else ""}
        return subprocess.run([sys.executable, "scripts/perf.py", "--device", "iphone", "--result", ".build/run.xcresult",
                               "--log", "perf.log", "--status", str(status)], check=False, cwd=app, env=environment, capture_output=True, text=True, timeout=limits.TOOL)

    def test_a_record_holds_every_number_and_says_what_a_simulator_proves(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            result = self.run_perf(app, bin_folder, [1.0, 1.02, 0.98, 1.01, 0.99])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertTrue(result.stdout.startswith("Simulator run: this record compares commits on one Mac and sets no budget.\n"))
            records = sorted((app / "docs" / "quality" / "evidence").glob("perf-iphone-*.json"))
            self.assertEqual(len(records), 1)
            record = json.loads(records[0].read_text())
            self.assertEqual(next(iter(record)), "note", "the note is the record's first line")
            self.assertEqual(record["note"], "Simulator run: this record compares commits on one Mac and sets no budget.")
            self.assertTrue(record["simulator"])
            self.assertEqual((record["model"], record["configuration"], record["dataset"]), ("iPhone 17", "Measure", "2,000 entries"))
            self.assertIn("27.2", record["os"])
            self.assertIn("commit", record)
            launch = next(row for row in record["measures"] if row["measure"] == "launch")
            self.assertEqual((launch["unit"], launch["runs"], launch["values"]), ("s", 5, [1.0, 1.02, 0.98, 1.01, 0.99]))
            self.assertAlmostEqual(launch["sd"], 0.0158, places=3)

    def test_a_measure_with_no_number_is_printed_as_not_run_with_its_reason(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            result = self.run_perf(app, bin_folder, [1.0, 1.0, 1.0])
            hitches = next(line for line in result.stdout.splitlines() if line.startswith("Scroll "))
            self.assertIn("not run", hitches)
            self.assertIn("XCTest reported no value for it on iOS Simulator", hitches)
            self.assertNotIn("pass", result.stdout.lower())

    def test_a_device_record_does_not_carry_the_simulator_note(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            result = self.run_perf(app, bin_folder, [1.0, 1.0, 1.0], platform="iOS")
            self.assertTrue(result.stdout.startswith("Device run:"), result.stdout)

    def test_the_next_run_compares_and_strict_fails_only_past_the_spread(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            self.run_perf(app, bin_folder, [1.0, 1.02, 0.98, 1.01, 0.99])
            # 1% slower, inside the margin.
            near = self.run_perf(app, bin_folder, [1.01, 1.03, 0.99, 1.02, 1.00], strict=True)
            self.assertEqual(near.returncode, 0, near.stdout)
            self.assertIn("+1.0%, within the margin", near.stdout)
            # 50% slower.
            far = self.run_perf(app, bin_folder, [1.5, 1.52, 1.48, 1.51, 1.49])
            self.assertEqual(far.returncode, 0, "without STRICT a change is reported, not failed")
            self.assertIn("past the margin, worse", far.stdout)
            strict = self.run_perf(app, bin_folder, [1.5, 1.52, 1.48, 1.51, 1.49], strict=True)
            self.assertEqual(strict.returncode, 0, "the same numbers again are within the margin")
            slower = self.run_perf(app, bin_folder, [2.5, 2.52, 2.48, 2.51, 2.49], strict=True)
            self.assertEqual(slower.returncode, 1, slower.stdout)
            self.assertIn("STRICT=1: launch Duration (AppLaunch) got worse past the margin.", slower.stdout)

    def test_two_runs_of_unchanged_code_pass_strict(self):
        """Launch times from two runs of one commit on an iPhone 17 simulator, 2026-12-14. Each run's own
        values sit close together and the two runs do not, so the spread alone would call this a change."""
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            self.run_perf(app, bin_folder, [2.619, 2.648, 2.544, 2.594, 2.544])
            again = self.run_perf(app, bin_folder, [2.731, 2.889, 2.938, 2.807, 2.747], strict=True)
            self.assertEqual(again.returncode, 0, again.stdout)
            self.assertIn("+9.0%, within the margin", again.stdout)

    def test_memory_gained_during_the_scroll_is_shown_and_not_judged(self):
        """It sits near zero in a healthy app, so a share of it means nothing."""
        def gained(values):
            return [metric("Memory Physical (app)", "com.apple.dt.XCTMetric_Memory-app.physical", "kB", values)]

        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            self.run_perf(app, bin_folder, [1.0, 1.0], scroll=gained([16, 17]))
            result = self.run_perf(app, bin_folder, [1.0, 1.0], scroll=gained([1766, 1767]), strict=True)
            self.assertEqual(result.returncode, 0, result.stdout)
            row = next(line for line in result.stdout.splitlines() if "Memory Physical (app)" in line)
            self.assertIn("+1,750 kB, not judged", row)
            self.assertNotIn("%", row)

    def test_a_failed_xcodebuild_fails_the_command_and_still_writes_the_record(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            result = self.run_perf(app, bin_folder, [1.0, 1.0, 1.0], status=65)
            self.assertEqual(result.returncode, 1)
            self.assertIn("xcodebuild exited with 65", result.stdout)
            self.assertEqual(len(list((app / "docs" / "quality" / "evidence").glob("perf-iphone-*.json"))), 1)

    def test_a_run_that_measured_nothing_is_not_a_pass(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            xcrun = Path(bin_folder) / "xcrun"
            xcrun.write_text("#!/bin/sh\nexit 1\n")
            xcrun.chmod(0o755)
            result = subprocess.run([sys.executable, "scripts/perf.py", "--device", "iphone", "--result", "missing.xcresult",
                                     "--log", "perf.log", "--status", "0"], check=False, cwd=app, capture_output=True, text=True,
                                    env={**os.environ, "PATH": f"{bin_folder}:{os.environ['PATH']}"}, timeout=limits.TOOL)
            self.assertEqual(result.returncode, 1, result.stdout)
            self.assertIn("Nothing was measured.", result.stdout)

    def test_a_scroll_with_no_hitch_count_says_so(self):
        """The hitch count is the measure of stutter. When XCTest gives none, the table says it was not run."""
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            duration = metric("Duration (Scroll_DraggingAndDeceleration)",
                              "com.apple.dt.XCTMetric_OSSignpost-Scroll_DraggingAndDeceleration.duration", "s", [2.5, 2.6])
            hitches = metric("Hitch Time Ratio (app)", "com.apple.dt.XCTMetric_Hitch-app.hitch_time_ratio", "ms/s", [1.0, 2.0])
            without = self.run_perf(app, bin_folder, [1.0, 1.0], scroll=[duration])
            self.assertIn("XCTest reported no hitch count on iOS Simulator", without.stdout)
            row = next(line for line in without.stdout.splitlines() if line.startswith("Scroll hitches "))
            self.assertIn("not run", row)
            counted = self.run_perf(app, bin_folder, [1.0, 1.0], scroll=[duration, hitches])
            self.assertNotIn("no hitch count", counted.stdout)
            self.assertIn("Hitch Time Ratio (app)", counted.stdout)

    def test_a_changed_test_file_starts_a_new_comparison(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            self.run_perf(app, bin_folder, [1.0, 1.02, 0.98, 1.01, 0.99])
            tests = app / "AppUITests" / "PerformanceTests.swift"
            tests.write_text(tests.read_text().replace("static let flings = 5", "static let flings = 8"))
            result = self.run_perf(app, bin_folder, [2.5, 2.52, 2.48, 2.51, 2.49], strict=True)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertIn("No earlier record for this device, model, and OS from the same tests", result.stdout)

    def test_changed_data_starts_a_new_comparison(self):
        """Other titles make other rows to draw, so the two records did not measure the same thing."""
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["ios"], modules=[])
            self.run_perf(app, bin_folder, [1.0, 1.02, 0.98, 1.01, 0.99])
            fixture = app / "Shared" / "MeasureFixture.swift"
            fixture.write_text(fixture.read_text().replace('"Short",', '"Shorter",'))
            result = self.run_perf(app, bin_folder, [2.5, 2.52, 2.48, 2.51, 2.49], strict=True)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertIn("No earlier record for this device, model, and OS from the same tests and data", result.stdout)

    def test_tests_that_never_started_are_not_run_with_xcodebuilds_reason(self):
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["macos"], modules=[])
            xcrun = Path(bin_folder) / "xcrun"
            xcrun.write_text("#!/bin/sh\nexit 1\n")
            xcrun.chmod(0o755)
            message = "Runner (1) encountered an error (The test runner failed to initialize for UI testing.)"
            (app / "perf.log").write_text("Testing started\n" + message + "\n")
            result = subprocess.run([sys.executable, "scripts/perf.py", "--device", "mac", "--result", "missing.xcresult",
                                     "--log", "perf.log", "--status", "65"], check=False, cwd=app, capture_output=True, text=True,
                                    env={**os.environ, "PATH": f"{bin_folder}:{os.environ['PATH']}"}, timeout=limits.TOOL)
            self.assertEqual(result.returncode, 1)
            rows = [line for line in result.stdout.splitlines() if " not run " in line]
            self.assertEqual(len(rows), 4, result.stdout)
            self.assertTrue(all("the test did not run: " + message in row for row in rows), result.stdout)
            self.assertNotIn("password prompt", result.stdout)

    def test_a_mac_run_stopped_by_automation_mode_says_to_close_the_prompt(self):
        """The prompt outlives the run, and while it is open later macOS test runs can stall."""
        with tempfile.TemporaryDirectory() as directory, tempfile.TemporaryDirectory() as bin_folder:
            app = generate(directory, platforms=["macos"], modules=[])
            xcrun = Path(bin_folder) / "xcrun"
            xcrun.write_text("#!/bin/sh\nexit 1\n")
            xcrun.chmod(0o755)
            message = "Runner (1) encountered an error (Underlying Error: Timed out while enabling automation mode.)"
            (app / "perf.log").write_text(message + "\n")
            result = subprocess.run([sys.executable, "scripts/perf.py", "--device", "mac", "--result", "missing.xcresult",
                                     "--log", "perf.log", "--status", "65"], check=False, cwd=app, capture_output=True, text=True,
                                    env={**os.environ, "PATH": f"{bin_folder}:{os.environ['PATH']}"}, timeout=limits.TOOL)
            self.assertIn("macOS may still show its password prompt. Close it", result.stdout)


class Matrix(unittest.TestCase):
    def test_the_matrix_says_which_rows_make_perf_fills_and_which_need_a_person(self):
        with tempfile.TemporaryDirectory() as directory:
            matrix = (generate(directory, platforms=["ios"], modules=[]) / "docs" / "quality" / "TEST-MATRIX.md").read_text()
            filled = [line for line in matrix.splitlines() if line.startswith("| Performance |") and "`make perf`" in line]
            self.assertEqual(len(filled), 3, matrix)
            self.assertIn("compares commits on one Mac and sets no budget", matrix)
            self.assertIn("These still need a person with the device:", matrix)
            self.assertIn("Cold launch.", matrix)


class OnTheSimulator(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build and test with Xcode")
    def test_perf_runs_on_the_iphone_simulator(self):
        """One short run: every measure the simulator reports has a number, and the record says it sets no budget.

        The app has the widgets and Live Activity modules, because a UI test fails when the app's
        extension crashes, and a build with code coverage on would measure the instrumentation too."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=["widgets", "active-activity"])
            result = limits.xcode(self, ["make", "perf", "DEVICE=iphone", "RUNS=1"], app)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("Simulator run: this record compares commits on one Mac and sets no budget.", result.stdout)
            record = json.loads(next((app / "docs" / "quality" / "evidence").glob("perf-iphone-*.json")).read_text())
            measured = {row["measure"] for row in record["measures"] if "values" in row}
            self.assertEqual(measured, {"launch", "first-result", "scroll", "memory"}, result.stdout)
            self.assertTrue(all(row.get("runs") == 1 or "not_run" in row for row in record["measures"]), "RUNS=1 records one run")
            metrics = [(row["measure"], row.get("metric", "")) for row in record["measures"] if "values" in row]
            self.assertTrue(any(measure == "scroll" and metric.startswith("CPU Instructions Retired") for measure, metric in metrics),
                            "slower rows show in the instructions the app retires during the scroll, where a simulator counts no hitches")
            log = (app / "docs" / "quality" / "evidence" / "iphone-perf.log").read_text()
            self.assertNotIn("-profile-generate", log, "the measured build has no code coverage instrumentation")
            self.assertNotIn("Clone 1 of", log, "the tests run on the booted simulator, not on a clone of it")


if __name__ == "__main__":
    unittest.main()
