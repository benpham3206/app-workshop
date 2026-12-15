"""`tools/readiness.py --json`: findings an agent can act on without reading a sentence.

The document is held to `core/contracts/findings.schema.json`. An id is a promise to whoever
reads it: HELD and RULE_IDS list every one, so renaming one is a visible change.
"""

import inspect
import json
import os
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import limits  # noqa: E402
import readiness  # noqa: E402
import scaffold  # noqa: E402
from validate import schema  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
SCHEMA = ROOT / "core" / "contracts" / "findings.schema.json"
REPAIR = Path(__file__).resolve().parent / "fixtures" / "repair_findings.py"
GATES = "docs/quality/gates.json"
PROJECT = "App.xcodeproj/project.pbxproj"
CHECKLIST = "docs/release/CHECKLIST.md"

# Every id the tool itself gives a finding.
HELD = """
app-files-unscanned arbitrary-loads birth-date-reason-missing broken-link bundle-id-example checks-off-entry console-output contrast
contrast-advice copy copy-advice empty-link encryption-decision-missing encryption-mismatch
encryption-not-scanned entitlement-missing factory-data first-run-data-missing gate-evidence-missing gate-open gate-without-evidence
info-plist-key-missing invalid-gate launch-switch layout missing-file missing-gate module-path no-platforms
placeholder-art placeholder-icon plain-http plan-stale platform-path privacy-data-missing
privacy-data-undeclared privacy-manifest-missing privacy-tracking-undeclared purpose-string-missing
required-reason-api scaffold-record secret-file-tracked secret-in-file secret-scan-not-run store-link-missing
store-unlisted
tool-missing unfilled-token unreadable-data unreadable-document unreadable-privacy-manifest
""".split()
# Every id a finding takes from resources/rules.json. A new rule needs no line here; a renamed or
# dropped one does.
RULE_IDS = """
adaptive-color ar-supported arkit-full-space both-appearances camera-purpose detached-task fixed-date-format
hands-purpose headphone-motion-purpose main-camera-entitlement model-availability object-capture-supported
observation pcc-entitlement permission-in-context private-error-description reduce-motion resizable
scene-depth-supported scene-reconstruction-supported splat-gpu-family splat-rendering-changed
splat-thermal-state status-bar-visible text-style unchecked-sendable watch-progress world-sensing-purpose
func-accentColor func-accessibility-activationPoint func-accessibility-addTraits func-accessibility-hidden
func-accessibility-hint func-accessibility-identifier func-accessibility-inputLabels func-accessibility-label
func-accessibility-removeTraits func-accessibility-sortPriority func-accessibility-value func-actionSheet
func-alert-content func-autocapitalization func-bordered func-collapsible func-colorScheme
func-coordinateSpace-name func-cornerRadius func-deleteAllData func-disableAutocorrection
func-dropDestination-isTargeted func-edgesIgnoringSafeArea func-foregroundColor
func-inset-alternatesRowBackgrounds func-listRowPlatterColor func-menuButtonStyle func-navigationBarHidden
func-navigationBarItems func-navigationBarTitle func-navigationViewStyle func-onLongPressGesture-pressing
func-resetSectionOrder-for func-searchable-suggestions func-statusBar func-statusBarHidden func-tabItem
func-toolbar-for type-ActionSheet type-Alert type-AnimatableModifier type-BorderedButtonMenuStyle
type-BorderlessButtonMenuButtonStyle type-BorderlessButtonMenuStyle type-BorderlessPullDownMenuButtonStyle
type-CarouselTabViewStyle type-ColumnNavigationViewStyle type-ContentSizeCategory type-ControlActiveState
type-DefaultMenuButtonStyle type-DefaultNavigationViewStyle type-DoubleColumnNavigationViewStyle
type-FileDocument type-FileDocumentConfiguration type-FileDocumentReadConfiguration
type-FileDocumentWriteConfiguration type-MagnificationGesture type-MenuButton type-MenuButtonStyle
type-NavigationView type-NavigationViewStyle type-PopUpButtonPickerStyle type-PresentationMode
type-PullDownMenuButtonStyle type-ReferenceFileDocument type-ReferenceFileDocumentConfiguration
type-RotationGesture type-RoundedBorderTextFieldStyle type-SquareBorderTextFieldStyle
type-StackNavigationViewStyle var-borderedButton var-borderlessButton var-controlActiveState
var-disableAutocorrection var-navigationBarLeading var-navigationBarTrailing var-presentationMode
var-roundedBorder var-sizeCategory var-squareBorder
""".split()

