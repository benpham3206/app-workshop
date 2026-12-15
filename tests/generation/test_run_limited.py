"""tooling/run_limited.py: a run shows itself, stops at its limit, and takes its turn with Xcode.

On 2026-12-14 an Xcode job hung for 60 minutes on GitHub twice and printed nothing, because its
output was captured and shown only at the end.
"""

import io
import os
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / "tooling") not in sys.path:
    sys.path.insert(0, str(ROOT / "tooling"))
import run_limited  # noqa: E402

HELPER = ROOT / "tooling" / "run_limited.py"


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    # A process that has ended and waits for its parent to collect it still answers the signal.
    state = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True, timeout=30).stdout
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

    def test_progress_reaches_the_terminal_from_a_test_that_captures_output(self):
        """tooling/run_tests.py holds each test's sys.stderr back until the test ends."""
        code = ("import io, sys\n"
                f"sys.path.insert(0, {str(ROOT / 'tooling')!r})\n"
                "import run_limited\n"
                "sys.stderr = io.StringIO()\n"
                "run_limited.run(['sh', '-c', 'echo compiling; sleep 1'], limit=30, every=0.3)\n")
        shown = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, timeout=60)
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
                cwd=folder, capture_output=True, text=True, timeout=90,
                env={**os.environ, "XCODE_LOCK": str(Path(folder) / "xcode.lock")})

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
            self.assertIn(f"in {folder}", said)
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


if __name__ == "__main__":
    unittest.main()
