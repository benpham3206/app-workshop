"""A fault planted in the voice session has to fail one of its scenarios.

The scenarios are Swift, in `templates/starters/apple/AppTests/VoiceScripts.swift`, and the app's tests run them. This file only
compiles them with the session, which has no SwiftUI, no `Entry`, and no shelf, beside the chart's generated phases and a runner
in `tests/voice/`, so that `tests/generation/mutants-swift.json` can plant a fault in the session and see a scenario fail. It
asserts nothing of its own. Its three tests are the three scenarios the faults aim at.

A machine with no Swift compiler skips them with the reason.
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
from generate import statechart  # noqa: E402
from validate import contracts  # noqa: E402

STARTER = ROOT / "templates/starters/apple"
SESSION = [STARTER / "App/VoiceSession.swift", STARTER / "App/VoiceTranscript.swift"]
SCRIPTS = STARTER / "AppTests/VoiceScripts.swift"
RUNNER = sorted((ROOT / "tests/voice").glob("*.swift"))
HOST_IMPORT = re.compile(r"^@testable import \{\{TEST_HOST_NAME\}\}\n\n", re.MULTILINE)
# The flags the app's Xcode project sets, and the condition the module's files wait for.
FLAGS = ["-Onone", "-swift-version", "6", "-default-isolation", "MainActor", "-D", "MODULE_VOICE",
         "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances"]


def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


@unittest.skipIf(NO_SWIFT, NO_SWIFT or "")
class TheVoiceSession(unittest.TestCase):
    """The session, compiled, against each scenario of the scripted device."""

    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp())
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        # The chart's phases are written when an app is generated, so the session compiles with the same file.
        region = next(item for item in contracts.load().statechart["regions"] if item["id"] == "voice")
        phases = cls.folder / "VoicePhase.swift"
        phases.write_text(statechart.swift(region), encoding="utf-8")
        # The scripts and the session compile in one module, so the scripts' import of the app's test host has no module to name.
        scripts = cls.folder / SCRIPTS.name
        scripts.write_text(HOST_IMPORT.sub("", SCRIPTS.read_text(encoding="utf-8"), count=1), encoding="utf-8")
        runner = cls.folder / "voice-runner"
        sources = [str(path) for path in (*SESSION, phases, scripts, *RUNNER)]
        built = subprocess.run(["xcrun", "swiftc", *FLAGS, *sources, "-o", str(runner)],
                               capture_output=True, text=True, check=False, timeout=limits.SUITE)
        if built.returncode != 0:
            why = "The voice session and its scripts do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)
        ran = subprocess.run([str(runner)], capture_output=True, text=True, check=False, timeout=limits.SUITE)
        cls.lines = {}
        for line in ran.stdout.splitlines():
            match = re.match(r"(ok|FAIL) (\w+)(?:: (.*))?$", line)
            if match:
                cls.lines[match.group(2)] = (match.group(1), match.group(3) or "")

    def passes(self, name):
        self.assertIn(name, self.lines, f"The runner did not run {name}.")
        verdict, why = self.lines[name]
        self.assertEqual(verdict, "ok", f"{name}: {why}")

    def test_an_interruption_pauses_and_says_why(self):
        self.passes("anInterruptionPausesAndSaysWhy")

    def test_words_that_arrive_after_done_are_kept_with_their_own_recording(self):
        self.passes("wordsThatArriveAfterDoneAreKeptWithTheirOwnRecording")

    def test_a_full_device_keeps_what_was_recorded(self):
        self.passes("aFullDeviceKeepsWhatWasRecorded")


if __name__ == "__main__":
    unittest.main()
