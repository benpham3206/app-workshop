"""A builder turns features on and off in product.json, and a feature that is off does nothing.

`make features` shows every feature, sensor, and check as a checklist, and changes product.json to switch one. The
update that follows never deletes a file, so a file of a feature that is off stays in the app. Each Swift file a
module owns sits behind that module's condition, and so a file left behind builds to nothing. These tests hold
that for every module in the catalog, and hold the edits to product.json to the bytes they should touch.
"""

import contextlib
import io
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import features  # noqa: E402
import leftover  # noqa: E402
import product_edit  # noqa: E402
import readiness  # noqa: E402
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402
from generate import manifest, starter as starters  # noqa: E402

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


class TheSwitch(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)

    def app(self, chosen=None):
        return generate(self.directory.name, chosen or spec())

    def test_a_feature_another_one_needs_is_refused_by_name_and_goes_with_it_when_both_go(self):
        modules = {"a": {"requires": []}, "b": {"requires": ["a"]}, "c": {"requires": []}}
        with self.assertRaises(ScaffoldError) as caught:
            features.switch_modules(["a", "b", "c"], [], ["a"], modules)
        self.assertIn("a is needed by b.", str(caught.exception))
        self.assertEqual(features.switch_modules(["a", "b", "c"], [], ["a", "b"], modules)[0], ["c"])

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

class OffMeansOff(unittest.TestCase):
    """An app that had every feature and turned them all off is the app that never had one, and the builder's edits stay."""

    def test_every_feature_goes_off_and_on_again(self):
        with tempfile.TemporaryDirectory() as directory:
            never = generate(Path(directory) / "never", spec())
            many = [module for module in CATALOG.modules if module not in EXTRAS]
            app = generate(Path(directory) / "app", spec(many))
            first = tree(app)
            edited = app / "App" / "Badges.swift"
            text = edited.read_text()
            end = text.rindex("#endif")
            edited.write_text(text[:end] + "// The builder's own line.\n" + text[end:])
            mine = edited.read_bytes()

            code, said, error = run("--project", app, "--off", ",".join(many), "--apply")
            self.assertEqual(code, 0, error + said)
            off, plain = tree(app), tree(never)
            self.assertLessEqual(set(first), set(off), "a file was deleted")
            self.assertEqual({path for path in plain if off[path] != plain[path]}, set(), "not the app that never had them")
            owned = {path: starters.condition(module, option) for module, option, path in starters.owned(DEFINITION, CATALOG)}
            for path in set(off) - set(plain):
                # A removed extension or package is absent from the project checked above.
                if path.endswith(".swift") and path.split("/")[0] not in {"Widgets", "Packages"}:
                    self.assertTrue(leftover.builds_to_nothing((app / path).read_text(), owned[path]), path)
            self.assertEqual(edited.read_bytes(), mine, "the builder's file changed")

            code, said, error = run("--project", app, "--on", ",".join(many), "--apply")
            self.assertEqual(code, 0, error + said)
            restored = tree(app)
            self.assertEqual({path for path in first if restored[path] != first[path]}, {"App/Badges.swift"})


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
        for module, option, path in (item for item in owned if str(item[2]).endswith(".swift")):
            wanted = starters.condition(module, option)
            text = self.all_on.joinpath(path).read_text() if self.all_on.joinpath(path).is_file() else None
            self.assertIsNotNone(text, f"{module}: {path} is not in an app that has every module")
            self.assertTrue(leftover.builds_to_nothing(text, wanted),
                            f"{module}: {path} is not wholly behind `#if {wanted}`, so it still builds when {module} is off")


class TheGuardIsRead(unittest.TestCase):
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
            self.assertEqual((readiness._conditions(plain) or set()) - (readiness._conditions(app) or set()), set())
            self.assertNotIn(plain / "App" / "TaskActivity.swift", list(readiness._app_files(plain, "*.swift")))
            # The guard has to hold all of the file. Code under an early #endif is in the app, so its rules hold.
            mine = plain / "App" / "Mine.swift"
            for text in ("#if MODULE_ACTIVE_ACTIVITY\nstruct A {}\n#endif\nlet size = 17\n",
                         "#if MODULE_ACTIVE_ACTIVITY\nstruct A {}\n#else\nlet size = 17\n#endif\n"):
                mine.write_text(text)
                self.assertIn(mine, list(readiness._app_files(plain, "*.swift")), "code that is built was not read")


if __name__ == "__main__":
    unittest.main()
