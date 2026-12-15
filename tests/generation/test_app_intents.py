"""Finding a result without opening the app: the search field, and the app-intents module.

The search field works in every app, so an app with no module has it. The module adds the Start intent,
the results as entities for Spotlight, the switch, and the index that follows the results. An app that
does not select it gets none of that code, and the watch app and the widgets never compile it.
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
import limits  # noqa: E402
import scaffold  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
CODE_FOLDERS = ("App", "Shared", "Watch", "Widgets", "AppTests", "AppUITests", "App.xcodeproj", "scripts")
# Names that only an app with the module may carry.
MODULE_NAMES = ("AppIntents", "CoreSpotlight", "CSSearchableIndex", "IndexedEntity", "AppShortcutsProvider", "OpenIntent")
MODULE_FILES = (
    "App/SearchIndex.swift", "App/SearchIndexPhase.swift", "App/SearchIndexSettings.swift", "App/EntryEntity.swift",
    "App/EntryIntents.swift", "AppTests/SearchIndexTests.swift", "AppTests/EntryIntentsTests.swift")


def selection(modules, platforms=("ios", "macos")):
    spec = json.loads(EXAMPLE.read_text())
    spec.update(platforms=list(platforms), modules=list(modules), options={})
    return spec


def generate(directory, spec):
    output = Path(directory) / "generated"
    scaffold.generate(spec, output, "apple")
    return output


def check(output):
    return subprocess.run([sys.executable, str(output / "tools" / "readiness.py")], cwd=output,
                          capture_output=True, text=True, check=False, timeout=limits.TOOL)


def code(output):
    """Every file the app's targets and scripts are built from, by relative path."""
    return {path.relative_to(output).as_posix(): path for folder in CODE_FOLDERS
            for path in (output / folder).rglob("*") if path.is_file()}


def naming(output, names):
    """The generated files that hold any of `names`."""
    return sorted(name for name, path in code(output).items()
                  if any(word in path.read_text(errors="replace") for word in names))


class SearchField(unittest.TestCase):
    def test_an_app_with_no_module_has_the_search_field_and_its_tests(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([]))
            self.assertIn(".searchable(", (output / "App" / "RootView.swift").read_text())
            self.assertIn("func matches(", (output / "Shared" / "Entry.swift").read_text())
            self.assertTrue((output / "AppTests" / "EntrySearchTests.swift").is_file())
            self.assertTrue((output / "AppTests" / "SearchShots.swift").is_file())

    def test_the_query_is_view_state_that_nothing_logs_or_saves(self):
        """A person's search is not kept. Apple asks apps to weigh privacy before showing search history."""
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(["app-intents"]))
            for name in ("App/RootView.swift", "Shared/Entry.swift", *MODULE_FILES[:5]):
                text = (output / name).read_text()
                self.assertNotIn("SceneStorage", text, name)
                self.assertNotIn("AppStorage(\"search", text, name)
                for line in text.splitlines():
                    if "query" in line.lower():
                        self.assertNotRegex(line, r"Logger|\.log\.|print\(|os_log|NSLog|defaults", f"{name}: {line.strip()}")


class WithoutTheModule(unittest.TestCase):
    def test_an_app_with_no_module_has_no_app_intents_code(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([], platforms=("ios", "macos", "watchos")))
            self.assertEqual(naming(output, MODULE_NAMES), [])
            self.assertEqual([name for name in MODULE_FILES if (output / name).exists()], [])
            self.assertNotIn("MODULE_APP_INTENTS", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            self.assertNotIn("SearchIndexPhase", (output / "docs" / "ux" / "STATES.md").read_text())
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)

    def test_an_app_with_no_module_keeps_the_index_in_the_list_of_stores_only_as_a_name(self):
        """Erase and export cover every store whether or not this build has it, so data a dropped module left goes too."""
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([]))
            stores = (output / "Shared" / "Stores.swift").read_text()
            self.assertIn("case searchIndex", stores)
            self.assertRegex(stores, r"case \.searchIndex:\s*#if MODULE_APP_INTENTS\s*return true\s*#else\s*return false")


class WithTheModule(unittest.TestCase):
    def test_the_modules_files_are_only_in_the_folder_the_app_target_compiles(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(["app-intents"], platforms=("ios", "macos", "watchos")))
            for name in MODULE_FILES + ("App/SearchIndexPhase.swift",):
                self.assertTrue((output / name).is_file(), name)
            self.assertIn("MODULE_APP_INTENTS", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            outside = [name for name in naming(output, MODULE_NAMES) if name.split("/")[0] in ("Shared", "Watch", "Widgets")]
            self.assertEqual(outside, [])
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)

    def test_the_search_index_is_a_region_of_the_statechart_with_a_page_and_code(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(["app-intents"]))
            states = (output / "docs" / "ux" / "STATES.md").read_text()
            self.assertIn("## The search index", states)
            region = (output / "App" / "SearchIndexPhase.swift").read_text()
            for phase in ("off", "adding", "current", "behind", "removing", "leftover"):
                self.assertRegex(region, rf"case {phase}\b", phase)
            self.assertIn("case (.removing, .confirmed): .off\n", region)

    def test_the_switch_starts_off_and_its_words_say_what_leaves_the_app(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(["app-intents"]))
            settings = (output / "App" / "SearchIndexSettings.swift").read_text().lower()
            index = (output / "App" / "SearchIndex.swift").read_text()
            # Off until a person turns it on: the stored choice is read with no default but false, and nothing sets it.
            self.assertIn("isOn = storage.defaults.bool(forKey: Store.Key.searchIndexOn)", index)
            self.assertNotRegex(index, r"set\(true, forKey: Store\.Key\.searchIndexOn")
            for words in ("title and date", "on this device", "spotlight", "siri", "deleting a result"):
                self.assertIn(words, settings, words)
            self.assertNotRegex(settings, r"sent to us|our servers")

    def test_the_catalog_holds_each_string_the_module_shows(self):
        sys.path.insert(0, str(ROOT / "tooling"))
        import localization  # noqa: E402
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(["app-intents"]))
            catalog = localization.read_catalog(output / "Shared" / "Localizable.xcstrings")
            found = localization.folder_lookups(output)
            self.assertEqual(localization.problems(catalog, found), [])
            keys = {localization.normal(key) for key in catalog["strings"]}
            for key in ("Search Results", "Start", "Open Result"):
                self.assertIn(key, keys, key)

    def test_the_contract_names_the_frameworks_the_module_imports(self):
        contract = json.loads((ROOT / "modules" / "app-intents" / "contract.json").read_text())
        self.assertEqual(sorted(contract["frameworks"]), ["AppIntents", "CoreSpotlight"])
        files = json.loads((ROOT / "templates" / "starters" / "apple" / "starter.json").read_text())["module_files"]
        starter = ROOT / "templates" / "starters" / "apple"
        imported = {match for name in files["app-intents"] if name.endswith(".swift") and not name.startswith("AppTests") and (starter / name).is_file()
                    for match in re.findall(r"(?m)^import (\w+)", (starter / name).read_text())}
        self.assertTrue({"AppIntents", "CoreSpotlight"} <= imported, imported)


if __name__ == "__main__":
    unittest.main()