# A palette whose quiet text does not read, with an accent that reads only as a large label in Dark.
FAINT = {
    "light": {"page": "#FFFFFF", "surface": "#F6F3EC", "line": "#DCD6C8", "quiet": "#9A9A9A",
              "text": "#0E0E0D", "accent": "#C83E2B"},
    "dark": {"page": "#0E0E0D", "surface": "#1C1C1A", "line": "#3A3936", "quiet": "#DCD6C8",
             "text": "#F6F3EC", "accent": "#C83E2B"},
}
FIXED_FONT = 'import SwiftUI\n\nlet dial = Text("12").font(.system(size: 40))\n'
FAKE_KEY = "sk_" + "fakeFixture1234567890"


def git(app, *arguments):
    subprocess.run(["git", "-C", str(app), *arguments], check=True, capture_output=True, timeout=limits.GIT)


def run(app, *arguments, env=None):
    return subprocess.run([sys.executable, str(app / "tools" / "readiness.py"), *arguments],
                          check=False, cwd=app, capture_output=True, text=True, env=env, timeout=limits.TOOL)


def edit(app, relative, old, new):
    path = app / relative
    text = path.read_text(encoding="utf-8")
    assert old in text, f"{relative} has no {old!r}"
    path.write_text(text.replace(old, new, 1), encoding="utf-8")


def rewrite(app, relative, change):
    path = app / relative
    data = json.loads(path.read_text(encoding="utf-8"))
    change(data)
    path.write_text(json.dumps(data), encoding="utf-8")


def reviewed(app):
    edit(app, CHECKLIST, "| Reviewed for this release | No |", "| Reviewed for this release | Yes |")


def xml_project(app, encryption="NO"):
    """An Xcode project as an XML property list, which every system can read."""
    settings = {"SUPPORTED_PLATFORMS": "iphoneos", "GENERATE_INFOPLIST_FILE": "YES",
                "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption": encryption}
    objects = {
        "root": {"isa": "PBXProject", "targets": ["app"], "buildConfigurationList": "all"},
        "all": {"isa": "XCConfigurationList", "buildConfigurations": ["base"]},
        "base": {"isa": "XCBuildConfiguration", "name": "Release", "buildSettings": {}},
        "app": {"isa": "PBXNativeTarget", "name": "Phone", "buildConfigurationList": "one",
                "productType": "com.apple.product-type.application"},
        "one": {"isa": "XCConfigurationList", "buildConfigurations": ["release"]},
        "release": {"isa": "XCBuildConfiguration", "name": "Release", "buildSettings": settings},
    }
    (app / PROJECT).write_bytes(plistlib.dumps({"rootObject": "root", "objects": objects}))


class App(unittest.TestCase):
    """A starter app with the mascot, whose art is a placeholder, staged in Git."""

    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory()
        config = Path(cls.directory.name) / "selection.json"
        config.write_text(json.dumps({**json.loads(EXAMPLE.read_text()), "modules": ["mascot"], "options": {}}))
        cls.template = Path(cls.directory.name) / "app"
        assert scaffold.main(["generate", "--config", str(config), "--output", str(cls.template), "--starter", "apple"]) == 0
        git(cls.template, "init", "--quiet")
        git(cls.template, "add", ".")

    @classmethod
    def tearDownClass(cls):
        cls.directory.cleanup()

    def app(self, tracked=True):
        """A fresh copy of the app, with or without its Git repository."""
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        app = Path(directory.name) / "app"
        shutil.copytree(self.template, app, ignore=None if tracked else shutil.ignore_patterns(".git"))
        return app

    def document(self, app, *arguments):
        """Run with --json and hold what it printed to the schema."""
        result = run(app, "--json", *arguments)
        self.assertEqual(result.stderr, "")
        try:
            found = json.loads(result.stdout)
        except ValueError:
            self.fail(f"standard output is not one JSON document:\n{result.stdout}")
        self.assertEqual(schema.problems(found, json.loads(SCHEMA.read_text())), [])
        self.assertEqual(found["exit_code"], result.returncode)
        for check in found["checks"]:
            self.assertEqual("reason" in check, check["state"] != "ran", check)
        return found

    def states(self, document):
        return {check["id"]: check["state"] for check in document["checks"]}

    def only(self, document, identifier):
        found = [finding for finding in document["findings"] if finding["id"] == identifier]
        self.assertEqual(len(found), 1, document["findings"])
        return found[0]


