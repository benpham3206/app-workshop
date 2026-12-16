"""tooling/run_limited.py: a run shows itself, stops at its limit, and takes its turn with Xcode.

On 2026-12-14 an Xcode job hung for 60 minutes on GitHub twice and printed nothing, because its
output was captured and shown only at the end.
"""

import hashlib
import io
import json
import os
import re
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / "tooling") not in sys.path:
    sys.path.insert(0, str(ROOT / "tooling"))
import limits  # noqa: E402
import run_limited  # noqa: E402
from test_perf import TOOL, generate  # noqa: E402

HELPER = ROOT / "tooling" / "run_limited.py"


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    # A process that has ended and waits for its parent to collect it still answers the signal.
    # ps exits 1 and prints nothing when the process ended since the signal, which answers "not alive".
    state = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], check=False, capture_output=True, text=True, timeout=30).stdout
    return bool(state.strip()) and not state.strip().startswith("Z")


def waited(condition, seconds=20):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if condition():
            return True
        time.sleep(0.05)
    return False


def recorded(path):
    """The process id a script wrote into `path`."""
    waited(lambda: path.is_file() and path.read_text().strip())
    return int(path.read_text())


@unittest.skipIf(os.name == "nt", "the stand-ins are POSIX shell scripts")
class Limit(unittest.TestCase):
    def test_a_run_past_its_limit_stops_and_says_what_was_running(self):
        with tempfile.TemporaryDirectory() as directory:
            sleeper = Path(directory) / "sleeper.pid"
            started = time.monotonic()
            result = run_limited.run(
                ["sh", "-c", "echo Test case one started; sleep 30 & echo $! > sleeper.pid; wait"],
                cwd=directory, limit=1, grace=2, test="test_x.Case.test_hangs", stream=io.StringIO())
            self.assertEqual(result.returncode, run_limited.STOPPED, result.stdout)
            self.assertNotEqual(result.returncode, 0)
            self.assertLess(time.monotonic() - started, 17)
            for text in ("still running at its limit of 1s", "Test case one started", "test_x.Case.test_hangs",
                         "Last test line: Test case one started", "sleep 30"):
                self.assertIn(text, result.stdout)
            self.assertTrue(waited(lambda: not alive(recorded(sleeper)), 10), "the run left a process behind")

    def test_a_process_that_ignores_the_polite_signal_is_still_stopped(self):
        with tempfile.TemporaryDirectory() as directory:
            shell = Path(directory) / "shell.pid"
            result = run_limited.run(["sh", "-c", "trap '' TERM; echo $$ > shell.pid; while :; do sleep 1; done"],
                                     cwd=directory, limit=1, grace=1, stream=io.StringIO())
            self.assertEqual(result.returncode, run_limited.STOPPED, result.stdout)
            self.assertTrue(waited(lambda: not alive(recorded(shell)), 10), "the run left a process behind")

    def test_a_run_ends_when_its_command_ends_even_if_a_child_still_holds_the_output(self):
        with tempfile.TemporaryDirectory() as directory:
            sleeper = Path(directory) / "sleeper.pid"
            started = time.monotonic()
            result = run_limited.run(["sh", "-c", "sleep 30 & echo $! > sleeper.pid; echo done"],
                                     cwd=directory, limit=60, stream=io.StringIO())
            try:
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertIn("done", result.stdout)
                self.assertLess(time.monotonic() - started, 15)
            finally:
                os.kill(recorded(sleeper), signal.SIGKILL)

    def test_a_run_reports_its_progress_while_it_goes(self):
        self.assertEqual(run_limited.EVERY, 30, "a long run prints at least one line each 30 seconds")
        shown = io.StringIO()
        result = run_limited.run(["sh", "-c", "echo compiling; sleep 2"], limit=30, every=0.5, stream=shown)
        self.assertEqual(result.returncode, 0, result.stdout)
        progress = [line for line in shown.getvalue().splitlines() if "Last: compiling" in line]
        self.assertGreaterEqual(len(progress), 2, shown.getvalue())

    def test_a_progress_line_shows_the_last_line_that_has_words(self):
        """xcodebuild puts blank lines between its steps, and one was often the newest at 30 seconds."""
        shown = io.StringIO()
        run_limited.run(["sh", "-c", "echo compiling; echo; echo '   '; sleep 2"], limit=30, every=0.5, stream=shown)
        self.assertIn("Last: compiling", shown.getvalue())

    def test_progress_reaches_the_terminal_from_a_test_that_captures_output(self):
        """tooling/run_tests.py holds each test's sys.stderr back until the test ends."""
        code = ("import io, sys\n"
                f"sys.path.insert(0, {str(ROOT / 'tooling')!r})\n"
                "import run_limited\n"
                "sys.stderr = io.StringIO()\n"
                "run_limited.run(['sh', '-c', 'echo compiling; sleep 1'], limit=30, every=0.3)\n")
        shown = subprocess.run([sys.executable, "-c", code], check=False, capture_output=True, text=True, timeout=60)
        self.assertEqual(shown.returncode, 0, shown.stderr)
        self.assertIn("Last: compiling", shown.stderr)

    def test_the_status_the_output_the_log_and_the_test_name_come_through(self):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "run.log"
            result = run_limited.run(["sh", "-c", 'echo "$RUNNING_TEST"; echo two >&2; exit 3'],
                                     limit=30, log=log, test="test_x.Case.test_named", stream=io.StringIO())
            self.assertEqual(result.returncode, 3)
            self.assertEqual(result.stdout.splitlines(), ["test_x.Case.test_named", "two"])
            self.assertEqual(log.read_text(), result.stdout)


