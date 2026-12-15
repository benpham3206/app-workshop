"""A builder turns one of Apple's guidance rules off for the whole app in product.json.

The switch is `checks_off`, a list of a rule id and the reason. The factory refuses an entry
it cannot honor, and a generated app's `make check` and `make release-check` print every rule
that is off, with its reason, on every run.
"""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402
from validate import contracts, product  # noqa: E402
import limits  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
REASON = "The clock face draws digits that must fit the dial at one size."
FIXED_FONT = 'let dial = Text("12").font(.system(size: 40))\n'
FIXED_COLOR = "let ink = Color(red: 0.1, green: 0.2, blue: 0.3)\n"


def spec(**changes):
    base = {"schema_version": 2, "product": {"name": "Case", "slug": "case"}, "identity": "calm-precise",
            "platforms": ["ios"], "modules": []}
    return {**base, **changes}


def check(project, *arguments):
    return subprocess.run([sys.executable, str(project / "tools" / "readiness.py"), *arguments],
                          cwd=project, capture_output=True, text=True, check=False, timeout=limits.TOOL)


class TheFactoryRefuses(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()

    def refusal(self, *entries):
        with self.assertRaises(ScaffoldError) as caught:
            product.validate(spec(checks_off=list(entries)), self.catalog)
        return str(caught.exception)

    def test_a_rule_with_a_reason_is_accepted(self):
        product.validate(spec(checks_off=[{"id": "text-style", "why": REASON}]), self.catalog)

    def test_a_sites_checks_are_the_sites_to_name(self):
        """One product.json makes the app and the site. The app takes a site's list and leaves its ids to web-workshop."""
        off = {"id": "one-leading-action", "why": REASON}
        product.validate(spec(site={"checks_off": [off]}), self.catalog)
        with self.assertRaises(ScaffoldError) as caught:
            product.validate(spec(site={"checks_off": [{**off, "why": "too short"}]}), self.catalog)
        self.assertIn("site.checks_off", str(caught.exception))
        self.assertIn("one-leading-action", self.refusal(off), "a site's check turned an app's rule off")

    def test_an_unknown_id_fails_with_the_real_ids(self):
        said = self.refusal({"id": "no-such-rule", "why": REASON})
        self.assertIn("checks_off names no-such-rule, which is not a rule that can be turned off", said)
        for rule in self.catalog.apple_rules["rules"]:
            self.assertIn(rule["id"], said)

    def test_a_reason_shorter_than_a_lines_allow_fails(self):
        said = self.refusal({"id": "text-style", "why": "   too short "})
        self.assertIn("checks_off turns text-style off with a reason of 9 characters. Give at least 12", said)

    def test_the_same_id_twice_fails(self):
        said = self.refusal({"id": "text-style", "why": REASON}, {"id": "text-style", "why": REASON})
        self.assertIn("checks_off names text-style twice", said)

    def test_a_check_with_no_switch_fails_with_why(self):
        for kept, reason in (("secret-scan", "no reason makes it private again"),
                             ("entitlements", "make that record false"),
                             ("privacy-manifest", "makes a public page false")):
            said = self.refusal({"id": kept, "why": REASON})
            self.assertIn(f"checks_off cannot turn off {kept}.", said)
            self.assertIn(reason, said)


class InAnApp(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.app = Path(self.directory.name) / "app"
        self.assertEqual(scaffold.main(["generate", "--config", str(EXAMPLE), "--output", str(self.app), "--starter", "apple"]), 0)

    def turn_off(self, *entries):
        path = self.app / "product.json"
        chosen = json.loads(path.read_text())
        chosen["checks_off"] = list(entries)
        path.write_text(json.dumps(chosen, indent=2) + "\n")
        self.assertEqual(scaffold.main(["update", "--project", str(self.app), "--apply"]), 0)

    def code(self, text):
        (self.app / "App" / "Added.swift").write_text("import SwiftUI\n" + text)

    def test_a_rule_that_is_off_is_printed_with_its_reason_and_never_as_passed(self):
        self.code(FIXED_FONT + FIXED_COLOR)
        before = check(self.app)
        self.assertIn("[text-style]", before.stdout)
        self.turn_off({"id": "text-style", "why": REASON})
        after = check(self.app)
        self.assertEqual(after.returncode, 2, after.stdout)
        self.assertNotIn("[text-style]", after.stdout)
        self.assertIn(f"Off in product.json, so not checked: 1 rule\n  [off] text-style: {REASON}\n", after.stdout)
        found = [line for line in before.stdout.splitlines() if "[adaptive-color]" in line]
        self.assertEqual(found, [line for line in after.stdout.splitlines() if "[adaptive-color]" in line])

    def test_an_app_with_only_off_rules_passes_and_says_rules_are_off(self):
        self.code(FIXED_FONT)
        self.turn_off({"id": "text-style", "why": REASON})
        said = check(self.app)
        self.assertEqual(said.returncode, 0, said.stdout)
        self.assertIn("Structure: ", said.stdout)
        self.assertIn(", with rules off\n", said.stdout)
        self.assertIn(f"  [off] text-style: {REASON}", said.stdout)

    def test_release_check_prints_the_rules_that_are_off_last(self):
        self.turn_off({"id": "text-style", "why": REASON})
        said = check(self.app, "--release")
        self.assertTrue(said.stdout.rstrip().endswith(f"  [off] text-style: {REASON}"), said.stdout)

    def test_an_app_names_a_bad_entry_and_turns_nothing_off(self):
        self.code(FIXED_FONT)
        path = self.app / "product.json"
        chosen = json.loads(path.read_text())
        chosen["checks_off"] = [{"id": "text-style", "why": REASON}, {"id": "secret-scan", "why": REASON}]
        path.write_text(json.dumps(chosen))
        said = check(self.app)
        self.assertEqual(said.returncode, 2)
        self.assertIn("checks_off cannot turn off secret-scan.", said.stdout)
        self.assertIn("[text-style]", said.stdout, "a bad entry turns every rule back on")
        self.assertNotIn("[off]", said.stdout)

    def test_an_app_without_the_field_has_every_rule_on_and_a_page_that_says_how(self):
        self.assertEqual(scaffold.main(["update", "--project", str(self.app), "--apply"]), 0)
        said = check(self.app)
        self.assertEqual(said.returncode, 0, said.stdout)
        self.assertNotIn("[off]", said.stdout)
        self.assertNotIn("rules off", said.stdout)
        page = (self.app / "docs" / "engineering" / "APPLE-RULES.md").read_text()
        self.assertIn('"checks_off"', page)
        self.assertIn("prints each rule that is off, with its reason", page)


if __name__ == "__main__":
    unittest.main()
