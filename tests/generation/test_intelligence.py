"""Suggestions written by the device: the intelligence module.

A result can get a suggested title, and a list can get a short summary, written on the device by Apple's
Foundation Models. Nothing changes until the person takes the suggestion, and the person's text is data that
never joins the instructions. Three things run here:

- the module's files as text, with no compiler,
- an app generated with the module and one without it,
- the owner (Shared/Intelligence.swift), the chart the workshop writes for it, and a runner
  (tests/intelligence/main.swift), compiled with `xcrun swiftc` and run against a scripted model.

AppTests/IntelligenceTests.swift runs every rule again inside Xcode, with the take-and-undo test that needs
the app's results. A machine with no Swift compiler skips the compiled tests with the reason. `make sync-faults`
plants each fault in tests/generation/mutants-swift.json, and the ones named `intelligence-` fail a test here.
"""

import json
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
import limits  # noqa: E402
import localization  # noqa: E402
import scaffold  # noqa: E402

STARTER = ROOT / "templates" / "starters" / "apple"
EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
RUNNER = ROOT / "tests" / "intelligence" / "main.swift"
OWNER = STARTER / "Shared" / "Intelligence.swift"
VIEWS = STARTER / "App" / "IntelligenceViews.swift"
SWIFT_TESTS = STARTER / "AppTests" / "IntelligenceTests.swift"
CODE_FOLDERS = ("App", "Shared", "Watch", "Widgets", "AppTests", "AppUITests", "App.xcodeproj", "scripts")
MODULE_FILES = ("Shared/Intelligence.swift", "Shared/IntelligencePhase.swift", "App/IntelligenceViews.swift", "AppTests/IntelligenceTests.swift")
# The flags the app's Xcode project sets.
FLAGS = ["-Onone", "-swift-version", "6", "-default-isolation", "MainActor",
         "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances"]
# Names that only an app with the module may carry.
MODULE_NAMES = ("FoundationModels", "LanguageModelSession", "SystemLanguageModel", "IntelligenceReason", "SuggestionSheet")
# Code that reaches the network, a disk, or a log. The module does none of these.
LEAVES_THE_DEVICE = re.compile(r"\b(URLSession|URLRequest|NWConnection|NWPathMonitor|WebSocket|PrivateCloudComputeLanguageModel|CKContainer)\b")
KEEPS_SOMETHING = re.compile(r"\b(UserDefaults|FileManager|SwiftData|ModelContext|AppStorage|SceneStorage|Logger|NSLog|os_log)\b|\bprint\(")


