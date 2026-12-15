"""The first run: one question per screen, declared in product.json.

An app that selects the module gets its questions as Swift. An app that does not gets no code for
it. A date of birth is personal data, so the spec says why it is asked, and the privacy manifest
and the plan name it.
"""

import json
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import limits  # noqa: E402
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
OTHER_DATA = "NSPrivacyCollectedDataTypeOtherDataTypes"
CHOICE = {"id": "goal", "kind": "choice", "title": "What brings you here?", "help": "Pick the closest one.",
          "choices": [{"id": "work", "title": "Work"}, {"id": "home", "title": "Home"}]}
DATE = {"id": "start-date", "kind": "date", "title": "When do you want to start?", "help": "You can change this later."}
TEXT = {"id": "name", "kind": "text", "title": "What should we call you?", "help": "This stays on your device.", "optional": True}
AGE = {"id": "age", "kind": "age", "title": "How old are you?", "help": "Apple shares an age range, not your birth date.",
       "age_gates": [13, 16]}
BIRTHDAY = {"id": "birthday", "kind": "birth-date", "title": "When is your birthday?", "help": "Used to set your limits.",
            "why": "The service must not sell lottery tickets to anyone under 18."}
CODE_FOLDERS = ("App", "Shared", "Watch", "Widgets", "AppTests", "AppUITests", "App.xcodeproj", "scripts")


def selection(questions, platforms=("ios", "macos"), modules=("first-run",)):
    spec = json.loads(EXAMPLE.read_text())
    spec.update(platforms=list(platforms), modules=list(modules), options={})
    if questions is not None:
        spec["first_run"] = questions
    return spec


def generate(directory, spec):
    output = Path(directory) / "generated"
    scaffold.generate(spec, output, "apple")
    return output


def check(output):
    return subprocess.run([sys.executable, str(output / "tools" / "readiness.py")], cwd=output,
                          capture_output=True, text=True, check=False, timeout=limits.TOOL)


def collected(output):
    return plistlib.loads((output / "App" / "PrivacyInfo.xcprivacy").read_bytes())["NSPrivacyCollectedDataTypes"]


def plan_of(output):
    return json.loads((output / "resources" / "plan.json").read_text())


def code(output):
    """Every file the app's targets and scripts are built from, by relative path."""
    return {path.relative_to(output).as_posix(): path for folder in CODE_FOLDERS
            for path in (output / folder).rglob("*") if path.is_file()}


class Selection(unittest.TestCase):
    def refused(self, questions, message, **changes):
        with self.assertRaisesRegex(ScaffoldError, message):
            scaffold.validate(selection(questions, **changes))

    def test_every_kind_of_question_validates(self):
        scaffold.validate(selection([CHOICE, DATE, TEXT, AGE, BIRTHDAY]))

    def test_the_module_and_the_questions_come_together(self):
        self.refused(None, "first-run needs at least one question under first_run")
        self.refused([], "first-run needs at least one question under first_run")
        self.refused([TEXT], "first_run has questions, so add first-run to modules", modules=())
        self.refused([TEXT], "first-run needs iOS or iPadOS or macOS", platforms=("watchos",))

    def test_each_question_has_the_keys_its_kind_needs_and_no_others(self):
        self.refused([{**CHOICE, "choices": []}], "goal: a choice question needs choices")
        self.refused([{key: value for key, value in CHOICE.items() if key != "choices"}], "goal: a choice question needs choices")
        self.refused([{**CHOICE, "choices": [{"id": "work", "title": "Work"}, {"id": "work", "title": "Job"}]}],
                     "goal: a choice id repeats")
        self.refused([{**DATE, "choices": CHOICE["choices"]}], "start-date: choices belongs to a choice question")
        self.refused([{**TEXT, "why": "Because we would like to know it."}], "name: why belongs to a birth-date question")
        self.refused([{**TEXT, "age_gates": [13]}], "name: age_gates belongs to an age question")
        self.refused([DATE, DATE], "first_run names start-date twice")

    def test_age_gates_split_ranges_at_least_two_years_wide(self):
        # Apple: "Each range must be at least two years in duration", and there are at most three gates.
        self.refused([{key: value for key, value in AGE.items() if key != "age_gates"}], "age: an age question needs age_gates")
        self.refused([{**AGE, "age_gates": [13, 14]}], "at least two years apart")
        self.refused([{**AGE, "age_gates": [16, 13]}], "at least two years apart")
        self.refused([{**AGE, "age_gates": [1]}], "between 2 and 120")
        self.refused([{**AGE, "age_gates": [8, 13, 16, 18]}], "at most 3")

    def test_a_date_of_birth_needs_a_reason(self):
        self.refused([{key: value for key, value in BIRTHDAY.items() if key != "why"}],
                     "birthday: a birth-date question needs why")
        self.refused([{**BIRTHDAY, "why": "For fun."}], "why")
        self.refused([{**BIRTHDAY, "sends_to": "Our account server in Oregon."}], "birthday: sends_to needs linked")
        self.refused([{**BIRTHDAY, "linked": True}], "birthday: linked needs sends_to")
        scaffold.validate(selection([{**BIRTHDAY, "sends_to": "Our account server in Oregon.", "linked": True}]))

    def test_a_birth_date_asked_as_a_plain_date_or_text_is_refused(self):
        for title in ("When is your birthday?", "What is your date of birth?", "When were you born?", "Your birth date"):
            for question in (DATE, TEXT):
                self.refused([{**question, "title": title}], "use the birth-date kind and say why")
        self.refused([{**TEXT, "help": "Type your birthday."}], "use the birth-date kind and say why")


