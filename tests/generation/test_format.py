"""A generated app's Swift is in the format its .swift-format sets, and `make check` says so.

swift-format comes with Xcode. Without it these tests are skipped, and the app's own check
prints that the format was not run.
"""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
import limits

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tooling" / "scaffold.py"
EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"


def swift_format():
    """Where swift-format is, or nothing. A machine with no Xcode has no xcrun to ask."""
    if shutil.which("xcrun"):
        found = subprocess.run(["xcrun", "--find", "swift-format"], capture_output=True, text=True, check=False, timeout=limits.TOOL)
        if found.returncode == 0:
            return found.stdout.strip()
    return shutil.which("swift-format")


def make(app, *targets, path=None):
    environment = None if path is None else {"PATH": path, "HOME": str(app)}
    return subprocess.run(["make", *targets], cwd=app, capture_output=True, text=True, check=False, env=environment, timeout=limits.TOOL)


def generate(directory, **changes):
    selection = Path(directory) / "selection.json"
    selection.write_text(json.dumps({**json.loads(EXAMPLE.read_text()), **changes}))
    app = Path(directory) / "app"
    made = subprocess.run([sys.executable, str(TOOL), "generate", "--config", str(selection), "--output", str(app), "--starter", "apple"],
                          cwd=ROOT, capture_output=True, text=True, check=False, timeout=limits.TOOL)
    assert made.returncode == 0, made.stderr
    return app


@unittest.skipUnless(swift_format(), "swift-format is not installed; it comes with Xcode")
class Format(unittest.TestCase):
    def test_every_selection_is_generated_in_the_starters_own_format(self):
        """Long product text cannot push a generated line out of format: each fact sits on a line of its own."""
        catalog = json.loads((ROOT / "config" / "catalog.json").read_text())
        sensors = json.loads((ROOT / "config" / "capabilities" / "sensors.json").read_text())["sensors"]
        platforms = ["ios", "ipados", "macos", "watchos"]
        # 200 characters, the longest reason product.json takes.
        reason = ("Places a note where you are standing, and keeps the place with the note until you delete it. " * 3)[:199] + "."
        choices = [{"id": "first", "title": reason}, {"id": "second", "title": "No"}]
        questions = [{"id": kind, "kind": kind, "title": reason, "help": reason,
                      **{"choice": {"choices": choices}, "age": {"age_gates": [13, 16, 18]},
                         "birth-date": {"why": reason, "sends_to": reason, "linked": False}}.get(kind, {})}
                     for kind in ("choice", "date", "text", "age", "birth-date")]
        everything = {
            "platforms": platforms, "modules": catalog["modules"], "options": {}, "first_run": questions,
            "sensors": {sensor["id"]: reason for sensor in sensors if set(sensor["platforms"]).intersection(platforms)},
            "product": {"name": "A Name That Runs To The Longest A Product Name May Be", "slug": "neutral-preview"},
        }
        for name, changes in (("the example", {}), ("one platform and no module", {"platforms": ["macos"], "modules": [], "options": {}}),
                              ("every module and sensor", everything)):
            with self.subTest(name), tempfile.TemporaryDirectory() as directory:
                app = generate(directory, **changes)
                result = make(app, "lint")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("Format: checked", result.stdout)

    def test_check_names_a_line_out_of_format_and_format_rewrites_it(self):
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory)
            passing = make(app, "check")
            self.assertEqual(passing.returncode, 0, passing.stdout + passing.stderr)
            self.assertLess(passing.stdout.index("Structure: checked"), passing.stdout.index("Format: checked"), "the structure check runs first")
            added = app / "App" / "Added.swift"
            added.write_text("import SwiftUI\n\nstruct Added: View {\n  var body: some View {\n          Text(\"Notes\")\n  }\n}\n")
            failing = make(app, "check")
            self.assertNotEqual(failing.returncode, 0, failing.stdout)
            self.assertIn("App/Added.swift:4:", failing.stdout + failing.stderr)
            self.assertIn("Format: FAIL. Run `make format`", failing.stdout)
            self.assertIn("Structure: checked", failing.stdout, "a format failure hides the structure check, which is the one that finds a secret")
            self.assertEqual(make(app, "format").returncode, 0)
            self.assertIn("\n    var body: some View {\n        Text(\"Notes\")\n    }\n", added.read_text())
            self.assertEqual(make(app, "check").returncode, 0)

    def test_a_builder_changes_the_format_in_one_file(self):
        """The config is the builder's. Two spaces is as good a choice as four once the file says so."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory)
            config = app / ".swift-format"
            config.write_text(json.dumps({**json.loads(config.read_text()), "indentation": {"spaces": 2}}))
            self.assertNotEqual(make(app, "lint").returncode, 0)
            self.assertEqual(make(app, "format").returncode, 0)
            self.assertEqual(make(app, "check").returncode, 0)


@unittest.skipUnless(shutil.which("make"), "GNU make is not installed")
class OlderStarter(unittest.TestCase):
    def test_check_runs_beside_a_starter_file_that_adds_to_it(self):
        """An app made from an older starter has `check: core-test` in its starter.mk. Update replaces the Makefile
        and may leave that file, and make refuses a target with one colon in one file and two in the other.
        A builder may also give check commands, and those must not replace the structure check."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory)
            for name, commands in (("a prerequisite", ""), ("a prerequisite and commands", "\t@echo own commands ran\n")):
                with self.subTest(name):
                    (app / "starter.mk").write_text(f".PHONY: core-test\ncheck: core-test\n{commands}\ncore-test:\n\t@echo core tests ran\n")
                    result = make(app, "check")
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertNotIn("warning", result.stderr)
                    self.assertIn("core tests ran", result.stdout)
                    self.assertIn("Structure: checked", result.stdout)
                    if commands:
                        self.assertIn("own commands ran", result.stdout)


@unittest.skipUnless(shutil.which("make") and shutil.which("sh"), "GNU make and POSIX sh are not installed")
class WithoutTheTool(unittest.TestCase):
    def test_lint_without_swift_format_says_it_was_not_run(self):
        """A machine with no Xcode still runs the structure check, and the format line never reads as a pass."""
        with tempfile.TemporaryDirectory() as directory:
            app = generate(directory)
            # Only the tools the script itself needs, and none of Xcode's.
            tools = Path(directory) / "tools"
            tools.mkdir()
            for name in ("sh", "dirname", "make", "python3"):
                found = shutil.which(name) if name != "python3" else sys.executable
                if found is None:
                    self.fail(f"{name} is not on PATH, and the script under test needs it")
                (tools / name).symlink_to(found)
            result = make(app, "lint", path=str(tools))
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("Format: not run (swift-format is not installed", result.stdout)
            self.assertNotIn("Format: checked", result.stdout)


if __name__ == "__main__":
    unittest.main()
