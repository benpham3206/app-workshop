"""The design step: a philosophy becomes directions, a builder picks one, and the factory builds from it.

`tooling/design.py` ships to every app as `tools/design.py`. These tests hold its color
arithmetic to known values, break a direction on purpose to show the check names what is
wrong, and follow one choice from `product.json` into the plan, the app's type and accent,
and the record of why.
"""

import copy
import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import design  # noqa: E402
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402
from generate import resolve  # noqa: E402
from validate import contracts, product  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
PHILOSOPHY = {
    "experience": "It is three in the afternoon and your back has been in a chair for five hours. "
                  "One minute later you are standing, breathing slower.",
    "feel": ["calm", "warm"],
    "never": ["a gym app", "neon"],
    "like": ["a paper notebook"],
    "ambitions": ["The phone becomes a breathing light"],
}
NOTEBOOK = {
    "id": "notebook", "name": "Notebook",
    "type": {"design": "serif", "answers": "a paper notebook", "why": "New York reads like a printed page."},
    "color": {"accent": "#2E6B4F", "neutral": "warm", "answers": "warm", "why": "Green ink on cream paper."},
    "icon": {"idea": "A page corner turned up like a bent knee.", "motifs": ["page", "fold"],
             "answers": "a paper notebook", "why": "The fold is the stretch."},
}
INSTRUMENT = {
    "id": "instrument", "name": "Instrument",
    "type": {"design": "default", "width": "expanded", "answers": "breathing slower", "why": "Wide letters slow the eye."},
    "color": {"accent": "#FFD400", "neutral": "cool", "answers": "calm", "why": "One bright mark on a quiet dial."},
    "icon": {"idea": "A dial hand at rest.", "motifs": ["dial"], "answers": "calm", "why": "A hand that has stopped."},
    "beyond": [{"idea": "The screen dims to a slow pulse you breathe with, drawn by a shader.",
                "answers": "the phone becomes a breathing light", "why": "It is the ambition, started small."}],
}
ACCENTS = ("#C2603A", "#FF9500", "#3A4FD0", "#0B1026", "#FFD400", "#22AA55", "#FF00AA", "#FFFFFF", "#000000", "#808080")
# Readable text, and a quiet gray that is not.
FAINT = {mode: {"page": "#FFFFFF", "surface": "#F6F3EC", "line": "#DCD6C8", "quiet": "#9A9A9A", "text": "#0E0E0D", "accent": "#C83E2B"}
         for mode in ("light", "dark")}


def directions(*items):
    return {"schema_version": 1, "directions": [copy.deepcopy(item) for item in items or (NOTEBOOK, INSTRUMENT)]}


def spec(**changes):
    return {**json.loads(EXAMPLE.read_text()), "philosophy": copy.deepcopy(PHILOSOPHY), **changes}


def generate(directory, selection, starter=True):
    config = Path(directory) / "selection.json"
    config.write_text(json.dumps(selection))
    output = Path(directory) / "app"
    arguments = ["generate", "--config", str(config), "--output", str(output)] + (["--starter", "apple"] if starter else [])
    return scaffold.main(arguments), output


def tool(project, *arguments):
    return subprocess.run([sys.executable, str(project / "tools" / "design.py"), *arguments],
                          cwd=project, capture_output=True, text=True, check=False)


