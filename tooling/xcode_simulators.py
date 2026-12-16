"""The iPhone simulators that the Xcode checks own.

    python3 tooling/xcode_simulators.py prepare    make the simulators ready, or say which ones are
    python3 tooling/xcode_simulators.py stop       shut them down
    python3 tooling/xcode_simulators.py delete     delete them

The checks change a simulator's appearance and its Increase Contrast, so they use simulators of their own, such as "App
Workshop checks 1, iPhone 18 Pro, iOS 27.2 (24B8117)". Each run finds them by that name and uses them again. No run
deletes one: a new runtime gets new ones, and `delete` is for you to ask for. They never touch a simulator that you use,
unless XCODE_SIMULATORS names it.

A name proves nothing about who made a simulator, and the name of the next one can be typed by anyone. So the tool keeps a
registry of the identifiers of the simulators it made, and it erases, shuts down and deletes only those. One that has the
name and is not in the registry is an error that says what to do, and is left as it is. That includes one that an earlier
version of this tool made, because that version kept no registry.

The first boot of a new simulator does a minute of work or more, and 200 seconds of it on GitHub's runner. So
SIMULATOR_DATA can name a file that holds the data of a simulator after it has had time to settle. `prepare` unpacks it
into a new simulator, and writes it when it is missing or was made for another runtime.
"""

import argparse
import contextlib
import json
import os
import re
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import NamedTuple

PREFIX = "App Workshop checks"
DEVICES = Path.home() / "Library" / "Developer" / "CoreSimulator" / "Devices"
# A boot that has not ended by then is stuck. The first one on a new GitHub runner took 200 seconds in one run on 2026-12-15,
# and more than 300 in another that day.
BOOT = 480
ASK_AGAIN = 45
CALL = 60
SETTLE = 600
CPU_SAMPLE = 20

# Services turned off with the simulator's own launchctl.
#
# `dasd` schedules background work, and it asks com.apple.coreduetd.context about the battery, a service the iOS 27.2
# simulator does not have. Each question took from 2 to 42 seconds to fail on 2026-12-15. SpringBoard waits for its turn
# in that queue before it answers about notifications, so for minutes after each boot an app that removes its
# notifications waits on its main thread. With dasd off, the same tests passed 10 seconds after a boot.
#
# A longer list is faster and not safe. With 58 more services off, a boot used 61 seconds of processor time in place of
# 155, and then some launches of an app never ended. Without `sleepd`, SpringBoard asks for it forever.
OFF = ("com.apple.dasd",)
# Keep Library/Caches so each restored simulator can reuse what its services wrote. Leave out downloaded assets and
# the sockets and PID files of the boot that ended.
NOT_PACKED = ("private/var/MobileAsset", "private/var/run", "var/run")
# Where a simulator says which services were turned off in it, beside its data, so that `simctl erase` removes it.
MARK = "app-workshop-checks.json"
# The identifiers of the simulators this tool made, in the cache of this user, where the records of the checks are.
REGISTRY = Path.home() / ".cache" / "app-workshop" / "xcode-simulators.json"
_one_at_a_time = threading.Lock()


class Kind(NamedTuple):
    """A device type on a runtime."""
    type: str
    name: str
    runtime: str
    system: str

    def __str__(self):
        return f"{self.name} on {self.system}"


def simctl(*arguments, limit=CALL, check=True):
    result = subprocess.run(["xcrun", "simctl", *arguments], check=False, capture_output=True, text=True, timeout=limit)
    if check and result.returncode:
        raise RuntimeError(f"simctl {' '.join(arguments[:2])} failed: {result.stderr.strip()[-600:]}")
    return result.stdout


def listed():
    return json.loads(simctl("list", "-j"))


def _system(runtime):
    return f"{runtime['name']} ({runtime['buildversion']})"


def newest(found):
    """The newest Pro iPhone on the newest iOS runtime that serves every iPhone. A runtime made for one device, such as
    iOS-27-2-iPhone19-4, ends with its name."""
    runtimes = []
    for runtime in found["runtimes"]:
        version = re.fullmatch(r"com\.apple\.CoreSimulator\.SimRuntime\.iOS-(\d+)-(\d+)", runtime["identifier"])
        if version and runtime.get("isAvailable"):
            runtimes.append(((int(version[1]), int(version[2])), runtime))
    if not runtimes:
        raise RuntimeError("There is no iOS simulator runtime. Add one in Xcode > Settings > Components.")
    runtime = max(runtimes, key=lambda item: item[0])[1]
    phones = [(int(name[1]), kind) for kind in runtime["supportedDeviceTypes"]
              for name in [re.fullmatch(r"iPhone (\d+) Pro", kind["name"])] if name]
    if not phones:
        raise RuntimeError(f"{runtime['name']} has no Pro iPhone to simulate.")
    phone = max(phones, key=lambda item: item[0])[1]
    return Kind(phone["identifier"], phone["name"], runtime["identifier"], _system(runtime))


