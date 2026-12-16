"""The three rules that keep a person's drawing, compiled on their own and held to their cases.

`App/DrawingRules.swift` and a runner (tests/pencil/) compile with `xcrun swiftc`, and each test runs one group of rules.
`tests/generation/mutants-swift.json` breaks one rule of the file at a time and each break has to fail one of these tests.
`AppTests/PencilTests.swift` checks the same promises through the files a drawing is written to.
"""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
import limits  # noqa: E402

RULES = ROOT / "templates/starters/apple/App/DrawingRules.swift"
RUNNER = ROOT / "tests/pencil/main.swift"
# The flags the app's Xcode project sets, and the module's own.
FLAGS = ["-Onone", "-swift-version", "6", "-default-isolation", "MainActor", "-enable-upcoming-feature",
         "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances", "-D", "MODULE_PENCIL"]


def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


@unittest.skipIf(NO_SWIFT, NO_SWIFT)
class TheDrawingRules(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp())
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.runner = cls.folder / "runner"
        built = subprocess.run(["xcrun", "swiftc", *FLAGS, str(RULES), str(RUNNER), "-o", str(cls.runner)],
                               capture_output=True, text=True, check=False, timeout=limits.SUITE)
        if built.returncode != 0:
            why = "The drawing rules and their runner do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)

    def run_group(self, name):
        done = subprocess.run([str(self.runner), name], capture_output=True, text=True, check=False, timeout=limits.SUITE)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_a_newer_drawing_opens_to_look_at(self):
        self.run_group("a-newer-drawing-opens-to-look-at")

    def test_leaving_the_screen_writes_at_once(self):
        self.run_group("leaving-the-screen-writes-at-once")

    def test_a_drawing_nobody_drew_on_is_not_kept(self):
        self.run_group("a-drawing-nobody-drew-on-is-not-kept")


if __name__ == "__main__":
    unittest.main()
