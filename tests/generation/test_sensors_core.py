"""The sensor reader stops with its switch and waits for the person before it asks.

`xcrun swiftc` compiles the reader (Shared/Sensors/Sensor.swift), a fake source, and a runner (tests/sensors/), and the
runner calls the same checks `SensorsTests` runs in the app, from AppTests/SensorFakes.swift. They exist here so that
`make sync-faults` can plant a fault in the reader and see one fail in seconds, without building the app. The faults are
`sensors-stream-outlives-its-switch`, `sensors-row-that-left-keeps-reading`, and `sensors-asks-at-launch`, in
tests/generation/mutants-swift.json.

A machine with no Swift compiler skips the test with the reason.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import limits  # noqa: E402

STARTER = ROOT / "templates/starters/apple"
READER = STARTER / "Shared/Sensors/Sensor.swift"
FAKES = STARTER / "AppTests/SensorFakes.swift"
RUNNER = sorted((ROOT / "tests/sensors").glob("*.swift"))
# The reader, the stores it keeps its switch in, and the file store under them.
CORE = [STARTER / "Shared/Stores.swift", STARTER / "Shared/VersionedFile.swift"]
HOST_IMPORT = re.compile(r"^@testable import \{\{TEST_HOST_NAME\}\}\n\n", re.MULTILINE)
# The flags the app's Xcode project sets, and the condition that a product with a sensor sets.
FLAGS = ["-Onone", "-swift-version", "6", "-default-isolation", "MainActor",
         "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances",
         "-D", "SENSORS"]


def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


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

    def test_a_sensor_stops_with_its_switch_and_nothing_asks_before_it(self):
        result = subprocess.run([str(self.runner)], capture_output=True, text=True, check=False, timeout=limits.SUITE)
        print(result.stdout, file=sys.stderr, end="")
        lines = result.stdout.splitlines()
        failed = [line for line in lines if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len([line for line in lines if line.startswith("ok ")]), 5, "A check did not run.")


if __name__ == "__main__":
    unittest.main()
