"""The purchase rules of the commerce module, and what the module adds to a generated app.

`App/Entitlement.swift` holds the rules and needs only Foundation. Here it compiles with `xcrun swiftc` beside a runner
(tests/purchases/main.swift) that gives it purchases, a trust, and a moment, and checks the access that follows. A machine with
no Swift compiler skips those tests with the reason. `make sync-faults` plants each fault in tests/generation/mutants-swift.json
whose id starts with `purchases-`, and each must fail the runner here.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import limits

ROOT = Path(__file__).resolve().parents[2]
STARTER = ROOT / "templates/starters/apple"
RULES = STARTER / "App/Entitlement.swift"
RUNNER = sorted((ROOT / "tests/purchases").glob("*.swift"))
# The flags the app's Xcode project sets, and the condition that turns the rules on.
FLAGS = ["-Onone", "-swift-version", "6", "-default-isolation", "MainActor", "-enable-upcoming-feature",
         "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances",
         "-D", "MODULE_COMMERCE_STOREKIT2"]
# A runner that lists fewer checks than this has lost some of them.
LEAST_CHECKS = 40


def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


@unittest.skipIf(NO_SWIFT is not None, NO_SWIFT or "")
class TheRules(unittest.TestCase):
    """The rules, compiled, against each case the runner holds."""

    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp())
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.runner = cls.folder / "purchases-runner"
        built = subprocess.run(["xcrun", "swiftc", *FLAGS, str(RULES), *map(str, RUNNER), "-o", str(cls.runner)],
                               capture_output=True, text=True, check=False, timeout=limits.SUITE)
        if built.returncode != 0:
            why = "The purchase rules and their runner do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)

    def test_every_rule_holds(self):
        result = subprocess.run([str(self.runner)], capture_output=True, text=True, check=False, timeout=limits.SUITE)
        lines = result.stdout.splitlines()
        failed = [line for line in lines if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertGreaterEqual(len([line for line in lines if line.startswith("ok ")]), LEAST_CHECKS)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