@unittest.skipIf(os.name == "nt", "one Xcode run at a time needs a Mac, and the stand-ins are POSIX shell scripts")
class OneXcodeRun(unittest.TestCase):
    def command(self, folder, script, results, name):
        """Run `script` through the helper's command line, holding the Xcode lock, in a thread."""
        def go():
            results[name] = subprocess.run(
                [sys.executable, str(HELPER), "--xcode", "--limit", "60", "--every", "0.5", "--", "sh", "-c", script],
                check=False, cwd=folder, capture_output=True, text=True, timeout=90,
                # These tests can run inside a test that has a name of its own, and the helper would repeat it.
                env={**os.environ, "XCODE_LOCK": str(Path(folder) / "xcode.lock"), run_limited.TEST_VARIABLE: ""})

        thread = threading.Thread(target=go, daemon=True)
        thread.start()
        return thread

    def test_a_second_run_waits_says_whose_run_it_waits_for_and_then_runs(self):
        with tempfile.TemporaryDirectory() as directory:
            folder, results = Path(directory).resolve(), {}
            first = self.command(folder, "echo $PPID > holder.pid; while [ ! -e release ]; do sleep 0.1; done; echo first >> order",
                                 results, "first")
            holder = recorded(folder / "holder.pid")
            second = self.command(folder, "echo second >> order", results, "second")
            time.sleep(1.5)
            self.assertFalse((folder / "order").exists(), "the second run did not wait for the first")
            self.assertTrue(second.is_alive())
            (folder / "release").touch()
            first.join(30)
            second.join(30)
            self.assertEqual((folder / "order").read_text().split(), ["first", "second"])
            said = results["second"].stderr
            self.assertEqual(results["second"].returncode, 0, said)
            self.assertIn("Waiting for Xcode", said)
            self.assertIn(f"process {holder}", said)
            self.assertRegex(said, rf"for {re.escape(str(folder))}, running `sh -c ")
            self.assertRegex(said, r"since \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}")
            self.assertGreaterEqual(said.count("Waiting for Xcode"), 2, "a long wait keeps saying it is waiting")

    def test_a_run_that_is_killed_leaves_xcode_free(self):
        with tempfile.TemporaryDirectory() as directory:
            folder, results = Path(directory).resolve(), {}
            first = self.command(folder, "echo $$ > shell.pid; echo $PPID > holder.pid; exec sleep 30", results, "first")
            holder, child = recorded(folder / "holder.pid"), recorded(folder / "shell.pid")
            try:
                os.kill(holder, signal.SIGKILL)
                second = self.command(folder, "touch ran", results, "second")
                second.join(10)
                self.assertTrue((folder / "ran").exists(), "a dead run still held Xcode")
            finally:
                os.kill(child, signal.SIGKILL)
                first.join(30)

    def test_a_run_that_is_asked_to_stop_stops_its_command(self):
        with tempfile.TemporaryDirectory() as directory:
            folder, results = Path(directory).resolve(), {}
            run = self.command(folder, "echo $$ > shell.pid; echo $PPID > holder.pid; exec sleep 30", results, "run")
            holder, child = recorded(folder / "holder.pid"), recorded(folder / "shell.pid")
            os.kill(holder, signal.SIGTERM)
            run.join(20)
            self.assertFalse(run.is_alive())
            self.assertEqual(results["run"].returncode, -signal.SIGTERM, results["run"].stderr)
            self.assertTrue(waited(lambda: not alive(child), 10), "the command outlived the run")


