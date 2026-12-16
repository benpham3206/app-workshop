"""A builder turns features on and off in product.json, and a feature that is off does nothing.

`make features` shows every feature, sensor, and check as a checklist, and changes product.json to switch one. The
update that follows never deletes a file, so a file of a feature that is off stays in the app. Each Swift file a
module owns sits behind that module's condition, and so a file left behind builds to nothing. These tests hold
that for every module in the catalog, and hold the edits to product.json to the bytes they should touch.
"""

import contextlib
import io
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import features  # noqa: E402
import leftover  # noqa: E402
import limits  # noqa: E402
import product_edit  # noqa: E402
import readiness  # noqa: E402
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402
from generate import manifest, starter as starters  # noqa: E402
from validate import product  # noqa: E402

CATALOG = scaffold.catalog()
DEFINITION = starters.read_definition("apple")
PLATFORMS = ["ios", "ipados", "macos"]
QUESTIONS = [{"id": "name", "kind": "text", "title": "What should we call you?", "optional": True},
             {"id": "age", "kind": "age", "title": "How old are you?", "age_gates": [13, 16]}]
# What a module needs in product.json besides its name. A first run with no question is no first run.
EXTRAS = {"first-run": {"first_run": QUESTIONS}}
REASON = "The dial draws digits that must fit the face at one size."


def spec(modules=(), **more):
    base = {"schema_version": 2, "product": {"name": "Switch Case", "slug": "switch-case"}, "identity": "calm-precise",
            "platforms": list(PLATFORMS), "modules": list(modules)}
    for name in modules:
        base.update(EXTRAS.get(name, {}))
    return {**base, **more}


def generate(directory, chosen):
    output = Path(directory) / "app"
    scaffold.generate(chosen, output, "apple")
    return output


def run(*arguments):
    """The tool's own `main`, with what it printed and its exit code."""
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = features.main([str(item) for item in arguments])
    return code, out.getvalue(), err.getvalue()


def tree(root):
    root = Path(root)
    return {path.relative_to(root).as_posix(): path.read_bytes() for path in sorted(root.rglob("*"))
            if path.is_file() and path.name != manifest.MANIFEST and "__pycache__" not in path.parts}


def conditions_of(app):
    return {name for found in re.findall(r'SWIFT_ACTIVE_COMPILATION_CONDITIONS = "([^"]*)"',
                                         (app / "App.xcodeproj" / "project.pbxproj").read_text()) for name in found.split()}