def chosen(found, identifiers):
    """The one kind that the simulators named in XCODE_SIMULATORS have."""
    twice = sorted({identifier for identifier in identifiers if identifiers.count(identifier) > 1})
    if twice:
        raise RuntimeError(f"XCODE_SIMULATORS names {', '.join(twice)} more than once, and two checks would then share one simulator. Name each simulator once.")
    systems = {runtime["identifier"]: _system(runtime) for runtime in found["runtimes"]}
    kinds = {device["udid"]: Kind(device["deviceTypeIdentifier"], device["deviceTypeIdentifier"].split(".")[-1].replace("-", " "), runtime, systems[runtime])
             for runtime, devices in found["devices"].items() if runtime in systems for device in devices}
    missing = [identifier for identifier in identifiers if identifier not in kinds]
    if missing:
        raise RuntimeError(f"XCODE_SIMULATORS names {', '.join(missing)}, and no available simulator has that identifier.")
    both = {kinds[identifier] for identifier in identifiers}
    if len(both) != 1:
        raise RuntimeError(f"XCODE_SIMULATORS names simulators of different kinds, so a pass could not say what it ran on: {', '.join(map(str, both))}")
    return both.pop()


def named(found, kind=None):
    """[(name, identifier)] of the simulators that have a name like those of the checks, of one kind or of every kind. That
    says nothing about who made them: see `claim`."""
    return sorted((device["name"], device["udid"]) for runtime, devices in found["devices"].items() for device in devices
                  if re.match(re.escape(PREFIX) + r" \d+, ", device["name"])
                  and (kind is None or (runtime, device.get("deviceTypeIdentifier")) == (kind.runtime, kind.type)))


def name_of(number, kind):
    return f"{PREFIX} {number}, {kind.name}, {kind.system}"


def _mark():
    """How a simulator was set up. Raise the number when _set_up does something else, and each one is set up again."""
    return {"version": 1, "off": sorted(OFF)}


def registered():
    """{identifier: name} of the simulators this tool made."""
    try:
        return {str(identifier): str(name) for identifier, name in json.loads(REGISTRY.read_text(encoding="utf-8"))["simulators"].items()}
    except (OSError, ValueError, KeyError, AttributeError):
        return {}


def _change_registry(change):
    """Write the registry again with `change(simulators)` applied. Two threads, or two runs, do not lose each other's entries."""
    with _one_at_a_time:
        REGISTRY.parent.mkdir(parents=True, exist_ok=True)
        with open(REGISTRY.with_suffix(".lock"), "a", encoding="utf-8") as lock:
            with contextlib.suppress(ImportError):
                import fcntl  # Xcode runs on a Mac. Another system imports this file only to test it.
                fcntl.flock(lock, fcntl.LOCK_EX)
            simulators = registered()
            change(simulators)
            part = REGISTRY.with_suffix(".part")
            part.write_text(json.dumps({"version": 1, "simulators": simulators}, indent=2, sort_keys=True) + "\n", encoding="utf-8")
            os.replace(part, REGISTRY)


def register(identifier, name):
    _change_registry(lambda simulators: simulators.__setitem__(identifier, name))


def forget(identifier):
    _change_registry(lambda simulators: simulators.pop(identifier, None))


def require(identifier, action):
    """Stop unless this tool made the simulator. Everything that erases, shuts down or deletes one asks first."""
    if identifier not in registered():
        raise RuntimeError(f"This tool did not make the simulator {identifier}, so it will not {action} {identifier}.")


def claim(name, identifiers):
    """The simulator to use among `identifiers`, which have `name`: the one this tool made. None when no simulator has the
    name. When some do and this tool made none, an error that says what to do, and nothing is changed: a name that someone
    else typed, or a marker that a copy brought along, is not a reason to erase what that simulator holds."""
    if not identifiers:
        return None
    known = registered()
    chosen = next((identifier for identifier in identifiers if identifier in known), None)
    if chosen:
        return chosen
    which = " and ".join(identifiers)
    example = identifiers[0]
    raise RuntimeError(
        f'A simulator named "{name}" is on this Mac ({which}), and this tool did not make it, so it was left as it is and no check ran on it. '
        f'If it is yours, rename it with `xcrun simctl rename {example} "a name of your own"`. '
        f'If it is a leftover, delete it with `xcrun simctl delete {example}`. Then run this again, and it makes one of its own.')


