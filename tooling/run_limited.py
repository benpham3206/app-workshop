#!/usr/bin/env python3
"""Run a command so that it cannot hang in silence.

    python3 run_limited.py --limit SECONDS [--log FILE] [--xcode] [--every SECONDS] -- COMMAND ...

The command's output goes to the log, or to this process's output when there is no log. Every 30
seconds a line on stderr says how long the run has taken and the last line it printed. At the limit
this prints the last lines, the test that was running, and the process list, stops the command and
every process it started, and exits 124.

--xcode waits for this user's turn with Xcode first. One run holds it at a time, through a lock on
~/.cache/app-workshop/xcode.lock, or on the file XCODE_LOCK names. The system frees the lock when the
holder's process ends, however it ends, and a waiting run never takes it from a live one.
It then ends an app that an earlier run left suspended in the simulator the command names.

The factory's tests import this, and a generated app's scripts/run.sh runs it from tools/.
"""

import argparse
import contextlib
import datetime
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

# Seconds between progress lines, and seconds a stopped command has to end before it is killed.
EVERY = 30
GRACE = 10
# The exit status of a command stopped at its limit.
STOPPED = 124
# The environment variable that names the test a run belongs to, so a run started deeper can name it.
TEST_VARIABLE = "RUNNING_TEST"
TAIL = 40
WIDTH = 240
TEST_LINE = re.compile(r"^\W*Test\b")
# A retry is only for Xcode itself, before any test or compile activity. XCTest and Swift Testing have different logs.
INTERNAL_ERROR = re.compile(r"^\s*\*\* INTERNAL ERROR\b")
TEST_OR_COMPILER = re.compile(
    r"(?:\b(?:error|warning|remark|note):|^\s*(?:Swift(?:Compile|EmitModule|Driver)|Compile\w*|Ld |"
    r"Test (?:Suite|Case|run)|Start Test|Testing started|◇ (?:Suite|Test)|[✔✘] (?:Suite|Test))|"
    r"\bExecuted [1-9]\d* tests?\b)", re.IGNORECASE)
# Programs that do an Xcode run's work outside the command's own processes.
XCODE_PROGRAMS = re.compile(r"xcodebuild|xctest|.*XCTRunner|.*-Runner|testmanagerd|SWBBuildService|swift-frontend|swift-driver|simctl|ibtool|actool")
SIGNALS = tuple(getattr(signal, name) for name in ("SIGINT", "SIGTERM", "SIGHUP") if hasattr(signal, name))


def _say(stream, text):
    try:
        stream.write(text + "\n")
        stream.flush()
    except (OSError, ValueError):
        pass


def _duration(seconds):
    seconds = int(seconds)
    return f"{seconds // 60}m{seconds % 60:02d}s" if seconds >= 60 else f"{seconds}s"


@contextlib.contextmanager
def _signals():
    """Note a request to stop instead of ending at once, so the command's processes are stopped first."""
    received, old = [], {}
    if threading.current_thread() is threading.main_thread():
        for number in SIGNALS:
            if signal.getsignal(number) != signal.SIG_IGN:
                old[number] = signal.signal(number, lambda number, frame: received.append(number))
    try:
        yield received
    finally:
        for number, handler in old.items():
            signal.signal(number, signal.SIG_DFL if handler is None else handler)


# One Xcode run at a time


def lock_path():
    return Path(os.environ.get("XCODE_LOCK") or Path.home() / ".cache" / "app-workshop" / "xcode.lock")


def _holder(path):
    """Who holds the lock, from the note the holder wrote into it."""
    try:
        note = json.loads(path.read_text(encoding="utf-8"))
        test = f" ({note['test']})" if note["test"] else ""
        return (f"process {note['pid']} has held it since {note['since']}, for {note['folder']}{test}, "
                f"running `{note['command']}`")
    except (OSError, ValueError, KeyError, TypeError):
        return "a run that has not yet said who it is holds it"