class TheDocument(App):
    def test_a_clean_app_gives_an_empty_list_and_exit_0(self):
        document = self.document(self.app())
        self.assertEqual(document["findings"], [])
        self.assertEqual(document["exit_code"], 0)
        states = self.states(document)
        for check in ("structure", "gates", "plan", "app-code", "secret-scan"):
            self.assertEqual(states[check], "ran", check)
        self.assertEqual(states["colors"], "not_run", "this product picks no colors, so none were measured")
        self.assertEqual({gate["status"] for gate in document["gates"]}, {"open"})

    def test_a_check_that_did_not_run_is_a_state_with_its_reason(self):
        document = self.document(self.app(tracked=False))
        self.assertEqual(self.states(document)["secret-scan"], "not_run")
        reason = next(check["reason"] for check in document["checks"] if check["id"] == "secret-scan")
        self.assertIn("Git worktree is unavailable", reason)
        secrets = self.document(self.app(tracked=False), "--scan-secrets")
        self.assertEqual((secrets["exit_code"], self.states(secrets)), (3, {"secret-scan": "not_run"}))
        self.assertNotIn("gates", secrets, "gates that were not read are left out, never listed as none")

    def test_checks_that_cannot_read_the_plan_are_not_run(self):
        app = self.app()
        (app / "resources" / "plan.json").write_text("[]")
        states = self.states(self.document(app))
        for check in ("plan", "colors", "app-code"):
            self.assertEqual(states[check], "not_run", check)
        states = self.states(self.document(app, "--release"))
        self.assertEqual(states["listing"], "not_run")

    def test_gates_that_cannot_be_read_are_not_run(self):
        app = self.app()
        (app / GATES).write_text("{")
        document = self.document(app)
        self.assertEqual(self.states(document)["gates"], "not_run")
        self.assertNotIn("gates", document)

    def test_an_app_with_no_swift_has_no_app_code_to_check(self):
        app = self.app()
        for path in app.rglob("*.swift"):
            path.unlink()
        self.assertEqual(self.states(self.document(app))["app-code"], "not_run")

    def test_a_rule_turned_off_is_a_state_with_the_builders_reason(self):
        app = self.app()
        reason = "The dial draws digits that must fit at one size."
        rewrite(app, "product.json", lambda spec: spec.update(checks_off=[{"id": "text-style", "why": reason}]))
        self.assertEqual(scaffold.main(["update", "--project", str(app), "--apply"]), 0)
        (app / "App" / "Added.swift").write_text(FIXED_FONT + "let ink = Color(red: 0.1, green: 0.2, blue: 0.3)\n")
        document = self.document(app)
        self.assertIn({"id": "text-style", "state": "off", "reason": reason}, document["checks"])
        self.assertEqual([finding["id"] for finding in document["findings"]], ["adaptive-color"])

    def test_a_finding_names_the_line_the_fix_and_the_page(self):
        app = self.app()
        (app / "App" / "Added.swift").write_text(
            'import Contacts\nimport SwiftUI\nlet dial = Text("12").font(.system(size: 40))\n'
            'let shout = Text("Elevate your day")\nlet failed = Text("Error 329347")\n'
            "let size = UIScreen.main.bounds\nlet people = CNContactStore()\n")
        document = self.document(app)
        font = self.only(document, "text-style")
        self.assertEqual((font["file"], font["line"], font["level"]), ("App/Added.swift", 3, "fail"))
        self.assertTrue(font["fix"].startswith("Use a text style"), font)
        self.assertEqual(font["source"]["url"], "https://developer.apple.com/design/human-interface-guidelines/typography")
        self.assertRegex(font["source"]["checked"], r"^\d{4}-\d{2}-\d{2}$")
        advice, failure = self.only(document, "copy-advice"), self.only(document, "copy")
        self.assertEqual((advice["level"], advice["line"]), ("note", 4))
        self.assertNotIn("source", advice, "a rule that quotes no sentence names no page")
        self.assertEqual(failure["source"]["url"], "https://developer.apple.com/design/human-interface-guidelines/alerts")
        self.assertEqual((self.only(document, "layout")["line"], self.only(document, "layout")["file"]), (6, "App/Added.swift"))
        purpose = self.only(document, "purpose-string-missing")
        self.assertEqual((purpose["subject"], purpose["line"]), ("NSContactsUsageDescription", 7))

    def test_each_way_to_keep_something_outside_the_list_is_found(self):
        app = self.app()
        kept = ('let folder = URL.documentsDirectory', 'let scratch = NSTemporaryDirectory()',
                '@AppStorage("note") var note = ""', 'UserDefaults.standard.set(true, forKey: "seen")',
                'let container = try ModelContainer(for: Note.self)', 'SecItemAdd(query as CFDictionary, nil)')
        source = app / "App" / "Added.swift"
        source.write_text("\n".join(kept) + "\n")

        found = [(finding["id"], finding["file"], finding["line"]) for finding in self.document(app)["findings"]
                 if finding["id"] == "store-unlisted"]
        self.assertEqual(found, [("store-unlisted", "App/Added.swift", number) for number in range(1, len(kept) + 1)])

        source.write_text("\n".join(line + "  // not stored: the person never made this" for line in kept) + "\n")
        self.assertNotIn("store-unlisted", {finding["id"] for finding in self.document(app)["findings"]})

        source.write_text("#if MEASURE\n" + "\n".join(kept) + "\n#endif\n")
        self.assertNotIn("store-unlisted", {finding["id"] for finding in self.document(app)["findings"]})

    def test_a_key_by_another_name_is_followed_to_the_list_of_stores(self):
        app = self.app()
        (app / "Shared" / "Declared.swift").write_text("enum Declared {\n    static let key = Store.Key.badgeCount\n}\n")
        source = app / "App" / "Added.swift"

        def lines(text):
            source.write_text(text)
            return [finding["line"] for finding in self.document(app)["findings"]
                    if finding["id"] == "store-unlisted" and finding["file"] == "App/Added.swift"]

        for kept in ('UserDefaults.standard.set(note, forKey: key)', 'store.set(note, forKey: Self.key)',
                     '@AppStorage(key) var note = ""', 'store.set(note, forKey: "note." + id)',
                     'store.set(note, forKey: Elsewhere.key)'):
            with self.subTest(kept):
                self.assertEqual(lines(f'let key = "private.note"\n{kept}\n'), [2])
        # A name that stands for a declared key is the declared key, here or in another type.
        self.assertEqual(lines("static let key = Store.Key.badgeCount\nstore.set(1, forKey: key)\nstore.set(1, forKey: Self.key)\n"
                               "@AppStorage(Declared.key) var count = 0\nstore.set(1, forKey: Store.Key.badgeCount)\n"), [])
        # A file where the name means both cannot be read line by line, so it has to say.
        self.assertEqual(lines('static let key = Store.Key.badgeCount\nlet key = "private.note"\nstore.set(1, forKey: key)\n'), [3])
        # Taking a value out keeps nothing.
        self.assertEqual(lines('store.removeObject(forKey: key)\nlet old = store.bool(forKey: key)\n'), [])

    def test_an_app_without_a_list_of_stores_is_not_held_to_one(self):
        app = self.app()
        (app / "Shared" / "Stores.swift").unlink()
        (app / "App" / "Added.swift").write_text("let folder = URL.documentsDirectory\n")
        self.assertNotIn("store-unlisted", {finding["id"] for finding in self.document(app)["findings"]})

    def test_advice_alone_does_not_fail(self):
        app = self.app()
        (app / "App" / "Added.swift").write_text('import SwiftUI\nlet shout = Text("Elevate your day")\n')
        document = self.document(app)
        self.assertEqual(([finding["level"] for finding in document["findings"]], document["exit_code"]), (["note"], 0))

    def test_json_does_not_go_with_explain(self):
        result = run(self.app(), "--json", "--explain", "text-style")
        self.assertEqual((result.returncode, result.stdout), (2, ""))
        self.assertIn("--json", result.stderr)


