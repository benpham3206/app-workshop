"""Stand-ins for `xcrun` and `xcodebuild`, for tests of what runs an app on a real iPhone, iPad, or Apple Watch.

No test here reaches a device. The stand-in `xcrun` answers `devicectl list devices` from a recording, writes down every
call, and fails every call it was not told about, so a `simctl` call, or any command nobody expected, shows up as a failure.

The recording is tests/generation/fixtures/devicectl-list-devices.json: the shape of `xcrun devicectl list devices
--json-output` from Xcode 27.3 (devicectl 699.4, jsonVersion 6), read 2026-12-15 on a Mac with an iPad connected by cable, an
iPhone and an Apple Watch paired and on the network, and simulators. It was built from an allowlist of keys, and every
name, identifier, serial number, and address in it is invented. The deprecated hardwareProperties, deviceProperties, and
connectionProperties keys are left out on purpose: a script that read them would fail on the recording.
"""

import copy
import json
import os
import stat
from pathlib import Path

FIXTURE = Path(__file__).resolve().parent / "fixtures" / "devicectl-list-devices.json"
IPAD = "00008132-000000000000AAA1"
IPHONE = "00008150-000000000000AAA2"
WATCH = "00008310-000000000000AAA3"
DELETE = object()

XCRUN = """#!/bin/sh
echo "xcrun $*" >> "$STAND_IN/calls"
case "$1 $2 $3" in
  "devicectl list devices")
    while [ $# -gt 0 ]; do [ "$1" != --json-output ] || out="$2"; shift; done
    cp "$STAND_IN/devices.json" "$out"
    exit 0 ;;
  "devicectl device install"|"devicectl device process")
    step=install; [ "$3" != process ] || step=launch
    cat "$STAND_IN/$step.out" 2>/dev/null
    exit "$(cat "$STAND_IN/$step.status" 2>/dev/null || echo 0)" ;;
esac
echo "The stand-in xcrun has no answer for: $*" >&2
exit 97
"""

# Writes down its arguments, makes the app where Xcode would, and says what the test told it to.
XCODEBUILD = """#!/bin/sh
[ "$1" != -version ] || exit 0
echo "xcodebuild $*" >> "$STAND_IN/calls"
[ ! -f "$STAND_IN/products" ] || while read -r product; do mkdir -p ".build/Build/Products/$product"; done < "$STAND_IN/products"
cat "$STAND_IN/xcodebuild.out" 2>/dev/null
exit "$(cat "$STAND_IN/xcodebuild.status" 2>/dev/null || echo 0)"
"""


def recording():
    return json.loads(FIXTURE.read_text(encoding="utf-8"))


def edited(document, udid, path, value=DELETE):
    """A copy of the document with `value` at `path` under properties of the device with this udid, or the key removed."""
    document = copy.deepcopy(document)
    for entry in document["result"]["devices"]:
        if entry["properties"]["hardware"]["udid"] == udid:
            target = entry["properties"]
            for key in path[:-1]:
                target = target.setdefault(key, {})
            if value is DELETE:
                target.pop(path[-1], None)
            else:
                target[path[-1]] = value
    return document


def copied(document, udid, new_udid, name):
    """The document with one more device, a copy of the one with this udid."""
    document = copy.deepcopy(document)
    for entry in list(document["result"]["devices"]):
        if entry["properties"]["hardware"]["udid"] == udid:
            more = copy.deepcopy(entry)
            more["identifier"] = new_udid + "-core"
            more["properties"]["hardware"]["udid"] = new_udid
            more["properties"]["state"]["name"] = name
            document["result"]["devices"].append(more)
    return document


def stand_ins(folder, document=None, products=()):
    """Make `folder/bin` hold the stand-ins and `folder/stand-in` the files they read and write. Returns the environment to run
    a command with, and the file of calls. `products` are the folders of .build/Build/Products that a build leaves an app in."""
    folder = Path(folder)
    commands, state = folder / "bin", folder / "stand-in"
    commands.mkdir(parents=True, exist_ok=True)
    state.mkdir(parents=True, exist_ok=True)
    (state / "devices.json").write_text(json.dumps(recording() if document is None else document), encoding="utf-8")
    (state / "products").write_text("".join(f"{product}\n" for product in products), encoding="utf-8")
    for name, body in (("xcrun", XCRUN), ("xcodebuild", XCODEBUILD)):
        (commands / name).write_text(body, encoding="utf-8")
        (commands / name).chmod(stat.S_IRWXU)
    environment = {key: value for key, value in os.environ.items()
                   if key not in ("DEVICE_ID", "SIMULATOR_ID", "XCODE_LIMIT", "ON", "DEVELOPMENT_TEAM", "REGISTER_DEVICE")}
    environment.update(PATH=f"{commands}{os.pathsep}{os.environ['PATH']}", STAND_IN=str(state), XCODE_LOCK=str(folder / "xcode.lock"),
                       TMPDIR=str(folder))
    return environment, state / "calls"


def calls(path):
    return path.read_text(encoding="utf-8").splitlines() if path.exists() else []
