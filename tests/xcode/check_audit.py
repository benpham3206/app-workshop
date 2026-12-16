"""Whether a person can read and use every screen: the readings of each text, and Apple's accessibility audit."""

import re
import unittest

from harness import ROOT, XcodeTest, check

MEASUREMENTS = ROOT / "templates" / "starters" / "apple" / "AppUITests" / "AuditMeasurementTests.swift"
EVERY_LOOK = {"light", "light, largest text", "dark", "dark, largest text"}


def audited(log):
    """The screens that Apple's audit read, each with its looks."""
    found = {}
    for screen, look in re.findall(r"(?m)^AUDITED (.+?), ((?:light|dark)(?:, largest text)?), Increase Contrast on in ", log):
        found.setdefault(screen, set()).add(look)
    return found


def audit_log(test, app):
    log = (app / "docs" / "quality" / "evidence" / "iphone-audit.log").read_text(encoding="utf-8")
    first_test = re.search(r"Start Test at [^\n]+", log)
    if first_test:
        test.note(first_test[0])
    activities = [(float(seconds), event) for seconds, event in re.findall(r"(?m)^ +t = +(\d+(?:\.\d+)?)s +(.+)$", log)]
    idle = [end - start for (start, event), (end, _) in zip(activities, activities[1:])
            if event.startswith("Wait for ") and event.endswith(" to idle") and end >= start]
    if idle:
        test.note(f"XCTest logged {len(idle)} idle waits with {sum(idle):.1f} s until the next activity")
    for line in log.splitlines():
        if line.startswith(("XCODE START ", "AUDITED ", "WAITED ", "OCR ", "READ ", "READINGS ")):
            test.note(line)
    return log


class Audit(XcodeTest):
    def audit(self, screens):
        """One half of `make audit` on an app with four modules, which must find nothing. Returns what it printed and its log."""
        app = self.app("iphone")
        said = self.make(app, "audit", "DEVICE=iphone", AUDIT_SCREENS=screens, BUILT="1")
        log = audit_log(self, app)
        self.assertRegex(said, r"The audit found nothing to fix on iphone, in \d+ minutes \d+ seconds\.")
        self.assertNotIn("\nAUDIT ", log)
        self.assertIn("testEveryScreen]' passed", log)
        for line in log.splitlines():
            if line.startswith("DISPROVED "):
                self.assertRegex(line, r"measured: .*\d", "a disproved finding is printed with its number")
        return said, log

    @check("audit-start", part="audit-start", seconds=80, app="audited", simulator=True,
           reads=[str(MEASUREMENTS.relative_to(ROOT))])
    def test_every_text_can_be_read_and_the_audit_finds_nothing_on_the_first_screens(self):
        """Every reading, the tests of the measurements, and Apple's audit of the first-run questions and the first screen."""
        said, log = self.audit("start")
        self.assertEqual(audited(log), {screen: EVERY_LOOK for screen in
                                       (*(f"first-run question {number}" for number in (1, 2, 3)), "the first screen")})
        # Four screens, Badges, and three questions, each in two looks and at two text sizes.
        read = [(int(texts), int(pictures)) for texts, pictures in re.findall(r"(?m)^READ (\d+) texts on (\d+) pictures", said)]
        self.assertEqual([pictures for _, pictures in read], [32], said)
        self.assertGreaterEqual(read[0][0], 150, "texts read")
        for test in re.findall(r"func (test\w+)\(\)", MEASUREMENTS.read_text(encoding="utf-8")):
            self.assertRegex(log, rf"Test Case '-\[\S*AuditMeasurementTests {test}\]' passed", f"{test} ran and passed")

    @check("audit-settings", part="audit-settings", seconds=80, app="audited", simulator=True)
    def test_the_audit_finds_nothing_in_any_part_of_settings(self):
        _, log = self.audit("settings")
        found = audited(log)
        self.assertEqual({screen for screen in found if not screen.startswith("Settings part ")}, set())
        self.assertEqual(found["Settings part 1"], EVERY_LOOK)
        self.assertGreaterEqual(len(found), 3, "Settings is longer than one screen at the largest text size")


class PlantedFaults(XcodeTest):
    """Each fault in apps.PLANTED, named by the check that has to find it."""

    # What each reading says, and the words of the fault.
    READ = (("light, Increase Contrast on: Contrast failed", "Planted gray"), ("Text clipped", "Planted long label"),
            ("Element has no description", "Planted nameless button"), ("Dynamic Type", "Planted fixed size"),
            ("largest text, Increase Contrast on: Text clipped", "Planted text cut by an ellipsis"),
            ("light, Increase Contrast on: Contrast failed", "Planted three to one"),
            ("light, Increase Contrast on: Contrast failed", "Planted faint symbol"),
            ("dark, Increase Contrast on: Contrast failed", "Planted black in dark"),
            ("dark, Increase Contrast on: Text cut in dark", "Planted cut in dark"))

    @check("planted-faults", part="planted-faults", seconds=100, app="planted", simulator=True)
    def test_each_planted_fault_in_settings_fails_by_name(self):
        app = self.app("iphone")
        said = self.make(app, "audit", "DEVICE=iphone", passes=False, BUILT="1", AUDIT_SCREENS="settings", AUDIT_READINGS="1")
        log = audit_log(self, app)
        self.assertRegex(log, r"(?m)^READ [1-9]\d* texts on 4 pictures ")
        self.assertEqual(audited(log).get("Settings part 1"), EVERY_LOOK)
        self.assertNotIn("The audit found nothing to fix", said)
        found = [line for line in said.splitlines() if line.startswith("AUDIT ")]
        # Apple's audit names the part of Settings it was reading, and the readings see the whole list at once.
        apples = [line for line in found if line.startswith("AUDIT Settings part ")]
        for kind, name in self.READ:
            with self.subTest(f"the readings: {name}"):
                self.assertTrue(any(kind in line and name in line for line in found if line not in apples),
                                f"{kind} on {name} is named in\n" + "\n".join(found))
        # No picture shows that a button is too small to hit, so only Apple's audit names the last one.
        for name in ("Planted long label", "Planted nameless button", "Planted fixed size", "Planted text cut by an ellipsis",
                     "Planted three to one", "Planted small target"):
            with self.subTest(f"Apple's audit: {name}"):
                self.assertTrue(any(name in line for line in apples), f"{name} is named in\n" + "\n".join(apples))


if __name__ == "__main__":
    unittest.main()
