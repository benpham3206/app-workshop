"""The pins module keeps its rules, and each rule has a planted fault in tests/generation/mutants-swift.json.

AppTests/PinsTests.swift is the app's own test of the module and runs in the generated app. A planted fault cannot run
that, because the fault runner starts a Python test. So two things stand in here:

- the shelf, compiled with `xcrun swiftc` and run through tests/pins/main.swift, which holds the rules of order,
  delete, removal, Undo, a relaunch, and erase, in seconds and with no test host,
- the text of RootView.swift and App/PinViews.swift, for what only a screen can run: that the list and a delete read
  one order, that the swipe leaves the trailing edge its Delete, and that every pinned row has a name for VoiceOver.

A machine with no Swift compiler skips the compiled tests with the reason.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import limits
from test_sync_core import FLAGS, NO_SWIFT

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "templates/starters/apple"
ROOT_VIEW = APP / "App/RootView.swift"
VIEWS = APP / "App/PinViews.swift"
MODEL = APP / "App/Pins.swift"
RUNNER = ROOT / "tests/pins/main.swift"
# The shelf and what it reads: a result, and the store's key.
CORE = [APP / "Shared/Entry.swift", APP / "Shared/Stores.swift", APP / "Shared/VersionedFile.swift", MODEL, RUNNER]
MODULE = [MODEL, VIEWS, APP / "AppTests/PinsTests.swift"]


def without_the_module(text):
    """The text as the compiler reads it with MODULE_PINS off: the module's blocks gone, or their `#else` kept."""
    kept, stack = [], []
    for line in text.splitlines():
        word = line.strip()
        if word.startswith("#if"):
            stack.append([word == "#if MODULE_PINS", word == "#if MODULE_PINS"])
            if stack[-1][0]:
                continue
        elif word.startswith("#else") and stack and stack[-1][0]:
            stack[-1][1] = False
            continue
        elif word.startswith("#endif"):
            if stack.pop()[0]:
                continue
        if not any(skipping for _, skipping in stack):
            kept.append(line)
    return "\n".join(kept)


def code(text):
    """The lines of Swift without their comments."""
    return "\n".join(re.sub(r"//.*", "", line) for line in text.splitlines())