class ColorsReadAsText(unittest.TestCase):
    def test_contrast_is_the_ratio_apple_gives_its_minimums_in(self):
        self.assertAlmostEqual(design.contrast("#000000", "#FFFFFF"), 21.0, places=2)
        self.assertAlmostEqual(design.contrast("#FFFFFF", "#000000"), 21.0, places=2)
        # The lightest gray that reads on white at 4.5:1.
        self.assertAlmostEqual(design.contrast("#767676", "#FFFFFF"), 4.54, places=2)
        self.assertAlmostEqual(design.contrast("#C83E2B", "#0E0E0D"), 3.84, places=2)

    def test_a_color_survives_the_trip_through_lightness_chroma_and_hue(self):
        for value in ACCENTS:
            self.assertEqual(design.from_oklch(*design.to_oklch(value)), value)

    def test_every_derived_palette_reads_in_all_four_appearances(self):
        for accent in ACCENTS:
            for neutral in design.NEUTRALS:
                with self.subTest(accent=accent, neutral=neutral):
                    tokens = design.palette({"accent": accent, "neutral": neutral})
                    self.assertEqual(design.contrast_problems(tokens), [])
                    self.assertEqual(set(tokens["light"]), set(design.ROLES))
                    # Increase Contrast reaches what Apple says to strive for.
                    for appearance, _, _, ratio, _ in design.ratios(tokens):
                        if appearance.endswith("_contrast"):
                            self.assertGreaterEqual(ratio, 7.0 - 0.005)
                    # A filled button's white label still reads on the dark accent.
                    self.assertGreaterEqual(design.contrast("#FFFFFF", tokens["dark"]["accent"]), 3.0)

    def test_an_accent_that_already_reads_is_kept_and_one_that_does_not_only_gets_darker(self):
        self.assertEqual(design.palette({"accent": "#2e6b4f", "neutral": "plain"})["light"]["accent"], "#2E6B4F")
        moved = design.palette({"accent": "#FFD400", "neutral": "plain"})["light"]["accent"]
        self.assertNotEqual(moved, "#FFD400")
        self.assertLess(design.to_oklch(moved)[0], design.to_oklch("#FFD400")[0])
        self.assertLess(abs(design.to_oklch(moved)[2] - design.to_oklch("#FFD400")[2]), 12, "the hue stays yellow")

    def test_the_neutrals_lean_the_way_the_family_says(self):
        plain = design.palette({"accent": "#3A4FD0", "neutral": "plain"})["light"]["surface"]
        self.assertEqual(len({plain[1:3], plain[3:5], plain[5:7]}), 1, "plain grays have no hue")
        warm = design.to_oklch(design.palette({"accent": "#3A4FD0", "neutral": "warm"})["light"]["surface"])[2]
        cool = design.to_oklch(design.palette({"accent": "#3A4FD0", "neutral": "cool"})["light"]["surface"])[2]
        own = design.to_oklch(design.palette({"accent": "#22AA55", "neutral": "accent"})["light"]["surface"])[2]
        self.assertLess(abs(warm - 75), 20)
        self.assertLess(abs(cool - 255), 20)
        self.assertLess(abs(own - design.to_oklch("#22AA55")[2]), 20)

    def test_a_pair_that_does_not_read_is_named_with_its_ratio_and_minimum(self):
        found = design.contrast_problems(FAINT)
        self.assertIn("Light: quiet #9A9A9A on page #FFFFFF reads 2.81:1, below 4.5:1 "
                      "(Apple's Accessibility guidelines, read 2026-12-13)", found)
        self.assertTrue(any(line.startswith("Light: quiet #9A9A9A on surface #F6F3EC reads 2.54:1") for line in found))
        self.assertFalse(any("text" in line for line in found), "the text color reads, so it is not reported")

    def test_an_accent_may_sit_between_the_two_minimums_and_no_lower(self):
        # Apple allows less than 4.5:1 by default when Increase Contrast gives more, and nothing below 3:1.
        middle = copy.deepcopy(FAINT)
        for mode in middle:
            middle[mode]["quiet"] = "#52504B"
        middle["dark"] = {"page": "#0E0E0D", "surface": "#1C1C1A", "line": "#3A3936", "quiet": "#DCD6C8", "text": "#F6F3EC", "accent": "#C83E2B"}
        self.assertEqual(design.contrast_problems(middle), [])
        middle["light"]["accent"] = "#FFD400"
        self.assertEqual(design.contrast_problems(middle), [
            "Light: accent #FFD400 on page #FFFFFF reads 1.43:1, below 3:1 (Apple's Accessibility guidelines, read 2026-12-13)",
            "Light: accent #FFD400 on surface #F6F3EC reads 1.29:1, below 3:1 (Apple's Accessibility guidelines, read 2026-12-13)"])

    def test_increase_contrast_moves_text_and_accent_and_leaves_the_ground(self):
        tokens = design.palette({"accent": "#C2603A", "neutral": "warm"})
        sharp = design.sharpened(tokens)
        for mode in ("light", "dark"):
            self.assertEqual(sharp[f"{mode}_contrast"]["page"], tokens[mode]["page"])
            self.assertEqual(sharp[f"{mode}_contrast"]["surface"], tokens[mode]["surface"])
            self.assertNotEqual(sharp[f"{mode}_contrast"]["accent"], tokens[mode]["accent"])
        self.assertLess(design.luminance(sharp["light_contrast"]["accent"]), design.luminance(tokens["light"]["accent"]))
        self.assertGreater(design.luminance(sharp["dark_contrast"]["accent"]), design.luminance(tokens["dark"]["accent"]))

    def test_a_ground_no_color_can_read_on_is_reported_for_increase_contrast(self):
        gray = {mode: {"page": "#808080", "surface": "#808080", "line": "#707070", "quiet": "#000000", "text": "#000000", "accent": "#000000"}
                for mode in ("light", "dark")}
        found = design.contrast_problems(gray)
        self.assertTrue(any(line.startswith("Light, Increase Contrast: text #000000 on page #808080 reads 5.32:1, below 7:1") for line in found), found)