class EveryId(App):
    """One planted fault or more for each id the tool can give."""

    def documents(self, app):
        (app / "tools" / "icon_plan.py").unlink()
        with (app / "README.md").open("a") as stream:
            stream.write("\n[gone](docs/nowhere.md)\n[empty]( )\n{{LEFTOVER}}\n")
        (app / "docs" / "product" / "NOTES.md").write_bytes(b"\xff\xfe\x00")

        def gates(data):
            data["gates"][0]["status"] = "done"
            data["gates"][1].update(status="done", evidence=["docs/absent.md"])
            data["gates"][2]["status"] = "maybe"
            del data["gates"][-1]
        rewrite(app, GATES, gates)
        return (), {"missing-file", "broken-link", "empty-link", "unfilled-token", "unreadable-document",
                    "gate-without-evidence", "gate-evidence-missing", "invalid-gate", "missing-gate"}

    def no_platforms(self, app):
        rewrite(app, ".apple-scaffold.json", lambda data: data["selection"].update(platforms=[], modules=["../x"]))
        return (), {"no-platforms", "module-path"}

    def platform_path(self, app):
        rewrite(app, ".apple-scaffold.json", lambda data: data["selection"].update(platforms=["../x"]))
        return (), {"platform-path"}

    def scaffold_record(self, app):
        (app / ".apple-scaffold.json").write_text("{")
        return (), {"scaffold-record"}

    def plan_file(self, app):
        (app / "resources" / "plan.json").write_text("[]")
        return (), {"unreadable-data"}

    def spec_changed(self, app):
        rewrite(app, "product.json", lambda spec: spec.update(checks_off=[{"id": "secret-scan", "why": "x" * 20}]))
        return (), {"plan-stale", "checks-off-entry"}

    def tool_gone(self, app):
        (app / "tools" / "canonical_json.py").unlink()
        return (), {"tool-missing", "missing-file"}

    def factory_data(self, app):
        rewrite(app, "resources/plan.json", lambda plan: plan.update(gates=[1]))
        return (), {"factory-data"}

    def unscannable(self, app):
        (app / "App" / "Folder.swift").mkdir()
        return (), {"app-files-unscanned"}

    def code(self, app):
        (app / "App" / "Added.swift").write_text(
            "import Contacts\nimport SwiftUI\n"
            'let shout = Text("Elevate your day")\nlet failed = Text("Error 329347")\n'
            'let dial = Text("12").font(.system(size: 40))\n'
            "func faults() {\n"
            '    print("x")\n    _ = URL(string: "http://example.org")\n    _ = ProcessInfo.processInfo.arguments\n'
            "    _ = UIScreen.main.bounds\n    _ = CNContactStore()\n    _ = CKContainer.default()\n"
            "    _ = BGTaskScheduler.shared\n    _ = fileModificationDate\n    _ = URL.documentsDirectory\n}\n")
        (app / "App" / "Extra.plist").write_text("<plist><dict><key>NSAllowsArbitraryLoads</key><true/></dict></plist>\n")
        manifest = "App/PrivacyInfo.xcprivacy"
        edit(app, manifest, "<false/>", "<true/>")
        edit(app, manifest, "<key>NSPrivacyCollectedDataTypes</key>\n\t<array/>",
             "<key>NSPrivacyCollectedDataTypes</key>\n\t<array><dict><key>NSPrivacyCollectedDataType</key>"
             "<string>NSPrivacyCollectedDataTypeName</string></dict></array>")
        return (), {"copy", "copy-advice", "text-style", "console-output", "plain-http", "launch-switch", "layout",
                    "purpose-string-missing", "entitlement-missing", "info-plist-key-missing", "required-reason-api",
                    "arbitrary-loads", "privacy-tracking-undeclared", "privacy-data-undeclared", "store-unlisted"}

    def bad_manifest(self, app):
        (app / "App" / "PrivacyInfo.xcprivacy").write_text("<plist")
        return (), {"unreadable-privacy-manifest"}

    def no_manifest(self, app):
        for path in app.rglob("PrivacyInfo.xcprivacy"):
            path.unlink()
        return (), {"privacy-manifest-missing"}

    def owed_data(self, app):
        item = {"manifest_key": "NSPrivacyCollectedDataTypeEmailAddress", "label": "Email address", "in_app_manifest": True}
        rewrite(app, "resources/plan.json", lambda plan: plan["privacy"].update(collected=[item]))

        def gates(data):
            next(gate for gate in data["gates"] if gate["id"] == "privacy").update(status="done", evidence=["README.md"])
        rewrite(app, GATES, gates)
        return (), {"privacy-data-missing"}

    def first_run(self, app):
        rewrite(app, "product.json", lambda spec: spec.update(first_run=[{"id": "birthday", "kind": "birth-date"}]))
        item = {"manifest_key": "NSPrivacyCollectedDataTypeOtherDataTypes", "label": "Other data", "in_app_manifest": True,
                "declared_by": ["first-run (birthday)"]}
        rewrite(app, "resources/plan.json", lambda plan: plan["privacy"].update(collected=[item]))
        return (), {"birth-date-reason-missing", "first-run-data-missing", "plan-stale"}

    def colors(self, app):
        rewrite(app, "resources/plan.json", lambda plan: plan.update(tokens=FAINT))
        return (), {"contrast", "contrast-advice"}

    def secrets(self, app):
        (app / "AuthKey_TEST.p8").write_text("not a real key\n")
        (app / "notes.txt").write_text(FAKE_KEY + "\n")
        git(app, "add", "--force", "AuthKey_TEST.p8", "notes.txt")
        return (), {"secret-file-tracked", "secret-in-file"}

    def release(self, app):
        shutil.rmtree(app / ".git")
        xml_project(app)
        return ("--release",), {"secret-scan-not-run", "bundle-id-example", "store-link-missing", "placeholder-art",
                                "placeholder-icon", "gate-open", "encryption-decision-missing"}

    def mismatch(self, app):
        xml_project(app, encryption="YES")
        reviewed(app)
        return ("--release",), {"encryption-mismatch"}

    def no_project(self, app):
        (app / PROJECT).write_text("not a property list")
        return ("--release",), {"encryption-not-scanned"}

    SCENARIOS = ("documents", "no_platforms", "platform_path", "scaffold_record", "plan_file", "spec_changed",
                 "tool_gone", "factory_data", "unscannable", "code", "bad_manifest", "no_manifest", "owed_data",
                 "first_run", "colors", "secrets", "release", "mismatch", "no_project")

    def test_every_finding_carries_one_of_the_held_ids(self):
        given = set()
        for name in self.SCENARIOS:
            with self.subTest(name):
                app = self.app()
                arguments, expected = getattr(self, name)(app)
                document = self.document(app, *arguments)
                ids = {finding["id"] for finding in document["findings"]}
                self.assertLessEqual(expected, ids, document["findings"])
                self.assertLessEqual(ids, set(HELD) | set(RULE_IDS), "a finding's id is not held")
                given |= ids
        self.assertEqual(set(HELD) - given, set(), "no planted fault gives these ids")

    def test_the_tool_holds_exactly_these_ids(self):
        self.assertEqual(sorted(readiness.IDS), sorted(HELD))
        self.assertEqual(len(set(readiness.IDS)), len(readiness.IDS), "an id is listed twice")

    def test_no_rule_is_renamed_and_none_takes_a_tools_id(self):
        rules = json.loads((self.template / "resources" / "rules.json").read_text())
        ids = [rule["id"] for rule in rules["apple"] + rules["deprecations"]["rules"]]
        self.assertEqual(set(RULE_IDS) - set(ids), set(), "a held rule id is gone")
        self.assertEqual(set(ids) & set(readiness.IDS), set())
        self.assertEqual(len(set(ids)), len(ids))

    def test_a_finding_without_a_held_id_is_refused(self):
        for identifier in ("", "not-a-held-id"):
            with self.subTest(identifier), self.assertRaises(ValueError):
                readiness.Finding(identifier, "something is wrong", "do something")
        with self.assertRaises(TypeError):
            inspect.signature(readiness.Finding).bind(problem="something is wrong", fix="do something")
        readiness.Finding("missing-file", "something is wrong", "do something")


