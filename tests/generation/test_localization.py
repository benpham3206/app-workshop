"""The starter's String Catalog holds every string a person reads, with a comment a translator can use.

`tooling/localization.py` reads the Swift for each string handed to the system's localization and holds
the generated app's `Shared/Localizable.xcstrings` to it. The Xcode-gated test at the end compares that
reader with the compiler's own list of strings.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import limits
from test_run_limited import fake_xcodebuild

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import localization  # noqa: E402

TOOL = ROOT / "tooling" / "scaffold.py"
STARTER = ROOT / "templates" / "starters" / "apple"
CATALOG = "Shared/Localizable.xcstrings"
EXAMPLES = ROOT / "examples"


def generate(directory, example="neutral-preview", **changes):
    """Generate an example with the starter. `changes` replace keys of the selection."""
    selection = Path(directory) / "selection.json"
    selection.write_text(json.dumps({**json.loads((EXAMPLES / example / "product.json").read_text()), **changes}))
    output = Path(directory) / "generated"
    result = subprocess.run([sys.executable, str(TOOL), "generate", "--config", selection, "--output", output, "--starter", "apple"],
                            check=False, cwd=ROOT, capture_output=True, text=True, timeout=limits.TOOL)
    if result.returncode:
        raise AssertionError(result.stderr)
    return output


def problems(app):
    catalog = localization.read_catalog(app / CATALOG)
    return localization.problems(catalog, localization.folder_lookups(app))


def keys(swift):
    return sorted(key for _, key, _, _ in localization.lookups(swift))


class Reader(unittest.TestCase):
    """What the reader counts as a string a person reads."""

    def test_a_literal_given_to_a_view_is_a_string_to_translate(self):
        self.assertEqual(keys('Text("Hello")\nButton("Start") {}\nLabel("Delete", systemImage: "trash")'), ["Delete", "Hello", "Start"])

    def test_an_interpolation_is_a_placeholder_and_the_words_around_it_stay(self):
        self.assertEqual(keys('Text("Hi \\(name), you have \\(count) results")'), ["Hi %@, you have %@ results"])

    def test_a_string_the_view_shows_as_it_is_is_not_one(self):
        self.assertEqual(keys('Text(verbatim: "z")\nImage(systemName: "tray")\nText(name)'), [])

    def test_a_comment_and_a_string_inside_one_hold_no_lookup(self):
        self.assertEqual(keys('// Text("Hidden")\n/* Button("Hidden") {} */\nlet note = "Text(\\"Hidden\\")"'), [])

    def test_a_literal_in_each_branch_of_a_choice_is_a_string_to_translate(self):
        self.assertEqual(keys('Button(isOn ? "Stop" : "Start") {}'), ["Start", "Stop"])

    def test_a_multi_line_literal_is_one_string(self):
        self.assertEqual(keys('Text("""\n    First line\n    second line\n    """)'), ["First line\nsecond line"])

    def test_string_localized_and_a_resource_are_strings_to_translate(self):
        self.assertEqual(keys('let a = String(localized: "Saved")\nlet b = LocalizedStringResource("Opens \\(name).")'),
                         ["Opens %@.", "Saved"])

    def test_a_property_declared_with_a_localized_type_holds_a_string_to_translate(self):
        self.assertEqual(keys('let title: LocalizedStringKey = flag ? "Done" : "Next"'), ["Done", "Next"])
        self.assertEqual(keys('var title: LocalizedStringResource {\n    switch self {\n    case .gear: "Settings"\n    case .lines: "Menu"\n    }\n}'),
                         ["Menu", "Settings"])

    def test_an_argument_the_swift_declares_localized_is_a_string_to_translate_wherever_it_is_given(self):
        swift = 'struct Badge {\n    let title: LocalizedStringResource\n}\nlet a = Badge(title: "First Result")\nlet b = Other(title: "Plain")'
        self.assertEqual(keys(swift), ["First Result"])

    def test_the_placeholder_of_the_search_field_is_a_string_to_translate(self):
        self.assertEqual(keys('List {}.searchable(text: $query, prompt: "Search Results")'), ["Search Results"])
        self.assertEqual(keys('List {}.searchable(text: $query)'), [])

    def test_what_an_intent_tells_the_system_about_itself_is_a_string_to_translate(self):
        swift = ('static let description = IntentDescription("Runs the task.")\n'
                 'static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Result")\n'
                 '@Parameter(title: "Result") var target: EntryEntity\n'
                 'AppShortcut(intent: StartTaskIntent(), phrases: ["Start in \\(.applicationName)"], shortTitle: "Start", systemImageName: "plus")')
        self.assertEqual(keys(swift), ["Result", "Result", "Runs the task.", "Start"])

    def test_the_phrases_of_an_app_shortcut_are_read_for_the_compiler_check_but_are_not_catalog_strings(self):
        # The compiler writes them to a table of their own, AppShortcuts, so the String Catalog has no row for them.
        swift = ('AppShortcut(intent: StartTaskIntent(),\n'
                 '    phrases: ["Start in \\(.applicationName)", "Start a result in \\(.applicationName)"],\n'
                 '    shortTitle: "Start", systemImageName: "plus")\n'
                 'let other = ["not a phrase"]')
        self.assertEqual([phrase for _, phrase in localization.shortcut_phrases(swift)],
                         ["Start in %@", "Start a result in %@"])
        self.assertNotIn("Start in %@", keys(swift))

    def test_the_first_argument_of_an_init_declared_localized_is_a_string_to_translate(self):
        swift = 'struct Share {\n    init(_ title: LocalizedStringKey) {}\n}\nlet a = Share("Share Again")'
        self.assertEqual(keys(swift), ["Share Again"])

    def test_each_line_the_mascot_says_is_a_string_to_translate(self):
        self.assertEqual(keys('say(["boop!", "hehe"], for: 1)'), ["boop!", "hehe"])

    def test_a_format_specifier_matches_whatever_type_it_holds(self):
        self.assertEqual(localization.normal("%lld of %lld"), localization.normal("%@ of %@"))
        self.assertNotEqual(localization.normal("%lld of"), localization.normal("%lld off"))


class Rows(unittest.TestCase):
    """What a catalog owes the lookups it is held to."""

    FOUND = {"App/A.swift": [(3, "Start", "Button", None), (4, "%@ of %@", "Text", None)]}

    def catalog(self, **rows):
        return {"sourceLanguage": "en", "version": "1.0", "strings": {key: {"comment": text} for key, text in rows.items()}}

    def test_a_catalog_that_covers_every_lookup_has_no_problem(self):
        self.assertEqual(localization.problems(self.catalog(**{"Start": "Starts the task.", "%lld of %lld": "Progress."}), self.FOUND), [])

    def test_a_string_with_no_row_is_named_with_its_file_and_line(self):
        self.assertEqual(localization.problems(self.catalog(**{"%lld of %lld": "Progress."}), self.FOUND),
                         ["App/A.swift:3: 'Start' is not in the catalog"])

    def test_a_row_no_file_uses_is_named(self):
        found = localization.problems(self.catalog(**{"Start": "Starts.", "%lld of %lld": "Progress.", "Gone": "Left over."}), self.FOUND)
        self.assertEqual(found, ["'Gone' is in the catalog and no file uses it"])

    def test_a_row_with_no_comment_is_named(self):
        found = localization.problems(self.catalog(**{"Start": " ", "%lld of %lld": "Progress."}), self.FOUND)
        self.assertEqual(found, ["'Start' has no comment for a translator"])

    def test_a_string_that_only_the_product_holds_needs_a_comment_before_it_gets_a_row(self):
        template = {"sourceLanguage": "en", "version": "1.0", "strings": {}}
        found = {"App/FirstRunQuestions.swift": [(5, "What brings you here?", "FirstRunQuestion", "title")]}
        with self.assertRaisesRegex(ValueError, "no comment says what it is for"):
            localization.assemble(template, found, ())
        table = (("App/FirstRunQuestions.swift", "FirstRunQuestion", "title", "A first-run question."),)
        self.assertEqual(localization.assemble(template, found, table)["strings"], {"What brings you here?": {"comment": "A first-run question."}})

    def test_the_catalog_is_written_in_the_layout_xcode_saves(self):
        """Opening the catalog in Xcode and saving it then changes nothing."""
        text = (STARTER / CATALOG).read_text(encoding="utf-8")
        self.assertEqual(localization.dump_catalog(json.loads(text)), text)


class GeneratedApps(unittest.TestCase):
    """The catalog of each generated app, for the selections that change which strings the app shows."""

    SELECTIONS = {
        "no module": ("neutral-preview", {"modules": []}),
        "every module": ("every-field", {}),
        "mascot, badges, reminder, crash reports": ("neutral-preview", {"modules": ["mascot", "badges", "notifications"]}),
        "app intents": ("neutral-preview", {"modules": ["app-intents"]}),
    }

    def test_every_string_the_app_shows_has_a_row_and_every_row_has_a_comment(self):
        for name, (example, changes) in self.SELECTIONS.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as directory:
                self.assertEqual(problems(generate(directory, example, **changes)), [])

    def test_a_module_left_out_leaves_its_rows_out(self):
        with tempfile.TemporaryDirectory() as plain, tempfile.TemporaryDirectory() as full:
            few = localization.read_catalog(generate(plain, modules=[]) / CATALOG)["strings"]
            many = localization.read_catalog(generate(full, modules=["mascot", "badges"]) / CATALOG)["strings"]
        for key in ("Hide Dew", "First Result"):
            with self.subTest(key):
                self.assertNotIn(key, few)
                self.assertIn(key, many)

    def test_the_product_own_words_get_a_row_with_a_comment(self):
        with tempfile.TemporaryDirectory() as directory:
            strings = localization.read_catalog(generate(directory, "every-field") / CATALOG)["strings"]
        for key in ("What brings you here?", "Privacy Policy", "Location"):
            with self.subTest(key):
                self.assertIn(key, strings)
                self.assertTrue(localization.entry_comment(strings[key]))

    def test_a_count_in_a_name_has_the_catalog_plural_forms(self):
        with tempfile.TemporaryDirectory() as directory:
            strings = localization.read_catalog(generate(directory, modules=["badges"]) / CATALOG)["strings"]
        forms = strings["%lld Results"]["localizations"]["en"]["variations"]["plural"]
        self.assertEqual({name: form["stringUnit"]["value"] for name, form in forms.items()},
                         {"one": "%lld Result", "other": "%lld Results"})

    def test_a_planted_string_with_no_row_fails_and_names_its_file_and_line(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory)
            path = app / "App" / "Planted.swift"
            path.write_text('import SwiftUI\n\nstruct Planted: View {\n    var body: some View {\n        Text("Planted")\n    }\n}\n', encoding="utf-8")
            self.assertEqual(problems(app), ["App/Planted.swift:5: 'Planted' is not in the catalog"])

    def test_a_row_taken_out_of_the_catalog_fails_and_names_the_string(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory)
            catalog = localization.read_catalog(app / CATALOG)
            del catalog["strings"]["Version"]
            (app / CATALOG).write_text(localization.dump_catalog(catalog), encoding="utf-8")
            self.assertTrue(any("'Version' is not in the catalog" in line for line in problems(app)), problems(app))

    def test_a_comment_taken_off_a_row_fails_and_names_the_string(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory)
            catalog = localization.read_catalog(app / CATALOG)
            del catalog["strings"]["Version"]["comment"]
            (app / CATALOG).write_text(localization.dump_catalog(catalog), encoding="utf-8")
            self.assertEqual(problems(app), ["'Version' has no comment for a translator"])

    def test_the_catalog_is_in_a_synchronized_folder_so_each_target_that_shows_words_holds_it(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios", "watchos"], modules=["widgets"])
            project = (app / "App.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
        self.assertIn("PBXFileSystemSynchronizedRootGroup", project)
        self.assertIn("LOCALIZATION_PREFERS_STRING_CATALOGS = YES;", project)
        self.assertIn("SWIFT_EMIT_LOC_STRINGS = YES;", project)
        for target in ("App", "Watch", "Widgets"):
            self.assertRegex(project, rf"path = {target};")
        self.assertRegex(project, r"path = Shared;")


class WordsMadeByHand(unittest.TestCase):
    """The starter hands words to the system. It builds none itself: a plural rule, a date, or a number is the system's.

    A line that builds one for a file and never for the screen ends with `// not shown: <why>`."""

    NOT_SHOWN = re.compile(r"//\s*not shown:\s*\S.{11,}")

    PATTERNS = {
        r"\bDateFormatter\b": "a date is written with .formatted or Text(date, format:)",
        r"\bNumberFormatter\b": "a number is written with .formatted or an interpolation the catalog sees",
        r"String\(format:": "a number or a word goes in the catalog as an interpolation",
        r"==\s*1\s*\?": "a count that picks its words is a plural variation in the catalog",
        r'"s"\s*:|:\s*"s"|\+\s*"s"': "a plural is never made by adding a letter",
    }

    def test_no_starter_file_builds_a_plural_a_date_or_a_number_by_hand(self):
        found = []
        for folder in ("App", "Shared", "Watch", "Widgets"):
            for path in sorted((STARTER / folder).rglob("*.swift")):
                for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                    if line.lstrip().startswith("//") or self.NOT_SHOWN.search(line):
                        continue
                    found += [f"{path.relative_to(STARTER)}:{number}: {why}" for pattern, why in self.PATTERNS.items() if re.search(pattern, line)]
        self.assertEqual(found, [])

    def test_each_pattern_matches_the_mistake_it_names(self):
        for pattern, line in ((r"\bDateFormatter\b", "let f = DateFormatter()"), (r"\bNumberFormatter\b", "NumberFormatter()"),
                              (r"String\(format:", 'String(format: "%d", n)'), (r"==\s*1\s*\?", 'count == 1 ? "item" : "items"'),
                              (r'"s"\s*:|:\s*"s"|\+\s*"s"', 'count == 1 ? "" : "s"')):
            with self.subTest(line):
                self.assertTrue(re.search(pattern, line))


@unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX sh")
class DoubledStrings(unittest.TestCase):
    """The doubled picture needs the app to start with NSDoubleLocalizedStrings set, and nothing may keep it set."""

    def run_shots(self, **environment):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=[])
            calls = Path(directory) / "xcrun"
            env = fake_xcodebuild(directory, "exit 0\n")
            stand_in = Path(env["PATH"].split(os.pathsep)[0]) / "xcrun"
            stand_in.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> '{calls}'\n")
            stand_in.chmod(0o755)
            env.update(SIMULATOR_ID="11111111-1111-1111-1111-111111111111", TEST_RUNNER_DESIGN_BOARD="board.json", **environment)
            result = subprocess.run(["sh", "scripts/run.sh", "shots", "iphone"], check=False, cwd=app, env=env, capture_output=True, text=True,
                                    timeout=limits.TOOL)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            return calls.read_text().splitlines() if calls.exists() else []

    def test_the_default_is_written_for_the_run_and_removed_when_it_ends(self):
        calls = [line for line in self.run_shots(DOUBLE_STRINGS="YES") if "NSDoubleLocalizedStrings" in line]
        simulator = "simctl spawn 11111111-1111-1111-1111-111111111111 defaults"
        self.assertEqual(calls, [f"{simulator} write com.example.neutral-preview NSDoubleLocalizedStrings -bool YES",
                                 f"{simulator} delete com.example.neutral-preview NSDoubleLocalizedStrings"])

    def test_a_plain_run_sets_nothing(self):
        self.assertEqual([line for line in self.run_shots() if "NSDoubleLocalizedStrings" in line], [])


class AgainstTheCompiler(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build with Xcode")
    def test_the_reader_finds_the_strings_the_compiler_finds(self):
        """The compiler writes each string it hands to localization to a .stringsdata file. This reader has to find each one.

        The reader may find more: it reads code that a build condition leaves out, and the Watch app's files."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, platforms=["ios"], modules=["badges", "mascot", "first-run", "notifications", "widgets", "app-intents"],
                           first_run=[{"id": "name", "title": "What should we call you?", "kind": "text", "optional": True}],
                           sensors={"camera": "Takes the photo you attach to a note.", "location": "Adds the place to a note."},
                           links={"privacy": "https://example.com/privacy/", "support": "https://example.com/support/"})
            result = limits.xcode(self, ["make", "test", "DEVICE=iphone"], app)
            self.assertEqual(result.returncode, 0, result.stdout[-3000:] + result.stderr[-3000:])
            compiled, phrases = set(), set()
            for path in (app / ".build").rglob("*.stringsdata"):
                for name, table in json.loads(path.read_text(encoding="utf-8")).get("tables", {}).items():
                    if name == "AppShortcuts":
                        # The App Shortcut phrases, each with ${applicationName} where the app's name goes.
                        phrases |= {localization.normal(value.replace("${applicationName}", "%@"))
                                    for row in table for value in row.get("values", [])}
                    else:
                        compiled |= {localization.normal(row["key"]) for row in table}
            read = {localization.normal(key) for rows in localization.folder_lookups(app).values() for _, key, _, _ in rows}
            self.assertEqual(sorted(compiled - read), [], "the compiler found a string the reader did not")
            self.assertTrue(phrases, "the build wrote no App Shortcut phrases, so this check proved nothing about them")
            read_phrases = {localization.normal(phrase) for phrase in localization.folder_phrases(app)}
            self.assertEqual(sorted(phrases - read_phrases), [], "the compiler found an App Shortcut phrase the reader did not")


if __name__ == "__main__":
    unittest.main()
