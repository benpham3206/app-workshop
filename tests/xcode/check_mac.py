"""What a Mac runs with no simulator: three apps and their tests, the SDK's rules, and the factory's own tests."""

import json
import os
import re
import sys
import unittest

import apple_sdk
import run_limited
from check_iphone import suites
from harness import LIMIT, ROOT, RUN, XcodeTest, check


class OnTheMac(XcodeTest):
    def passes_its_tests(self):
        app = self.app()
        self.make(app, "test", "DEVICE=mac")
        ran = suites((app / "docs" / "quality" / "evidence" / "mac-test.log").read_text(encoding="utf-8"))
        self.assertTrue([line for line in ran if "FirstTaskTests" in line], "the log names the tests that ran")
        self.assertEqual([line for line in ran if "PerformanceTests" in line], [], "make test leaves the measures to make perf")

    @check("mac", part="audit-settings", seconds=35, app="every")
    def test_an_app_with_every_module_passes_its_tests(self):
        self.passes_its_tests()

    @check("mac-another-character", part="planted-faults", seconds=18, app="another-character")
    def test_the_mascot_builds_with_a_character_in_place_of_dew(self):
        """The module needs only a MascotCharacter."""
        self.passes_its_tests()

    @check("mac-edited-scene", part="audit-settings", seconds=13, app="edited-scene")
    def test_a_scene_the_builder_edited_still_builds_after_update(self):
        self.passes_its_tests()


class WithoutAnApp(XcodeTest):
    @check("sdk-rules", part="audit-start", seconds=12, reads=[str(apple_sdk.OUTPUT.relative_to(ROOT))])
    def test_the_committed_rules_are_what_the_installed_sdk_says(self):
        """Run `make apple-deprecations` after an Xcode update, read the diff, and commit it."""
        held, fresh = json.loads(apple_sdk.OUTPUT.read_text(encoding="utf-8")), apple_sdk.build()
        self.assertEqual({**held, "xcode": None}, {**fresh, "xcode": None}, f"{fresh['xcode']} states other rules")

    # The runner starts these tests after the performance measurements because they keep every core busy.
    @check("factory", part="perf", seconds=50, reads=["*"])
    def test_the_factorys_own_tests_pass_on_a_mac(self):
        """The same tests that `make verify ALL=1` runs. GitHub runs that on Linux, so its Mac runs them here."""
        environment = {key: value for key, value in os.environ.items() if key not in (RUN, "XCODE_LOCK")}
        result = run_limited.run([sys.executable, "tooling/run_tests.py", "--all"], cwd=ROOT, env=environment, limit=LIMIT, test=self.id())
        self.assertEqual(result.returncode, 0, result.stdout[-9000:])
        self.assertRegex(result.stdout, r"(?m)^[1-9]\d* tests passed, 0 failed")
        left = re.findall(r"(?m)^SKIPPED: (\S+)", result.stdout)
        if left:
            self.left_out(f"{len(left)} of its tests did not run ({', '.join(left)})")


if __name__ == "__main__":
    unittest.main()
