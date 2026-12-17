#!/usr/bin/env python3
"""List the iPhones, iPads, and Apple Watches this Mac can reach, and pick the one `make run ON=device` uses.

    scripts/devices.py list                       what this Mac can reach, and whether each is ready
    scripts/devices.py pick [--kind K] [--id ID]  print "id<TAB>kind<TAB>name" of the device to run on, or say why not
    scripts/devices.py team                       print the signing team a device build uses

KIND is iphone, ipad, or watch. The list comes from `xcrun devicectl list devices --json-output`, read on
Xcode 27.3 (devicectl 699.4, jsonVersion 6) on 2026-12-15. A simulator in that list is left out.

`team` looks for DEVELOPMENT_TEAM in the environment, then in Local.xcconfig, which git must ignore so that
no team id is ever committed, then in the Xcode project. It prints the id, or nothing when the project holds its own.
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

KINDS = {"iPhone": "iphone", "iPad": "ipad", "appleWatch": "watch"}
NAMES = {"iphone": "iPhone", "ipad": "iPad", "watch": "Apple Watch"}
LINKS = {"wired": "cable", "localNetwork": "network", "cloud": "internet"}
# bootState values that say the device is not running, from the enumeration in Xcode 27.3's CoreDevice.framework.
NOT_RUNNING = ("shutdown", "shuttingDown", "recoveryOS", "paused", "panic")
JSON_VERSION = 6
LOCAL_SETTINGS = "Local.xcconfig"
PROJECT = "App.xcodeproj/project.pbxproj"
# Apple's glossary says a Team ID is a 10-character string (developer.apple.com/help/glossary/team-id/, read
# 2026-12-15). Letters and digits are all a build setting needs.
TEAM_ID = re.compile(r"^[A-Za-z0-9]{10}$")
TEAM_LINE = re.compile(r"^[ \t]*DEVELOPMENT_TEAM[ \t]*=[ \t]*(.*?)[ \t]*(?://.*)?$", re.MULTILINE)
TEAM_IN_PROJECT = re.compile(r'DEVELOPMENT_TEAM\s*=\s*"?[A-Za-z0-9]{10}"?\s*;')
# Xcode writes the team into the project when a person picks one under Signing & Capabilities. git tracks the project.
IN_PROJECT = "the Xcode project"
MOVE_OUT = (f"{PROJECT} holds a team, and git tracks that file, so its id is committed. To keep it out of the repository, "
            f"set Team to None under Signing & Capabilities in Xcode, and set DEVELOPMENT_TEAM in your shell or in {LOCAL_SETTINGS}.")
# Longer than devicectl's own timeout, so that devicectl is the one that gives up.
LIMIT = 60


class Stop(Exception):
    """Something the person has to fix. The message is one line that says what to do."""

    def __init__(self, message, code=1):
        super().__init__(message)
        self.code = code


@dataclass(frozen=True)
class Device:
    id: str
    core: str
    kind: str
    name: str
    os: str
    link: str
    problem: str


def xcrun_list():
    """The parsed JSON of `devicectl list devices`."""
    with tempfile.TemporaryDirectory() as folder:
        out = Path(folder) / "devices.json"
        try:
            done = subprocess.run(["xcrun", "devicectl", "list", "devices", "--timeout", "30", "--json-output", str(out)],
                                  check=False, capture_output=True, text=True, timeout=LIMIT)
        except (OSError, subprocess.TimeoutExpired) as error:
            raise Stop(f"Could not ask devicectl for the devices ({error}). Run `xcrun devicectl list devices` yourself to see why.") from error
        try:
            return json.loads(out.read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            last = (done.stderr.strip() or done.stdout.strip()).splitlines()[-1:] or ["no output"]
            raise Stop(f"devicectl wrote no list of devices: {last[0]}") from error


def reached(document):
    """One Device for each iPhone, iPad, and Watch in devicectl's JSON that is not a simulator.

    A field that devicectl leaves out is unknown, not bad: the paired Watch in the recording has no fidelity,
    software, or Developer Mode status, and a Watch on the network but not connected is still available."""
    version = document.get("info", {}).get("jsonVersion")
    found = []
    for entry in document.get("result", {}).get("devices", []):
        properties = entry.get("properties")
        if properties is None:
            raise Stop(f"devicectl's list has a shape that scripts/devices.py does not read (jsonVersion {version}, and it reads {JSON_VERSION}). "
                       "Update it from `xcrun devicectl list devices --json-output`.")
        hardware, connection, state = (properties.get(name, {}) for name in ("hardware", "connection", "state"))
        kind = KINDS.get(hardware.get("productFamily", ""))
        if kind is None or hardware.get("fidelity") in ("simulated", "virtual") or entry.get("visibilityClass") == "simulators":
            continue
        name = state.get("name") or hardware.get("marketingName") or NAMES[kind]
        found.append(Device(
            id=hardware.get("udid") or entry.get("identifier", ""), core=entry.get("identifier", ""), kind=kind, name=name,
            os=properties.get("software", {}).get("osVersionNumber", {}).get("stringValue", ""),
            link=LINKS.get(connection.get("transportType", ""), "unknown"), problem=problem(name, connection, state)))
    return found


def problem(name, connection, state):
    """What keeps a device from taking an app now, in a sentence that says what to do. Empty when nothing does.

    Only `unavailable` means unreachable: a device that is paired but not connected is `available (paired)` in
    devicectl's table, and devicectl connects to it when asked. Not confirmed: the JSON of a device that is unpaired
    or has Developer Mode off, and a locked screen, which the list does not hold. None of it was in the recording, so
    each branch here follows the enumerations in Xcode 27.3's CoreDevice.framework and was not seen on a device."""
    pairing = connection.get("pairingState")
    if pairing in ("unpaired", "pairingInProgress"):
        return f"{name} does not trust this Mac yet. Connect it with a cable, unlock it, and tap Trust on it."
    if pairing == "unsupported":
        return f"{name} cannot be paired with this Mac."
    if connection.get("state") == "unavailable":
        return f"{name} is not reachable. Connect it with a cable or put it on this Mac's network, and unlock it."
    status = state.get("developerModeStatus")
    if status == "disabled" or (isinstance(status, dict) and "disabled" in status):
        return f"Developer Mode is off on {name}. Turn it on in Settings > Privacy & Security > Developer Mode, then restart it and confirm."
    if state.get("bootState") in NOT_RUNNING:
        return f"{name} is not running ({state['bootState']}). Start it and unlock it."
    return ""