class Generated(unittest.TestCase):
    def test_an_app_without_the_module_has_none_of_its_code(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection(None, modules=()))
            files = code(output)
            self.assertEqual([name for name in files if "FirstRun" in name], [])
            self.assertEqual(collected(output), [])
            self.assertNotIn("MODULE_FIRST_RUN", files["App.xcodeproj/project.pbxproj"].read_text())
            self.assertNotIn("FirstRun", (output / "docs" / "ux" / "STATES.md").read_text())
            self.assertEqual(list(output.rglob("*.entitlements")), [])
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)

    def test_the_questions_are_written_into_the_app_as_swift(self):
        with tempfile.TemporaryDirectory() as directory:
            questions = [{**CHOICE, "title": 'Say "why" {{NOW}}'}, DATE, TEXT]
            output = generate(directory, selection(questions))
            swift = (output / "App" / "FirstRunQuestions.swift").read_text()
            self.assertIn('title: "Say \\"why\\" {{NOW}}"', swift)
            self.assertIn('kind: .choice([', swift)
            self.assertIn('FirstRunChoice(id: "home", title: "Home")', swift)
            self.assertIn('id: "start-date"', swift)
            self.assertIn('kind: .date', swift)
            self.assertIn('kind: .text, isOptional: true', swift)
            self.assertLess(swift.index('id: "goal"'), swift.index('id: "start-date"'))
            for name in ("App/FirstRun.swift", "App/FirstRunView.swift", "App/FirstRunPhase.swift",
                         "AppTests/FirstRunTests.swift", "AppTests/FirstRunShots.swift"):
                self.assertTrue((output / name).is_file(), name)
            self.assertIn("MODULE_FIRST_RUN", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            self.assertIn("## The first run", (output / "docs" / "ux" / "STATES.md").read_text())
            self.assertEqual(collected(output), [])
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_question_is_just_the_question_unless_the_builder_adds_a_help_line(self):
        bare = {key: value for key, value in DATE.items() if key != "help"}
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([bare]))
            self.assertNotIn("help:", (output / "App" / "FirstRunQuestions.swift").read_text())
            self.assertEqual(check(output).returncode, 0)
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([DATE]))
            self.assertIn('help: "You can change this later.",', (output / "App" / "FirstRunQuestions.swift").read_text())

    def test_a_watch_app_compiles_none_of_the_first_run(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([TEXT], platforms=("ios", "watchos")))
            self.assertEqual([name for name in code(output) if "FirstRun" in name and name.split("/")[0] in ("Shared", "Watch")], [])

    def test_only_an_age_question_brings_the_age_framework_and_its_entitlement(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([TEXT]))
            self.assertEqual([name for name, path in code(output).items()
                              if "DeclaredAgeRange" in path.read_text(errors="replace")], [])
            self.assertEqual(list(output.rglob("*.entitlements")), [])
            self.assertNotIn("CODE_SIGN_ENTITLEMENTS", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            self.assertEqual(plan_of(output)["entitlements"], [])
            self.assertNotIn('mac_unsigned="CODE_SIGN_ENTITLEMENTS="', (output / "scripts" / "run.sh").read_text())
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([AGE]))
            self.assertIn("import DeclaredAgeRange", (output / "App" / "FirstRunAge.swift").read_text())
            entitlements = plistlib.loads((output / "App.entitlements").read_bytes())
            self.assertIs(entitlements["com.apple.developer.declared-age-range"], True)
            self.assertIn("CODE_SIGN_ENTITLEMENTS = App.entitlements;", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            self.assertIn("FIRST_RUN_AGE", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            # Xcode signs this entitlement only with a team, so the ad hoc Mac builds leave it out.
            self.assertIn('mac_unsigned="CODE_SIGN_ENTITLEMENTS="', (output / "scripts" / "run.sh").read_text())
            self.assertIn("DeclaredAgeRange", plan_of(output)["frameworks"])
            self.assertEqual(plan_of(output)["entitlements"], ["com.apple.developer.declared-age-range"])
            self.assertEqual(collected(output), [])
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)
            (output / "App.entitlements").unlink()
            result = check(output)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("com.apple.developer.declared-age-range", result.stdout)

    def test_a_date_of_birth_is_named_in_the_manifest_and_the_privacy_page_input(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([BIRTHDAY]))
            self.assertEqual(collected(output), [{
                "NSPrivacyCollectedDataType": OTHER_DATA, "NSPrivacyCollectedDataTypeLinked": False,
                "NSPrivacyCollectedDataTypeTracking": False,
                "NSPrivacyCollectedDataTypePurposes": ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]}])
            [entry] = plan_of(output)["privacy"]["collected"]
            self.assertEqual((entry["type"], entry["declared_by"], entry["device_only"]),
                             ("other-data-types", ["first-run (birthday)"], True))
            self.assertIn(BIRTHDAY["why"], " ".join(entry["notes"]))
            self.assertIn("Kept on the device", " ".join(entry["notes"]))
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_date_of_birth_that_is_sent_is_not_marked_as_kept_on_the_device(self):
        with tempfile.TemporaryDirectory() as directory:
            sent = {**BIRTHDAY, "sends_to": "Our account server in Oregon.", "linked": True}
            output = generate(directory, selection([sent]))
            [entry] = plan_of(output)["privacy"]["collected"]
            self.assertNotIn("device_only", entry)
            self.assertTrue(entry["linked"])
            self.assertIn("Our account server in Oregon.", " ".join(entry["notes"]))
            self.assertTrue(collected(output)[0]["NSPrivacyCollectedDataTypeLinked"])

    def test_make_check_fails_without_the_reason_or_the_manifest_entry(self):
        with tempfile.TemporaryDirectory() as directory:
            output = generate(directory, selection([BIRTHDAY]))
            manifest = output / "App" / "PrivacyInfo.xcprivacy"
            written = manifest.read_bytes()
            data = plistlib.loads(written)
            data["NSPrivacyCollectedDataTypes"] = []
            manifest.write_bytes(plistlib.dumps(data))
            result = check(output)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(f"PrivacyInfo.xcprivacy does not declare {OTHER_DATA}", result.stdout)
            manifest.write_bytes(written)

            spec_path = output / "product.json"
            spec = json.loads(spec_path.read_text())
            del spec["first_run"][0]["why"]
            spec_path.write_text(json.dumps(spec))
            result = check(output)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("birthday asks for a date of birth and does not say why", result.stdout)


if __name__ == "__main__":
    unittest.main()
