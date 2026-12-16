"""The rules of the photos and scans modules that need no screen, compiled with the files the app is built from.

tests/photos_scans/main.swift holds seven checks, each for a way a person would lose a picture, a video, or their
privacy, or be locked out. This test builds it and runs them. The three faults in tests/generation/mutants-swift.json
each have to fail it. A machine with no Swift compiler skips it with the reason.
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

APP = ROOT / "templates/starters/apple/App"
RUNNER = ROOT / "tests/photos_scans/main.swift"
# The rules, with no screen in them. The screens are compiled by the app's own build.
RULES = [APP / name for name in ("AttachmentIntake.swift", "AttachmentCamera.swift", "PhotoLocation.swift", "ScanPDF.swift")]
# The flags the app's Xcode project sets, and the modules these files belong to.
FLAGS = ["-Onone", "-swift-version", "6", "-default-isolation", "MainActor",
         "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances",
         "-D", "MODULE_ATTACHMENTS", "-D", "MODULE_PHOTOS", "-D", "MODULE_SCANS"]
CHECKS = 7


def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


@unittest.skipIf(NO_SWIFT, NO_SWIFT or "")
class ThePhotosAndScansRules(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp())
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.runner = cls.folder / "runner"
        built = subprocess.run(["xcrun", "swiftc", *FLAGS, *map(str, RULES), str(RUNNER), "-o", str(cls.runner)],
                               capture_output=True, text=True, check=False, timeout=limits.SUITE)
        if built.returncode != 0:
            why = "The rules of photos and scans and their runner do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)

    def test_every_check_passes(self):
        result = subprocess.run([str(self.runner)], capture_output=True, text=True, check=False, timeout=limits.SUITE,
                                env={**os.environ, "TMPDIR": str(self.folder)})
        print(result.stdout, file=sys.stderr, end="")
        failed = [line for line in result.stdout.splitlines() if line.startswith("FAIL ")]
        passed = [line for line in result.stdout.splitlines() if line.startswith("ok ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertEqual(len(passed), CHECKS, "A check did not run.\n" + result.stdout + result.stderr)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