@contextlib.contextmanager
def xcode_lock(command, *, folder=".", test=None, every: float = EVERY, stream=None, stop=()):
    """Hold this user's turn with Xcode. A run that must wait says whose run it waits for.

    The lock belongs to this process alone: the command does not inherit it. `stop` is a list that
    gains an item when this process is asked to stop, which ends the wait.
    """
    import fcntl  # Xcode runs on a Mac. Windows imports this file for its time limits.

    stream = stream or sys.__stderr__
    path = lock_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    handle = os.open(path, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        started = report_at = time.monotonic()
        waited = False
        while not stop:
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= report_at:
                    _say(stream, f"Waiting for Xcode: {_holder(path)}. Waited {_duration(time.monotonic() - started)}.")
                    report_at = time.monotonic() + every
                    waited = True
                time.sleep(0.2)
        if not stop:
            if waited:
                _say(stream, "Xcode is free. Running.")
            note = {"pid": os.getpid(), "since": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
                    "command": command[:WIDTH // 2], "folder": str(Path(folder).resolve()), "test": test}
            os.ftruncate(handle, 0)
            os.pwrite(handle, json.dumps(note).encode("utf-8"), 0)
        try:
            yield
        finally:
            if not stop:
                os.ftruncate(handle, 0)
    finally:
        os.close(handle)


# Processes


def _processes():
    """{pid: (parent, group, state, time running, command)} for every process, or nothing where ps cannot say."""
    try:
        listed = subprocess.run(["ps", "-A", "-o", "pid=,ppid=,pgid=,stat=,etime=,args="], check=True, capture_output=True,
                                text=True, errors="replace", timeout=30)
    except (OSError, subprocess.SubprocessError):
        return {}
    found = {}
    for line in listed.stdout.splitlines():
        parts = line.split(None, 5)
        if len(parts) == 6 and parts[0].isdigit():
            found[int(parts[0])] = (int(parts[1]), int(parts[2]), parts[3], parts[4], parts[5])
    return found


def _of_run(table, leader):
    """The command's processes: its group, and each descendant, in that group or not."""
    mine = {pid for pid, row in table.items() if row[1] == leader or pid == leader}
    while True:
        more = {pid for pid, row in table.items() if row[0] in mine} - mine
        if not more:
            return mine
        mine |= more


def _process_list(table, mine):
    def row(pid):
        parent, _, _, elapsed, command = table[pid]
        return f"  {pid:>6} {parent:>6} {elapsed:>11}  {command[:WIDTH]}"

    others = sorted(pid for pid, found in table.items()
                    if pid not in mine and XCODE_PROGRAMS.fullmatch(os.path.basename(found[4].split()[0])))
    lines = ["#### The command's processes (process, parent, time running, command):", *map(row, sorted(mine))]
    if others:
        lines += ["#### Other Xcode processes on this Mac:", *map(row, others)]
    return lines


def _end_left_apps(command, stream):
    """End an app an earlier run left suspended in the simulator this run is about to use.

    Xcode launches the app under test suspended. On a busy Mac that launch can time out, and the app
    stays. The simulator will not end it, so the next install of the same app waits for good. `ps` marks
    a process that has a debugger with X, so an app at someone's breakpoint is left alone.
    """
    device = re.search(r"(?:^|[ ,])id=([0-9A-Fa-f-]{36})\b", " ".join(command))
    if not device:
        return
    apps = f"/CoreSimulator/Devices/{device[1]}/data/Containers/Bundle/Application/"
    for pid, (_, _, state, elapsed, running) in _processes().items():
        if state.startswith("T") and "X" not in state and apps in running.split(".app/")[0]:
            _say(stream, f"Ending process {pid}, an app an earlier run left suspended in this simulator for {elapsed}.")
            with contextlib.suppress(OSError):
                os.kill(pid, signal.SIGKILL)


def stop(process, grace=GRACE):
    """Ask the command and every process it started to end, then kill the ones that remain."""
    if os.name == "nt":
        process.kill()
        process.wait()
        return
    leader, seen = process.pid, {}

    def remaining():
        process.poll()
        table = _processes()
        seen.update({pid: table[pid][4] for pid in _of_run(table, leader) if pid in table})
        # A pid can be reused, so it counts only while it still runs the command it was seen with.
        return [pid for pid, command in seen.items()
                if pid in table and table[pid][4] == command and not table[pid][2].startswith("Z")]

    def tell(pids, number):
        with contextlib.suppress(OSError):
            os.killpg(leader, number)
        for pid in pids:
            with contextlib.suppress(OSError):
                os.kill(pid, number)

    tell(remaining(), signal.SIGTERM)
    deadline = time.monotonic() + grace
    while (remaining() or process.poll() is None) and time.monotonic() < deadline:
        time.sleep(0.2)
    tell(remaining(), signal.SIGKILL)
    with contextlib.suppress(subprocess.TimeoutExpired):
        process.wait(timeout=grace)


# The run


class _Output:
    """Each line the command prints, kept, and written to the log or the screen as it arrives."""

    def __init__(self, log, echo):
        self.lines, self.echo, self.lock, self.closed = [], echo, threading.Lock(), False
        self.log = open(log, "w", encoding="utf-8") if log else None

    def add(self, line):
        with self.lock:
            if self.closed:
                return
            self.lines.append(line)
            for target in (self.log, self.echo):
                if target:
                    target.write(line)
                    target.flush()

    def read(self, pipe):
        with pipe:
            for raw in iter(pipe.readline, b""):
                self.add(raw.decode("utf-8", "replace").replace("\r\n", "\n"))

    def last(self):
        """The newest line with words on it. A blank line says nothing about where the run is."""
        with self.lock:
            line = next((found.rstrip() for found in reversed(self.lines) if found.strip()), "")
        return line[:WIDTH] or "nothing yet"

    def close(self):
        with self.lock:
            self.closed = True
            if self.log:
                self.log.close()


def _report(process, command, folder, test, limit, output):
    lines = [f"#### Stopped: still running at its limit of {_duration(limit)}.",
             f"#### Command: {' '.join(command)[:WIDTH * 3]}", f"#### Folder: {folder}"]
    if test:
        lines.append(f"#### Test: {test}")
    test_line = next((line.strip() for line in reversed(output.lines) if TEST_LINE.match(line)), "")
    if test_line:
        lines.append(f"#### Last test line: {test_line[:WIDTH]}")
    lines.append(f"#### The last {TAIL} lines of its output:")
    lines += [line.rstrip()[:WIDTH * 2] for line in output.lines[-TAIL:]] or ["(it printed nothing)"]
    table = _processes()
    lines += _process_list(table, _of_run(table, process.pid) & set(table))
    return "\n".join(lines)


def _watch(command, cwd, env, limit, test, every, grace, stream, output, received):
    """Start the command and follow it until it ends, its limit passes, or a signal asks to stop."""
    process = subprocess.Popen(command, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, start_new_session=True)
    reader = threading.Thread(target=output.read, args=(process.stdout,), daemon=True)
    reader.start()
    started = time.monotonic()
    report_at, counted = started + every, 0
    status = None
    while process.poll() is None:
        now = time.monotonic()
        if received:
            _say(stream, "Stopping the run, as asked.")
            stop(process, grace)
            status = 128 + received[0]
            break
        if now - started >= limit:
            report = _report(process, command, str(Path(cwd or ".").resolve()), test, limit, output)
            stop(process, grace)
            reader.join(2)
            _say(stream, report)
            output.add(report + "\n")
            status = STOPPED
            break
        if now >= report_at:
            count = len(output.lines)
            news = "" if count > counted else f", none new in {_duration(every)}"
            _say(stream, f"== {_duration(now - started)} of {_duration(limit)}: {count} lines{news}. Last: {output.last()}")
            report_at, counted = report_at + every, count
        time.sleep(0.1)
    # A process the command left behind can hold the output open for as long as it lives.
    reader.join(2)
    if status is None:
        status = process.returncode if process.returncode >= 0 else 128 - process.returncode
    return status


def run(command, *, limit, cwd=None, env=None, log=None, xcode=False, test=None, every: float = EVERY,
        grace=GRACE, stream=None, echo=None):
    """Run `command` for at most `limit` seconds. Returns its status, and its output and errors as one stdout.

    `test` names the test the run belongs to. `xcode` waits for this user's turn with Xcode first, and
    the limit starts when the command does. Progress goes to `stream`, which is the real stderr even
    while a test runner holds sys.stderr back.
    """
    command = [str(part) for part in command]
    stream = stream or sys.__stderr__
    env = dict(os.environ if env is None else env)
    test = test or env.get(TEST_VARIABLE)
    if test:
        env[TEST_VARIABLE] = test
    status, output = None, None
    with _signals() as received:
        turn = (xcode_lock(" ".join(command), folder=cwd or ".", test=test, every=every, stream=stream, stop=received)
                if xcode else contextlib.nullcontext())
        with turn:
            if not received:
                if xcode:
                    _end_left_apps(command, stream)
                output = _Output(log, echo)
                try:
                    started = time.monotonic()
                    status = _watch(command, cwd, env, limit, test, every, grace, stream, output, received)
                    remaining = limit - (time.monotonic() - started)
                    if (Path(command[0]).name == "xcodebuild" and status not in (0, STOPPED) and not received and remaining > 0
                            and any(INTERNAL_ERROR.search(line) for line in output.lines)
                            and not any(TEST_OR_COMPILER.search(line) for line in output.lines if not INTERNAL_ERROR.search(line))):
                        if "-resultBundlePath" in command:
                            result = Path(cwd or ".") / command[command.index("-resultBundlePath") + 1]
                            if result.exists():
                                result.rename(result.with_suffix(".first-try.xcresult"))
                        notice = "XCODE RETRY: xcodebuild reported INTERNAL ERROR before tests or compilation. Running it once more."
                        if echo is None:
                            _say(stream, notice)
                        output.add(notice + "\n")
                        status = _watch(command, cwd, env, remaining, test, every, grace, stream, output, received)
                finally:
                    output.close()
    if received:
        # End the way an unhandled signal ends a process, now that the command is stopped.
        os.kill(os.getpid(), received[0])
        status = 128 + received[0]
    elif status is None:
        raise RuntimeError(f"{command[0]} neither ran nor was stopped by a signal, so it has no exit status.")
    return subprocess.CompletedProcess(command, status, "".join(output.lines) if output else "", "")


def main(argv=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("--limit", type=float, required=True, help="seconds the command may run")
    parser.add_argument("--log", help="write the command's output to this file")
    parser.add_argument("--xcode", action="store_true", help="first wait for this user's turn with Xcode")
    parser.add_argument("--every", type=float, default=EVERY, help="seconds between progress lines")
    parser.add_argument("command", nargs=argparse.REMAINDER, help="the command, after --")
    options = parser.parse_args(argv)
    command = options.command[1:] if options.command[:1] == ["--"] else options.command
    if not command:
        parser.error("give a command after --")
    if options.limit <= 0 or options.every <= 0:
        parser.error("--limit and --every are numbers of seconds above zero")
    try:
        return run(command, limit=options.limit, log=options.log, xcode=options.xcode, every=options.every,
                   echo=None if options.log else sys.stdout).returncode
    except OSError as error:
        print(f"Could not run {command[0]}: {error}", file=sys.stderr)
        return 127
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
