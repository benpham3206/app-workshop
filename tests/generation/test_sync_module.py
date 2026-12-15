"""The sync module brings its files by the option the product chooses, and an app that does not choose it has none.

`starter.json` lists a module's files as one list for every option, or as a table of option to list. The sync core
is a table, so the CloudKit option brings the core, its tests, and the fake service, and the other options bring
nothing until their adapters exist.
"""

import json
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import limits  # noqa: E402
import scaffold  # noqa: E402

STARTER = ROOT / "templates" / "starters" / "apple"
EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
CODE_FOLDERS = ("App", "Shared", "Watch", "Widgets", "AppTests", "AppUITests", "App.xcodeproj", "scripts")
FILES = (
    "Shared/Sync/SyncID.swift", "Shared/Sync/SyncState.swift", "Shared/Sync/SyncRecords.swift", "Shared/Sync/SyncStore.swift",
    "Shared/Sync/SyncCoordinator.swift", "Shared/SyncedResults.swift", "Shared/SyncToken.swift", "AppTests/SyncFakeServer.swift",
    "AppTests/SyncTests.swift", "AppTests/SyncedResultsTests.swift")
# Names that only an app with the core may carry.
NAMES = ("SyncState", "SyncCoordinator", "SyncStore", "SyncRevision", "SyncService", "FakeSyncServer", "SyncLimits")


def generate(directory, modules, option=None, platforms=("ios", "macos", "watchos")):
    spec = json.loads(EXAMPLE.read_text(encoding="utf-8"))
    spec.update(platforms=list(platforms), modules=list(modules), options={} if option is None else {"sync": option})
    output = Path(directory) / "generated"
    scaffold.generate(spec, output, "apple")
    return output


def code(output):
    return {path.relative_to(output).as_posix(): path for folder in CODE_FOLDERS
            for path in (output / folder).rglob("*") if path.is_file()}


def naming(output):
    """The generated files that hold the core's names."""
    return sorted(name for name, path in code(output).items()
                  if any(word in path.read_text(encoding="utf-8", errors="replace") for word in NAMES))


def flags(output):
    """The compilation conditions the app's project sets."""
    return set(re.findall(r"\bMODULE_[A-Z0-9_]+\b", (output / "App.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")))


def check(output):
    return subprocess.run([sys.executable, str(output / "tools" / "readiness.py")], cwd=output,
                          capture_output=True, text=True, check=False, timeout=limits.TOOL)


class WithTheCloudKitOption(unittest.TestCase):
    def test_the_option_brings_the_core_its_tests_and_the_fake_service(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, ["sync"])
            self.assertEqual([name for name in FILES if not (output / name).is_file()], [])
            self.assertIn("Shared/Sync/SyncCoordinator.swift", naming(output))
            self.assertLessEqual({"MODULE_SYNC", "MODULE_SYNC_CLOUDKIT"}, flags(output))

    def test_the_option_sets_a_flag_of_its_own_beside_the_module_s(self):
        for option in (None, "cloudkit"):
            with self.subTest(option=option), tempfile.TemporaryDirectory() as directory:
                self.assertLessEqual({"MODULE_SYNC", "MODULE_SYNC_CLOUDKIT"}, flags(generate(directory, ["sync"], option)))

    def test_naming_cloudkit_says_the_same_as_the_default(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, ["sync"], "cloudkit")
            self.assertEqual([name for name in FILES if not (output / name).is_file()], [])

    def test_the_core_goes_in_the_folder_every_target_compiles_and_no_app_code_sits_beside_it(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, ["sync"])
            outside = [name for name in naming(output) if name.split("/")[0] not in ("Shared", "AppTests", "App.xcodeproj")]
            self.assertEqual(outside, [])

    def test_the_apps_own_checks_pass_with_the_core_in_it(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, ["sync"])
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)


class WithoutIt(unittest.TestCase):
    def test_an_app_with_no_module_has_none_of_the_files_and_none_of_the_names(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, [])
            self.assertEqual([name for name in FILES if (output / name).exists()], [])
            self.assertFalse((output / "Shared" / "Sync").exists())
            self.assertEqual(naming(output), [])
            self.assertEqual({flag for flag in flags(output) if flag.startswith("MODULE_SYNC")}, set())
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)

    def test_the_other_options_bring_none_of_the_files_until_their_adapters_exist(self):
        for option in ("supabase", "firebase"):
            with self.subTest(option=option), tempfile.TemporaryDirectory() as directory:
                output = generate(directory, ["sync"], option)
                self.assertEqual([name for name in FILES if (output / name).exists()], [])
                self.assertEqual(naming(output), [])

    def test_the_other_options_set_the_module_s_flag_and_their_own_and_never_the_one_cloudkit_sets(self):
        for option in ("supabase", "firebase"):
            with self.subTest(option=option), tempfile.TemporaryDirectory() as directory:
                found = {flag for flag in flags(generate(directory, ["sync"], option)) if flag.startswith("MODULE_SYNC")}
                self.assertEqual(found, {"MODULE_SYNC", f"MODULE_SYNC_{option.upper()}"})

    def test_a_module_with_an_option_that_is_not_sync_sets_its_own_option_flag_the_same_way(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, ["notifications"])
            self.assertLessEqual({"MODULE_NOTIFICATIONS", "MODULE_NOTIFICATIONS_LOCAL"}, flags(output))
            self.assertEqual({flag for flag in flags(output) if flag.startswith("MODULE_SYNC")}, set())

    def test_another_module_brings_none_of_them(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, ["app-intents", "widgets"])
            self.assertEqual(naming(output), [])


class TheList(unittest.TestCase):
    def test_every_file_a_module_lists_is_in_the_starter_and_every_option_in_a_table_is_one_the_module_has(self):
        definition = json.loads((STARTER / "starter.json").read_text(encoding="utf-8"))
        files, written = definition["module_files"], set(definition["charts"].values())
        for module, listed in files.items():
            options = listed if isinstance(listed, dict) else {None: listed}
            contract = json.loads((ROOT / "modules" / module / "contract.json").read_text(encoding="utf-8"))
            for option, paths in options.items():
                if option is not None:
                    self.assertIn(option, {item["id"] for item in contract["options"]}, f"{module} has no option {option}.")
                for path in set(paths) - written:
                    self.assertTrue((STARTER / path).is_file(), f"{module}: {path} is not in the starter.")

    def test_the_sync_files_in_the_starter_are_the_files_this_module_lists(self):
        listed = set(json.loads((STARTER / "starter.json").read_text(encoding="utf-8"))["module_files"]["sync"]["cloudkit"])
        found = {path.relative_to(STARTER).as_posix() for path in (STARTER / "Shared" / "Sync").glob("*.swift")}
        found |= {f"Shared/{name}" for name in ("SyncedResults.swift", "SyncToken.swift")}
        found |= {f"AppTests/{name}" for name in ("SyncFakeServer.swift", "SyncTests.swift", "SyncedResultsTests.swift")}
        self.assertEqual(listed, found)
        self.assertEqual(listed, set(FILES))


if __name__ == "__main__":
    unittest.main()
