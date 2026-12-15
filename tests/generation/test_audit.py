"""`make audit` and `make readings` in a generated app. The readings draw every screen with the iOS runtime and measure
each text. The audit does that too, and beside it runs Apple's accessibility audit on the first screen, every part of
Settings, and the first-run questions, with Increase Contrast on, and the tests of its own measurements.

The command's tests stand in for `xcrun` and `xcodebuild`, so none of them compiles, draws, or touches a real
simulator. The Xcode runs themselves are in tests/xcode, which `make verify-xcode` runs.
"""

import io
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

import limits
import run_limited
from test_perf import generate
from test_run_limited import fake_xcodebuild

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "templates" / "starters" / "apple" / "AppUITests" / "AccessibilityAuditTests.swift"
MEASUREMENTS = SOURCE.with_name("AuditMeasurementTests.swift")
FIRST_RUN = [
    {"id": "goal", "kind": "choice", "title": "What brings you here?", "help": "Pick the closest one.",
     "choices": [{"id": "work", "title": "Work"}, {"id": "home", "title": "Home"}]},
    {"id": "start-date", "kind": "date", "title": "When do you want to start?", "help": "You can change this later."},
    {"id": "name", "kind": "text", "title": "What should we call you?", "help": "This stays on your device.", "optional": True},
]


SIMULATOR = "00000000-0000-0000-0000-00000000000A"
MEASURED = re.findall(r"func (test\w+)\(\)", MEASUREMENTS.read_text(encoding="utf-8"))
WALK = "AccessibilityAuditTests.testEveryScreen"
TESTS = [WALK] + [f"AuditMeasurementTests.{name}" for name in MEASURED]
LOOKS = ("light", "light, largest text", "dark", "dark, largest text")
SCREENS = ("the first screen", "Settings part 1")


def audited(screens=SCREENS, looks=LOOKS):
    """The line the walk prints for each screen in each look."""
    return [f"AUDITED {screen}, {look}, Increase Contrast on in 0.4 sec" for screen in screens for look in looks]


def passing(tests=TESTS, screens=SCREENS, looks=LOOKS):
    """The lines xcodebuild prints for tests that passed, in the format of Xcode 27.2's own output, and the walk's own."""
    return "".join(f'echo "{line}"\n' for line in
                   audited(screens, looks) + [f"Test case '{name}()' passed on 'Simulator'" for name in tests])


PASSED = passing()
READ = "READ 184 texts on 32 pictures in 2.0 seconds: each can be read."


def fake_simulator(directory, environment, appearance="light", contrast="disabled", readings=READ, readings_status=0):
    """Make `xcrun` a stand-in. For `simctl` it keeps the appearance and Increase Contrast in files and writes each call
    to `calls`. For a compiler it writes the program it was asked for: the judge prints `readings` and exits with
    `readings_status`. Call it after `fake_xcodebuild`, which makes the folder of commands. Returns the stand-in's folder."""
    state = Path(directory) / "simulator"
    state.mkdir()
    (state / "appearance").write_text(appearance)
    (state / "increase_contrast").write_text(contrast)
    (state / "readings").write_text(readings + "\n")
    (state / "judge").write_text(f"#!/bin/sh\necho judged >> '{state}/calls'\ncat '{state}/readings'\nexit {readings_status}\n")
    tool = Path(directory) / "bin" / "xcrun"
    tool.write_text(f"""#!/bin/sh
echo "$*" >> '{state}/calls'
case "$*" in
  *--show-sdk*) echo /sdk; exit 0 ;;
  *--version*) echo "Swift $(cat '{state}/swift' 2>/dev/null || echo 6.4)"; exit 0 ;;
  swiftc*|*clang*)
    while [ $# -gt 1 ]; do [ "$1" != -o ] || out="$2"; shift; done
    cp '{state}/judge' "$out"; chmod +x "$out"; exit 0 ;;
esac
[ "$1" = simctl ] || exit 1
shift
case "$1" in
  bootstatus) exit 0 ;;
  spawn) exit "$(cat '{state}/spawn' 2>/dev/null || echo 0)" ;;
  ui)
    if [ $# -ge 4 ]; then printf '%s' "$4" > '{state}/'"$3"; exit 0; fi
    cat '{state}/'"$3"; echo; exit 0 ;;
esac
exit 1
""")
    tool.chmod(0o755)
    environment["SIMULATOR_ID"] = SIMULATOR
    return state


def reading(state):
    """The shell that writes what the simulator is set to, for a fake xcodebuild to say what it saw."""
    return f"$(cat '{state}/increase_contrast')"


def run_audit(app, environment, *arguments):
    return subprocess.run(["make", "audit", *arguments], cwd=app, env=environment, capture_output=True, text=True,
                          timeout=limits.TOOL, check=False)


def audit_app(directory, body, **settings):
    """A generated app, an environment whose xcodebuild runs `body(state)`, and the stand-in simulator's folder."""
    app = generate(directory, platforms=["ios"], modules=[])
    environment = fake_xcodebuild(directory, "")
    state = fake_simulator(directory, environment, **settings)
    (Path(directory) / "bin" / "xcodebuild").write_text(xcodebuild(body(state)))
    return app, environment, state


def xcodebuild(body):
    """An xcodebuild that builds in silence and runs `body` when it is asked to test."""
    return f"""#!/bin/sh
[ "$1" = -version ] && exit 0
case " $* " in *" build-for-testing "*) exit 0 ;; esac
{body}"""


def settings_of(state):
    return (state / "appearance").read_text(), (state / "increase_contrast").read_text()


@unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX sh")
class TheCommand(unittest.TestCase):
    def test_it_builds_once_runs_the_audit_once_and_says_where_the_log_is(self):
        with tempfile.TemporaryDirectory() as directory:
            arguments = Path(directory) / "arguments"
            app, environment, state = audit_app(
                directory, lambda state: f"printf '%s\\n' \"$@\" >> '{arguments}'\n{PASSED}")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            passed = arguments.read_text().splitlines()
            self.assertEqual(passed.count("test-without-building"), 1, "one run of what one build made")
            self.assertNotIn("test", passed, "the run does not build again")
            self.assertIn("-only-testing:NeutralPreviewUITests/AccessibilityAuditTests", passed)
            self.assertIn("-only-testing:NeutralPreviewUITests/AuditMeasurementTests", passed)
            self.assertEqual(passed[passed.index("-parallel-testing-enabled") + 1], "NO")
            self.assertEqual(passed[passed.index("-collect-test-diagnostics") + 1], "never")
            self.assertRegex(result.stdout, r"The audit found nothing to fix on iphone, in \d+ minutes \d+ seconds\.")
            self.assertIn(READ, result.stdout, "how many texts were read")
            self.assertNotIn("set aside", result.stdout)

    def test_a_text_the_readings_cannot_read_fails_it_though_apples_audit_passed(self):
        fault = "AUDIT Settings, dark, Increase Contrast on: Contrast failed | element: 'Planted gray' | measured: 2.10:1"
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(directory, lambda state: PASSED, readings=fault + "\nREAD 1 texts", readings_status=1)
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn(fault, result.stderr)
            self.assertNotIn("nothing to fix", result.stdout)

    def test_what_no_picture_could_decide_is_named_at_the_end_and_not_only_in_the_log(self):
        left = "LEFT Badges, dark: 'Morning' lies on a ground that is not flat, so its contrast has no one number"
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(directory, lambda state: PASSED, readings=left + "\n" + READ + " 1 could not be decided.")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn(left, result.stdout)
            self.assertIn("No picture could decide the 1 above.", result.stdout)

    def test_readings_that_did_not_finish_are_not_a_pass(self):
        """The judge says it read nothing, a look was not drawn, or it ended in a way nobody planned."""
        for label, settings, spawn in (("judge", {"readings": "NOT READ: no text", "readings_status": 3}, "0"),
                                       ("look", {}, "1"), ("crash", {"readings_status": 134}, "0")):
            with self.subTest(label), tempfile.TemporaryDirectory() as directory:
                app, environment, state = audit_app(directory, lambda state: PASSED, **settings)
                (state / "spawn").write_text(spawn)
                result = run_audit(app, environment, "DEVICE=iphone")
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertNotIn("nothing to fix", result.stdout)
                self.assertIn("The readings of the screens did not finish.", result.stderr)

    def test_a_screen_that_was_not_audited_in_a_look_is_named_though_every_test_passed(self):
        left_out = {"the first screen in dark. ": passing().replace(audited(["the first screen"], ["dark"])[0], "x"),
                    "Settings part 1 in light, largest text. ":
                        passing().replace(audited(["Settings part 1"], ["light, largest text"])[0], "x")}
        for named, body in left_out.items():
            with self.subTest(named), tempfile.TemporaryDirectory() as directory:
                app, environment, state = audit_app(directory, lambda state, body=body: body)
                result = run_audit(app, environment, "DEVICE=iphone")
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertIn(f"These screens were not audited: {named}\n", result.stderr)

    def test_each_half_says_what_it_did_not_read_and_the_two_halves_are_the_whole(self):
        halves = {"start": (["the first screen"], TESTS, READ, "It did NOT read Settings."),
                  "settings": (["Settings part 1"], [WALK], "", "It did NOT read the first-run questions or the first screen, and it left out the readings")}
        for half, (screens, tests, read, said) in halves.items():
            with self.subTest(half), tempfile.TemporaryDirectory() as directory:
                app, environment, state = audit_app(directory, lambda state, tests=tests, screens=screens: passing(tests, screens))
                result = run_audit(app, {**environment, "AUDIT_SCREENS": half}, "DEVICE=iphone")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn(said, result.stdout)
                self.assertEqual(READ in result.stdout, bool(read), "the readings count only where they ran")
                self.assertEqual("judged" in (state / "calls").read_text().splitlines(), bool(read), "one half reads the pictures")
                whole = run_audit(app, environment, "DEVICE=iphone")
                self.assertNotEqual(whole.returncode, 0, "one half does not pass for both")
        self.assertEqual({screen for screens, *_ in halves.values() for screen in screens}, set(SCREENS))
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(directory, lambda state: PASSED)
            result = run_audit(app, {**environment, "AUDIT_SCREENS": "most"}, "DEVICE=iphone")
            self.assertEqual(result.returncode, 2, result.stdout + result.stderr)

    def test_simctl_sets_the_appearance_before_a_test_does(self):
        """A new simulator whose first change of appearance came from a test showed no app in dark until it was restarted."""
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(directory, lambda state: f"echo tests >> '{state}/calls'\n{PASSED}", appearance="dark")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            calls = (state / "calls").read_text().splitlines()
            before = [call for call in calls[:calls.index("tests")] if call.startswith(f"simctl ui {SIMULATOR} appearance ")]
            self.assertEqual([call.split()[-1] for call in before], ["dark", "light"])
            self.assertEqual(settings_of(state)[0], "dark", "and the simulator gets back what it had")

    def test_increase_contrast_is_on_for_the_run_and_for_nothing_else(self):
        with tempfile.TemporaryDirectory() as directory:
            seen = Path(directory) / "seen"
            app, environment, state = audit_app(
                directory, lambda state: f"echo \"contrast {reading(state)}\" >> '{seen}'\n{PASSED}")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(seen.read_text().splitlines(), ["contrast enabled"])
            log = (app / "docs" / "quality" / "evidence" / "iphone-audit.log").read_text()
            self.assertIn("==== Increase Contrast enabled", log)
            self.assertNotIn("Increase Contrast disabled", log)

    def test_a_fault_the_audit_finds_fails_the_command_and_it_claims_nothing(self):
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(
                directory, lambda state: "echo 'AUDIT the first screen: contrast Text is low in contrast'\nexit 65\n")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("nothing to fix", result.stdout)
            log = (app / "docs" / "quality" / "evidence" / "iphone-audit.log").read_text()
            self.assertIn("AUDIT the first screen: contrast", log, "the log names each issue")
            self.assertIn("issues to fix", result.stderr)

    def test_a_fault_found_only_with_increase_contrast_on_fails_it(self):
        """A color we chose has no higher contrast variant, so it still fails when Increase Contrast is on."""
        with tempfile.TemporaryDirectory() as directory:
            def body(state):
                return (f"if [ \"{reading(state)}\" = enabled ]; then\n"
                        "  echo 'AUDIT Settings: 1 Contrast failed | element: StaticText, label: Planted gray'\n  exit 65\nfi\n"
                        f"{PASSED}")
            app, environment, state = audit_app(directory, body)
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Planted gray", result.stderr)
            self.assertNotIn("nothing to fix", result.stdout)

    def test_a_finding_a_measurement_disproved_is_counted_with_its_number_and_does_not_fail_it(self):
        with tempfile.TemporaryDirectory() as directory:
            line = "DISPROVED Settings part 1, light, Increase Contrast on: 65536 Dynamic Type | measured: 'Your Data': 38 px, 128 px, 3.37x"
            app, environment, state = audit_app(directory, lambda state: f"echo \"{line}\"\n{PASSED}")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("The audit found nothing to fix on iphone", result.stdout)
            self.assertIn("It set aside 1 findings, each one disproved by a measurement", result.stdout)
            log = (app / "docs" / "quality" / "evidence" / "iphone-audit.log").read_text()
            self.assertIn("3.37x", log, "a disproved finding stays in the log with its number")

    def test_a_run_that_passes_no_audit_test_did_not_run_the_audit(self):
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(directory, lambda state: "exit 0\n")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("nothing to fix", result.stdout)
            self.assertIn("did not finish", result.stderr)
            self.assertIn("These screens were not audited: the first screen in light.", result.stderr)

    def test_a_suite_that_ran_no_test_is_not_a_pass_though_it_prints_a_passing_line(self):
        """Xcode prints a passing line for a suite with nothing in it, and `Executed 0 tests` after it."""
        with tempfile.TemporaryDirectory() as directory:
            empty = ("echo \"Test Suite 'AccessibilityAuditTests' passed at 2026-12-15 04:00:00.000.\"\n"
                     "echo '	 Executed 0 tests, with 0 failures (0 unexpected) in 0.001 (0.002) seconds'\n")
            app, environment, state = audit_app(directory, lambda state: empty)
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertNotIn("nothing to fix", result.stdout)
            for name in TESTS:
                self.assertIn(name, result.stderr, f"{name} is named as not having run")
            self.assertIn("did not run and pass", result.stderr)

    def test_one_audit_test_that_did_not_pass_is_named_though_the_others_did(self):
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(
                directory, lambda state: passing([name for name in TESTS if name != WALK]))
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertNotIn("nothing to fix", result.stdout)
            named = [line for line in result.stderr.splitlines() if line.startswith("These tests did not run and pass:")]
            self.assertEqual(named, [f"These tests did not run and pass: {WALK}"])

    def test_a_test_whose_name_starts_with_another_s_does_not_pass_for_it(self):
        """`testEveryScreenExtra` passed and `testEveryScreen` did not run, in both formats Xcode prints."""
        formats = {"Simulator": "Test case '{suite}.{name}()' passed on 'Simulator' (1.0 seconds)",
                   "Xcode's own log": "Test Case '-[NeutralPreviewUITests.{suite} {name}]' passed (1.0 seconds)."}
        for label, form in formats.items():
            def lines(tests, form=form):
                return "".join(f'echo "{line}"\n' for line in audited()) + "".join('echo "' + form.format(suite=test.split(".")[0], name=test.split(".")[1]) + '"\n' for test in tests)

            renamed = [name + "Extra" if name == WALK else name for name in TESTS]
            for tests, status in ((TESTS, 0), (renamed, 2)):
                with self.subTest(format=label, status=status), tempfile.TemporaryDirectory() as directory:
                    app, environment, state = audit_app(directory, lambda state, tests=tests: lines(tests))
                    result = run_audit(app, environment, "DEVICE=iphone")
                    self.assertEqual(result.returncode, status, result.stdout + result.stderr)
                    if status:
                        self.assertIn(f"These tests did not run and pass: {WALK}\n", result.stderr)

    def test_every_first_run_question_must_be_audited_when_the_app_has_the_module(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=["first-run"], first_run=FIRST_RUN)
            environment = fake_xcodebuild(directory, "")
            fake_simulator(directory, environment)
            tool = Path(directory) / "bin" / "xcodebuild"
            questions = [f"first-run question {number}" for number in (1, 2, 3)]
            for asked, status in ((questions[:2], 2), (questions, 0)):
                tool.write_text(xcodebuild(passing(screens=(*asked, *SCREENS))))
                result = run_audit(app, environment, "DEVICE=iphone")
                self.assertEqual(result.returncode, status, result.stdout + result.stderr)
                if status:
                    self.assertIn("These screens were not audited: first-run question 3 in light. ", result.stderr)

    def test_a_build_of_other_files_is_refused_and_a_build_of_these_runs_without_building(self):
        """The stale pass: BUILT=1 runs what is in .build, and a file changed since would be passed unseen."""
        with tempfile.TemporaryDirectory() as directory:
            seen = Path(directory) / "seen"
            app, environment, state = audit_app(directory, lambda state: PASSED)
            (Path(directory) / "bin" / "xcodebuild").write_text(
                xcodebuild(PASSED).replace("case", f"echo \"$*\" | grep -oE '(build-for-testing|test-without-building|configuration Measure)' >> '{seen}'\ncase", 1))
            built = {**environment, "BUILT": "1"}
            refused = run_audit(app, built, "DEVICE=iphone")
            self.assertNotEqual(refused.returncode, 0, "nothing was built yet")
            self.assertIn("Run scripts/run.sh build iphone Debug first.", refused.stderr)
            self.assertFalse(seen.exists(), "nothing ran")
            build = subprocess.run(["make", "build", "DEVICE=iphone"], cwd=app, env=environment, capture_output=True, text=True,
                                   timeout=limits.TOOL, check=False)
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            self.assertEqual(run_audit(app, built, "DEVICE=iphone").returncode, 0)
            self.assertEqual(seen.read_text().split(), ["build-for-testing", "test-without-building"], "built once, and not again")
            for path in ("App/AboutView.swift", "AppUITests/AuditRun.swift", "App.xcodeproj/project.pbxproj", "Shared/Added.swift"):
                with self.subTest(path):
                    file = app / path
                    before = file.read_text() if file.exists() else None
                    file.write_text((before or "") + "\n// changed\n")
                    stale = run_audit(app, built, "DEVICE=iphone")
                    self.assertNotEqual(stale.returncode, 0, "the build in .build is of the file as it was")
                    self.assertIn("BUILT=1 was set, and .build does not hold a Debug build of these files", stale.stderr)
                    if before is None:
                        file.unlink()
                    else:
                        file.write_text(before)
            self.assertEqual(run_audit(app, built, "DEVICE=iphone").returncode, 0, "the same files again are the same build")
            perf = subprocess.run(["make", "perf", "DEVICE=iphone"], cwd=app, env=built, capture_output=True, text=True,
                                  timeout=limits.TOOL, check=False)
            self.assertIn("does not hold a Measure build", perf.stderr, "a Debug build is no build to measure")

    def test_the_simulator_is_left_as_it_was_found_after_a_pass_and_after_a_failure(self):
        for body, status in ((PASSED, 0), ("echo 'AUDIT x'\nexit 65\n", 2)):
            with self.subTest(status=status), tempfile.TemporaryDirectory() as directory:
                app, environment, state = audit_app(directory, lambda state, body=body: body, appearance="dark", contrast="disabled")
                result = run_audit(app, environment, "DEVICE=iphone")
                self.assertEqual(result.returncode, status, result.stdout + result.stderr)
                self.assertEqual(settings_of(state), ("dark", "disabled"))
                calls = (state / "calls").read_text()
                self.assertIn(f"simctl ui {SIMULATOR} increase_contrast enabled", calls, "the run did turn it on")

    def test_the_simulator_is_put_back_when_a_run_is_stopped(self):
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(
                directory, lambda state: f"xcrun simctl ui {SIMULATOR} appearance dark\nexec sleep 600\n", contrast="enabled")
            result = run_limited.run(["make", "audit", "DEVICE=iphone"], cwd=app, env={**environment, "XCODE_LIMIT": "3"},
                                     limit=60, grace=3, test=self.id(), stream=io.StringIO())
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertEqual(settings_of(state), ("light", "enabled"))

    def test_a_run_that_was_killed_outright_is_put_right_by_the_next(self):
        """The first run's SIGKILL leaves the setting changed and the note of what it was. The next run reads the note."""
        with tempfile.TemporaryDirectory() as directory:
            app, environment, state = audit_app(directory, lambda state: PASSED, appearance="dark", contrast="enabled")
            note = app / ".build" / "audit" / f"simulator-{SIMULATOR}"
            note.parent.mkdir(parents=True)
            note.write_text("appearance=light\nincrease_contrast=disabled\n")
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(settings_of(state), ("light", "disabled"))
            self.assertFalse(note.exists())

    def test_a_simulator_that_does_not_report_the_setting_it_was_given_stops_that_run(self):
        """Reading the wrong setting would read every contrast issue under the wrong rule."""
        with tempfile.TemporaryDirectory() as directory:
            seen = Path(directory) / "seen"
            app, environment, state = audit_app(directory, lambda state: f"echo \"contrast {reading(state)}\" >> '{seen}'\n{PASSED}")
            tool = Path(directory) / "bin" / "xcrun"
            tool.write_text(tool.read_text().replace("printf '%s' \"$4\" > ", "true ; : "))
            result = run_audit(app, environment, "DEVICE=iphone")
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("nothing to fix", result.stdout)
            self.assertIn("does not report Increase Contrast enabled", result.stderr + (app / "docs" / "quality" / "evidence" / "iphone-audit.log").read_text())
            # The stand-in never takes a setting, so it still reads off, and the run that asks for on never starts.
            self.assertFalse(seen.exists())

    def test_a_device_that_is_not_a_simulator_is_refused_before_xcode_starts(self):
        with tempfile.TemporaryDirectory() as directory:
            started = Path(directory) / "started"
            app, environment, state = audit_app(directory, lambda state: f"touch '{started}'\n")
            result = run_audit(app, {**environment, "DEVICE_ID": "00008110-000000000000001E"}, "DEVICE=iphone")
            self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
            self.assertIn("runs on a Simulator", result.stderr)
            self.assertFalse(started.exists())

    def test_it_needs_a_screen_to_read_so_a_mac_is_refused_before_xcode_starts(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios", "macos"], modules=[])
            started = Path(directory) / "started"
            environment = fake_xcodebuild(directory, f"touch '{started}'\n")
            fake_simulator(directory, environment)
            result = run_audit(app, environment, "DEVICE=mac")
            self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
            self.assertIn("The audit runs on iphone or ipad, not mac.", result.stderr)
            self.assertFalse(started.exists(), "xcodebuild started for a device the audit cannot read")

    def test_make_perf_runs_the_measures_alone(self):
        """The audit tests share the UI test bundle, and a measure is no place to drive Settings."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            arguments = Path(directory) / "arguments"
            environment = fake_xcodebuild(directory, f"printf '%s\\n' \"$@\" > '{arguments}'\n")
            fake_simulator(directory, environment)
            subprocess.run(["make", "perf", "DEVICE=iphone"], cwd=app, env=environment, capture_output=True, text=True,
                           timeout=limits.TOOL, check=False)
            self.assertIn("-only-testing:NeutralPreviewUITests/PerformanceTests", arguments.read_text().splitlines())

    def test_make_test_and_ci_leave_the_audit_out(self):
        with tempfile.TemporaryDirectory() as directory:
            run = (generate(directory, platforms=["ios", "macos"], modules=[]) / "scripts" / "run.sh").read_text()
        self.assertIn('-skip-testing:"${scheme}UITests"', run)
        self.assertIn('-skip-testing:"${app_scheme}UITests"', run)


def swift_body(pattern, text):
    """The part of `text` that `pattern` captures. A test that finds nothing fails by name, not by a missing attribute."""
    found = re.search(pattern, text, re.S)
    assert found is not None, f"no match for {pattern}"
    return found.group(1)


class TheTests(unittest.TestCase):
    def test_the_iphone_bundle_holds_the_audit_and_the_first_run_questions_come_with_their_module(self):
        with tempfile.TemporaryDirectory() as plain, tempfile.TemporaryDirectory() as asked:
            few = generate(plain, platforms=["ios"], modules=[])
            many = generate(asked, platforms=["ios"], modules=["first-run"], first_run=FIRST_RUN)
            for app in (few, many):
                text = (app / "AppUITests" / "AccessibilityAuditTests.swift").read_text(encoding="utf-8")
                self.assertIn("performAccessibilityAudit(for: types)", text)
                self.assertIn("func testEveryScreen", text)
                for name in ("AuditMeasurements.swift", "AuditMeasurementTests.swift", "AuditRun.swift"):
                    self.assertTrue((app / "AppUITests" / name).is_file(), f"the bundle holds {name}")
                self.assertRegex(text, r"#if MODULE_FIRST_RUN\n    /// Audits each question")
            self.assertNotIn("MODULE_FIRST_RUN", (few / "App.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8"))
            self.assertIn("MODULE_FIRST_RUN", (many / "App.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8"))

    def test_a_filter_names_its_element_and_its_reason_and_never_a_whole_audit_type(self):
        """A filter on a whole audit type hides the next fault of that type, so each one is tied to an element and a source."""
        text = SOURCE.read_text(encoding="utf-8")
        body = swift_body(r"func isNotAFault\(.*?\) -> Bool \{(.*?)\n    \}", text)
        self.assertEqual(loose_filters(body), [])
        self.assertTrue(body.strip().endswith("return false"), "an issue that no filter names is a fault")
        self.assertIn("performAccessibilityAudit(for: types)", text)
        self.assertIsNone(re.search(r"performAccessibilityAudit\(for: (\.contrast|\[)", text), "a type is never named in the call")
        self.assertTrue(re.search(r"https://\S+,\s*(?://\s*)?read \d{4}-\d{2}-\d{2}", body), "each filter cites its page and the day it was read")

    def test_the_check_on_filters_refuses_a_filter_on_a_whole_audit_type(self):
        """The check is only worth having if it fails on the filters it exists to stop."""
        for planted in ("return true",
                        "if issue.auditType == .contrast { return true }",
                        "if issue.auditType == .textClipped { return true }\n        return false",
                        "if issue.element?.isEnabled == false { return true }",
                        'if issue.element?.label == "Next" { return true }'):
            with self.subTest(planted):
                self.assertNotEqual(loose_filters(planted), [])
        for named in ("if issue.auditType == .contrast, issue.element?.isEnabled == false { return true }",
                      'if issue.auditType == .dynamicType, issue.element?.label == "Done", issue.element?.elementType == .button { return true }'):
            with self.subTest(named):
                self.assertEqual(loose_filters(named), [])

    def test_the_audit_runs_with_increase_contrast_on_and_records_no_issue_by_its_type(self):
        """Apple's Accessibility page holds the run with Increase Contrast on to the minimum. The run with it off could
        only have recorded what that run holds to it, and nothing is recorded by type."""
        text = SOURCE.read_text(encoding="utf-8")
        self.assertNotIn("isRecorded", text)
        self.assertNotIn("RECORDED", text)
        self.assertRegex(text, r'XCTAssertTrue\(Self\.increaseContrast, "Increase Contrast is on')

    def test_every_type_runs_on_each_screen_at_both_sizes_and_dark_runs_contrast_alone(self):
        """The types that say what an element is run on every part of Settings too. Contrast, growth, and clipping run
        where the bar is, and the readings measure all three on every text of every part, in all four looks."""
        text = SOURCE.read_text(encoding="utf-8")
        self.assertRegex(text, r"enum Size: String, CaseIterable \{\n        case standard = \"default\"\n        case largest\n", "the default size comes first")
        self.assertIn("for size in Size.allCases {", text)
        self.assertIn("static let everyPart: XCUIAccessibilityAuditType = [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]", text)
        self.assertEqual(sorted(re.findall(r"types: ([^,)]+),? ?(?:bar|\))", text.split("MARK: Auditing a screen", 1)[0])), [".all", ".all"])
        self.assertIn("types: part == 1 ? .all : everyPart", text)
        self.assertIn("types: look == .dark ? .contrast : types", text)

    def test_dark_is_audited_only_once_the_screen_has_turned_dark(self):
        """On 2026-12-15 51 pictures that a run had named dark were light, and the audit passed them."""
        text = SOURCE.read_text(encoding="utf-8")
        self.assertIn("static let drawsDark = true", text)
        show = swift_body(r"private static func show\(.*?\) throws \{(.*?)\n    \}\n", text)
        self.assertIn("now < before - 0.1", show, "the ground of the screen has changed")
        self.assertIn("throw Missing(", show, "a screen that stays light stops the audit")
        both = swift_body(r"appearance that the screen before it ended in.*?throws -> Set<String> \{(.*?)\n    \}\n", text)
        self.assertLess(both.index("try show(look"), both.index("try audit("), "the look is on the screen before it is audited")
        drawing = (SOURCE.parents[1] / "AppTests" / "ScreenDrawing.swift").read_text(encoding="utf-8")
        self.assertIn("guard traits.userInterfaceStyle == look.style, traits.preferredContentSizeCategory == look.size, traits.accessibilityContrast == .high", drawing)

    def test_the_bar_for_text_growth_is_the_slowest_of_apples_published_sizes_and_no_number_chosen_here(self):
        """Apple's Typography page gives each text style a size at Large and at the largest accessibility size."""
        text = (SOURCE.parent / "AuditMeasurements.swift").read_text(encoding="utf-8")
        table = re.findall(
            r'\("([^"]+)", \.(\w+), (\d+), (\d+)\)', swift_body(r"static let textStyles[^=]*= \[(.*?)\n    \]", text)
        )
        self.assertEqual(len(table), 11, "every text style of the page")
        slowest = min(int(largest) / int(standard) for _, _, standard, largest in table)
        self.assertAlmostEqual(slowest, 60 / 34)
        bar = swift_body(r"static func slowestGrowth\(of label: String\) -> Double \{(.*?)\n    \}\n", text)
        self.assertNotIn("nonisolated(unsafe)", text, "no suppression of the compiler's check of shared state")
        self.assertIn("for entry in textStyles", bar, "every style of the table")
        self.assertIn("slowest = min(slowest,", bar, "the bar is the slowest of them")
        self.assertIn("for bold in [false, true]", bar, "the emphasized weight is read too")
        self.assertRegex(text, r"#if targetEnvironment\(macCatalyst\)\n        return sample\(text, fontFromTable.*\n        #else\n"
                               r"        return sample\(text, UIFont\.preferredFont\(forTextStyle: style, compatibleWith: traits\)",
                         "drawn by the system, and from the table only on a Mac")
        self.assertRegex(text, r"https://developer\.apple\.com/design/human-interface-guidelines/typography\)\.?")
        self.assertRegex(text, r"read 2026-12-15")

    def test_a_finding_is_set_aside_only_by_a_measurement_and_the_log_prints_the_number(self):
        """A finding with an element ends in a reading of that element. One without an element ends in a reading of
        every text on its screen. Nothing is set aside by audit type or by label."""
        run = (SOURCE.parent / "AuditRun.swift").read_text(encoding="utf-8")
        judge = swift_body(r"func judge\(.*?\) -> Verdict \{(.*?)\n    \}\n", run)
        self.assertIn("default:\n            return .fails(", judge, "a type with no measurement stays a finding")
        for case in (".contrast", ".textClipped", ".dynamicType"):
            self.assertIn(f"case {case}:", judge)
        self.assertNotIn("label ==", judge, "no list of labels")
        self.assertIn('print("DISPROVED \\(finding.line) | measured: \\(measurement)")', run)
        whole = swift_body(r"private func wholeScreen\(.*?\) -> Verdict \{(.*?)\n    \}\n", run)
        self.assertIn("for text in texts", whole)
        self.assertIn("growth(of: text.label)", whole)
        self.assertIn("clipping(of: text)", whole)
        self.assertIn("grew by at least", whole, "the log says every text passed")

    def test_settings_are_audited_at_full_height_from_the_top_to_the_last_row(self):
        text = SOURCE.read_text(encoding="utf-8")
        body = swift_body(r"func auditSettings\(.*?\) throws \{(.*?)\n    \}\n", text)
        self.assertLess(body.index("expandSheet(in: app)"), body.index("try audit("), "the sheet opens to full height before the first audit")
        self.assertIn("if places == previous { break }", body, "it ends only where a drag moves nothing")
        self.assertIn("scrollSettings(in: app)", body, "it scrolls")
        for row in ("Version", "Your Data", "Crash Reports"):
            self.assertIn(f'"{row}"', body, f"it fails unless the audit reached {row}")

    def test_the_settings_and_badges_sheets_close_with_the_standard_close_button(self):
        """A text button named Done failed the audit's contrast and Dynamic Type checks on every part of Settings."""
        for name in ("AboutView.swift", "Badges.swift"):
            with self.subTest(name):
                text = (SOURCE.parents[1] / "App" / name).read_text(encoding="utf-8")
                self.assertIn("Button(role: .close) { dismiss() }", text)
                self.assertNotIn('Button("Done")', text)

    def test_a_first_run_answer_in_settings_reads_as_a_row_that_opens_something_and_its_help_uses_the_system_color(self):
        """A button drew each answer's title in the accent color, and the audit found the help text too faint."""
        text = (SOURCE.parents[1] / "App" / "FirstRunView.swift").read_text(encoding="utf-8")
        row = text.split("struct FirstRunSettings", 1)[1].split('Button("Delete Answers"', 1)[0]
        self.assertIn('Image(systemName: "chevron.forward")', row)
        self.assertIn(".foregroundStyle(.primary)", row, "the title is in the label color")
        heading = text.split("struct FirstRunHeading", 1)[1].split("\nstruct ", 1)[0]
        self.assertIn(".foregroundStyle(Color.secondary)", heading)
        self.assertNotIn(".foregroundStyle(.secondary)", heading)

    def test_skip_is_the_second_choice_under_the_main_button_and_no_bar_button(self):
        """A bar button keeps its text at one size, so Skip failed the audit's Dynamic Type check and its contrast check."""
        text = (SOURCE.parents[1] / "App" / "FirstRunView.swift").read_text(encoding="utf-8")
        screen = swift_body(r"struct FirstRunScreen: View \{(.*?)\n\}\n", text)
        self.assertNotIn("ToolbarItem", screen.split("var showsControl", 1)[0], "Skip is not a toolbar item")
        bar = swift_body(r"\.safeAreaBar\(edge: \.bottom\) \{(.*?)\n        \}\n", screen)
        self.assertLess(bar.index("action\n"), bar.index("Button(action: skip)"), "Skip is under the main button")
        self.assertIn(".buttonStyle(.borderless)", bar, "a plainer style than the prominent button")
        self.assertIn(".foregroundStyle(.primary)", bar, "the text color, which reads 4.5 to 1, and not the tint")
        self.assertIn(".controlSize(.large)", bar.split("Button(action: skip)", 1)[1], "the same size, as Apple's Buttons page asks")

    def test_a_message_in_place_of_the_list_scrolls_under_the_title_and_the_task_s_rows_and_is_no_row(self):
        """In a row, the system's message view reported frames over other text and the audit named no element for three
        of its texts. Outside the list the audit reports nothing on it, and a cover without a scroll view drew the
        message over the title. At any text size the message would also lie over the row that says a result is not
        saved, and over its button, on a phone on its side."""
        text = (SOURCE.parents[1] / "App" / "RootView.swift").read_text(encoding="utf-8")
        self.assertIn("private var messageReplacesList: Bool { (wrapsTitle || hasTaskRows) && (showsEmpty || hasNoMatch) }", text)
        self.assertIn("private var hasTaskRows: Bool { task.save == .owed || task.isSlow }", text)
        rows = swift_body(r"List\(selection: \$selection\) \{(.*?)\n            \}\n", text)
        self.assertNotIn("EmptyEntries", rows, "the empty state is not a row")
        self.assertNotIn("ContentUnavailableView", rows, "no message view is a row")
        self.assertRegex(rows, r"if !messageReplacesList \{\s*if wrapsTitle \{\s*ProductTitle\(\)", "the title is a row only while the list shows")
        message = swift_body(r"private var message: some View \{(.*?)\n    \}\n", text)
        self.assertIn("if messageReplacesList {", message.split("ScrollView {", 1)[0])
        self.assertIn("ScrollView {", message)
        self.assertLess(message.index("ProductTitle()"), message.index("messageView"), "the title is above the message")
        # A result that is not saved, and work that can be stopped, each have a button that the message would cover.
        for place in (rows.split("ForEach(", 1)[0], message.split("ScrollView {", 1)[1].split("messageView", 1)[0]):
            self.assertIn("taskRows", place, "what the task has to say goes where the title goes")
        for row in ("UnsavedRow(task: task)", "WorkingRow(stop: task.cancel)"):
            self.assertEqual(text.count(row), 1, "one place draws it")
            self.assertIn(row, swift_body(r"private var taskRows: some View \{(.*?)\n    \}\n", text))
        self.assertRegex(text, r"\.overlay \{\s*if showsEmpty \|\| hasNoMatch \{ message \}")

    def test_settings_go_back_to_the_top_by_opening_the_sheet_again_and_never_by_a_drag_down(self):
        """A drag down on a list at its top moves the sheet, and a run lost the sheet that way."""
        text = SOURCE.read_text(encoding="utf-8")
        body = swift_body(r"func auditSettings\(.*?\) throws \{(.*?)\n    \}\n", text)
        self.assertIn("try reopenSettings(in: app)", body)
        reopen = swift_body(r"func reopenSettings\(.*?\) throws \{(.*?)\n    \}\n", text)
        self.assertIn("openSettings(in: app)", reopen)
        self.assertIn("expandSheet(in: app)", reopen)
        self.assertNotIn("thenDragTo", reopen)
        self.assertNotIn("scrollSettingsToTop", text)

    def test_an_issue_under_the_bar_waits_for_the_part_where_the_element_lies_whole(self):
        """The rule hides nothing only while the test fails for an element that never lay whole below the bar."""
        text = SOURCE.read_text(encoding="utf-8")
        audit = swift_body(r"private static func audit\(\s*_ app: XCUIApplication, named.*?\) throws -> Set<String> \{(.*?)\n    \}\n", text)
        rule = re.search(r"if let bar, [^\n]*\{\n(.*?)\n            \}", audit, re.S)
        assert rule is not None, "an issue under the bar is told apart by where its element is"
        self.assertIn("element.frame.minY < bar.bottom", audit)
        self.assertIn("!bar.frames.contains(element.frame)", audit, "the bar's own buttons are audited as they are")
        self.assertIn("covered.insert(element.label)", rule.group(1), "the element is remembered")
        settings = swift_body(r"func auditSettings\(.*?\) throws \{(.*?)\n    \}\n", text)
        self.assertRegex(settings, r"XCTAssertTrue\(\s*covered\.isSubset\(of: whole\)", "each one lay whole in some part")
        self.assertIn("whole.formUnion(tree.wholeRows(below: bar))", settings)

    def test_each_screen_is_drawn_in_all_four_looks_with_increase_contrast_on(self):
        text = (SOURCE.parents[1] / "AppTests" / "ScreenDrawing.swift").read_text(encoding="utf-8")
        looks = re.findall(r'Look\(name: "([^"]+)", style: \.(\w+), size: \.(\w+)\)', text)
        largest = "accessibilityExtraExtraExtraLarge"
        self.assertEqual(looks, [("light", "light", "large"), ("light, largest text", "light", largest),
                                 ("dark", "dark", "large"), ("dark, largest text", "dark", largest)])
        self.assertEqual(tuple(name for name, _, _ in looks), LOOKS, "the audit's names")
        judge = (SOURCE.parents[1] / "scripts" / "ScreenTests" / "judge.swift").read_text(encoding="utf-8")
        self.assertIn("let looks = 4\n", judge, "a look that was not drawn is missed")
        self.assertIn("for look in 0 1 2 3; do", (SOURCE.parents[1] / "scripts" / "readings.sh").read_text(encoding="utf-8"))

    def test_the_readings_draw_every_screen_the_audit_walks_and_more(self):
        text = (SOURCE.parents[1] / "AppTests" / "Screens.swift").read_text(encoding="utf-8")
        for screen in ('Screen("the first screen")', 'Screen("Settings", isSheet: true)', 'Screen("first-run question \\(index + 1)")'):
            self.assertIn(screen, text)
        self.assertIn("FirstRunQuestion.all.indices.map", text, "each question, however many there are")


def loose_filters(body):
    """The `return true` lines of a filter that name no exact element, or no audit type with it.

    A line is tied to an exact element when it says the element is not enabled and the issue is contrast, or when it
    names the element's label and type and the audit type. Anything else would hide a fault of its whole type."""
    loose = []
    for line in body.splitlines():
        if "return true" not in line:
            continue
        disabled = "auditType == .contrast" in line and "isEnabled == false" in line
        named = all(part in line for part in ("auditType == .", "element?.label ==", "element?.elementType =="))
        if not (disabled or named):
            loose.append(line.strip())
    return loose


XCODE = unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build and test with Xcode")

# Six faults, in a section at the top of Settings. The first three are the plain ones. The gray is a color the app chose,
# written as numbers so it has no higher contrast variant. The label is longer than the row it is fixed to. The button
# has no name for a person who cannot see it. The other three are the ones a weak measurement lets through. The fixed
# size does not grow with the text size. The cut-off text fits at the default size and ends in an ellipsis at the
# largest. The three-to-one text is 0x95 gray on white, which is 3.0 to 1 by WCAG's formula, enough for large text and
# not for this.
PLANTED = """
                Section("Planted") {
                    Text("Planted gray").foregroundStyle(Color(white: 0.7))
                    Text("Planted long label that does not fit in the height it is given, so its last words are cut off")
                        .frame(height: 20)
                    Button {} label: { Color.clear.frame(width: 44, height: 44) }
                        .accessibilityIdentifier("Planted nameless button")
                    Text("Planted fixed size").font(.system(size: 17))
                    Text("Planted text cut by an ellipsis at the largest size").lineLimit(1)
                    Text("Planted three to one").foregroundStyle(Color(white: 149 / 255))
                }"""


class OnTheSimulator(unittest.TestCase):
    @XCODE
    def test_the_audit_finds_nothing_to_fix_on_the_iphone_simulator(self):
        """The first screen, Settings, and each first-run question, on an app with four modules, and every reading."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(
                directory, platforms=["ios"], modules=["first-run", "badges", "mascot", "app-intents"], first_run=FIRST_RUN)
            result = limits.xcode(self, ["make", "audit", "DEVICE=iphone"], app)
            self.assertEqual(result.returncode, 0, result.stdout[-6000:] + result.stderr[-3000:])
            self.assertRegex(result.stdout, r"The audit found nothing to fix on iphone, in \d+ minutes \d+ seconds\.")
            log = (app / "docs" / "quality" / "evidence" / "iphone-audit.log").read_text()
            self.assertNotIn("\nAUDIT ", log)
            for test in ("testEveryScreen", *MEASURED):
                self.assertRegex(log, rf"Test Case '-\[\S*(AccessibilityAuditTests|AuditMeasurementTests) {test}\]' passed", f"{test} ran and passed")
            for line in log.splitlines():
                if line.startswith("DISPROVED "):
                    self.assertRegex(line, r"measured: .*\d", "a disproved finding is printed with its number")

    @XCODE
    def test_six_planted_faults_each_fail_it_by_name_and_three_of_them_are_ones_a_weak_measurement_lets_through(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            about = app / "App" / "AboutView.swift"
            text = about.read_text()
            self.assertIn("                AppSettings()", text)
            about.write_text(text.replace("                AppSettings()", "                AppSettings()" + PLANTED, 1))
            result = limits.xcode(self, ["make", "audit", "DEVICE=iphone"], app)
            self.assertNotEqual(result.returncode, 0, result.stdout[-3000:])
            self.assertNotIn("The audit found nothing to fix", result.stdout)
            found = [line for line in result.stdout.splitlines() if line.startswith("AUDIT ")]  # run_limited joins the errors into stdout
            for kind, name in (("Contrast failed", "Planted gray"), ("Text clipped", "Planted long label"),
                               ("", "Planted nameless button"), ("Dynamic Type", "Planted fixed size"),
                               ("", "Planted text cut by an ellipsis"), ("", "Planted three to one")):
                self.assertTrue(any(kind in line and name in line for line in found), f"{kind or 'an issue'} on {name} is named in\n" + "\n".join(found))


if __name__ == "__main__":
    unittest.main()
