"""The sensor reader keeps the rules a person relies on, and the sensor files keep their promises.

A fake source and a small runner (tests/sensors/) compile with `xcrun swiftc` together with the reader
(Shared/Sensors/Sensor.swift), and two things run:

- a stream ends when the switch goes off, the row leaves the screen, or Erase Everything runs,
- nothing asks for permission until the switch goes on.

Without a compiler, three checks on the files themselves still run: the microphone file names nothing
that writes sound, a sensor framework is imported only by a sensor's own file, and each live sensor's
file says its rate, its battery cost, and its permission.

`make sync-faults` plants faults from tests/generation/mutants-swift.json, and each must fail one of
these tests. The faults here are `sensors-stream-outlives-its-switch`, `sensors-asks-at-launch`,
`sensors-row-that-left-keeps-reading`, and `sensors-microphone-names-a-file-writer`.
"""

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
import sys  # noqa: E402

sys.path.insert(0, str(ROOT / "tooling"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import limits  # noqa: E402

STARTER = ROOT / "templates/starters/apple"
SENSORS = STARTER / "Shared/Sensors"
READER = SENSORS / "Sensor.swift"
FAKES = STARTER / "AppTests/SensorFakes.swift"
RUNNER = sorted((ROOT / "tests/sensors").glob("*.swift"))
# The reader, the stores it keeps its switch in, and the file store under them.
CORE = [STARTER / "Shared/Stores.swift", STARTER / "Shared/VersionedFile.swift"]
HOST_IMPORT = re.compile(r"^@testable import \{\{TEST_HOST_NAME\}\}\n\n", re.MULTILINE)
# The flags the app's Xcode project sets, and the condition that a product with a sensor sets.
FLAGS = ["-Onone", "-swift-version", "6", "-default-isolation", "MainActor",
         "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances",
         "-D", "SENSORS"]
LIVE = ["motion", "altitude", "activity", "location", "proximity", "microphone", "hinge"]
FRAMEWORKS = re.compile(r"^\s*(?:@preconcurrency )?import (CoreMotion|CoreLocation|CoreLocationUI|AVFoundation|AVFAudio)\b", re.MULTILINE)
# Anything that can put sound in a file or hand it to another place.
SOUND_WRITERS = re.compile(r"AVAudioFile|AVAssetWriter|AVAudioRecorder|AVCaptureMovieFileOutput|AVCaptureAudioFileOutput"
                           r"|AVAudioConverter|FileHandle|\.write\(|URLSession|Data\(bytes")


def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


class TheFiles(unittest.TestCase):
    """What each file says and imports, with no compiler."""

    def test_the_microphone_file_names_nothing_that_writes_sound(self):
        text = (SENSORS / "microphone.swift").read_text(encoding="utf-8")
        self.assertEqual(sorted(set(match.group(0) for match in SOUND_WRITERS.finditer(text))), [],
                         "The microphone reads a level and keeps nothing, so it must not write sound anywhere.")

    def test_a_sensor_framework_is_imported_only_by_a_sensors_own_file(self):
        for path in sorted(STARTER.rglob("*.swift")):
            relative = path.relative_to(STARTER)
            found = sorted(set(FRAMEWORKS.findall(path.read_text(encoding="utf-8"))))
            if path.parent == SENSORS and path.stem not in {"Sensor", "SensorsSection"}:
                continue
            self.assertEqual(found, [], f"{relative} imports {found}, which only a sensor's own file may.")

    def test_each_live_sensor_says_its_rate_its_battery_cost_and_its_permission(self):
        for sensor in LIVE:
            text = (SENSORS / f"{sensor}.swift").read_text(encoding="utf-8")
            self.assertRegex(text, r"(?m)^/// Rate: ", f"{sensor}: no Rate line.")
            self.assertRegex(text, r"(?mi)^/// .*battery", f"{sensor}: no word on the battery.")
            self.assertRegex(text, r"(?m)^/// Permission: ", f"{sensor}: no Permission line.")


@unittest.skipIf(NO_SWIFT is not None, NO_SWIFT or "")
class TheSwiftCore(unittest.TestCase):
    """The reader, compiled with a fake source, asked what a person relies on."""

    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp())
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.runner = cls.folder / "runner"
        # The runner compiles the reader and the fake in one module, so the fake's import of the app's test host has no module to name,
        # and the workshop's list of sensors is empty.
        reader = cls.folder / READER.name
        reader.write_text(READER.read_text(encoding="utf-8").replace("{{SENSOR_LIST}}", ""), encoding="utf-8")
        fake = cls.folder / FAKES.name
        fake.write_text(HOST_IMPORT.sub("", FAKES.read_text(encoding="utf-8"), count=1), encoding="utf-8")
        sources = [str(path) for path in (reader, *CORE, fake, *RUNNER)]
        built = subprocess.run(["xcrun", "swiftc", *FLAGS, *sources, "-o", str(cls.runner)],
                               capture_output=True, text=True, check=False, timeout=limits.SUITE)
        if built.returncode != 0:
            why = "The sensor reader and its runner do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)

    def run_runner(self, argument):
        result = subprocess.run([str(self.runner), argument], capture_output=True, text=True, check=False, timeout=limits.SUITE)
        lines = result.stdout.splitlines()
        print(result.stdout, file=sys.stderr, end="")
        failed = [line for line in lines if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertEqual(result.returncode, 0, result.stderr)
        return {line[3:] for line in lines if line.startswith("ok ")}

    def test_a_stream_ends_with_the_switch(self):
        passed = self.run_runner("stream")
        self.assertEqual(passed, {"a-stream-ends-with-the-switch", "a-stream-ends-when-the-row-leaves",
                                  "a-stream-ends-when-everything-is-erased"})

    def test_a_permission_waits_for_the_switch(self):
        passed = self.run_runner("permission")
        self.assertEqual(passed, {"nothing-asks-while-the-switch-is-off", "a-saved-switch-does-not-ask-at-launch",
                                  "the-switch-asks-once", "a-no-starts-nothing"})


if __name__ == "__main__":
    unittest.main()
