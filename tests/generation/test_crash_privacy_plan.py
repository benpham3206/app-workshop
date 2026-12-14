import plistlib
import tempfile
import unittest

import test_scaffold


class CrashPrivacyPlan(unittest.TestCase):
    def test_generated_plan_checks_collection_and_every_optional_disclosure_condition(self):
        with tempfile.TemporaryDirectory() as directory:
            result, app = test_scaffold.ScaffoldContracts().starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            plan = (app / "docs/privacy/PLAN.md").read_text()
            for condition in (
                "third-party partner",
                "recipient and retention",
                "tracking",
                "Third-Party Advertising",
                "Advertising or Marketing",
                "Other Purposes",
                "infrequent",
                "primary functionality",
                "optional",
                "clear what data",
                "name or account name is prominently displayed",
                "affirmatively chooses",
                "each time",
                "https://developer.apple.com/app-store/app-privacy-details/",
                "2026-12-13",
            ):
                with self.subTest(condition=condition):
                    self.assertIn(condition, plan)
            self.assertNotIn("fits that description", plan)

    def test_privacy_gate_describes_the_manifest_the_starter_ships(self):
        with tempfile.TemporaryDirectory() as directory:
            result, app = test_scaffold.ScaffoldContracts().starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            manifest = plistlib.loads((app / "App/PrivacyInfo.xcprivacy").read_bytes())
            api = manifest["NSPrivacyAccessedAPITypes"][0]
            self.assertEqual(api["NSPrivacyAccessedAPIType"], "NSPrivacyAccessedAPICategoryUserDefaults")
            self.assertIn("CA92.1", api["NSPrivacyAccessedAPITypeReasons"])
            gates = (app / "docs/engineering/SECURE-FAST-DEFAULTS.md").read_text()
            self.assertIn("declares a UserDefaults reason", gates)