class TheChecklist(unittest.TestCase):
    def test_with_no_app_it_lists_every_feature_sensor_and_check_with_nothing_on(self):
        code, said, _ = run()
        self.assertEqual(code, 0)
        for name in (*CATALOG.modules, *CATALOG.sensors, *(rule["id"] for rule in CATALOG.apple_rules["rules"])):
            self.assertRegex(said, rf"(?m)^  \[[ x]\] {re.escape(name)}\s", name)
        for name, module in CATALOG.modules.items():
            self.assertRegex(said, rf"(?m)^  \[ \] {re.escape(name)}\s", f"{name} is on with no app named")
            self.assertIn(" ".join(module["summary"].split()[:3]), said)
        self.assertEqual([line for line in said.splitlines() if len(line) > 100], [], "a line is wider than 100 columns")
        self.assertNotIn("\x1b", said, "color escape codes in a plain list")

    def test_the_checks_with_no_switch_say_so(self):
        said = run()[1]
        for name in ("secret-scan", "entitlements", "privacy-manifest"):
            self.assertRegex(said, rf"(?m)^  \[x\] {name}\s+Always on, and has no switch\.")

    def test_json_gives_the_same_facts_as_data(self):
        data = json.loads(run("--json")[1])
        self.assertEqual([item["id"] for item in data["features"]], list(CATALOG.modules))
        self.assertEqual([item["id"] for item in data["sensors"]], list(CATALOG.sensors))
        self.assertIsNone(data["app"])
        self.assertFalse(any(item["on"] for item in data["features"]))

    def test_with_an_app_it_shows_what_is_on_and_how_many_tests_come_with_it(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, spec(["badges", "mascot"], sensors={"motion": "Count the steps in a walk."},
                                           checks_off=[{"id": "text-style", "why": REASON}]))
            said = run("--project", app)[1]
            data = json.loads(run("--project", app, "--json")[1])
            by = {item["id"]: item for item in data["features"]}
            self.assertRegex(said, r"(?m)^  \[x\] badges\s")
            self.assertRegex(said, r"(?m)^  \[ \] sync\s")
            for name, test_files in (("badges", ["AppTests/BadgesTests.swift"]),
                                     ("mascot", ["AppTests/MascotTests.swift", "AppTests/MascotPlayTests.swift"])):
                written = sum(len(re.findall(r"^\s*@Test\b", (app / path).read_text(), re.MULTILINE)) for path in test_files)
                self.assertGreater(written, 0)
                self.assertEqual(by[name]["tests"], written, f"{name}: the count is not the tests the app holds")
                self.assertIn(f"{written} tests come with it.", said)
            self.assertRegex(said, r"(?m)^  \[x\] motion\s")
            self.assertIn("Why: Count the steps in a walk.", said)
            self.assertRegex(said, r"(?m)^  \[ \] text-style\s")
            self.assertIn(f"Off because: {REASON}", " ".join(said.split()))

    def test_a_file_that_is_not_an_app_is_read_without_a_project_folder(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "mine.json"
            path.write_text(product.dump(spec(["share"])), encoding="utf-8")
            said = run("--config", path)[1]
            self.assertRegex(said, r"(?m)^  \[x\] share\s")
            self.assertEqual(run("--project", directory, "--config", path)[0], 1, "two apps at once")

    @unittest.skipUnless(shutil.which("make"), "make is not here")
    def test_make_passes_the_app_a_reason_and_the_switches_to_the_tool(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, spec(["badges"]))
            reason = "The dial's digits don't scale, and \"scale\" is a bad fit."
            made = subprocess.run(["make", "-s", "features", f"PROJECT={app}", "CHECKS_OFF=text-style", f"WHY={reason}"],
                                  cwd=ROOT, capture_output=True, text=True, check=False, timeout=limits.TOOL)
            self.assertEqual(made.returncode, 0, made.stdout + made.stderr)
            self.assertEqual(json.loads((app / "product.json").read_text())["checks_off"], [{"id": "text-style", "why": reason}])
            listed = subprocess.run(["make", "-s", "features", f"PROJECT={app}", "JSON=1"], cwd=ROOT, capture_output=True,
                                    text=True, check=False, timeout=limits.TOOL)
            self.assertTrue(next(item for item in json.loads(listed.stdout)["checks"] if item["id"] == "text-style")["on"] is False)
            bare = subprocess.run(["make", "-s", "features"], cwd=ROOT, capture_output=True, text=True, check=False, timeout=limits.TOOL)
            self.assertIn("No app is named", bare.stdout, "the default CONFIG was read as a named app")


class TheEditOfProductJson(unittest.TestCase):
    """Only the member that changes is touched. Every other byte of the file is the builder's."""

    CANONICAL = json.dumps(spec(), indent=2) + "\n"
    STYLES = {
        "canonical": CANONICAL,
        "four spaces": CANONICAL.replace("  ", "    "),
        "tabs": CANONICAL.replace("  ", "\t"),
        "windows line ends": CANONICAL.replace("\n", "\r\n"),
        "no final newline": CANONICAL.rstrip("\n"),
        "lists on one line": ('{\n  "schema_version": 2,\n  "product": {"name": "Switch Case", "slug": "switch-case"},\n'
                              '  "identity": "calm-precise",\n  "platforms": ["ios", "ipados", "macos"],\n  "modules": []\n}\n'),
    }

    def test_each_edit_comes_back_to_the_bytes_it_started_from_in_every_style(self):
        for name, text in self.STYLES.items():
            with self.subTest(name):
                doc = product_edit.Product(text)
                doc.set("modules", ["badges"])
                doc.set("options", {"notifications": "apns"}, after=["modules"])
                doc.set("sensors", {"motion": "Count the steps in a walk."}, after=["options"])
                doc.set("checks_off", [{"id": "text-style", "why": REASON}], after=["sensors"])
                grown = json.loads(doc.text)
                self.assertEqual(grown["checks_off"], [{"id": "text-style", "why": REASON}])
                self.assertEqual(list(grown), ["schema_version", "product", "identity", "platforms", "modules", "options",
                                               "sensors", "checks_off"])
                for key in ("checks_off", "sensors", "options"):
                    doc.remove(key)
                doc.set("modules", [])
                self.assertEqual(doc.text, text)
                self.assertFalse(doc.rewritten)

    def test_a_file_on_one_line_is_written_in_the_workshops_layout_and_says_so(self):
        doc = product_edit.Product(json.dumps(spec()))
        doc.set("modules", ["badges"])
        self.assertTrue(doc.rewritten)
        self.assertEqual(json.loads(doc.text)["modules"], ["badges"])
        self.assertTrue(doc.text.startswith('{\n  "schema_version"'))

    def test_a_field_the_edit_does_not_name_stays_as_written_down_to_the_byte(self):
        text = ('{\n    "schema_version": 2,   \n    "product": {"name": "Switch Case",   "slug": "switch-case"},\n'
                '    "identity": "calm-precise",\n    "platforms": ["ios",\n        "macos"],\n    "modules": ["share"],\n'
                '    "links": {"privacy": "https://example.org/p"},\n    "data": [],\n    "contact": {"support_email": "a@example.org"}\n}\n')
        before = {item.key: text[item.start:item.end] for item in product_edit.members(text)}
        doc = product_edit.Product(text)
        doc.set("modules", ["badges", "share"])
        doc.set("checks_off", [{"id": "text-style", "why": REASON}], after=["data", "modules"])
        after = {item.key: doc.text[item.start:item.end] for item in product_edit.members(doc.text)}
        for key in before:
            if key != "modules":
                self.assertEqual(after[key], before[key], f"{key} was touched")
        self.assertEqual(list(after), ["schema_version", "product", "identity", "platforms", "modules", "links", "data",
                                       "checks_off", "contact"])
        doc.remove("checks_off")
        doc.set("modules", ["share"])
        self.assertEqual(doc.text, text)

    def test_a_key_removed_from_the_end_takes_nothing_else_with_it(self):
        doc = product_edit.Product(self.CANONICAL)
        doc.set("options", {"notifications": "apns"}, after=["modules"])
        doc.set("checks_off", [{"id": "text-style", "why": REASON}], after=["options"])
        doc.remove("checks_off")
        self.assertEqual(list(json.loads(doc.text)), ["schema_version", "product", "identity", "platforms", "modules", "options"])
        self.assertEqual(json.loads(doc.text)["platforms"], PLATFORMS)
        self.assertEqual(json.loads(doc.text)["product"], spec()["product"])

    def test_text_that_is_not_an_object_is_refused(self):
        for text in ("", "[1]", "{", '{"a" 1}', '{"a": }'):
            with self.subTest(text), self.assertRaises(ScaffoldError):
                product_edit.members(text)


class TheSwitch(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)

    def app(self, chosen=None):
        return generate(self.directory.name, chosen or spec())

    def changed(self, app):
        return json.loads((app / "product.json").read_text())

    def test_on_and_off_change_product_json_and_say_what_each_brings(self):
        app = self.app()
        code, said, _ = run("--project", app, "--on", "badges,mascot")
        self.assertEqual(code, 0, said)
        self.assertEqual(self.changed(app)["modules"], ["badges", "mascot"])
        self.assertIn("badges: turned on.", said)
        self.assertRegex(said, r"Brings 2 starter files, \d+ tests among them")
        self.assertIn("The selection in product.json changed since the last update.", said)
        self.assertIn("add       App/Badges.swift", said)
        self.assertFalse((app / "App" / "Badges.swift").exists(), "a dry run wrote a file")
        code, said, _ = run("--project", app, "--off", "mascot", "--apply")
        self.assertEqual(code, 0, said)
        self.assertEqual(self.changed(app)["modules"], ["badges"])
        self.assertTrue((app / "App" / "Badges.swift").is_file(), "APPLY=1 did not apply the update")
        self.assertFalse((app / "Shared" / "Mascot.swift").exists(), "a feature that was never applied has files")
        run("--project", app, "--on", "mascot", "--apply")
        self.assertTrue((app / "Shared" / "Mascot.swift").is_file())
        run("--project", app, "--off", "mascot", "--apply")
        self.assertTrue((app / "Shared" / "Mascot.swift").is_file(), "an update deleted a file")

    def test_the_report_says_that_the_files_of_a_feature_that_is_off_do_nothing_and_may_be_deleted(self):
        app = generate(self.directory.name, spec(["badges"]))
        said = run("--project", app, "--off", "badges", "--apply")[1]
        self.assertIn("retired   App/Badges.swift", said)
        self.assertIn("2 retired file(s) belong to a module that is off. Each sits behind its module's condition, so it "
                      "does nothing now, and you may delete it.", said)
        self.assertIn("retired files are never deleted", said)
        # A file from before the files had a condition still builds, and the report says that and not the other.
        path = app / "App" / "Badges.swift"
        path.write_text(path.read_text().replace("#if MODULE_BADGES\n", "", 1).rsplit("#endif", 1)[0])
        again = io.StringIO()
        with contextlib.redirect_stdout(again):
            scaffold.print_update(scaffold.update(app), False, app)
        again = again.getvalue()
        self.assertIn("1 retired file(s) still build: App/Badges.swift (#if MODULE_BADGES).", again)
        self.assertIn("1 retired file(s) belong to a module that is off.", again)

    def test_a_requirement_is_turned_on_with_the_feature_and_said(self):
        modules = {"a": {"requires": []}, "b": {"requires": ["a"]}, "c": {"requires": ["b"]}, "d": {"requires": []}}
        after, events = features.switch_modules(["d"], ["c"], [], modules)
        self.assertEqual(after, ["a", "b", "c", "d"])
        self.assertEqual(events, [("a", "on", "c"), ("b", "on", "c"), ("c", "on", None)])
        self.assertEqual(features.switch_modules(["a", "b", "c"], ["c"], [], modules)[1], [("c", "was-on", None)])

    def test_a_feature_another_one_needs_is_refused_by_name_and_goes_with_it_when_both_go(self):
        modules = {"a": {"requires": []}, "b": {"requires": ["a"]}, "c": {"requires": []}}
        with self.assertRaises(ScaffoldError) as caught:
            features.switch_modules(["a", "b", "c"], [], ["a"], modules)
        self.assertIn("a is needed by b.", str(caught.exception))
        self.assertEqual(features.switch_modules(["a", "b", "c"], [], ["a", "b"], modules)[0], ["c"])

    def test_a_feature_goes_where_the_list_is_in_order_and_last_when_it_is_not(self):
        modules = {name: {"requires": []} for name in "abcd"}
        self.assertEqual(features.switch_modules(["a", "c"], ["b"], [], modules)[0], ["a", "b", "c"])
        self.assertEqual(features.switch_modules(["c", "a"], ["b"], [], modules)[0], ["c", "a", "b"])

    def test_a_feature_with_options_takes_its_default_and_the_line_says_how_to_take_another(self):
        app = self.app()
        said = run("--project", app, "--on", "sync")[1]
        self.assertNotIn("options", self.changed(app), "the default was written down")
        self.assertIn("Its option is cloudkit, the default. To take another: CHOOSE=sync=<supabase|firebase>.", said)
        self.assertEqual(run("--project", app, "--on", "sync", "--choose", "sync=supabase")[0], 0)
        self.assertEqual(self.changed(app)["options"], {"sync": "supabase"})
        self.assertEqual(run("--project", app, "--off", "sync")[0], 0)
        self.assertNotIn("options", self.changed(app), "an option of a module that is off stayed")
        code, _, said = run("--project", app, "--choose", "sync=cloudkit")
        self.assertEqual(code, 1)
        self.assertIn("sync, which is not on", said)
        code, _, said = run("--project", app, "--on", "sync", "--choose", "sync=nonsense")
        self.assertEqual(code, 1)
        self.assertIn("cloudkit, supabase, firebase", said)

    def test_first_run_is_never_turned_on_without_a_question_or_off_over_one(self):
        app = self.app()
        code, _, said = run("--project", app, "--on", "first-run")
        self.assertEqual(code, 1)
        self.assertIn("first-run needs at least one question under first_run", said)
        full = generate(Path(self.directory.name) / "second", spec(["first-run"]))
        code, _, said = run("--project", full, "--off", "first-run")
        self.assertEqual(code, 1)
        self.assertIn("2 question(s) of yours under first_run", said)
        self.assertEqual(self.changed(full), spec(["first-run"]), "a refusal wrote product.json")

    def test_a_refusal_changes_nothing_and_says_so(self):
        app = self.app()
        before = tree(app)
        for arguments in (("--on", "nonsense"), ("--on", "badges", "--off", "badges"), ("--on", "camera"),
                          ("--checks-off", "text-style"), ("--checks-off", "secret-scan", "--why", REASON),
                          ("--checks-off", "no-such-rule", "--why", REASON), ("--checks-on", "no-such-rule")):
            with self.subTest(arguments):
                code, _, said = run("--project", app, *arguments)
                self.assertEqual(code, 1, said)
                self.assertTrue(said.rstrip().endswith("Nothing was changed."), said)
                self.assertEqual(tree(app), before)

    def test_a_platform_that_cannot_host_a_feature_refuses_it_by_the_validators_words(self):
        app = generate(self.directory.name, spec(platforms=["watchos"]))
        code, _, said = run("--project", app, "--on", "badges")
        self.assertEqual(code, 1)
        self.assertIn("badges needs", said)

    def test_a_sensor_needs_a_reason_and_goes_one_at_a_time(self):
        app = self.app()
        self.assertIn("needs the reason a person reads in its permission prompt", run("--project", app, "--on", "motion")[2])
        self.assertIn("One WHY is the reason for one thing", run("--project", app, "--on", "motion,camera", "--why", REASON)[2])
        self.assertEqual(run("--project", app, "--on", "motion", "--why", "Count the steps in a walk.")[0], 0)
        self.assertEqual(self.changed(app)["sensors"], {"motion": "Count the steps in a walk."})
        self.assertEqual(run("--project", app, "--off", "motion")[0], 0)
        self.assertNotIn("sensors", self.changed(app))

    def test_a_check_goes_off_with_a_reason_and_on_again_by_readinesss_rules(self):
        app = self.app()
        before = (app / "product.json").read_bytes()
        code, _, said = run("--project", app, "--checks-off", "text-style")
        self.assertIn("a reason of 0 characters", said)
        code, _, said = run("--project", app, "--checks-off", "secret-scan", "--why", REASON)
        self.assertIn("checks_off cannot turn off secret-scan.", said)
        self.assertEqual(run("--project", app, "--checks-off", "text-style", "--why", REASON)[0], 0)
        self.assertEqual(self.changed(app)["checks_off"], [{"id": "text-style", "why": REASON}])
        self.assertIn("text-style: already off. Its reason stays.", run("--project", app, "--checks-off", "text-style", "--why", REASON)[1])
        self.assertEqual(run("--project", app, "--checks-on", "text-style")[0], 0)
        self.assertEqual((app / "product.json").read_bytes(), before, "product.json is not as it was")
        self.assertIn("secret-scan: always on.", run("--project", app, "--checks-on", "secret-scan")[1])

    def test_every_other_field_stays_and_a_switch_back_returns_the_bytes(self):
        app = self.app()
        text = ('{\n    "schema_version": 2,\n    "product": {"name": "Switch Case", "slug": "switch-case", "one_line": "A case."},\n'
                '    "identity": "calm-precise",\n    "platforms": ["ios", "ipados", "macos"],\n    "modules": ["share"],\n'
                '    "links": {"privacy": "https://example.org/privacy"},\n    "contact": {"support_email": "help@example.org"},\n'
                '    "data": []\n}\n')
        (app / "product.json").write_text(text)
        before = {item.key: text[item.start:item.end] for item in product_edit.members(text)}
        code, said, error = run("--project", app, "--on", "badges,notifications", "--off", "share", "--checks-off",
                                "text-style", "--why", REASON)
        self.assertEqual(code, 0, said + error)
        grown = (app / "product.json").read_text()
        kept = {item.key: grown[item.start:item.end] for item in product_edit.members(grown)}
        for key in before:
            if key != "modules":
                self.assertEqual(kept[key], before[key], f"{key} was touched")
        self.assertEqual(json.loads(grown)["modules"], ["badges", "notifications"])
        self.assertEqual(run("--project", app, "--checks-on", "text-style", "--on", "share", "--off", "badges,notifications")[0], 0)
        self.assertEqual((app / "product.json").read_text(), text)

    def test_config_changes_a_file_and_leaves_the_update_to_the_builder(self):
        path = Path(self.directory.name) / "mine.json"
        path.write_text(product.dump(spec()), encoding="utf-8")
        code, said, _ = run("--config", path, "--on", "badges")
        self.assertEqual(code, 0, said)
        self.assertEqual(json.loads(path.read_text())["modules"], ["badges"])
        self.assertIn("This file has no app yet.", said)
        self.assertNotIn("make update", said.replace("The report of `make update`", ""))
        self.assertEqual(run("--on", "badges")[0], 1, "a switch with no app named")

    def test_json_names_what_changed_and_what_the_update_would_do(self):
        app = self.app()
        data = json.loads(run("--project", app, "--on", "badges", "--json")[1])
        self.assertTrue(data["changed"])
        self.assertIn("App/Badges.swift", data["update"]["add"])
        self.assertEqual(data["lines"][0], "badges: turned on.")


class WhenAFeatureIsOffItDoesNothing(unittest.TestCase):
    """For each module in the catalog: on, off, on. The app made once with no feature is the answer for off."""

    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.never = generate(Path(cls.folder) / "never", spec())
        cls.owned = {}
        for module, option, path in starters.owned(DEFINITION, CATALOG):
            cls.owned.setdefault(module, []).append((option, path))

    def folders_a_target_builds(self, app):
        text = (app / "App.xcodeproj" / "project.pbxproj").read_text()
        return set(re.findall(r"isa = PBXFileSystemSynchronizedRootGroup;\s*path = (\w+);", text))

    def test_each_module_goes_on_off_and_on_again(self):
        for module in CATALOG.modules:
            with self.subTest(module), tempfile.TemporaryDirectory(dir=self.folder) as directory:
                self.one(module, Path(directory))

    def one(self, module, directory):
        with_it = generate(directory / "with", spec([module]))
        app = directory / "builder"
        shutil.copytree(with_it, app)
        mine = {"README.md": "\n<!-- the builder's own line -->\n", "modules/%s/CONTRACT.md" % module: "\nThe builder's note.\n"}
        shipped = [path for _, path in self.owned.get(module, ()) if (with_it / path).is_file() and path.endswith(".swift")]
        for relative, extra in mine.items():
            with (app / relative).open("a") as handle:
                handle.write(extra)
        if shipped:
            # Inside the file's own condition, where a builder writes.
            mine[shipped[0]] = ""
            text = (app / shipped[0]).read_text()
            end = text.rindex("#endif")
            (app / shipped[0]).write_text(text[:end] + "// The builder's own line.\n" + text[end:])
        theirs = {relative: (app / relative).read_bytes() for relative in mine}
        before = set(tree(app))

        # Off. The builder takes out what product.json cannot say without it, as the tool tells them to.
        if module in EXTRAS:
            chosen = json.loads((app / "product.json").read_text())
            for key in EXTRAS[module]:
                del chosen[key]
            (app / "product.json").write_text(product.dump(chosen))
        code, said, error = run("--project", app, "--off", module, "--apply")
        self.assertEqual(code, 0, error + said)
        after = tree(app)
        self.assertLessEqual(before, set(after), "a file was deleted")
        for relative, data in theirs.items():
            self.assertEqual(after[relative], data, f"{relative} is the builder's, and an update changed it")
        left = tree(self.never)
        for relative in ("product.json", "resources/plan.json", "docs/quality/gates.json", "Shared/Localizable.xcstrings",
                         "App/PrivacyInfo.xcprivacy", "Watch/PrivacyInfo.xcprivacy", "App.xcodeproj/project.pbxproj"):
            if relative in left:
                self.assertEqual(after[relative], left[relative], f"{module}: {relative} is not that of an app that never had it")
        for relative, data in left.items():
            if relative not in mine:
                self.assertEqual(after.get(relative), data, f"{module}: {relative} is not that of an app that never had it")
        conflicts = scaffold.update(app)["conflict"]
        self.assertEqual(conflicts, ["README.md"], f"{module}: only the builder's own edit is a conflict")
        self.check_files_left_behind(module, app, set(after) - set(left), said)
        self.check_the_app_itself_is_clean(app)

        # On again. The builder puts their questions back.
        if module in EXTRAS:
            chosen = json.loads((app / "product.json").read_text())
            chosen.update(EXTRAS[module])
            (app / "product.json").write_text(product.dump(chosen))
        code, said, error = run("--project", app, "--on", module, "--apply")
        self.assertEqual(code, 0, error + said)
        again = tree(app)
        for relative, data in tree(with_it).items():
            if relative not in mine:
                self.assertEqual(again.get(relative), data, f"{module}: {relative} is not what the first time made")
        for relative, data in theirs.items():
            self.assertEqual(again[relative], data, f"{relative} is the builder's, and an update changed it")
        self.assertEqual(sorted(scaffold.update(app)["conflict"]), sorted(mine),
                         f"{module}: a conflict that is not the builder's edit, or a missing one")

    def check_files_left_behind(self, module, app, extra, said):
        """Each file the app holds that an app that never had the module lacks builds to nothing, or no target builds it."""
        built = self.folders_a_target_builds(self.never)
        named = {path: (owner, option) for owner, items in self.owned.items() for option, path in items}
        quiet = 0
        for relative in sorted(extra):
            if not relative.endswith(".swift"):
                continue
            owner, option = named.get(relative, (None, None))
            if owner is None:
                self.assertNotIn(relative.split("/")[0], built, f"{module}: {relative} is left behind, built, and owned by no module")
                continue
            self.assertEqual(owner, module, f"{module}: {relative} is left behind, and another module owns it")
            self.assertTrue(leftover.builds_to_nothing((app / relative).read_text(), starters.condition(owner, option)),
                            f"{module}: {relative} is left behind and is not behind {starters.condition(owner, option)}")
            quiet += 1
        self.assertEqual("does nothing now" in said, quiet > 0, f"{module}: the report and the files disagree")

    def check_the_app_itself_is_clean(self, app):
        """The app's own check reads the same as for an app that never had the module."""
        plain = subprocess.run([sys.executable, "-B", str(self.never / "tools" / "readiness.py")], cwd=self.never,
                               capture_output=True, text=True, check=False, timeout=limits.TOOL)
        both = subprocess.run([sys.executable, "-B", str(app / "tools" / "readiness.py")], cwd=app, capture_output=True,
                              text=True, check=False, timeout=limits.TOOL)
        self.assertEqual((both.returncode, both.stdout), (plain.returncode, plain.stdout))


class EveryModuleIsHeld(unittest.TestCase):
    """Over the catalog, so a module added later is held with no new test."""

    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        every = spec(list(CATALOG.modules), sensors={"motion": "Count the steps in a walk."})
        cls.all_on = generate(Path(cls.folder) / "on", every)
        cls.none = generate(Path(cls.folder) / "off", spec())

    def test_every_swift_file_a_module_owns_is_behind_its_condition(self):
        owned = starters.owned(DEFINITION, CATALOG)
        self.assertGreater(len(owned), 30)
        for module, option, path in owned:
            wanted = starters.condition(module, option)
            text = self.all_on.joinpath(path).read_text() if self.all_on.joinpath(path).is_file() else None
            self.assertIsNotNone(text, f"{module}: {path} is not in an app that has every module")
            self.assertTrue(leftover.builds_to_nothing(text, wanted),
                            f"{module}: {path} is not wholly behind `#if {wanted}`, so it still builds when {module} is off")

    def test_the_files_a_module_lists_are_all_in_the_list_the_audit_reads(self):
        listed = {path for _, _, path in starters.owned(DEFINITION, CATALOG)}
        for module, files in DEFINITION["module_files"].items():
            for path in (files if isinstance(files, list) else [item for option in files.values() for item in option]):
                if path.endswith(".swift"):  # A pattern file has no condition to sit behind.
                    self.assertIn(path, listed, f"{module}: {path}")
        self.assertIn(DEFINITION["age"], listed)

    def test_every_condition_a_module_file_waits_for_is_set_with_the_module_and_not_without(self):
        on, off = conditions_of(self.all_on), conditions_of(self.none)
        for module, option, _ in starters.owned(DEFINITION, CATALOG):
            wanted = starters.condition(module, option)
            self.assertIn(wanted, on, f"{wanted} is never set, so {module} would build to nothing when it is on")
            self.assertNotIn(wanted, off, f"{wanted} is set in an app without {module}")

    def test_the_project_takes_whole_folders_so_a_file_left_behind_is_built(self):
        """The guards are the only thing that quiets a file, because the project lists no file of the app."""
        text = (self.all_on / "App.xcodeproj" / "project.pbxproj").read_text()
        folders = set(re.findall(r"isa = PBXFileSystemSynchronizedRootGroup;\s*path = (\w+);", text))
        self.assertGreaterEqual(folders, {"App", "Shared", "AppTests"})
        for _, _, path in starters.owned(DEFINITION, CATALOG):
            self.assertNotIn(Path(path).name, text, f"{path} is a line of the project, so it is built by name")
            self.assertIn(path.split("/")[0], folders, f"{path} is in a folder that no target takes")

    def test_a_module_with_no_file_of_its_own_still_has_its_contract_in_an_app(self):
        for module in CATALOG.modules:
            self.assertTrue((self.all_on / "modules" / module / "CONTRACT.md").is_file(), module)


class TheGuardIsRead(unittest.TestCase):
    def test_a_file_builds_to_nothing_only_when_one_condition_holds_the_whole_of_it(self):
        yes = "#if MODULE_A\nimport Foundation\nstruct A {}\n#endif\n"
        nested = "#if MODULE_A\n#if os(iOS)\nimport UIKit\n#endif\nstruct A {}\n#endif\n"
        for name, text in {"plain": yes, "nested": nested, "blank lines at the end": yes + "\n\n"}.items():
            self.assertTrue(leftover.builds_to_nothing(text, "MODULE_A"), name)
        for name, text in {
            "no guard": "import Foundation\nstruct A {}\n",
            "no end": "#if MODULE_A\nstruct A {}\n",
            "another condition": "#if MODULE_B\nstruct A {}\n#endif\n",
            "a longer condition": "#if MODULE_A && os(iOS)\nstruct A {}\n#endif\n",
            "a line before it": "// a\n#if MODULE_A\nstruct A {}\n#endif\n",
            "closed early": "#if MODULE_A\nstruct A {}\n#endif\nstruct B {}\n#if MODULE_A\n#endif\n",
            "an else of its own": "#if MODULE_A\nstruct A {}\n#else\nstruct B {}\n#endif\n",
            "an elseif of its own": "#if MODULE_A\nstruct A {}\n#elseif os(iOS)\nstruct B {}\n#endif\n",
            "nothing": "",
        }.items():
            self.assertFalse(leftover.builds_to_nothing(text, "MODULE_A"), name)
        self.assertTrue(leftover.builds_to_nothing("#if MODULE_A\n#if os(iOS)\nA()\n#else\nB()\n#endif\n#endif\n", "MODULE_A"),
                        "an #else inside a nested condition does nothing outside it")

    def test_the_app_check_skips_a_file_wholly_behind_a_condition_the_project_does_not_set(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory, spec(["active-activity"]))
            plain = generate(Path(directory) / "plain", spec())
            path = app / "App" / "TaskActivity.swift"
            self.assertIn(path, list(readiness._app_files(app, "*.swift")))
            self.assertNotIn(path, list(readiness._app_files(plain, "*.swift")), "a file nothing sets was read")
            for relative in ("App/AppMain.swift", "App/RootView.swift"):
                self.assertIn(plain / relative, list(readiness._app_files(plain, "*.swift")))
            shutil.copy(path, plain / "App" / "TaskActivity.swift")
            self.assertEqual(readiness._conditions(plain) - readiness._conditions(app), set())
            self.assertNotIn(plain / "App" / "TaskActivity.swift", list(readiness._app_files(plain, "*.swift")))
            # The guard has to hold all of the file. Code under an early #endif is in the app, so its rules hold.
            mine = plain / "App" / "Mine.swift"
            for text in ("#if MODULE_ACTIVE_ACTIVITY\nstruct A {}\n#endif\nlet size = 17\n",
                         "#if MODULE_ACTIVE_ACTIVITY\nstruct A {}\n#else\nlet size = 17\n#endif\n"):
                mine.write_text(text)
                self.assertIn(mine, list(readiness._app_files(plain, "*.swift")), "code that is built was not read")


if __name__ == "__main__":
    unittest.main()