def swift_compiler():
    """The reason no Swift compiler is here, or None."""
    if shutil.which("xcrun") is None:
        return "xcrun is not here, so there is no Swift compiler"
    found = subprocess.run(["xcrun", "--find", "swiftc"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
    return None if found.returncode == 0 else "xcrun finds no swiftc"


NO_SWIFT = swift_compiler()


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


def without_comments(text):
    return "\n".join(line for line in text.splitlines() if not line.strip().startswith("//"))


class TheFiles(unittest.TestCase):
    """The module's files as text."""

    def test_each_file_the_module_owns_is_inside_its_guard(self):
        starter = json.loads((STARTER / "starter.json").read_text())
        self.assertEqual(starter["module_files"]["intelligence"], list(MODULE_FILES))
        for name in MODULE_FILES:
            if name == "Shared/IntelligencePhase.swift":
                continue  # The workshop writes the chart from core/statechart/app.json.
            lines = (STARTER / name).read_text().splitlines()
            self.assertEqual(lines[0], "#if MODULE_INTELLIGENCE", name)
            self.assertEqual(lines[-1], "#endif", name)
        runner = RUNNER.read_text().splitlines()
        self.assertEqual((runner[0], runner[-1]), ("#if MODULE_INTELLIGENCE", "#endif"))

    def test_the_model_framework_is_imported_where_it_exists_and_nowhere_else(self):
        """SystemLanguageModel is marked unavailable on watchOS, and Shared/ is compiled into the Watch app."""
        owner = OWNER.read_text()
        self.assertRegex(owner, r"#if canImport\(FoundationModels\) && !os\(watchOS\)\nimport FoundationModels\n#endif\n")
        self.assertEqual(owner.count("import FoundationModels"), 1)
        for name in MODULE_FILES[2:]:
            self.assertNotIn("FoundationModels", (STARTER / name).read_text(), name)
        contract = json.loads((ROOT / "modules" / "intelligence" / "contract.json").read_text())
        self.assertEqual(sorted(contract["frameworks"]), ["FoundationModels", "SwiftUI"])
        self.assertNotIn("watchos", contract["hosts"])

    def test_nothing_leaves_the_device_and_nothing_is_saved_or_logged(self):
        for path in (OWNER, VIEWS):
            text = without_comments(path.read_text())
            self.assertIsNone(LEAVES_THE_DEVICE.search(text), f"{path.name}: {LEAVES_THE_DEVICE.search(text)}")
            self.assertIsNone(KEEPS_SOMETHING.search(text), f"{path.name}: {KEEPS_SOMETHING.search(text)}")
        contract = json.loads((ROOT / "modules" / "intelligence" / "contract.json").read_text())
        self.assertEqual((contract["capabilities"], contract["info_plist"], contract["targets"]), ([], [], []))

    def test_the_live_model_is_given_the_instructions_and_the_text_as_two_things(self):
        owner = OWNER.read_text()
        self.assertIn("LanguageModelSession(model: model, instructions: request.instructions)", owner)
        self.assertRegex(owner, r"streamResponse\(\s*to: request\.prompt")
        for name in ("titleInstructions", "summaryInstructions"):
            block = re.search(rf'static let {name} = """\n(.*?)\n\s*"""', owner, re.DOTALL)
            self.assertIsNotNone(block, name)
            self.assertNotIn("\\(", block.group(1), f"{name} has a place for text to go")

    def test_the_module_is_in_the_catalog_and_in_the_schema(self):
        catalog = json.loads((ROOT / "config" / "catalog.json").read_text())
        schema = json.loads((ROOT / "config" / "schema" / "product.schema.json").read_text())
        self.assertIn("intelligence", json.dumps(catalog["modules"]))
        self.assertIn("intelligence", json.dumps(schema))

    def test_the_interface_says_the_device_wrote_it_and_cites_apples_page(self):
        views = VIEWS.read_text()
        self.assertIn("Written by your device.", views)
        readme = (ROOT / "modules" / "intelligence" / "README.md").read_text()
        self.assertIn("https://developer.apple.com/design/human-interface-guidelines/generative-ai", readme)

    def test_the_runner_names_are_tests_in_the_swift_file_too(self):
        names = re.findall(r'^\s+\("(\w+)", \{', RUNNER.read_text(), re.MULTILINE)
        self.assertGreaterEqual(len(names), 12)
        swift = SWIFT_TESTS.read_text()
        for name in names:
            self.assertRegex(swift, rf"func {name}\(", f"{name} is in the runner and not in IntelligenceTests.swift")


class WithoutTheModule(unittest.TestCase):
    def test_an_app_with_no_module_has_no_intelligence_code(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([], platforms=("ios", "macos", "watchos")))
            for name in MODULE_FILES:
                self.assertFalse((output / name).exists(), name)
            for name, path in code(output).items():
                text = path.read_text(errors="replace")
                for word in MODULE_NAMES:
                    self.assertNotIn(word, text, f"{name} names {word}")
            self.assertNotIn("MODULE_INTELLIGENCE", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            self.assertNotIn("## The suggestion", (output / "docs" / "ux" / "STATES.md").read_text())
            self.assertEqual(check(output).returncode, 0)

    def test_the_one_action_added_to_the_results_is_inside_the_modules_guard(self):
        model = (STARTER / "Shared" / "FirstTask.swift").read_text()
        self.assertRegex(model, r"#if MODULE_INTELLIGENCE\n(?:(?!#endif).*\n)*?\s+func rename\(")


class WithTheModule(unittest.TestCase):
    def test_the_files_are_generated_and_the_project_compiles_them_with_the_flag(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(["intelligence"], platforms=("ios", "macos", "watchos")))
            for name in MODULE_FILES:
                self.assertTrue((output / name).is_file(), name)
            self.assertIn("MODULE_INTELLIGENCE", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            self.assertEqual(check(output).returncode, 0)

    def test_the_suggestion_is_a_region_of_the_statechart_with_a_page_and_code(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(["intelligence"]))
            self.assertIn("## The suggestion", (output / "docs" / "ux" / "STATES.md").read_text())
            region = (output / "Shared" / "IntelligencePhase.swift").read_text()
            for phase in ("idle", "writing", "written", "blocked"):
                self.assertRegex(region, rf"case {phase}\b", phase)
            # Nothing moves from written to idle except taking it or leaving it.
            self.assertIn("case (.written, .taken): .idle\n", region)
            self.assertIn("case (.written, .left): .idle\n", region)
            self.assertNotIn("case (.writing, .taken)", region)
            owner = (output / "Shared" / "Intelligence.swift").read_text()
            self.assertEqual(re.findall(r"phase = (?!IntelligencePhase\.idle\n).*", owner), ["phase = next }"])

    def test_the_catalog_holds_each_string_the_module_shows(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(["intelligence"]))
            catalog = localization.read_catalog(output / "Shared" / "Localizable.xcstrings")
            self.assertEqual(localization.problems(catalog, localization.folder_lookups(output)), [])
            keys = {localization.normal(key) for key in catalog["strings"]}
            for key in ("Suggest Title", "Use Title", "Summarize", "Suggestion ready"):
                self.assertIn(key, keys, key)


@unittest.skipIf(NO_SWIFT is not None, NO_SWIFT or "")
class TheSwiftOwner(unittest.TestCase):
    """The owner, compiled with its chart and a runner, against a scripted model."""

    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp())
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        # The chart is the workshop's own output, so the owner is built from what an app gets.
        output = generate(cls.folder, selection(["intelligence"]))
        cls.runner = cls.folder / "runner"
        sources = [str(OWNER), str(output / "Shared" / "IntelligencePhase.swift"), str(RUNNER)]
        built = subprocess.run(["xcrun", "swiftc", *FLAGS, "-D", "MODULE_INTELLIGENCE", *sources, "-o", str(cls.runner)],
                               capture_output=True, text=True, check=False, timeout=limits.SUITE)
        if built.returncode != 0:
            why = "The intelligence owner and its runner do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)

    def run_checks(self, *names):
        """Runs the named checks and asserts that each one printed `ok`."""
        result = subprocess.run([str(self.runner), "run", *names], capture_output=True, text=True, check=False, timeout=limits.SUITE)
        print(result.stdout, file=sys.stderr, end="")
        failed = [line for line in result.stdout.splitlines() if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        passed = {line[3:] for line in result.stdout.splitlines() if line.startswith("ok ")}
        self.assertEqual(set(names) - passed, set(), "A check did not run.")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_every_check_passes(self):
        listed = subprocess.run([str(self.runner), "list"], capture_output=True, text=True, check=False, timeout=limits.TOOL).stdout.split()
        self.assertGreaterEqual(len(listed), 12)
        self.run_checks(*listed)

    def test_nothing_changes_until_the_person_takes_the_suggestion(self):
        self.run_checks("aSuggestionAppearsAsItIsWrittenAndWaitsForThePerson", "nothingIsHandedBackUntilThePersonTakesIt",
                        "stoppingHalfwayKeepsTheWordsEndsTheStreamAndChangesNothing", "aRefusalSaysSoAndChangesNothing")

    def test_the_person_s_text_is_data_and_never_joins_the_instructions(self):
        self.run_checks("theInstructionsAreTheSameForEveryTitleAndHoldNothingThePersonWrote",
                        "theScriptedModelIsSentTheInstructionsAndTheTextApart", "textThatHoldsTheMarksCannotEndItsOwnData",
                        "aSummaryKeepsTheTitlesApartFromItsInstructionsToo")

    def test_each_reason_the_model_is_not_there_is_a_state_and_the_model_is_not_asked(self):
        self.run_checks("eachUnavailableReasonStopsBeforeTheDeviceIsAsked", "aDeviceWithoutTheModelIsOfferedNoActionAndEveryOtherReasonIsExplained",
                        "aTitleTooLongIsRefusedBeforeTheDeviceIsAsked")

    def test_stopping_and_the_time_limit_end_the_stream_and_a_left_suggestion_writes_nothing_more(self):
        self.run_checks("stoppingHalfwayKeepsTheWordsEndsTheStreamAndChangesNothing", "stoppingBeforeAnyWordsLeavesNothing",
                        "aRequestThatNeverEndsStopsAtTheTimeLimit", "aSuggestionLeftBehindNeverWritesIntoTheNextOne")

    def test_a_long_list_is_cut_to_its_newest_results(self):
        self.run_checks("aLongListIsCutToItsNewestResultsAndSaysSo")


if __name__ == "__main__":
    unittest.main()