class ExitCodes(App):
    def both(self, app, code, *arguments):
        with self.subTest(arguments=arguments, code=code):
            self.assertEqual(run(app, *arguments).returncode, code)
            self.assertEqual(self.document(app, *arguments)["exit_code"], code)

    def test_each_exit_code_is_the_same_with_and_without_json(self):
        app = self.app()
        self.both(app, 0)
        self.both(app, 1, "--strict")
        self.both(app, 1, "--release")
        self.both(app, 0, "--scan-secrets")
        (app / "tools" / "icon_plan.py").unlink()
        self.both(app, 2)
        (app / "notes.txt").write_text(FAKE_KEY + "\n")
        git(app, "add", "notes.txt")
        self.both(app, 1, "--scan-secrets")
        self.both(self.app(tracked=False), 3, "--scan-secrets")

    def test_a_release_with_nothing_left_exits_0(self):
        app = self.app()

        def answered(plan):
            plan["product"]["bundle_id"] = "app.neutral.preview"
            plan["links"] = {"support": "https://neutral.app/support/", "privacy": "https://neutral.app/privacy/"}
        rewrite(app, "resources/plan.json", answered)
        rewrite(app, GATES, lambda data: [gate.update(status="done", evidence=["README.md"]) for gate in data["gates"]])
        (app / "resources" / "placeholders.json").write_text("{}")
        xml_project(app)
        reviewed(app)
        self.both(app, 0, "--release")
        self.assertEqual(self.document(app, "--release")["findings"], [])

    def test_explain_and_a_bad_command_line(self):
        app = self.app()
        self.assertEqual(run(app, "--explain", "text-style").returncode, 0)
        self.assertEqual(run(app, "--explain", "no-such-rule").returncode, 2)
        self.assertEqual(run(app, "--no-such-option").returncode, 2)

    def test_help_lists_the_exit_codes(self):
        said = run(self.app(), "--help").stdout
        table = said.split("exit codes:", 1)[-1]
        self.assertIn("exit codes:", said)
        for code, words in (("0", "nothing"), ("1", "--strict"), ("2", "--explain"), ("3", "--scan-secrets")):
            self.assertRegex(table, rf"(?m)^  {code}  .*{words}")


