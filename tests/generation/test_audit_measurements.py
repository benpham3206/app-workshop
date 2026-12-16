"""The audit's own readings of contrast, growth, and whole text, run on a Mac with no simulator.

`make audit` sets a finding of Apple's audit aside when a measurement disproves it, so a measurement that
reads too kindly hides a real fault. AppUITests/AuditMeasurementTests.swift tries each measurement on pictures
whose answer is known. Mac Catalyst has the same UIKit and Vision calls, so here the two files compile with
`xcrun swiftc` and run in seconds, after every change. `make sync-faults` plants faults in the measurements,
and each must fail this test.

A machine with no Swift compiler skips this with the reason. Catalyst draws every Dynamic Type size at one size,
so the tests in NEED_AN_IPHONE run only on a simulator, where `make audit` runs all of them.
"""

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import limits
from test_sync_core import NO_SWIFT

ROOT = Path(__file__).resolve().parents[2]
TESTS = ROOT / "templates/starters/apple/AppUITests/AuditMeasurementTests.swift"
SOURCES = [TESTS.with_name("AuditMeasurements.swift"), TESTS, ROOT / "tests/audit/main.swift"]
NEED_AN_IPHONE = {
    "testTheTableOfSizesIsTheSystemsOwn",
    "testAStyleDrawnAtTheSizesOfTheTableIsAsTallAsTheSystemDrawsIt",
    "testTheBarForGrowthIsTheSlowestOfAppleStylesReadAsAnElementIs",
    "testTextThatKeepsItsSizeDoesNotGrow",
    "testTextCappedBelowTheAccessibilitySizesDoesNotGrowEnough",
}


def output(*command, limit=limits.TOOL):
    return subprocess.run(command, capture_output=True, text=True, check=False, timeout=limit)


@unittest.skipIf(NO_SWIFT is not None, NO_SWIFT or "")
class OnTheMac(unittest.TestCase):
    def build(self, folder):
        platform = Path(output("xcrun", "--sdk", "macosx", "--show-sdk-platform-path").stdout.strip())
        sdk = output("xcrun", "--sdk", "macosx", "--show-sdk-path").stdout.strip()
        frameworks, libraries = platform / "Developer/Library/Frameworks", platform / "Developer/usr/lib"
        if not (frameworks / "XCTest.framework").is_dir():
            self.skipTest("the Command Line Tools have no XCTest for Mac Catalyst, and Xcode does")
        machine = output("uname", "-m").stdout.strip()
        runner = Path(folder) / "measurements"
        built = output(
            "xcrun", "swiftc", "-swift-version", "6", "-O", "-target", f"{machine}-apple-ios26.0-macabi", "-sdk", sdk,
            "-F", f"{sdk}/System/iOSSupport/System/Library/Frameworks", "-F", str(frameworks), "-I", str(libraries),
            "-L", str(libraries), "-Xlinker", "-rpath", "-Xlinker", str(frameworks), "-Xlinker", "-rpath", "-Xlinker", str(libraries),
            "-framework", "XCTest", *map(str, SOURCES), "-o", str(runner), limit=limits.SUITE)
        if built.returncode != 0:
            why = "The audit's measurements do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)
        return runner

    def test_each_measurement_reads_the_pictures_whose_answer_is_known(self):
        written = re.findall(r"^    func (test\w+)\(", TESTS.read_text(encoding="utf-8"), re.MULTILINE)
        self.assertEqual(NEED_AN_IPHONE - set(written), set(), "a test this file leaves out has another name now")
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder)
        result = output(str(self.build(folder)), *sorted(NEED_AN_IPHONE), limit=limits.SUITE)
        said = [line for line in (result.stdout + result.stderr).splitlines() if ": error: " in line]
        self.assertEqual(re.findall(r"^FAIL (\w+)$", result.stdout, re.MULTILINE), [], "\n".join(said))
        self.assertEqual(set(re.findall(r"^ok (\w+)$", result.stdout, re.MULTILINE)), set(written) - NEED_AN_IPHONE,
                         "a test did not run\n" + result.stderr[-2000:])
        self.assertEqual(result.returncode, 0, result.stderr[-2000:])


if __name__ == "__main__":
    unittest.main()
