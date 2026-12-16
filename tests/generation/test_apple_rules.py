"""Apple's guidance as checks: the rule catalog, the SDK deprecation tool, and what `make check` prints.

Each rule in `config/capabilities/apple-rules.json` carries code it must report and code it
must pass, and the loader runs both. These tests break a rule on purpose to show the loader
notices, read a small Swift interface the way `tooling/apple_sdk.py` reads the SDK, and run
`make check` in a generated app that holds code Apple advises against.
"""

import contextlib
import copy
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import apple_sdk  # noqa: E402
import readiness  # noqa: E402
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402
from validate import contracts  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
# The rules read from Apple's camera, AR, and Foundation Models pages on 2026-12-14.
CAMERA_AR_AND_MODELS = {
    "camera-purpose", "ar-supported", "scene-depth-supported", "scene-reconstruction-supported",
    "object-capture-supported", "splat-gpu-family", "splat-thermal-state", "splat-rendering-changed",
    "pcc-entitlement", "model-availability", "hands-purpose", "world-sensing-purpose", "arkit-full-space",
    "main-camera-entitlement", "headphone-motion-purpose",
}


def check(project, *arguments):
    argv = ["--project", str(project), *map(str, arguments)]
    stdout, stderr = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
        code = readiness.main(argv)
    return subprocess.CompletedProcess([sys.executable, str(project / "tools" / "readiness.py"), *argv],
                                       code, stdout.getvalue(), stderr.getvalue())


def derived(*modules):
    found = [(module, "iOS") + item for module, text in modules for item in apple_sdk.declarations(text, "iOS")]
    return {rule["id"]: rule for rule in apple_sdk.derive(found, {"SwiftUI": {"TipKit"}})}


class RulesProveThemselves(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()

    def broken(self, change):
        """Return the loader's complaint after `change` edits a copy of the rules."""
        rules, deprecations = copy.deepcopy(self.catalog.apple_rules), copy.deepcopy(self.catalog.deprecations)
        change(rules["rules"], deprecations["rules"])
        with self.assertRaises(ScaffoldError) as caught:
            contracts._check_apple(rules, deprecations)
        return str(caught.exception)

    def rule(self, rules, name):
        return next(rule for rule in rules if rule["id"] == name)

    def test_a_rule_that_stops_reporting_its_bad_code_is_refused(self):
        for rule in self.catalog.apple_rules["rules"]:
            with self.subTest(rule=rule["id"]):
                said = self.broken(lambda rules, _, rule=rule: self.rule(rules, rule["id"]).update(pattern="never-in-any-code"))
                self.assertIn(f"{rule['id']} does not report its own bad example", said)

    def test_a_rule_that_reports_good_code_is_refused(self):
        said = self.broken(lambda rules, _: self.rule(rules, "text-style").update(pattern=r"\.system\(|systemFont|fixedSize"))
        self.assertIn("text-style reports its own good example", said)
        said = self.broken(lambda rules, _: self.rule(rules, "reduce-motion").pop("without"))
        self.assertIn("reduce-motion reports its own good example", said)
        said = self.broken(lambda rules, _: self.rule(rules, "permission-in-context").pop("with"))
        self.assertIn("permission-in-context reports its own good example", said)
        said = self.broken(lambda rules, _: self.rule(rules, "watch-progress").pop("where"))
        self.assertIn("watch-progress reports its own good example", said)

    def test_a_rule_answered_in_another_file_proves_the_answer_counts(self):
        answered = [rule for rule in self.catalog.apple_rules["rules"] if "without_in_app" in rule]
        self.assertGreaterEqual({rule["id"] for rule in answered}, CAMERA_AR_AND_MODELS)
        for rule in answered:
            with self.subTest(rule=rule["id"]):
                said = self.broken(lambda rules, _, rule=rule: self.rule(rules, rule["id"]).update(good_in_app=["let unrelated = 1"]))
                self.assertIn(f"{rule['id']} still reports its bad example when another file holds", said)

    def test_the_rules_reach_every_generated_app(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "app"
            config = Path(directory) / "product.json"
            spec = json.loads(EXAMPLE.read_text())
            spec["modules"].append("haptics")
            config.write_text(json.dumps(spec))
            self.assertEqual(scaffold.main(["generate", "--config", str(config), "--output", str(app), "--starter", "apple"]), 0)
            held = json.loads((app / "resources" / "rules.json").read_text())
            self.assertEqual(held["apple"], self.catalog.apple_rules["rules"])
            self.assertEqual(held["deprecations"]["rules"], self.catalog.deprecations["rules"])
            self.assertEqual(held["deprecations"]["xcode"], self.catalog.deprecations["xcode"])

            fixed = check(app, "--json")
            self.assertNotIn("container-presentation", {item["id"] for item in json.loads(fixed.stdout)["findings"]})

            # Put the sheet back on the section as it was before 640a59b, including its DEBUG guard.
            haptics = app / "App" / "HapticsSettings.swift"
            sheet = ".sheet(isPresented: $showsGallery) { HapticsGallery() }"
            footer = "        } footer: {\n            Text(HapticDevice.current.note)\n        }\n"
            haptics.write_text(haptics.read_text().replace(f"            {sheet}\n", "").replace(
                footer, f"{footer}        #if DEBUG\n        {sheet}\n        #endif\n"))
            broken = check(app, "--json")
            findings = [item for item in json.loads(broken.stdout)["findings"] if item["id"] == "container-presentation"]
            self.assertEqual(len(findings), 1, broken.stdout)
            self.assertEqual(findings[0]["file"], "App/HapticsSettings.swift")
            self.assertEqual(findings[0]["fix"], "Attach the presentation modifier to the button that opens it.")


if __name__ == "__main__":
    unittest.main()