class Prose(App):
    def test_the_release_count_leaves_out_the_rule_footer(self):
        app = self.app()
        (app / "App" / "Added.swift").write_text(FIXED_FONT)
        said = run(app, "--release").stdout
        document = self.document(app, "--release")
        failures = [finding for finding in document["findings"] if finding["level"] == "fail"]
        self.assertIn(readiness.APPLE_FOOTER, said)
        self.assertIn(f"Release: {len(failures)} to do.", said)

    def test_release_reports_no_links_from_a_plan_it_cannot_read(self):
        app = self.app()
        (app / "resources" / "plan.json").write_text("[]")
        said = run(app, "--release").stdout
        self.assertIn("resources/plan.json: not an object", said)
        self.assertNotIn("App Store Connect needs a", said)

    def test_a_placeholder_record_that_cannot_be_read_is_a_finding(self):
        app = self.app()
        (app / "resources" / "placeholders.json").write_text("{")
        result = run(app, "--release")
        self.assertEqual((result.returncode, result.stderr), (1, ""))
        self.assertIn("resources/placeholders.json", result.stdout)
        document = self.document(app, "--release")
        self.assertEqual(self.only(document, "unreadable-data")["file"], "resources/placeholders.json")
        self.assertEqual(self.states(document)["placeholders"], "not_run")


