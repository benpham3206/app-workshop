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
            crash = plan.split("## Crash reports\n", 1)[1].split("\n## ", 1)[0]
            self.assertIn("whether you or a third-party partner can access data sent off the device", crash)
            self.assertIn("Record the recipient and retention for each channel.", crash)
            self.assertIn("https://developer.apple.com/app-store/app-privacy-details/), checked 2026-12-13.", crash)
            self.assertIn("""1. Verify that you do not use the data for tracking. Check for links to third-party data for targeted advertising or ad measurement and for sharing with data brokers.
2. Verify that you do not use it for Third-Party Advertising, your own Advertising or Marketing, or Apple's Other Purposes category.
3. Verify that collection is infrequent, optional, and outside the app's primary functionality.
4. Verify that the person submits the data in the app's interface. Make it clear what data the person will submit. Check that their "name or account name is prominently displayed" in the submission form alongside the data and that the person affirmatively chooses to submit it each time.

Disclose collected Crash Data if any condition is missing.""", crash)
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