@unittest.skipIf(os.name == "nt", "the stand-ins are POSIX shell scripts")
class LeftoverApps(unittest.TestCase):
    """On 2026-12-14 an Xcode run on a busy Mac left its app suspended, and the next install waited for good."""

    MINE, OTHER = "00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-000000000002"

    def app(self, device, *, stopped):
        """A process that `ps` lists the way it lists an app in a simulator."""
        path = f"/x/CoreSimulator/Devices/{device}/data/Containers/Bundle/Application/1/My App.app/MyApp"
        started = subprocess.run(["bash", "-c", f'(exec -a "{path}" sleep 60) >/dev/null 2>&1 & echo $!'],
                                 check=True, capture_output=True, text=True, timeout=limits.TOOL)
        pid = int(started.stdout)
        self.addCleanup(lambda: alive(pid) and os.kill(pid, signal.SIGKILL))
        self.assertTrue(waited(lambda: path in run_limited._processes().get(pid, [""])[-1]))
        if stopped:
            os.kill(pid, signal.SIGSTOP)
            self.assertTrue(waited(lambda: run_limited._processes()[pid][2].startswith("T")))
        return pid

    def run_on(self, destination, **options):
        said = io.StringIO()
        with tempfile.TemporaryDirectory() as directory:
            with patch.dict(os.environ, {"XCODE_LOCK": str(Path(directory) / "xcode.lock")}):
                result = run_limited.run(["true", "-destination", destination], limit=20, stream=said, **options)
        self.assertEqual(result.returncode, 0)
        return said.getvalue()

    def test_an_xcode_run_ends_the_suspended_app_an_earlier_run_left_in_its_simulator(self):
        left = self.app(self.MINE, stopped=True)
        running, elsewhere = self.app(self.MINE, stopped=False), self.app(self.OTHER, stopped=True)
        said = self.run_on(f"id={self.MINE}", xcode=True)
        self.assertTrue(waited(lambda: not alive(left)), "the suspended app is still there")
        self.assertIn(f"process {left}", said)
        self.assertTrue(alive(running), "an app that runs was ended")
        self.assertTrue(alive(elsewhere), "an app in another simulator was ended")

    def test_an_app_under_a_debugger_and_a_run_without_xcode_end_nothing(self):
        left = self.app(self.MINE, stopped=True)
        self.run_on(f"id={self.MINE}")
        self.run_on("platform=macOS", xcode=True)
        listed = run_limited._processes()
        parent, group, _, elapsed, command = listed[left]
        # ps marks a process under a debugger with X, as one is at a breakpoint in Xcode.
        with patch.object(run_limited, "_processes", lambda: {left: (parent, group, "TXs", elapsed, command)}):
            self.run_on(f"id={self.MINE}", xcode=True)
        self.assertTrue(alive(left))


def fake_xcodebuild(folder, body):
    """An environment whose xcodebuild runs `body`, with an Xcode lock of its own."""
    commands = Path(folder) / "bin"
    commands.mkdir()
    tool = commands / "xcodebuild"
    tool.write_text('#!/bin/sh\n[ "$1" = -version ] && exit 0\n' + body)
    tool.chmod(0o755)
    environment = {**os.environ, "PATH": f"{commands}{os.pathsep}{os.environ['PATH']}",
                   "XCODE_LOCK": str(Path(folder) / "xcode.lock")}
    for name in ("DEVICE_ID", "SIMULATOR_ID", "XCODE_LIMIT"):
        environment.pop(name, None)
    return environment


@unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX sh")
class TheAppsRunner(unittest.TestCase):
    def test_a_hung_run_stops_at_its_limit_and_says_what_was_running(self):
        started = "Test case 'FirstTaskTests/aResultBecomesTheNewestEntry()' started"
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["macos"], modules=[])
            environment = fake_xcodebuild(directory, f'echo "{started}"\nexec sleep 600\n')
            result = run_limited.run(["make", "test", "DEVICE=mac"], cwd=app, env={**environment, "XCODE_LIMIT": "2"},
                                     limit=40, grace=2, test=self.id(), stream=io.StringIO())
            self.assertNotEqual(result.returncode, 0, result.stdout)
            for text in ("still running at its limit of 2s", started, "#### Test: " + self.id(), "sleep 600"):
                self.assertIn(text, result.stdout)
            self.assertEqual(result.stdout.count("still running at its limit"), 1, result.stdout)
            self.assertIn(started, (app / "docs" / "quality" / "evidence" / "mac-test.log").read_text())

    def test_suites_skipped_on_a_locked_screen_are_named_and_the_run_did_not_pass(self):
        """A locked Mac cannot open the app's protected files. Those tests once failed there, as if the app were broken."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["macos"], modules=[])
            swift = (app / "AppTests" / "ScreenLock.swift").read_text(encoding="utf-8")
            reason = re.search(r'disabled\(if: ScreenLock\.closesFiles, ("[^"]+")\)', swift)
            if reason is None:
                self.fail("AppTests/ScreenLock.swift has no reason that this test can read")
            environment = fake_xcodebuild(directory, f"cat <<'LOG'\n> Suite StoresTests skipped: {reason[1]}\n> Suite BadgesTests passed.\nLOG\n")
            done = subprocess.run(["make", "test", "DEVICE=mac"], check=False, cwd=app, env=environment, capture_output=True, text=True, timeout=limits.TOOL)
        self.assertNotEqual(done.returncode, 0, done.stdout)
        self.assertIn("NOT RUN on mac, because the screen is locked", done.stderr)
        self.assertIn("\n  StoresTests\n", done.stderr)
        self.assertNotIn("BadgesTests", done.stderr)
        self.assertNotIn("Tests passed", done.stdout)

    def test_a_test_run_that_ran_no_test_is_not_a_pass_though_xcodebuild_exits_zero(self):
        """xcodebuild exits 0 for a selection that matched nothing, and neither `make test` nor the native Mac tests of
        `make ci` may say that the tests passed."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["macos"], modules=[])
            logs = (("** TEST SUCCEEDED **\n", False), ("\t Executed 0 tests, with 0 failures (0 unexpected)\n", False),
                    ("\t Executed 3 tests, with 0 failures (0 unexpected)\n", True),
                    ("Test run with 5 tests in 2 suites passed after 0.1 seconds.\n", True),
                    ("\t Executed 0 tests, with 0 failures\nTest run with 2 tests in 1 suite passed\n", True))
            for command, said in (("test", "Tests passed on mac"), ("ci", "macOS tests passed")):
                for number, (log, ran) in enumerate(logs):
                    with self.subTest(command=command, log=log):
                        folder = Path(directory) / command / str(number)
                        folder.mkdir(parents=True)
                        environment = fake_xcodebuild(folder, f"cat <<'LOG'\n{log}LOG\n")
                        arguments = ["make", command, "DEVICE=mac"] if command == "test" else ["make", "ci-test"]
                        done = subprocess.run(arguments, check=False, cwd=app, env=environment,
                                              capture_output=True, text=True, timeout=limits.TOOL)
                        if ran:
                            self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
                            self.assertIn(said, done.stdout)
                        else:
                            self.assertNotEqual(done.returncode, 0, done.stdout)
                            self.assertIn("ran no test, so nothing was tested", done.stderr)
                            self.assertNotIn(said, done.stdout)

    def test_each_xcode_run_waits_for_its_turn(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["macos"], modules=[])
            ran = Path(directory) / "ran"
            environment = fake_xcodebuild(directory, f"touch '{ran}'\n")
            for action in ("test", "perf", "ci"):
                with self.subTest(action):
                    ran.unlink(missing_ok=True)
                    results = []

                    def go(action=action, results=results):
                        results.append(subprocess.run(["sh", "scripts/run.sh", action], check=False, cwd=app, env=environment,
                                                      capture_output=True, text=True, timeout=60))

                    with patch.dict(os.environ, {"XCODE_LOCK": environment["XCODE_LOCK"]}), \
                            run_limited.xcode_lock("another run", stream=io.StringIO()):
                        thread = threading.Thread(target=go, daemon=True)
                        thread.start()
                        time.sleep(1.5)
                        self.assertFalse(ran.exists(), "xcodebuild started while another run held Xcode")
                    thread.join(60)
                    self.assertTrue(ran.exists(), results[0].stdout + results[0].stderr)
                    self.assertIn("Waiting for Xcode", results[0].stderr)
                    self.assertIn("another run", results[0].stderr)

    def test_a_simulator_boots_only_on_its_turn_and_says_when_it_did_not_start(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            environment = fake_xcodebuild(directory, "exit 0\n")
            booted = Path(directory) / "booted"
            xcrun = Path(environment["PATH"].split(os.pathsep)[0]) / "xcrun"
            xcrun.write_text(f"#!/bin/sh\n[ \"$2\" != bootstatus ] || {{ touch '{booted}'; echo 'Data Migration Failed'; exit 4; }}\n")
            xcrun.chmod(0o755)
            environment["SIMULATOR_ID"] = "11111111-1111-1111-1111-111111111111"
            results = []

            def go():
                results.append(subprocess.run(["sh", "scripts/run.sh", "test"], check=False, cwd=app, env=environment,
                                              capture_output=True, text=True, timeout=60))

            with patch.dict(os.environ, {"XCODE_LOCK": environment["XCODE_LOCK"]}), \
                    run_limited.xcode_lock("another run", stream=io.StringIO()):
                thread = threading.Thread(target=go, daemon=True)
                thread.start()
                time.sleep(1.5)
                self.assertFalse(booted.exists(), "a simulator booted while another run held Xcode")
            thread.join(60)
            self.assertTrue(booted.exists(), results[0].stdout + results[0].stderr)
            self.assertEqual(results[0].returncode, 1)
            self.assertIn("did not start. Full log: .build/simulator-boot.log", results[0].stderr)
            self.assertIn("Data Migration Failed", (app / ".build" / "simulator-boot.log").read_text())

    def test_a_failed_run_still_shows_the_end_of_its_log(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["macos"], modules=[])
            environment = fake_xcodebuild(directory, "echo 'error: the build broke'\nexit 65\n")
            result = subprocess.run(["sh", "scripts/run.sh", "test"], check=False, cwd=app, env=environment, capture_output=True,
                                    text=True, timeout=60)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("error: the build broke", result.stderr)
            self.assertIn("Failed; full log: docs/quality/evidence/mac-test.log", result.stderr)

    def test_an_older_app_gains_the_runner_through_update_with_no_conflict(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            manifest_path = app / ".apple-scaffold.json"
            manifest = json.loads(manifest_path.read_text())
            (app / "tools" / "run_limited.py").unlink()
            manifest["files"].pop("tools/run_limited.py")
            older = "#!/bin/sh\nxcodebuild test\n"
            (app / "scripts" / "run.sh").write_text(older)
            manifest["files"]["scripts/run.sh"] = hashlib.sha256(older.encode()).hexdigest()
            manifest_path.write_text(json.dumps(manifest))
            applied = subprocess.run([sys.executable, str(TOOL), "update", "--project", str(app), "--apply"], check=False, cwd=ROOT,
                                     capture_output=True, text=True, timeout=120)
            self.assertEqual(applied.returncode, 0, applied.stderr)
            self.assertIn("0 conflict(s)", applied.stdout)
            self.assertIn("add       tools/run_limited.py", applied.stdout)
            self.assertIn("tools/run_limited.py", (app / "scripts" / "run.sh").read_text())
            self.assertEqual((app / "tools" / "run_limited.py").read_bytes(), HELPER.read_bytes())


if __name__ == "__main__":
    unittest.main()