class DirectionsQuoteThePhilosophy(unittest.TestCase):
    def problems(self, change):
        """What the check says about the notebook direction after `change` edits it."""
        direction = copy.deepcopy(NOTEBOOK)
        change(direction)
        return design.direction_problems(direction, PHILOSOPHY)

    def test_directions_written_from_the_philosophy_pass(self):
        self.assertEqual(design.directions_problems(directions(), PHILOSOPHY), [])

    def test_a_quote_may_come_from_any_part_of_the_philosophy_in_any_case(self):
        for quote in ("Breathing Slower", "calm", "NEON", "a paper notebook", "a breathing light"):
            self.assertEqual(self.problems(lambda item: item["type"].update(answers=quote)), [], quote)

    def test_each_broken_direction_is_named(self):
        cases = {
            'type.answers must quote the philosophy word for word; "energy" is not in it':
                lambda item: item["type"].update(answers="energy"),
            "color.answers must quote the philosophy": lambda item: item["color"].pop("answers"),
            "icon.why must say in a sentence how the choice answers the quote": lambda item: item["icon"].update(why=" "),
            "type.design must be one of: default, rounded, serif, monospaced": lambda item: item["type"].update(design="comic"),
            "type.width is expanded, and only the default design has widths": lambda item: item["type"].update(width="expanded"),
            "type.width must be one of: standard, compressed, condensed, expanded": lambda item: item["type"].update(width="wide"),
            "color.accent must be a color such as #C2603A": lambda item: item["color"].update(accent="green"),
            "color.neutral must be one of: plain, warm, cool, accent": lambda item: item["color"].update(neutral="beige"),
            "icon.motifs must list one to five things": lambda item: item["icon"].update(motifs=[]),
            "icon.idea must say what the icon shows": lambda item: item["icon"].update(idea=""),
            "direction.color has an unknown field: accents": lambda item: item["color"].update(accents="#000000"),
            "direction has an unknown field: font": lambda item: item.update(font="Papyrus"),
            "direction.id must be lowercase letters, digits, and hyphens": lambda item: item.update(id="Note Book"),
            "direction.icon is missing": lambda item: item.pop("icon"),
            'beyond[0].answers must quote the philosophy word for word; "speed" is not in it':
                lambda item: item.update(beyond=[{"idea": "A shader", "answers": "speed", "why": "Fast."}]),
            "beyond[0].idea must say what to build": lambda item: item.update(beyond=[{"answers": "calm", "why": "Quiet."}]),
        }
        for expected, change in cases.items():
            with self.subTest(expected=expected):
                found = self.problems(change)
                self.assertTrue(any(expected in line for line in found), found)

    def test_beyond_takes_anything_that_gives_its_reason(self):
        wild = [{"idea": "No app at all: a brass bell on the desk that rings when you have sat for an hour. " * 3,
                 "answers": "your back has been in a chair", "why": "The bell is the reminder."},
                {"idea": "Set every title in a typeface drawn by hand and licensed for the app.", "answers": "a paper notebook",
                 "why": "Handwriting belongs in a notebook."}]
        self.assertEqual(self.problems(lambda item: item.update(beyond=wild)), [])

    def test_a_choice_needs_more_than_one_direction_and_each_needs_its_own_id(self):
        self.assertIn("design/directions.json must hold two to six directions, so there is a choice to make; it holds 1",
                      design.directions_problems(directions(NOTEBOOK), PHILOSOPHY))
        self.assertIn("two directions share the id notebook", design.directions_problems(directions(NOTEBOOK, NOTEBOOK), PHILOSOPHY))
        self.assertEqual(len(design.directions_problems({"directions": []}, PHILOSOPHY)), 1)
        broken = directions()
        broken["directions"][0]["type"]["design"] = "comic"
        self.assertEqual(design.directions_problems(broken, PHILOSOPHY),
                         ["directions[notebook].type.design must be one of: default, rounded, serif, monospaced"])

    def test_the_brief_carries_the_philosophy_and_the_rules(self):
        text = design.brief(spec())
        for line in (PHILOSOPHY["experience"], "  - a gym app", "  - The phone becomes a breathing light",
                     "Write design/directions.json with three or four directions.",
                     "beyond: anything the three fields above cannot say.", "4.5:1 at least, and 7:1 with Increase Contrast on"):
            self.assertIn(line, text)
        with self.assertRaisesRegex(design.DesignError, "has no philosophy yet"):
            design.brief(json.loads(EXAMPLE.read_text()))


