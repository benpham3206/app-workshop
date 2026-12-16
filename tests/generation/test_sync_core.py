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
from test_specs import SPECS, checks  # noqa: E402
from validate import schema  # noqa: E402

CASES = ROOT / "core/cases/sync.json"
CASES_SCHEMA = ROOT / "core/cases/sync.schema.json"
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
# A case holds no Swift name and no JavaScript name, so that both cores can run it.
HOST_NAMES = re.compile(r"\b(Sync(State|Revision|ID|Store|Coordinator|Record|Batch|Outcome|Session|Scope|Service)|JSONValue"
                        r"|VersionedFile|struct|func|nil|undefined|NaN)\b")


def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


def load_cases():
    return json.loads(CASES.read_text(encoding="utf-8"))


class TheFile(unittest.TestCase):
    """The file of cases, with no compiler."""

    @classmethod
    def setUpClass(cls):
        cls.file = load_cases()
        cls.schema = json.loads(CASES_SCHEMA.read_text(encoding="utf-8"))

    def test_the_file_follows_its_schema_and_the_schema_uses_only_what_the_validator_reads(self):
        self.assertEqual(schema.unsupported(self.schema), set())
        self.assertEqual(schema.problems(self.file, self.schema), [])

    def test_the_schema_refuses_what_a_case_may_not_hold(self):
        broken = json.loads(json.dumps(self.file))
        broken["cases"][0]["steps"][0]["do"] = "teleport"
        broken["cases"][0]["devices"]["a"]["writer"] = "W9"
        del broken["cases"][1]["expect"]
        found = "\n".join(schema.problems(broken, self.schema))
        for expected in ("cases[0].steps[0].do must be one of", "cases[0].devices.a.writer does not match", "cases[1] is missing expect"):
            self.assertIn(expected, found)

    def test_each_case_names_checks_that_its_model_runs_and_each_check_has_a_case(self):
        named = {model: set() for model in MODELS}
        ids = [case["id"] for case in self.file["cases"]]
        self.assertEqual(len(ids), len(set(ids)), "A case id is used twice.")
        for case in self.file["cases"]:
            wrong = set(case["checks"]) - checks(MODELS[case["model"]])
            self.assertEqual(wrong, set(), f"{case['id']} names a check that {case['model']}.cfg does not run.")
            named[case["model"]] |= set(case["checks"])
        for model, config in MODELS.items():
            self.assertEqual(checks(config) - named[model], set(), f"No case names these checks of {model}.")

    def test_a_case_holds_no_name_from_either_language(self):
        text = CASES.read_text(encoding="utf-8")
        self.assertEqual(sorted(set(match.group(0) for match in HOST_NAMES.finditer(text))), [])

    def test_each_case_states_its_rule_as_a_sentence(self):
        for case in self.file["cases"]:
            self.assertTrue(case["rule"].endswith("."), f"{case['id']}: the rule is a sentence.")
            self.assertNotIn("—", case["rule"])


class TheTable(unittest.TestCase):
    """The table in core/specs/README.md ties each check to the code that keeps it."""

    ROW = re.compile(r"^\| `(\w+)` \| `(\w+)\.(\w+)` \| `([a-z0-9-]+)` \| (.+) \|$", re.MULTILINE)

    @classmethod
    def setUpClass(cls):
        cls.rows = cls.ROW.findall((SPECS / "README.md").read_text(encoding="utf-8"))
        cls.cases = {case["id"]: case for case in load_cases()["cases"]}
        cls.faults = {fault["id"]: fault for fault in json.loads(FAULTS.read_text(encoding="utf-8"))["mutants"]}

    def test_each_check_of_the_two_models_has_one_row(self):
        named = [row[0] for row in self.rows]
        self.assertEqual(sorted(named), sorted(checks(MODELS["Sync"]) | checks(MODELS["SyncAccounts"])))

    def test_each_row_names_a_function_that_is_in_the_code(self):
        sources = [path.read_text(encoding="utf-8") for path in (*SYNC.glob("*.swift"), FAKE)]
        for check, kind, function, _, _ in self.rows:
            holders = [text for text in sources if re.search(rf"\b(struct|enum|class) {kind}\b", text)]
            self.assertEqual(len(holders), 1, f"{check}: {kind} is not declared once.")
            self.assertRegex(holders[0], rf"\bfunc {function}\b", f"{check}: {kind} has no {function}.")

    def test_each_row_names_a_case_that_lists_its_check(self):
        for check, _, _, case, _ in self.rows:
            self.assertIn(case, self.cases, f"{check}: no case {case}.")
            self.assertIn(check, self.cases[case]["checks"], f"{check}: {case} does not name it.")

    def test_each_fault_a_row_names_is_planted_and_tripped_the_check_or_failed_the_case(self):
        for check, _, _, case, listed in self.rows:
            ids = re.findall(r"`([a-z0-9-]+)`", listed)
            self.assertTrue(ids or listed == "None.", f"{check}: the faults are neither ids nor None.")
            for fault in ids:
                self.assertIn(fault, self.faults, f"{check}: no planted fault {fault}.")
                reason = self.faults[fault]["reason"]
                self.assertTrue(check in reason or case in reason, f"{check}: {fault} names neither the check nor {case}.")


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

    def test_the_runner_checks_the_model_s_checks_by_the_model_s_names(self):
        named = set(self.run_runner("checks").stdout.split())
        self.assertEqual(named, checks(MODELS["Sync"]) | checks(MODELS["SyncAccounts"]))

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

    def test_the_whole_file_save_grows_with_the_history_and_one_save_at_a_thousand_revisions_is_quick(self):
        result = self.run_runner("measure", str(self.folder / "measure"), "100", "1000")
        print(result.stdout, file=sys.stderr, end="")
        rows = [re.match(r"measure: (\d+) revisions, (\d+) bytes, save ([\d.]+) ms, load ([\d.]+) ms", line) for line in result.stdout.splitlines()]
        self.assertEqual(len(rows), 2, result.stdout + result.stderr)
        small, large = [tuple(float(group) for group in row.groups()) for row in rows if row]
        # About 300 bytes a revision with 200 bytes of text, so ten times the history is about ten times the file.
        self.assertTrue(8 < large[1] / small[1] < 12, f"{small} {large}")
        # The test build is unoptimized, and a busy machine runs it slowly, so this is a hang's limit and not a speed claim.
        self.assertLess(large[2], 5000)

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