def table(devices):
    rows = [("Name", "Kind", "OS", "Connected", "Ready", "ID")]
    rows += [(device.name, NAMES[device.kind], device.os or "-", device.link, "no" if device.problem else "yes", device.id) for device in devices]
    widths = [max(len(row[column]) for row in rows) for column in range(5)]
    lines = ["  ".join(cell.ljust(widths[column]) for column, cell in enumerate(row[:5])) + "  " + row[5] for row in rows]
    return lines + [device.problem for device in devices if device.problem]


def check_request(kind, wanted):
    """Refuse what no list could answer, before devicectl is asked."""
    if kind and kind not in NAMES:
        raise Stop("The Mac runs the app itself, so ON=device and DEVICE_ID do not apply to it." if kind == "mac"
                   else f"{kind} is not a device that devicectl can run an app on.", 2)
    if not kind and not wanted:
        raise Stop("Name the device: DEVICE=iphone, ipad, or watch, or set DEVICE_ID. `make devices` lists what this Mac can reach.", 2)


def pick(devices, kind="", wanted=""):
    """The one device to run on, or a Stop that says what to do."""
    if wanted:
        match = [device for device in devices if wanted in (device.id, device.core)]
        if not match:
            raise Stop(f"DEVICE_ID {wanted} is not an iPhone, iPad, or Apple Watch that this Mac can reach. `make devices` lists them.")
        if kind and match[0].kind != kind:
            raise Stop(f"DEVICE_ID {wanted} is {match[0].name}, an {NAMES[match[0].kind]}, and DEVICE is {kind}. Drop one of them.", 2)
        if match[0].problem:
            raise Stop(match[0].problem)
        return match[0]
    ofkind = [device for device in devices if device.kind == kind]
    if not ofkind:
        raise Stop(f"No {NAMES[kind]} is known to this Mac. Connect it with a cable, unlock it, and tap Trust. `make devices` lists what is reachable.")
    ready = [device for device in ofkind if not device.problem]
    if len(ready) == 1:
        return ready[0]
    if not ready:
        raise Stop(" ".join(device.problem for device in ofkind))
    names = ", ".join(f"{device.name} ({device.id})" for device in ready)
    raise Stop(f"More than one {NAMES[kind]} is ready: {names}. Run again with DEVICE_ID=<one of these ids>.")