class TheFactoryBuildsFromTheChoice(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()

    def test_the_plan_takes_its_type_and_colors_from_the_chosen_direction(self):
        chosen = product.validate(spec(design=copy.deepcopy(INSTRUMENT)), self.catalog)
        plan = resolve.resolve(chosen, self.catalog)
        self.assertEqual(plan["type"], {"design": "default", "width": "expanded"})
        self.assertEqual(plan["tokens"], design.palette(INSTRUMENT["color"]))
        self.assertEqual(design.contrast_problems(plan["tokens"]), [])

    def test_without_a_direction_the_identity_recipe_sets_the_type(self):
        plan = resolve.resolve(product.validate(spec(), self.catalog), self.catalog)
        # The example is playful-kinetic, whose contract names the rounded design.
        self.assertEqual(plan["type"], {"design": "rounded", "width": "standard"})
        self.assertIsNone(plan["tokens"])

    def test_tokens_written_by_hand_win_over_the_directions_color(self):
        hand = {"light": design.palette({"accent": "#000000", "neutral": "plain"})["light"],
                "dark": design.palette({"accent": "#000000", "neutral": "plain"})["dark"]}
        plan = resolve.resolve(product.validate(spec(design=copy.deepcopy(NOTEBOOK), tokens=hand), self.catalog), self.catalog)
        self.assertEqual(plan["tokens"], hand)
        self.assertEqual(plan["type"]["design"], "serif")

    def test_a_design_that_does_not_come_from_the_philosophy_is_refused(self):
        selection = spec(design=copy.deepcopy(NOTEBOOK))
        del selection["philosophy"]
        with self.assertRaisesRegex(ScaffoldError, "design was chosen from a philosophy, and product.json has none"):
            product.validate(selection, self.catalog)
        selection = spec(design=copy.deepcopy(NOTEBOOK))
        selection["philosophy"]["like"] = ["a chalkboard"]
        with self.assertRaisesRegex(ScaffoldError, 'design.type.answers must quote the philosophy word for word; "a paper notebook"'):
            product.validate(selection, self.catalog)
        with self.assertRaisesRegex(ScaffoldError, "philosophy is missing experience"):
            product.validate(spec(philosophy={"feel": ["calm"]}), self.catalog)

    def test_every_direction_the_check_accepts_fits_the_product_schema(self):
        for direction in (NOTEBOOK, INSTRUMENT):
            self.assertEqual(design.direction_problems(direction, PHILOSOPHY), [])
            product.validate(spec(design=copy.deepcopy(direction)), self.catalog)

    def test_the_app_gets_the_type_the_accent_and_the_record(self):
        with tempfile.TemporaryDirectory() as directory:
            code, app = generate(directory, spec(design=copy.deepcopy(INSTRUMENT)))
            self.assertEqual(code, 0)
            typography = (app / "Shared" / "Typography.swift").read_text()
            self.assertIn("static let design: Font.Design = .default", typography)
            self.assertIn("static let width: Font.Width? = .expanded", typography)
            accent = json.loads((app / "Shared" / "Assets.xcassets" / "AccentColor.colorset" / "Contents.json").read_text())
            self.assertEqual([entry.get("appearances", []) for entry in accent["colors"]], [
                [], [{"appearance": "luminosity", "value": "dark"}], [{"appearance": "contrast", "value": "high"}],
                [{"appearance": "luminosity", "value": "dark"}, {"appearance": "contrast", "value": "high"}]])
            full = design.appearances(design.palette(INSTRUMENT["color"]))
            written = ["#" + "".join(entry["color"]["components"][channel][2:] for channel in ("red", "green", "blue"))
                       for entry in accent["colors"]]
            self.assertEqual(written, [full[name]["accent"] for name in design.APPEARANCES])
            self.assertEqual(len(set(written)), 4, "each appearance has its own accent")
            record = (app / "docs" / "design" / "DIRECTION.md").read_text()
            for line in ("## Chosen: Instrument", '| Type | default, expanded | "breathing slower" | Wide letters slow the eye. |',
                         "### Beyond", "| accent on page |", PHILOSOPHY["experience"]):
                self.assertIn(line, record)
            brief = json.loads((app / "design" / "icon-brief.json").read_text())
            self.assertEqual(brief["visual_motifs"], ["dial"])
            self.assertEqual(brief["avoid"], ["a gym app", "neon"])
            self.assertTrue((app / "AppTests" / "DesignShots.swift").is_file())
            self.assertNotIn("{{", (app / "AppTests" / "DesignShots.swift").read_text())
            check = subprocess.run([sys.executable, str(app / "tools" / "readiness.py")], cwd=app, capture_output=True, text=True)
            self.assertEqual(check.returncode, 0, check.stdout)

    def test_the_standard_width_leaves_each_platform_its_own(self):
        with tempfile.TemporaryDirectory() as directory:
            code, app = generate(directory, spec(design=copy.deepcopy(NOTEBOOK)))
            self.assertEqual(code, 0)
            typography = (app / "Shared" / "Typography.swift").read_text()
            self.assertIn("static let design: Font.Design = .serif", typography)
            self.assertIn("static let width: Font.Width? = nil", typography)

    def test_the_record_says_what_is_still_to_do(self):
        with tempfile.TemporaryDirectory() as directory:
            code, app = generate(directory, json.loads(EXAMPLE.read_text()), starter=False)
            self.assertEqual(code, 0)
            self.assertIn("## No philosophy yet", (app / "docs" / "design" / "DIRECTION.md").read_text())
            self.assertEqual(json.loads((app / "design" / "icon-brief.json").read_text())["visual_motifs"], [])
        self.assertIn("## No direction chosen yet", design.record(spec()))

    def test_make_check_names_a_pair_of_colors_that_does_not_read(self):
        with tempfile.TemporaryDirectory() as directory:
            code, app = generate(directory, spec(tokens=FAINT), starter=False)
            self.assertEqual(code, 0)
            check = subprocess.run([sys.executable, str(app / "tools" / "readiness.py")], cwd=app, capture_output=True, text=True)
            self.assertEqual(check.returncode, 2, check.stdout)
            self.assertIn("Light: quiet #9A9A9A on page #FFFFFF reads 2.81:1, below 4.5:1 (Apple's Accessibility guidelines, "
                          "read 2026-12-13). Change tokens or the design's accent in product.json", check.stdout)


class TheBoardAndThePick(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)

    def app(self, selection=None, starter=False):
        code, app = generate(self.directory.name, selection or spec(), starter)
        self.assertEqual(code, 0)
        return app

    def write(self, app, document=None):
        (app / "design" / "directions.json").write_text(json.dumps(document or directions()))

    def test_the_tool_says_what_is_missing_before_it_draws(self):
        app = self.app(json.loads(EXAMPLE.read_text()))
        result = tool(app, "board")
        self.assertEqual(result.returncode, 1)
        self.assertIn('has no philosophy yet', result.stderr)
        self.assertIn('"experience": "What it is like when this works.', result.stderr)

        (app / "product.json").write_text(json.dumps(spec()))
        result = tool(app, "board")
        self.assertEqual(result.returncode, 1)
        self.assertIn("design/directions.json does not exist yet. Run `make design-brief`", result.stderr)

        broken = directions()
        broken["directions"][0]["color"]["answers"] = "loud"
        self.write(app, broken)
        result = tool(app, "board")
        self.assertEqual(result.returncode, 1)
        self.assertIn('- directions[notebook].color.answers must quote the philosophy word for word; "loud" is not in it', result.stderr)
        self.assertFalse((app / "docs" / "design" / "board" / "index.html").exists())

    def test_the_board_shows_each_direction_with_its_reasons_colors_and_ratios(self):
        app = self.app()
        self.write(app)
        result = tool(app, "board")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("This project has no app to run yet", result.stdout)
        page = (app / "docs" / "design" / "board" / "index.html").read_text()
        tokens = design.palette(INSTRUMENT["color"])
        for line in ("<h2>Notebook</h2>", "<h2>Instrument</h2>", "Answers &ldquo;a paper notebook&rdquo;. New York reads like a printed page.",
                     "default, expanded", tokens["light"]["accent"], design.sharpened(tokens)["dark_contrast"]["accent"],
                     "<th>accent on surface</th>", "make design-choose DIRECTION=instrument", "drawn by a shader", "No direction is chosen yet."):
            self.assertIn(line, page)
        self.assertNotIn('src="shots/', page, "no app drew a screen, so the page shows none")
        # What the app's tests read to draw each direction.
        shots = json.loads((app / "design" / "board.json").read_text())
        self.assertEqual([item["id"] for item in shots], ["notebook", "instrument"])
        self.assertEqual(shots[1]["width"], "expanded")
        self.assertEqual(set(shots[0]["accent"]), set(design.APPEARANCES))

    def test_the_board_takes_its_screens_from_the_apps_own_runner(self):
        app = self.app()
        self.write(app)
        runner = app / "scripts" / "run.sh"
        runner.parent.mkdir()

        def run(script):
            runner.write_text("#!/bin/sh\n" + script)
            runner.chmod(runner.stat().st_mode | stat.S_IXUSR)
            return tool(app, "board")

        drawn = run('[ "$1" = shots ] || exit 9\nexit 0\n')
        self.assertEqual(drawn.returncode, 0, drawn.stderr)
        page = (app / "docs" / "design" / "board" / "index.html").read_text()
        for key in ("light", "dark", "contrast", "large", "results"):
            self.assertIn(f'src="shots/instrument-{key}.png"', page)

        none = run("exit 3\n")
        self.assertEqual(none.returncode, 0)
        self.assertIn("The screens are drawn on iPhone or iPad, and this app has neither.", none.stdout)
        self.assertNotIn('src="shots/', (app / "docs" / "design" / "board" / "index.html").read_text())

        failed = run("exit 1\n")
        self.assertEqual(failed.returncode, 1)
        self.assertIn("The app's tests could not draw the screens.", failed.stderr)

        skipped = tool(app, "board", "--no-screens")
        self.assertEqual(skipped.returncode, 0, skipped.stderr)

    def test_choosing_writes_the_direction_and_the_update_applies_it(self):
        app = self.app(starter=True)
        self.write(app)
        before = json.loads((app / "product.json").read_text())
        unknown = tool(app, "choose", "sunset")
        self.assertEqual(unknown.returncode, 1)
        self.assertIn("No direction is named sunset. The ids are: notebook, instrument", unknown.stderr)
        self.assertEqual(json.loads((app / "product.json").read_text()), before)

        chosen = tool(app, "choose", "notebook")
        self.assertEqual(chosen.returncode, 0, chosen.stderr)
        self.assertIn("Wrote Notebook into product.json as design.", chosen.stdout)
        self.assertIn(f"make update PROJECT={app.resolve()} APPLY=1", chosen.stdout)
        after = json.loads((app / "product.json").read_text())
        self.assertEqual(after, {**before, "design": NOTEBOOK})

        self.assertIn("Font.Design = .rounded", (app / "Shared" / "Typography.swift").read_text())
        self.assertEqual(scaffold.main(["update", "--project", str(app), "--apply"]), 0)
        self.assertIn("Font.Design = .serif", (app / "Shared" / "Typography.swift").read_text())
        self.assertIn("## Chosen: Notebook", (app / "docs" / "design" / "DIRECTION.md").read_text())
        accent = json.loads((app / "Shared" / "Assets.xcassets" / "AccentColor.colorset" / "Contents.json").read_text())
        self.assertEqual(accent["colors"][0]["color"]["components"]["green"], "0x6B")
        page = tool(app, "board", "--no-screens")
        self.assertEqual(page.returncode, 0, page.stderr)
        self.assertIn("Chosen: <code>notebook</code>", (app / "docs" / "design" / "board" / "index.html").read_text())

    def test_choosing_says_when_tokens_written_by_hand_still_win(self):
        hand = design.palette({"accent": "#000000", "neutral": "plain"})
        app = self.app(spec(tokens=hand))
        self.write(app)
        chosen = tool(app, "choose", "instrument")
        self.assertEqual(chosen.returncode, 0, chosen.stderr)
        self.assertIn("also has tokens written by hand, and those win over the direction's color", chosen.stdout)

    def test_choose_preserves_product_bytes_after_an_interrupted_write(self):
        app = self.app(starter=True)
        self.write(app)
        selection = app / "product.json"
        selection.chmod(0o640)
        before = selection.read_bytes()
        write = Path.write_bytes

        def interrupted(path, data):
            write(path, data[:3])
            raise OSError("disk full")

        with patch.object(Path, "write_bytes", interrupted):
            with self.assertRaisesRegex(design.DesignError, "disk full"):
                design.choose(app, "notebook")
        self.assertEqual(selection.read_bytes(), before)
        self.assertEqual(stat.S_IMODE(selection.stat().st_mode), 0o640)
        self.assertEqual(list(app.glob(".design-*")), [])
        self.write(app, directions({**NOTEBOOK, "name": "abc\ud800"}))
        with self.assertRaisesRegex(design.DesignError, "Could not write product.json"):
            design.choose(app, "notebook")
        self.assertEqual(selection.read_bytes(), before)
        self.write(app)
        design.choose(app, "notebook")
        self.assertEqual(stat.S_IMODE(selection.stat().st_mode), 0o640)

    def icon_option(self, app, name="fold"):
        option = app / design.ICONS / name / "AppIcon.icon"
        (option / "Assets").mkdir(parents=True)
        (option / "icon.json").write_text('{"groups": []}')
        (option / "Assets" / "fold.svg").write_text("<svg/>")
        return option

    def test_an_icon_option_becomes_the_apps_icon(self):
        app = self.app(starter=True)
        self.icon_option(app)
        self.assertEqual(sorted(design.icon_options(app)), ["fold"])
        missing = tool(app, "icon", "arc")
        self.assertEqual(missing.returncode, 1)
        self.assertIn("No icon option is named arc. The options are: fold", missing.stderr)
        self.assertTrue((app / design.APP_ICON / "Assets/mark.svg").is_file())

        chosen = tool(app, "icon", "fold")
        self.assertEqual(chosen.returncode, 0, chosen.stderr)
        icon = app / design.APP_ICON
        self.assertEqual(sorted(path.name for path in icon.rglob("*") if path.is_file()), ["fold.svg", "icon.json"])

    def test_icon_selection_preserves_the_old_package_when_install_fails(self):
        app = self.app(starter=True)
        option = self.icon_option(app)
        target = app / design.APP_ICON
        before = {path.relative_to(target): path.read_bytes() for path in target.rglob("*") if path.is_file()}
        builder_stage = target.with_name(target.name + ".new")
        builder_stage.mkdir()
        (builder_stage / "builder.txt").write_text("Keep me.")
        replace = Path.replace

        def interrupted(path, destination):
            if destination == target and path.name != "previous":
                raise OSError("install failed")
            return replace(path, destination)

        with patch.object(Path, "replace", interrupted):
            with self.assertRaisesRegex(OSError, "install failed"):
                design.choose_icon(app, "fold")
        self.assertEqual({path.relative_to(target): path.read_bytes() for path in target.rglob("*") if path.is_file()}, before)
        self.assertEqual((builder_stage / "builder.txt").read_text(), "Keep me.")
        self.assertEqual(list(target.parent.glob(".design-icon-*")), [])
        (option / "icon.json").unlink()
        with self.assertRaisesRegex(design.DesignError, "containing icon.json"):
            design.choose_icon(app, "fold")
        self.assertEqual({path.relative_to(target): path.read_bytes() for path in target.rglob("*") if path.is_file()}, before)

    def test_update_keeps_a_chosen_icon_package_and_release_check_accepts_it(self):
        app = self.app(starter=True)
        self.icon_option(app)
        self.assertEqual(tool(app, "icon", "fold").returncode, 0)
        command = ["make", "update", f"PROJECT={app}", "APPLY=1"]
        for _ in range(2):
            update = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
            self.assertEqual(update.returncode, 0, update.stderr)
            self.assertIn("0 conflict(s)", update.stdout)
            self.assertNotIn(design.APP_ICON, update.stdout)
        icon = app / design.APP_ICON
        self.assertEqual({path.relative_to(icon).as_posix(): path.read_text() for path in icon.rglob("*") if path.is_file()},
                         {"icon.json": '{"groups": []}', "Assets/fold.svg": "<svg/>"})
        release = subprocess.run(["make", "release-check"], cwd=app, capture_output=True, text=True)
        self.assertNotIn("AppIcon.icon still holds", release.stdout)
        self.assertIn("Release:", release.stdout)

    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build and test with Xcode")
    def test_the_apps_tests_draw_its_first_screen_in_each_direction(self):
        # Every module whose view the root shows, so the pictures need each object the root reads.
        app = self.app(spec(platforms=["ios", "ipados", "macos", "watchos"],
                            modules=["active-activity", "badges", "mascot", "notifications", "widgets"], options={}), starter=True)
        self.write(app)
        result = subprocess.run(["make", "design"], cwd=app, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        page = (app / "docs" / "design" / "board" / "index.html").read_text()
        pictures = {}
        for direction in ("notebook", "instrument"):
            for key, _ in design.SCREENS:
                picture = app / "docs" / "design" / "board" / "shots" / f"{direction}-{key}.png"
                self.assertEqual(picture.read_bytes()[:8], b"\x89PNG\r\n\x1a\n", picture.name)
                self.assertIn(f'src="shots/{picture.name}"', page)
                pictures[direction, key] = picture.read_bytes()
        self.assertNotEqual(pictures["notebook", "light"], pictures["instrument", "light"], "two directions draw two screens")
        self.assertNotEqual(pictures["notebook", "light"], pictures["notebook", "dark"])
        self.assertNotEqual(pictures["notebook", "light"], pictures["notebook", "large"])
        # An ordinary test run skips the drawing.
        ordinary = subprocess.run(["make", "test", "DEVICE=iphone"], cwd=app, capture_output=True, text=True)
        self.assertEqual(ordinary.returncode, 0, ordinary.stdout + ordinary.stderr)


if __name__ == "__main__":
    unittest.main()
