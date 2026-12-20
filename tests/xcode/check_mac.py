"""What a Mac runs with no simulator: an all-module app, the SDK's rules, and the factory's own tests."""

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
    @check("mac", part="mac", seconds=190, app="native")
    def test_every_module_builds_with_the_edited_scene_and_the_replacement_character(self):
        app = self.app()
        self.make(app, "test", "DEVICE=mac")
        log = (app / "docs" / "quality" / "evidence" / "mac-test.log").read_text(encoding="utf-8")
        for line in re.findall(r"(?m)^\s*([A-Za-z]+ \(\d+ tasks?\)\s*\|\s*[\d.]+ seconds)$", log)[:3]:
            self.note(" ".join(line.split()))
        elapsed = re.search(r"Test run with .*? passed after ([\d.]+) seconds", log)
        if elapsed:
            self.note(f"Swift Testing {elapsed[1]} s")
        ran = suites(log)
        self.assertTrue(any("FirstTaskTests" in line for line in ran), "the Mac test log names FirstTaskTests")
        for name in ("aBoopMakesDewHappyAndThenItSettles", "anotherCharacterReplacesDewInTheApp"):
            with self.subTest(name):
                self.assertRegex(log, rf"(?m)Test {name}\(\) passed", f"the Mac test log shows that {name} passed")
        self.assertEqual([line for line in ran if "PerformanceTests" in line], [], "make test leaves the measures to make perf")


class WithoutAnApp(XcodeTest):
    @check("sdk-rules", part="planted-faults", seconds=7, reads=[str(apple_sdk.OUTPUT.relative_to(ROOT))])
    def test_the_committed_rules_are_what_the_installed_sdk_says(self):
        """Run `make apple-deprecations` after an Xcode update, read the diff, and commit it."""
        held, fresh = json.loads(apple_sdk.OUTPUT.read_text(encoding="utf-8")), apple_sdk.build()
        self.assertEqual({**held, "xcode": None}, {**fresh, "xcode": None}, f"{fresh['xcode']} states other rules")

    @check("factory", part="factory", seconds=170, reads=["*"])
    def test_the_factorys_own_tests_pass_on_a_mac(self):
        """The factory's tests with a builder's own Python, shell, and Swift. GitHub's Linux has no Swift. It runs the long update
        histories on every change, with this Python too, so here they are short unless AGAIN=1 asks for everything."""
        environment = {key: value for key, value in os.environ.items() if key not in (RUN, "XCODE_LOCK")}
        result = run_limited.run([sys.executable, "tooling/run_tests.py", "--swift", "--no-lint"], cwd=ROOT, env=environment, limit=LIMIT, test=self.id())
        self.assertEqual(result.returncode, 0, result.stdout[-9000:])
        self.assertRegex(result.stdout, r"(?m)^[1-9]\d* tests passed, 0 failed")
        # The sync rules are not run again on the bytes they passed with, and the line says so. That leaves nothing out.
        left = [line for line in re.findall(r"(?m)^SKIPPED: (.*)$", result.stdout) if "(NOT RUN AGAIN." not in line]
        if left:
            self.left_out(f"{len(left)} of its tests did not run ({', '.join(left)})")


if __name__ == "__main__":
    unittest.main()
