"""One build of an app with every module, on an iPhone simulator: its tests, its strings, and its pictures."""

import json
import re
import time
import unittest

import design
import localization
from harness import XcodeTest, check

PNG = b"\x89PNG\r\n\x1a\n"
STATES = ("empty", "results", "working", "failed")
LOOKS = ("light", "dark", "large", "rtl", "double")


def suites(log):
    """The lines that say a test or a suite ran. Xcode names a file when it compiles it, so another line can name one
    that did not run. XCTest writes "Test Suite 'X' started" and Swift Testing writes "Suite X started."."""
    return re.findall(r"(?i)^\W*(?:test )?(?:suite|case) .*$", log, re.MULTILINE)


class OnTheIPhone(XcodeTest):
    @check("iphone", part="iphone", seconds=280, app="every", simulator=True)
    def test_an_app_with_every_module_passes_its_tests_and_draws_its_pictures(self):
        app = self.app("iphone")
        self.passes_its_tests_and_draws_nothing_unasked(app)
        self.hands_to_localization_only_strings_the_reader_finds(app)
        self.draws_each_direction(app)
        self.draws_each_state(app)

    def passes_its_tests_and_draws_nothing_unasked(self, app):
        disabled = app / "design" / "disabled.json"
        disabled.write_text("[]", encoding="utf-8")
        before = {path.relative_to(app): path.read_bytes() for path in disabled.parent.rglob("*") if path.is_file()}
        started = time.monotonic()
        self.make(app, "test", "DEVICE=iphone", BUILT="1", TEST_RUNNER_DESIGN_SHOTS="0", TEST_RUNNER_DESIGN_BOARD=str(disabled))
        elapsed = time.monotonic() - started
        self.assertEqual({path.relative_to(app): path.read_bytes() for path in disabled.parent.rglob("*") if path.is_file()}, before,
                         "the tests draw only what they are asked for")
        self.assertFalse((disabled.parent / "shots").exists(), "and with the board off they draw no picture at all")
        log = (app / "docs" / "quality" / "evidence" / "iphone-test.log").read_text(encoding="utf-8")
        ran = suites(log)
        self.note("iPhone unit tests used the built test specification" if "-xctestrun " in log else
                  "iPhone unit tests used the project scheme")
        summary = re.search(r"(?m)^.*Test run with (\d+) tests? .+? after ([\d.]+) seconds?\.", log)
        if summary:
            active = float(summary[2])
            self.note(f"Swift Testing ran {summary[1]} tests in {active:.1f} s, with {elapsed - active:.1f} s outside that run")
        cases = re.findall(r"(?m)^.*?Test (\w+\([^\n]*?\)) passed after ([\d.]+) seconds?\.", log)
        for name, seconds in sorted(cases, key=lambda case: float(case[1]), reverse=True)[:5]:
            self.note(f"{name} took {seconds} s")
        for suite in ("FirstTaskTests", "FirstRunTests", "MascotPlayTests"):
            self.assertTrue([line for line in ran if suite in line], f"the log names {suite} among the tests that ran")
        self.assertEqual([line for line in ran if "PerformanceTests" in line], [], "make test leaves the measures to make perf")

    def hands_to_localization_only_strings_the_reader_finds(self, app):
        """The compiler writes each string it hands to localization to a .stringsdata file. The reader has to find each one.

        The reader may find more: it reads code that a build condition leaves out, and the Watch app's files."""
        compiled, phrases = set(), set()
        for path in (app / ".build").rglob("*.stringsdata"):
            for name, table in json.loads(path.read_text(encoding="utf-8")).get("tables", {}).items():
                if name == "AppShortcuts":
                    # The App Shortcut phrases, each with ${applicationName} where the app's name goes.
                    phrases |= {localization.normal(value.replace("${applicationName}", "%@")) for row in table for value in row.get("values", [])}
                else:
                    compiled |= {localization.normal(row["key"]) for row in table}
        self.assertGreater(len(compiled), 50, "the build wrote almost no strings, so this check proved nothing about them")
        read = {localization.normal(key) for rows in localization.folder_lookups(app).values() for _, key, _, _ in rows}
        self.assertEqual(sorted(compiled - read), [], "the compiler found a string the reader did not")
        self.assertTrue(phrases, "the build wrote no App Shortcut phrases, so this check proved nothing about them")
        read_phrases = {localization.normal(phrase) for phrase in localization.folder_phrases(app)}
        self.assertEqual(sorted(phrases - read_phrases), [], "the compiler found an App Shortcut phrase the reader did not")

    def draws_each_direction(self, app):
        self.make(app, "design", BUILT="1")
        board = app / "docs" / "design" / "board"
        page = (board / "index.html").read_text(encoding="utf-8")
        drawn = {}
        for direction in ("notebook", "instrument"):
            for key, _ in design.SCREENS:
                picture = board / "shots" / f"{direction}-{key}.png"
                drawn[direction, key] = picture.read_bytes()
                self.assertEqual(drawn[direction, key][:8], PNG, picture.name)
                self.assertIn(f'src="shots/{picture.name}"', page)
        self.assertNotEqual(drawn["notebook", "light"], drawn["instrument", "light"], "two directions draw two screens")
        for one, other in (("light", "dark"), ("light", "large"), ("light", "contrast"), ("dark", "dark-contrast"), ("light", "results")):
            self.assertNotEqual(drawn["notebook", one], drawn["notebook", other], f"{one} and {other} are two pictures")

    def draws_each_state(self, app):
        self.make(app, "see", BUILT="1")
        shots = app / ".build" / "see" / "shots"
        drawn = {(state, look): (shots / f"app-{state}-{look}.png").read_bytes() for state in STATES for look in LOOKS}
        for (state, look), picture in drawn.items():
            self.assertEqual(picture[:8], PNG, f"{state}, {look}")
            if state != "empty":
                self.assertNotEqual(picture, drawn["empty", look], f"{state} looks like no results, {look}")
        self.assertNotEqual(drawn["empty", "light"], drawn["empty", "dark"])
        # The results screen shows the product's name and the person's own words, so it has no string to double.
        for look, states in (("rtl", STATES), ("double", ("empty", "working", "failed"))):
            for state in states:
                self.assertNotEqual(drawn[state, look], drawn[state, "light"], f"{state} is drawn the same in {look} as in light")


if __name__ == "__main__":
    unittest.main()