def checked(value, where):
    if not TEAM_ID.match(value):
        raise Stop(f"{where} is not a Team ID, which is 10 letters and digits. Fix it, or unset it.")
    return value


def signing_team(environment=None, folder="."):
    """(team id, where it came from). The id is empty when the project holds its own team. Raises Stop when none can be used."""
    environment = os.environ if environment is None else environment
    root = Path(folder)
    given = environment.get("DEVELOPMENT_TEAM", "").strip()
    if given:
        return checked(given, "DEVELOPMENT_TEAM in the environment"), "the environment"
    local = root / LOCAL_SETTINGS
    if local.is_file():
        # Without this, a team id in a file that git tracks goes into a public repository. `git check-ignore -q`
        # exits 1 for a path that is not ignored, and for one that is tracked, and 128 outside a repository, where
        # nothing can be committed.
        try:
            status = subprocess.run(["git", "check-ignore", "-q", LOCAL_SETTINGS], check=False, cwd=root, capture_output=True, timeout=LIMIT).returncode
        except OSError:
            status = 128
        if status == 1:
            raise Stop(f"{LOCAL_SETTINGS} is not ignored by git, so its team id would be committed. Add {LOCAL_SETTINGS} to .gitignore "
                       f"(and run `git rm --cached {LOCAL_SETTINGS}` if it is tracked), or set DEVELOPMENT_TEAM in your shell instead.")
        lines = TEAM_LINE.findall(local.read_text(encoding="utf-8"))
        if lines:
            return checked(lines[-1], f"DEVELOPMENT_TEAM in {LOCAL_SETTINGS}"), LOCAL_SETTINGS
    project = root / PROJECT
    if project.is_file() and TEAM_IN_PROJECT.search(project.read_text(encoding="utf-8", errors="replace")):
        return "", IN_PROJECT
    raise Stop(f"No signing team. Add your Apple ID in Xcode > Settings > Accounts, then put DEVELOPMENT_TEAM = <your Team ID> in {LOCAL_SETTINGS} "
               "(git ignores it) or export DEVELOPMENT_TEAM. Team ID: developer.apple.com/account under Membership details; "
               "docs/TROUBLESHOOTING.md covers a free account.")


def main(argv):
    parser = argparse.ArgumentParser(description=(__doc__ or "Devices").splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("list", help="what this Mac can reach")
    chooser = commands.add_parser("pick", help="the device to run on")
    chooser.add_argument("--kind", default="")
    chooser.add_argument("--id", default="")
    commands.add_parser("team", help="the signing team")
    arguments = parser.parse_args(argv)
    try:
        if arguments.command == "team":
            team, where = signing_team()
            if where == IN_PROJECT:
                print(MOVE_OUT, file=sys.stderr)
            print(team)
            return 0
        if arguments.command == "pick":
            check_request(arguments.kind, arguments.id)
        devices = reached(xcrun_list())
        if arguments.command == "pick":
            chosen = pick(devices, arguments.kind, arguments.id)
            print(f"{chosen.id}\t{chosen.kind}\t{chosen.name}")
            return 0
        print("\n".join(table(devices)) if devices else "No iPhone, iPad, or Apple Watch is known to this Mac. "
              "Connect one with a cable, unlock it, and tap Trust.")
        try:
            where = signing_team()[1]
            print(f"Signing team: set in {where}." + (f" {MOVE_OUT}" if where == IN_PROJECT else ""))
        except Stop as stop:
            print(f"Signing team: {stop}")
        return 0
    except Stop as stop:
        print(str(stop), file=sys.stderr)
        return stop.code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