def _is_ready(identifier):
    try:
        return json.loads((DEVICES / identifier / "data" / MARK).read_text(encoding="utf-8")) == _mark()
    except (OSError, ValueError):
        return False


def put_back(identifier):
    """Put back the appearance and the Increase Contrast that an audit left on a simulator when it was killed.

    The audit of a generated app (templates/starters/apple/scripts/run.sh) writes both down before it changes them, in a
    file for each simulator in the user's cache, which a clean of the run's folder does not remove, and removes the file when it
    has put them back. A file that is still there says the audit never did, and any use of the simulator comes after it."""
    saved = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "simulator-ui-state" / identifier
    try:
        written = dict(line.split("=", 1) for line in saved.read_text(encoding="utf-8").splitlines() if "=" in line)
    except OSError:
        return
    for setting, allowed in (("appearance", ("light", "dark")), ("increase_contrast", ("enabled", "disabled"))):
        if written.get(setting) in allowed:
            try:
                simctl("ui", identifier, setting, written[setting])
            except RuntimeError as error:
                raise RuntimeError(f"The simulator {identifier} still has what a stopped audit set, and did not take {setting} {written[setting]} back. "
                                   f"{saved} keeps what it was, and the next use tries again.") from error
    saved.unlink(missing_ok=True)


def note_boot(identifier, event):
    path = os.environ.get("SIMULATOR_BOOT_LOG")
    if path:
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        with open(path, "a", encoding="utf-8") as log:
            print(f"{now} Simulator {identifier} {event}.", file=log)


def boot(identifier):
    """Boot a simulator, or wait until one that is booting is ready, and put back what a killed audit left on it.

    On 2026-12-15 two of three calls of `bootstatus` never ended though their simulators ran, and the next call answered
    at once. So one call waits for a while, and then another one asks."""
    deadline = time.monotonic() + BOOT
    note_boot(identifier, "waiting for bootstatus")
    while True:
        try:
            simctl("bootstatus", identifier, "-b", limit=ASK_AGAIN)
            note_boot(identifier, "ready according to bootstatus")
            put_back(identifier)
            return
        except subprocess.TimeoutExpired:
            if time.monotonic() > deadline:
                raise RuntimeError(f"The simulator {identifier} was not ready in {BOOT} seconds.") from None


def restart(identifier):
    require(identifier, "shut down")
    simctl("shutdown", identifier, check=False)
    boot(identifier)


def _unpack(archive, identifier, kind):
    """Give a new simulator the data in `archive`. Says why when it cannot."""
    if not archive.is_file():
        return f"{archive.name} is not there"
    made_for = subprocess.run(["tar", "-xOf", str(archive), "./kind.txt"], check=False, capture_output=True, text=True, timeout=CALL)
    if made_for.returncode or made_for.stdout.strip() != f"{kind} {json.dumps(_mark())}":
        return f"{archive.name} holds data for {made_for.stdout.strip()[:80] or 'nothing this can read'}"
    result = subprocess.run(["tar", "-xf", str(archive), "-C", str(DEVICES / identifier)], check=False, capture_output=True, text=True, timeout=CALL * 3)
    return "" if result.returncode == 0 else f"{archive.name} was not unpacked: {result.stderr.strip()[-300:]}"


def _pack(archive, identifier, kind):
    folder = DEVICES / identifier
    (folder / "kind.txt").write_text(f"{kind} {json.dumps(_mark())}\n", encoding="utf-8")
    part = archive.with_suffix(".part")
    # The fastest gzip. A tar with zstd needs a program that a Mac does not come with.
    subprocess.run(["tar", "--options", "gzip:compression-level=1", "-z", *(f"--exclude=./data/{path}" for path in NOT_PACKED), "-cf", str(part), "-C", str(folder), "./kind.txt", "./data"],
                   check=True, timeout=CALL * 5)
    part.replace(archive)