@unittest.skipIf(NO_SWIFT is not None, NO_SWIFT or "")
class ThePinShelf(unittest.TestCase):
    """The shelf, compiled, against the rules in tests/pins/main.swift."""

    @classmethod
    def setUpClass(cls):
        cls.folder = Path(tempfile.mkdtemp())
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.runner = cls.folder / "runner"
        built = subprocess.run(["xcrun", "swiftc", *FLAGS, "-D", "MODULE_PINS", *map(str, CORE), "-o", str(cls.runner)],
                               capture_output=True, text=True, check=False, timeout=limits.SUITE)
        if built.returncode != 0:
            why = "The pin shelf and its runner do not compile.\n" + built.stderr[-3000:]
            # A planted fault that does not compile was not noticed by any check. tooling/mutants.py reads this code.
            if "MUTANT_DID_NOT_RUN" in os.environ:
                print(why, flush=True)
                os._exit(int(os.environ["MUTANT_DID_NOT_RUN"]))
            raise AssertionError(why)

    def test_the_shelf_keeps_its_rules(self):
        result = subprocess.run([str(self.runner)], capture_output=True, text=True, check=False, timeout=limits.SUITE)
        print(result.stdout, file=sys.stderr, end="")
        wanted = set(re.findall(r'^rule\("([^"]+)"', RUNNER.read_text(encoding="utf-8"), re.MULTILINE))
        passed = {line[3:] for line in result.stdout.splitlines() if line.startswith("ok ")}
        failed = [line for line in result.stdout.splitlines() if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertEqual(wanted - passed, set(), "A rule did not run.\n" + result.stderr[-2000:])
        self.assertEqual(result.returncode, 0, result.stderr[-2000:])


class ThePinsInTheApp(unittest.TestCase):
    """What the views do, read from their text, because only a screen runs them."""

    @classmethod
    def setUpClass(cls):
        cls.root = ROOT_VIEW.read_text(encoding="utf-8")
        cls.views = VIEWS.read_text(encoding="utf-8")

    def test_every_file_the_module_owns_is_behind_its_condition(self):
        for path in MODULE:
            lines = path.read_text(encoding="utf-8").splitlines()
            self.assertEqual(lines[0], "#if MODULE_PINS", path.name)
            self.assertEqual(lines[-1], "#endif", path.name)

    def test_with_the_module_off_the_root_view_names_no_pin(self):
        left = code(without_the_module(self.root))
        self.assertIsNone(re.search(r"(?i)\bpin|pins\b", left), "RootView must be what it is without the module")
        self.assertIn("task.entries", left)

    def test_the_list_and_a_delete_read_one_order(self):
        text = without_the_module(self.root)
        self.assertIn("private var ordered: [Entry] {\n        task.entries", text)
        self.assertIn("pins?.ordered(task.entries) ?? task.entries", self.root)
        self.assertIn("private var shown: [Entry] { ordered.matching(query) }", self.root)
        self.assertIn("ForEach(shown) { entry in", self.root)
        self.assertIn("ordered.shown(at: offsets, matching: query).forEach(delete)", self.root,
                      "the offsets of a delete index the list as shown, and pins change that order")

    def test_a_row_is_pinnable_inside_its_row_and_keeps_its_background(self):
        row = self.root.split("ForEach(shown) { entry in", 1)[1].split(".onDelete", 1)[0]
        self.assertRegex(row, r"(?s)EntryRow\(entry: entry\)\s+#if MODULE_PINS\s+\.pinnable\(entry\) \{ delete\(entry\) \}\s+#endif\s+"
                              r"\.listRowBackground\(background\(of: entry\)\)")

    def test_the_detail_has_a_pin_button_and_a_pinned_row_moves(self):
        detail = self.root.split("} detail: {", 1)[1].split("} else {", 1)[0]
        self.assertRegex(detail, r"(?s)#if MODULE_PINS\s+\.pinButton\(for: entry\)\s+#endif")
        self.assertRegex(self.root, r"(?s)#if MODULE_PINS\s+\.animatingPins\(\)\s+#endif")

    def test_the_swipe_pins_with_a_full_swipe_and_the_trailing_edge_still_deletes(self):
        # Apple's page for swipeActions, read 2026-12-15: with swipe actions of your own, SwiftUI no longer makes the
        # Delete that onDelete gives, and you make it.
        self.assertIn(".swipeActions(edge: .leading, allowsFullSwipe: true)", self.views)
        trailing = self.views.split(".swipeActions(edge: .trailing, allowsFullSwipe: true) {", 1)[1].split(".contextMenu", 1)[0]
        self.assertIn('Button(role: .destructive, action: delete) {\n                    Label("Delete", systemImage: "trash")', trailing)

    def test_a_gesture_is_never_the_only_way_and_the_mark_has_a_name(self):
        menu = self.views.split(".contextMenu {", 1)[1].split("} else {", 1)[0]
        self.assertIn("pinOrUnpin(pins, entry)", menu)
        self.assertIn('Label("Pinned", systemImage: "pin.fill")\n            .labelStyle(.iconOnly)', self.views)
        self.assertIn(".accessibilityElement(children: .combine)", self.views)

    def test_the_shelf_hears_of_each_removal_and_each_undo(self):
        # AppTests/PinsTests.swift runs this with a real FirstTask. Here it is read, so that a planted fault needs no Xcode.
        main = (APP / "App/AppMain.swift").read_text(encoding="utf-8")
        task = (APP / "Shared/FirstTask.swift").read_text(encoding="utf-8")
        self.assertRegex(main, r"(?s)#if MODULE_PINS\s+\.environment\(pins\)\s+\.onAppear \{ firstTask\.tell\(pins\) \}\s+#endif")
        self.assertIn("for follower in followers { follower.resultWasRemoved(entry.id) }", task)
        self.assertIn("for follower in followers { follower.resultCameBack(restoration) }", task)
        self.assertNotIn("restoration", self.views, "a view can miss the first of two Undos")

    def test_erase_everything_clears_the_shelf_and_the_export_covers_its_key(self):
        erase = (APP / "App/YourData.swift").read_text(encoding="utf-8")
        self.assertRegex(erase, r"(?s)case \.pins:\s+#if MODULE_PINS\s+holdings\.pins\?\.erase\(\)\s+#endif\s+break")
        self.assertRegex(erase, r"(?s)#if MODULE_PINS\s+holdings\.pins = pins\s+#endif")
        self.assertIn("case .pins: [Key.pinned]", (APP / "Shared/Stores.swift").read_text(encoding="utf-8"))

    def test_a_row_moves_to_its_new_place_unless_reduce_motion_is_on(self):
        self.assertIn("content.animation(reduceMotion ? nil : .default, value: pins?.pinned)", self.views)

    def test_the_module_plays_no_haptic(self):
        # The starter plays one for a result that lands and one for a failure. A system swipe has its own feel.
        for path in MODULE[:2]:
            self.assertNotIn("sensoryFeedback", path.read_text(encoding="utf-8"), path.name)
            self.assertNotIn("UIImpactFeedbackGenerator", path.read_text(encoding="utf-8"), path.name)


if __name__ == "__main__":
    unittest.main()