@unittest.skipUnless(shutil.which("make") and sys.platform != "win32", "needs make and a POSIX shell")
class MakeTargets(App):
    def make(self, app, *arguments, python=True, **extra):
        env = {name: value for name, value in os.environ.items()
               if name not in ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "JSON", "PYTHON")}
        chosen = [f"PYTHON={shlex.quote(sys.executable)}"] if python else []
        return subprocess.run(["make", *chosen, *arguments], check=False, cwd=app, capture_output=True, text=True,
                              env={**env, **extra}, timeout=limits.TOOL)

    def test_check_prints_one_document_and_lint_still_fails_it(self):
        app = self.app()
        passed = self.make(app, "check", "JSON=1")
        self.assertEqual(passed.returncode, 0, passed.stderr)
        self.assertEqual(json.loads(passed.stdout)["findings"], [])
        self.assertIn("Format:", passed.stderr, "lint still runs, and says so on standard error")
        (app / "scripts" / "format.sh").write_text('#!/bin/sh\necho "Format: FAIL"\nexit 1\n')
        failed = self.make(app, "check", "JSON=1")
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual(json.loads(failed.stdout)["mode"], "check")
        self.assertIn("Format: FAIL", failed.stderr)

    def test_release_check_prints_one_document(self):
        result = self.make(self.app(), "release-check", "JSON=1")
        self.assertEqual(result.returncode, 2, "make turns the tool's 1 into its own 2")
        document = json.loads(result.stdout)
        self.assertEqual((document["mode"], document["exit_code"]), ("release", 1))

    def test_a_make_above_this_one_adds_no_line(self):
        app = self.app()
        above = app.parent / "above"
        above.mkdir()
        (above / "Makefile").write_text('all:\n\t@$(MAKE) -C "$(APP)" check JSON=1\n')
        result = self.make(above, "all", f"APP={app}")
        self.assertEqual(json.loads(result.stdout)["findings"], [], result.stdout)

    def test_without_json_make_prints_the_commands_it_always_did(self):
        app = self.app()
        for extra in ((), ("JSON=0",)):
            said = self.make(app, "-n", "check", "release-check", *extra, python=False)
            self.assertEqual(said.stdout.splitlines(),
                             ["python3 tools/readiness.py", "./scripts/format.sh lint", "python3 tools/readiness.py --release"])

    def test_the_commands_the_readme_lists_print_a_document(self):
        app = self.app()
        listed = re.findall(r"`make ([a-z-]+) JSON=1`", (app / "README.md").read_text(encoding="utf-8"))
        self.assertEqual(listed, ["check", "release-check"])
        for target in listed:
            self.assertIn("findings", json.loads(self.make(app, target, "JSON=1").stdout))