def _settle(say):
    """Wait for three quiet CPU samples on the runner before shutting down its fresh simulator."""
    started = time.monotonic()
    deadline = started + SETTLE
    quiet = 0
    while (remaining := deadline - time.monotonic()) > 0:
        time.sleep(min(CPU_SAMPLE, remaining))
        try:
            said = subprocess.run(["ps", "-axo", "pcpu=,comm="], capture_output=True, text=True, check=True, timeout=CALL).stdout
        except subprocess.TimeoutExpired:
            # `ps` took more than five seconds on three of four Macs on 2026-12-16. A Mac that cannot answer is busy.
            quiet = 0
            continue
        samples = [float(line.split(maxsplit=1)[0]) for line in said.splitlines() if ".simruntime/" in line]
        cpu = sum(samples)
        quiet = quiet + 1 if samples and cpu < 50 else 0
        say(f"Simulator runtime CPU after {time.monotonic() - started:.0f} s: {cpu:.0f}% across {len(samples)} processes.")
        if quiet == 3:
            say("The simulator stayed below half a CPU for three samples.")
            return
    say(f"The simulator did not settle within {SETTLE} s. Keeping the data it has written so far.")


def _set_up(name, identifier, kind, archive, say):
    """A simulator as new, that has booted once, with the services in OFF turned off, and is shut down. `identifier` is one
    of this name that was set up in another way, or None."""
    if identifier:
        require(identifier, "erase")
        simctl("shutdown", identifier, check=False)
        simctl("erase", identifier)
    else:
        identifier = simctl("create", name, kind.type, kind.runtime).strip()
        register(identifier, name)
    missing = _unpack(archive, identifier, kind) if archive else ""
    if archive and not missing:
        say(f"{name}: took its data from {archive.name}.")
        return identifier
    say(f"{name}: as new. Its first boot takes a minute or more." + (f" {missing}." if missing else ""))
    try:
        boot(identifier)
        for service in OFF:
            simctl("spawn", identifier, "launchctl", "disable", f"user/foreground/{service}")
        if archive:
            _settle(say)
    except (OSError, RuntimeError, subprocess.SubprocessError):
        with contextlib.suppress(OSError, subprocess.SubprocessError):
            simctl("shutdown", identifier, check=False)
        raise
    simctl("shutdown", identifier)
    (DEVICES / identifier / "data" / MARK).write_text(json.dumps(_mark()) + "\n", encoding="utf-8")
    if archive:
        _pack(archive, identifier, kind)
        say(f"{name}: packed its data into {archive.name}, {archive.stat().st_size // 1_000_000} MB.")
    return identifier


def prepare(count, found, kind, say=print):
    """The identifiers of `count` simulators that the checks own, each ready to boot."""
    archive = Path(os.environ["SIMULATOR_DATA"]) if os.environ.get("SIMULATOR_DATA") else None
    existing = named(found, kind)

    def ready(number):
        name = name_of(number, kind)
        identifier = claim(name, [identifier for other, identifier in existing if other == name])
        return identifier if identifier and _is_ready(identifier) else _set_up(name, identifier, kind, archive, say)
    if archive:
        # There is one path to write. Later devices can use the archive the first new device wrote.
        return [ready(number) for number in range(1, count + 1)]
    with ThreadPoolExecutor(max_workers=count) as pool:
        return list(pool.map(ready, range(1, count + 1)))


def how_many():
    """One simulator for each 16 GB of memory, and three at most. Each is about 200 processes. On a Mac with 36 GB and 14
    cores three lanes were faster, and in three of five runs a check failed because its app did not start in time."""
    return max(1, min(3, os.sysconf("SC_PHYS_PAGES") * os.sysconf("SC_PAGE_SIZE") // (16 << 30)))


def main(argv=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    parser.add_argument("action", choices=("prepare", "stop", "delete"))
    parser.add_argument("--count", type=int, choices=(1, 2, 3), help="how many simulators to prepare")
    parser.add_argument("--no-boot", action="store_true", help="leave the prepared simulators shut down until the checks run")
    options = parser.parse_args(argv)
    action = options.action
    started = time.monotonic()
    try:
        found = listed()
        if action in ("stop", "delete"):
            for name, identifier in named(found):
                if identifier not in registered():
                    print(f"Left {name} ({identifier}) as it is: this tool did not make it. If it is a leftover, delete it with `xcrun simctl delete {identifier}`.")
                    continue
                require(identifier, action)
                simctl("shutdown", identifier, check=False)
                if action == "delete":
                    simctl("delete", identifier)
                    forget(identifier)
                print(f"{'Deleted' if action == 'delete' else 'Shut down'} {name}.")
            return 0
        kind = newest(found)
        ready = prepare(options.count or how_many(), found, kind)
        if not options.no_boot:
            for identifier in ready:
                simctl("boot", identifier, check=False)
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"The simulators are not ready: {error}", file=sys.stderr)
        return 1
    print(f"{len(ready)} ready, {kind}, in {time.monotonic() - started:.0f} seconds.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
