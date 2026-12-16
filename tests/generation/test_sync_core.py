"""The Swift sync core keeps the rules core/specs/Sync.tla and SyncAccounts.tla state.

core/cases/sync.json holds the cases. The site's core will run the same file. Here the Swift core, a
fake server that follows the model's server, and a runner (tests/sync/) compile with `xcrun swiftc`, and
then three things run:

- every case, one line each,
- thousands of random histories over two and three devices, which check the model's checks by name after
  each step and print the seed and a shortened history when one fails,
- the checks of the store, which need no model.

A machine with no Swift compiler skips the compiled tests with the reason. `make sync-faults` plants
each fault in tests/generation/mutants-swift.json in the core, and each must fail one of these tests.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import limits  # noqa: E402
from test_specs import SPECS  # noqa: E402

CASES = ROOT / "core/cases/sync.json"
FAULTS = ROOT / "tests/generation/mutants-swift.json"
SYNC = ROOT / "templates/starters/apple/Shared/Sync"
# The core and its file store. The fake and the runner come after them.
FAKE = ROOT / "templates/starters/apple/AppTests/SyncFakeServer.swift"
HOST_IMPORT = re.compile(r"^@testable import \{\{TEST_HOST_NAME\}\}\n\n", re.MULTILINE)
CORE = [ROOT / "templates/starters/apple/Shared/VersionedFile.swift", *sorted(SYNC.glob("*.swift"))]
RUNNER = sorted((ROOT / "tests/sync").glob("*.swift"))
# The flags the app's Xcode project sets, and the condition the module's files wait for.
FLAGS = ["-Onone", "-D", "MODULE_SYNC_CLOUDKIT", "-swift-version", "6", "-default-isolation", "MainActor",
         "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances"]
SEEDS = int(os.environ.get("APP_WORKSHOP_SYNC_SEEDS") or 1500)
PROCESSES = 4
MODELS = {"Sync": SPECS / "Sync.cfg", "SyncAccounts": SPECS / "SyncAccounts.cfg"}
def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


def load_cases():
    return json.loads(CASES.read_text(encoding="utf-8"))


@unittest.skipIf(NO_SWIFT is not None, NO_SWIFT or "")
class TheSwiftCore(unittest.TestCase):
    """The core, compiled, against the file of cases, the random histories, and the store checks."""

    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp())
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.runner = cls.folder / "runner"
        # The runner compiles the core and the fake in one module, so the fake's import of the app's test host has no module to name.
        fake = cls.folder / FAKE.name
        fake.write_text(HOST_IMPORT.sub("", FAKE.read_text(encoding="utf-8"), count=1), encoding="utf-8")
        sources = [str(path) for path in (*CORE, fake, *RUNNER)]
        built = subprocess.run(["xcrun", "swiftc", *FLAGS, *sources, "-o", str(cls.runner)],
                               capture_output=True, text=True, check=False, timeout=limits.SUITE)
        if built.returncode != 0:
            why = "The sync core and its runner do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)

    def run_runner(self, *arguments):
        return subprocess.run([str(self.runner), *arguments], capture_output=True, text=True, check=False, timeout=limits.SUITE)

    def test_every_case_passes(self):
        result = self.run_runner("cases", str(CASES), str(self.folder / "cases"))
        print(result.stdout, file=sys.stderr, end="")
        wanted = {case["id"] for case in load_cases()["cases"]}
        passed = {line[3:] for line in result.stdout.splitlines() if line.startswith("ok ")}
        failed = [line for line in result.stdout.splitlines() if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertEqual(wanted - passed, set(), "A case did not run.")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_the_store_keeps_its_rules(self):
        result = self.run_runner("units", str(self.folder / "units"))
        print(result.stdout, file=sys.stderr, end="")
        failed = [line for line in result.stdout.splitlines() if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_random_histories_keep_the_model_s_checks_after_each_step(self):
        each = -(-SEEDS // PROCESSES)
        ranges = [(1 + index * each, min(each, SEEDS - index * each)) for index in range(PROCESSES) if index * each < SEEDS]

        def one(first_count):
            first, count = first_count
            return self.run_runner("random", str(self.folder / f"random-{first}"), str(first), str(count))

        with ThreadPoolExecutor(max_workers=PROCESSES) as pool:
            results = list(pool.map(one, ranges, timeout=limits.SUITE))
        failed = [line for result in results for line in result.stdout.splitlines() if not line.startswith("random:")]
        total = [line for result in results for line in result.stdout.splitlines() if line.startswith("random:")]
        print(f"random: {SEEDS} seeds in {len(ranges)} processes, {2 * SEEDS} histories", file=sys.stderr)
        for line in total:
            print("  " + line, file=sys.stderr)
        self.assertEqual(failed, [], "A history broke a check. The seed and the shortened history follow.\n" + "\n".join(failed))
        for result in results:
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