class Repair(App):
    """One app with four faults of different kinds, fixed or named from the JSON fields alone."""

    def test_the_script_fixes_or_names_each_planted_fault(self):
        app = self.app()
        self.assertEqual((self.document(app)["findings"], run(app).returncode), ([], 0))
        (app / "App" / "Added.swift").write_text(
            'import Contacts\nimport SwiftUI\nlet dial = Text("12").font(.system(size: 40))\nlet people = CNContactStore()\n')
        (app / "tools" / "icon_plan.py").unlink()
        (app / "AuthKey_TEST.p8").write_text("not a real key\n")
        git(app, "add", "--force", "AuthKey_TEST.p8")
        planted = run(app, "--json")
        self.assertEqual(planted.returncode, 2)
        said = subprocess.run([sys.executable, str(REPAIR)], cwd=app, input=planted.stdout,
                              capture_output=True, text=True, check=True, timeout=limits.TOOL).stdout
        self.assertEqual(sorted(line.split(" [")[0] + " [" + line.split("[", 1)[1].split("]")[0] + "]"
                                for line in said.splitlines()),
                         ["By hand: App/Added.swift:3 [text-style]", "Fixed: App/Added.swift:4 [purpose-string-missing]",
                          "Fixed: AuthKey_TEST.p8:- [secret-file-tracked]", "Fixed: tools/icon_plan.py:- [missing-file]"])
        self.assertEqual([finding["id"] for finding in self.document(app)["findings"]], ["text-style"])
        edit(app, "App/Added.swift", ".font(.system(size: 40))", ".font(.largeTitle)")
        clean = self.document(app)
        self.assertEqual((clean["findings"], clean["exit_code"]), ([], 0))


if __name__ == "__main__":
    unittest.main()
