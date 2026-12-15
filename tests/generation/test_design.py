"""The design step: a philosophy becomes directions, a builder picks one, and the factory builds from it.

`tooling/design.py` ships to every app as `tools/design.py`. These tests hold its color
arithmetic to known values, break a direction on purpose to show the check names what is
wrong, and follow one choice from `product.json` into the plan, the app's type and accent,
and the record of why.
"""

import copy
import html
import json
import os
import re
import shlex
import shutil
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
from generate import resolve, starter  # noqa: E402
from validate import contracts, product  # noqa: E402
import limits  # noqa: E402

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


# The pictures `make see` asks for, and a stand-in xcodebuild that writes them as the app's tests would.
SEEN = [f"app-{state}-{look}.png" for state in ("empty", "results", "working", "failed")
        for look in ("light", "dark", "large", "rtl", "double")]
# The stand-in draws what the request asks for, and only the doubled look when the run starts with doubled strings.
SEE_XCODEBUILD = """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path

if sys.argv[1:] == ["-version"]:
    sys.exit(0)
assert sys.argv[-1] == "test" and any(item.endswith("/DesignShots") for item in sys.argv)
config = Path(os.environ["TEST_RUNNER_DESIGN_BOARD"])
(request,) = json.loads(config.read_text())
assert request["id"] == "app" and request["states"] is True and set(request) == {"id", "states", "looks"}, request
doubled = os.environ.get("DOUBLE_STRINGS") == "YES"
assert doubled == (request["looks"] == ["double"]), (request, doubled)
with open(os.environ["SEE_LOG"], "a") as log:
    log.write(json.dumps(request["looks"]) + "\\n")
(config.parent / "shots").mkdir(exist_ok=True)
for state in ("empty", "results", "working", "failed"):
    for look in request["looks"]:
        name = f"app-{state}-{look}.png"
        if name != os.environ["SKIP_PICTURE"]:
            (config.parent / "shots" / name).write_bytes(b"\\x89PNG\\r\\n\\x1a\\n" + name.encode())
"""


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
                          cwd=project, capture_output=True, text=True, check=False, timeout=limits.TOOL)


class ColorsReadAsText(unittest.TestCase):
    def test_contrast_is_the_ratio_apple_gives_its_minimums_in(self):
        self.assertAlmostEqual(design.contrast("#000000", "#FFFFFF"), 21.0, places=2)
        self.assertAlmostEqual(design.contrast("#FFFFFF", "#000000"), 21.0, places=2)
        # The lightest gray that reads on white at 4.5:1.
        self.assertAlmostEqual(design.contrast("#767676", "#FFFFFF"), 4.54, places=2)
        self.assertAlmostEqual(design.contrast("#C83E2B", "#0E0E0D"), 3.84, places=2)

    def test_a_color_survives_the_trip_through_lightness_chroma_and_hue(self):
        # Reference values use the CSS Color 4 Oklab matrices with the sRGB primaries.
        for value, expected in {
            "#FF0000": (0.627955, 0.257683, 29.233885),
            "#00FF00": (0.866440, 0.294827, 142.495339),
            "#0000FF": (0.452014, 0.313214, 264.052021),
        }.items():
            found = design.to_oklch(value)
            self.assertEqual(len(found), len(expected), value)
            for measured, reference in zip(found, expected):
                self.assertAlmostEqual(measured, reference, places=5)
        lightness, chroma, _ = design.to_oklch("#808080")
        self.assertAlmostEqual(lightness, 0.599871, places=5)
        self.assertAlmostEqual(chroma, 0, places=6)
        for value in ACCENTS:
            self.assertEqual(design.from_oklch(*design.to_oklch(value)), value)

    def test_every_derived_palette_reads_in_all_four_appearances(self):
        def light(value):
            channels = [int(value[index:index + 2], 16) / 255 for index in (1, 3, 5)]
            linear = [channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4
                      for channel in channels]
            return sum(weight * channel for weight, channel in zip((0.2126, 0.7152, 0.0722), linear))

        def ratio(a, b):
            low, high = sorted((light(a), light(b)))
            return (high + 0.05) / (low + 0.05)

        names = ("light", "dark", "light_contrast", "dark_contrast")
        pairs = [(role, ground) for role in ("text", "quiet", "accent") for ground in ("page", "surface")]
        for accent in ACCENTS:
            for neutral in ("plain", "warm", "cool", "accent"):
                with self.subTest(accent=accent, neutral=neutral):
                    tokens = design.palette({"accent": accent, "neutral": neutral})
                    self.assertEqual(design.contrast_problems(tokens), [])
                    full = design.appearances(tokens)
                    measured = {(appearance, role, ground): result for appearance, role, ground, result, _ in design.ratios(tokens)}
                    self.assertEqual(set(measured), {(name, role, ground) for name in names
                                                     for role, ground in [*pairs, ("filled-button label", "accent")]})
                    for name in names:
                        for role, ground in pairs:
                            expected = ratio(full[name][role], full[name][ground])
                            self.assertAlmostEqual(measured[name, role, ground], expected)
                            self.assertGreaterEqual(expected, 7.0 if name.endswith("_contrast") else 4.5)
                        label = max(ratio("#000000", full[name]["accent"]), ratio("#FFFFFF", full[name]["accent"]))
                        self.assertAlmostEqual(measured[name, "filled-button label", "accent"], label)
                        self.assertGreaterEqual(label, 4.5)

    def test_dark_accent_keeps_a_readable_color_and_its_chroma_source(self):
        for accent in ("#FF00AA", "#00FF00", "#FFD400", "#FF9500"):
            self.assertEqual(design.palette({"accent": accent, "neutral": "plain"})["dark"]["accent"], accent)
        moved = design.palette({"accent": "#0000FF", "neutral": "plain"})["dark"]["accent"]
        _, chroma, hue = design.to_oklch(moved)
        self.assertGreater(chroma, 0.2)
        self.assertAlmostEqual(hue, 264.05, delta=2)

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
        self.assertEqual(design.palette({"accent": "#808080", "neutral": "accent"}),
                         design.palette({"accent": "#808080", "neutral": "plain"}))

    def test_a_pair_that_does_not_read_is_named_with_its_ratio_and_minimum(self):
        found = design.contrast_problems(FAINT)
        self.assertTrue(any(line.startswith("Light. quiet #9A9A9A on page #FFFFFF reads 2.81")
                            and "below 4.5:1" in line for line in found), found)
        self.assertTrue(any(line.startswith("Light. quiet #9A9A9A on surface #F6F3EC reads 2.539") for line in found))
        self.assertFalse(any(". text " in line for line in found))

    def test_an_accent_may_sit_between_the_two_minimums_and_no_lower(self):
        middle = copy.deepcopy(FAINT)
        for mode in middle:
            middle[mode]["quiet"] = "#52504B"
        middle["dark"] = {"page": "#0E0E0D", "surface": "#1C1C1A", "line": "#3A3936", "quiet": "#DCD6C8", "text": "#F6F3EC", "accent": "#C83E2B"}
        problems, notes = design.contrast_report(middle)
        self.assertEqual(problems, [])
        self.assertTrue(any("Apple allows this default because Increase Contrast improves it" in line for line in notes))
        middle["light"]["accent"] = "#FFD400"
        found = design.contrast_problems(middle)
        self.assertEqual(len(found), 2)
        self.assertTrue(all("accent as a symbol or large or bold label" in line and "below 3:1" in line for line in found))

        middle["light"].update(page="#858585", surface="#555555", accent="#F2F2F2")
        problems, notes = design.contrast_report(middle)
        self.assertTrue(any(line.startswith("Light. accent") and "Apple allows this default" in line for line in notes))
        self.assertFalse(any(line.startswith("Light. accent") for line in problems))
        self.assertTrue(any(line.startswith("Light, Increase Contrast. accent as text") and "below 4.5:1" in line
                            for line in problems))

    def test_borderline_ratios_are_compared_without_rounding(self):
        tokens = design.palette({"accent": "#2E6B4F", "neutral": "plain"})
        tokens["light"].update(page="#FFFFFF", surface="#FFFFFF", text="#006FFB", accent="#0099FF")
        found = design.contrast_problems(tokens)
        for value, ratio, minimum in (("#006FFB", "4.499888", "4.5"), ("#0099FF", "2.999788", "3")):
            self.assertTrue(any(f"{value} on page #FFFFFF reads {ratio}" in line and f"below {minimum}:1" in line
                                for line in found), found)

    def test_accent_text_still_needs_increase_contrast_to_reach_the_text_floor(self):
        tokens = design.palette({"accent": "#2E6B4F", "neutral": "plain"})
        tokens["light"].update(page="#303030", surface="#EEEEEE", accent="#808080")
        found = design.contrast_problems(tokens)
        self.assertTrue(any(line.startswith("Light. accent as text #808080 on page #303030") and "below 4.5:1" in line
                            for line in found), found)


    def test_increase_contrast_moves_text_and_accent_and_leaves_the_ground(self):
        tokens = design.palette({"accent": "#C2603A", "neutral": "warm"})
        sharp = design.sharpened(tokens)
        for mode in ("light", "dark"):
            self.assertEqual(sharp[f"{mode}_contrast"]["page"], tokens[mode]["page"])
            self.assertEqual(sharp[f"{mode}_contrast"]["surface"], tokens[mode]["surface"])
            self.assertNotEqual(sharp[f"{mode}_contrast"]["accent"], tokens[mode]["accent"])
        self.assertLess(design.luminance(sharp["light_contrast"]["accent"]), design.luminance(tokens["light"]["accent"]))
        self.assertGreater(design.luminance(sharp["dark_contrast"]["accent"]), design.luminance(tokens["dark"]["accent"]))

    def test_increase_contrast_searches_both_ways_and_never_reduces_contrast(self):
        tokens = design.palette({"accent": "#2E6B4F", "neutral": "plain"})
        tokens["light"].update(page="#222222", surface="#222222", text="#AAAAAA")
        tokens["dark"].update(page="#FFFFFF", surface="#FFFFFF", text="#777777")
        sharp = design.sharpened(tokens)
        for mode in ("light", "dark"):
            base = tokens[mode]
            variant = sharp[f"{mode}_contrast"]
            for role in ("line", "quiet", "text", "accent"):
                for ground in ("page", "surface"):
                    self.assertGreaterEqual(design.contrast(variant[role], base[ground]),
                                            design.contrast(base[role], base[ground]))
            self.assertGreaterEqual(design.contrast(variant["text"], base["page"]), 7.0)

    def test_a_ground_no_color_can_read_on_is_reported_for_increase_contrast(self):
        gray = {mode: {"page": "#808080", "surface": "#808080", "line": "#707070", "quiet": "#000000", "text": "#000000", "accent": "#000000"}
                for mode in ("light", "dark")}
        problems, notes = design.contrast_report(gray)
        self.assertEqual(problems, [])
        self.assertTrue(any(line.startswith("Light, Increase Contrast. text #000000 on page #808080 reads 5.31")
                            and "Apple recommends aiming for 7:1" in line for line in notes), notes)

    def test_every_accent_on_a_grid_reads_in_the_color_set_the_app_ships_in_all_four_appearances(self):
        # Apple's Accessibility page (read 2026-12-14) asks for the minimum contrast by default and "a higher
        # contrast color scheme when the system setting Increase Contrast is turned on". The app's accent reaches
        # the person only through its AccentColor color set, so this reads that color set back, for 1,000 accents
        # (ten levels of each channel) in two neutral families, and measures each of the four colors on the page
        # and the surface of its own appearance.
        levels = [round(step * 255 / 9) for step in range(10)]
        appearances = ("light", "dark", "light_contrast", "dark_contrast")
        expected = [[], [starter.DARK], [starter.HIGH_CONTRAST], [starter.DARK, starter.HIGH_CONTRAST]]
        failures = []
        for red in levels:
            for green in levels:
                for blue in levels:
                    accent = f"#{red:02X}{green:02X}{blue:02X}"
                    for family in ("plain", "accent"):
                        tokens = design.palette({"accent": accent, "neutral": family})
                        shipped = json.loads(json.dumps(starter._accent(tokens)))["colors"]
                        if [entry.get("appearances", []) for entry in shipped] != expected:
                            failures.append(f"{accent} {family}: the color set does not name the four appearances")
                            continue
                        grounds = design.appearances(tokens)
                        for name, entry in zip(appearances, shipped):
                            parts = entry["color"]["components"]
                            color = "#" + "".join(parts[channel][2:] for channel in ("red", "green", "blue")).upper()
                            floor = design.STRIVE if name.endswith("_contrast") else design.TEXT_MINIMUM
                            for ground in ("page", "surface"):
                                ratio = design.contrast(color, grounds[name][ground])
                                if ratio < floor:
                                    failures.append(f"{accent} {family}: {name} {color} on {ground} reads {ratio:.3f}:1, below {floor:g}:1")
        self.assertEqual(failures[:5], [], f"{len(failures)} of 8,000 colors do not read")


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
            self.assertEqual(self.problems(lambda item, quote=quote: item["type"].update(answers=quote)), [], quote)

    def test_each_broken_direction_is_named(self):
        cases = {
            "type.answers": lambda item: item["type"].update(answers="energy"),
            "color.answers": lambda item: item["color"].pop("answers"),
            "icon.why": lambda item: item["icon"].update(why="."),
            "type.design": lambda item: item["type"].update(design="comic"),
            "type.width is expanded": lambda item: item["type"].update(width="expanded"),
            "type.width needs": lambda item: item["type"].update(width="wide"),
            "color.accent": lambda item: item["color"].update(accent="green"),
            "color.neutral": lambda item: item["color"].update(neutral=[]),
            "icon.motifs": lambda item: item["icon"].update(motifs=[]),
            "icon.idea": lambda item: item["icon"].update(idea=""),
            "direction.color has an unknown field accents": lambda item: item["color"].update(accents="#000000"),
            "direction has an unknown field font": lambda item: item.update(font="Papyrus"),
            "direction.id": lambda item: item.update(id="Note Book"),
            "direction.icon": lambda item: item.update(icon=[]),
            "beyond[0].answers": lambda item: item.update(beyond=[{"idea": "A shader", "answers": "speed", "why": "It moves fast."}]),
            "beyond[0].idea": lambda item: item.update(beyond=[{"answers": "calm", "why": "It stays quiet."}]),
        }
        for expected, change in cases.items():
            with self.subTest(expected=expected):
                found = self.problems(change)
                self.assertTrue(any(expected in line for line in found), found)

    def test_answers_need_a_whole_quote_or_an_existing_reference(self):
        for answer in ("feel[0]", "never[1]", "like[0]", "ambitions[0]", "experience", "a gym"):
            self.assertEqual(self.problems(lambda item, answer=answer: item["type"].update(answers=answer)), [], answer)
        for answer in ("a", "ca", "alm", "noteb", "feel[9]", "never[01]"):
            self.assertIn("type.answers", self.problems(lambda item, answer=answer: item["type"].update(answers=answer))[0])
        for why in ("Only two", "Quiet. ! ?", ". ", "_ _ _"):
            self.assertIn("type.why", self.problems(lambda item, why=why: item["type"].update(why=why))[0])

    def test_beyond_takes_anything_that_gives_its_reason(self):
        wild = [{"idea": "No app at all: a brass bell on the desk that rings when you have sat for an hour. " * 3,
                 "answers": "your back has been in a chair", "why": "The bell is the reminder."},
                {"idea": "Set every title in a typeface drawn by hand and licensed for the app.", "answers": "a paper notebook",
                 "why": "Handwriting belongs in a notebook."}]
        self.assertEqual(self.problems(lambda item: item.update(beyond=wild)), [])

    def test_a_document_accepts_any_positive_number_of_directions_with_distinct_ids(self):
        self.assertEqual(design.directions_problems(directions(NOTEBOOK), PHILOSOPHY), [])
        groups = directions(*({**NOTEBOOK, "id": f"option-{index}"} for index in range(8)))
        self.assertEqual(design.directions_problems(groups, PHILOSOPHY), [])
        self.assertIn("Two directions share the id notebook.", design.directions_problems(directions(NOTEBOOK, NOTEBOOK), PHILOSOPHY))
        self.assertIn("at least one direction", design.directions_problems({"schema_version": 1, "directions": []}, PHILOSOPHY)[0])
        broken = directions({**NOTEBOOK, "id": []}, {**NOTEBOOK, "id": []})
        self.assertEqual(len(design.directions_problems(broken, PHILOSOPHY)), 2)

    def test_the_brief_carries_the_philosophy_and_the_rules(self):
        text = design.brief(spec())
        for line in (PHILOSOPHY["experience"], "never[0]  a gym app", "ambitions[0]  The phone becomes a breathing light",
                     "Write one or more directions", "beyond records anything", "quote of at least three characters",
                     "type.face is optional", "why takes at least three words"):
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
        with self.assertRaisesRegex(ScaffoldError, "design.type.answers needs a quote"):
            product.validate(selection, self.catalog)
        with self.assertRaisesRegex(ScaffoldError, "philosophy is missing experience"):
            product.validate(spec(philosophy={"feel": ["calm"]}), self.catalog)

    def test_every_direction_the_check_accepts_fits_the_product_schema(self):
        long = copy.deepcopy(NOTEBOOK)
        long.update(id="a" * 41, name="a" * 60 + " ", beyond=[{
            "idea": "A" * 601, "answers": "never[1]", "why": "This avoids neon. " * 100,
            "settings": {"colors": ["gold", "ochre"]},
        }])
        long["type"]["face"] = "Licensed Text"
        del long["icon"]
        cases = [
            (NOTEBOOK, True), (INSTRUMENT, True), (long, True),
            ({**NOTEBOOK, "id": "a" * 42}, False), ({**NOTEBOOK, "id": "notebook\n"}, False),
            ({**NOTEBOOK, "name": " "}, False), ({**NOTEBOOK, "type": []}, False),
            ({**NOTEBOOK, "color": {**NOTEBOOK["color"], "accent": "#112233\n"}}, False),
            ({**NOTEBOOK, "color": {**NOTEBOOK["color"], "neutral": []}}, False),
            ({**NOTEBOOK, "beyond": [None]}, False), ({**NOTEBOOK, "icon": None}, False),
        ]
        philosophy = {**PHILOSOPHY, "experience": "Room dims. Breathing slower."}
        for direction, valid in cases:
            with self.subTest(direction=direction["id"], valid=valid):
                accepted = not design.direction_problems(direction, philosophy)
                self.assertEqual(accepted, valid)
                selection = spec(design=direction, philosophy=philosophy)
                if valid:
                    self.assertEqual(product.validate(selection, self.catalog), selection)
                else:
                    with self.assertRaises(ScaffoldError):
                        product.validate(selection, self.catalog)
        plan = resolve.resolve(product.validate(spec(design=long, philosophy=philosophy), self.catalog), self.catalog)
        self.assertEqual(plan["type"], {"design": "serif", "width": "standard", "face": "Licensed Text"})
        record = design.record(spec(design=long, philosophy=philosophy))
        self.assertIn("Licensed Text. The preview uses the system design serif.", record)
        self.assertIn('Never (never[1]) says "neon"', record)
        self.assertIn('"settings": {', record)

    def test_the_app_gets_the_type_the_accent_and_the_record(self):
        with tempfile.TemporaryDirectory() as directory:
            code, app = generate(directory, spec(design=copy.deepcopy(INSTRUMENT),
                                                 product={**spec()["product"], "one_line": "Help people take a breath."}))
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
            self.assertEqual(written[1], INSTRUMENT["color"]["accent"])
            record = (app / "docs" / "design" / "DIRECTION.md").read_text()
            for line in ("## Chosen direction", '| Type | default, expanded | Experience (experience) says "',
                         "Wide letters slow the eye.", "### Beyond", "| accent on page |",
                         "| filled-button label on accent |", "Check links, symbols, and filled buttons on a device",
                         PHILOSOPHY["experience"]):
                self.assertIn(line, record)
            line = next(line for line in record.splitlines() if line.startswith("| filled-button label on accent |"))
            self.assertEqual(line.count(":1 (#"), 4)
            brief = json.loads((app / "design" / "icon-brief.json").read_text())
            self.assertEqual(brief["product_promise"], "Help people take a breath.")
            self.assertEqual(brief["icon_idea"], INSTRUMENT["icon"]["idea"])
            self.assertEqual(brief["accent"], dict(zip(design.APPEARANCES, written)))
            self.assertEqual(brief["feel"], PHILOSOPHY["feel"])
            self.assertEqual(brief["visual_motifs"], ["dial"])
            self.assertEqual(brief["avoid"], ["a gym app", "neon"])
            self.assertTrue((app / "AppTests" / "DesignShots.swift").is_file())
            self.assertNotIn("{{", (app / "AppTests" / "DesignShots.swift").read_text())
            check = subprocess.run([sys.executable, str(app / "tools" / "readiness.py")], check=False, cwd=app, capture_output=True, text=True, timeout=limits.TOOL)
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
            check = subprocess.run([sys.executable, str(app / "tools" / "readiness.py")], check=False, cwd=app, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(check.returncode, 2, check.stdout)
            self.assertIn("Light. quiet #9A9A9A on page #FFFFFF reads 2.81", check.stdout)
            self.assertIn("below 4.5:1. See Apple's Accessibility guidelines", check.stdout)
            self.assertIn("Change tokens or the design's accent in product.json", check.stdout)


class TheBoardAndThePick(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)

    def app(self, selection=None, starter=False):
        code, app = generate(self.directory.name, selection or spec(), starter)
        self.assertEqual(code, 0)
        # The tool resolves its root. On macOS the temporary folder is a link, so compare resolved paths.
        return app.resolve()

    def write(self, app, document=None):
        (app / "design" / "directions.json").write_text(json.dumps(document or directions()))

    def see(self, app, skip=""):
        """Run `make see` with a stand-in xcodebuild that draws each picture but `skip`."""
        commands = app.parent / "bin"
        commands.mkdir(exist_ok=True)
        stand_in = commands / "xcodebuild"
        stand_in.write_text(SEE_XCODEBUILD)
        stand_in.chmod(0o755)
        return subprocess.run(
            ["make", "see"], check=False, cwd=app, capture_output=True, text=True, timeout=120,
            env={**os.environ, "PATH": f"{commands}{os.pathsep}{os.environ['PATH']}", "DEVICE_ID": "stand-in",
                 "XCODE_LOCK": str(app.parent / "xcode.lock"), "SKIP_PICTURE": skip, "SEE_LOG": str(app.parent / "see.log")})

    @unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX shell execution")
    def test_make_see_draws_each_state_in_each_look(self):
        app = self.app(json.loads(EXAMPLE.read_text()), starter=True)
        drawn = self.see(app)
        self.assertEqual(drawn.returncode, 0, drawn.stdout + drawn.stderr)
        # Foundation doubles strings only when the process starts with the setting, so the doubled look has its own run.
        self.assertEqual((app.parent / "see.log").read_text().splitlines(),
                         ['["light", "dark", "large", "rtl"]', '["double"]'])
        folder = app / ".build" / "see"
        self.assertIn(str(folder / "index.html"), drawn.stdout)
        page = (folder / "index.html").read_text()
        for title in ("No results yet", "With results", "Working", "Failed"):
            self.assertIn(f"<h2>{title}</h2>", page)
        for caption in ("Light", "Dark", "Largest text", "Right to left", "Doubled strings"):
            self.assertEqual(page.count(f"<figcaption>{caption}</figcaption>"), 4, caption)
        for name in SEEN:
            self.assertIn(f'src="shots/{name}"', page)
            self.assertEqual((folder / "shots" / name).read_bytes()[:8], b"\x89PNG\r\n\x1a\n", name)
        # A picture shows the screen behind an alert far sharper than the Simulator does, so the page says so.
        failed = page.partition("<h2>Failed</h2>")[2]
        self.assertIn("Do not judge how they read over the screen behind", failed)
        self.assertEqual(page.count("Do not judge how they read over the screen behind"), 1)
        self.assertEqual(sorted(path.name for path in folder.iterdir()), ["index.html", "shots"])

        before = page
        missing = self.see(app, skip="app-failed-large.png")
        self.assertNotEqual(missing.returncode, 0, missing.stdout)
        self.assertIn("app-failed-large.png", missing.stderr)
        self.assertEqual((folder / "index.html").read_text(), before, "a failed run keeps the last pictures")
        self.assertTrue((folder / "shots" / "app-failed-large.png").is_file())

    @unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX shell execution")
    def test_make_see_says_when_the_app_has_no_screen_to_draw(self):
        app = self.app(spec(platforms=["macos"], modules=[], options={}), starter=True)
        result = self.see(app)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no iPhone or iPad target", result.stderr)
        self.assertFalse((app / ".build" / "see").exists())

    def test_the_apps_tests_draw_each_state_make_see_asks_for(self):
        """The page is written in Python and the pictures are drawn in Swift, so their names must agree."""
        swift = (ROOT / "templates" / "starters" / "apple" / "AppTests" / "DesignShots.swift").read_text()
        moments = re.search(r"enum Moment: String, CaseIterable \{\s*case ([a-z, ]+)", swift)
        if moments is None:
            self.fail("DesignShots has no list of the states it draws")
        self.assertEqual(moments[1].split(", "), [state for state, _ in design.SEE_STATES])
        self.assertEqual(re.findall(r'Look\(name: "([a-z]+)"', swift), [look for look, _ in design.SEE_LOOKS])
        phases = next(region for region in json.loads((ROOT / "core" / "statechart" / "app.json").read_text())["regions"]
                      if region["id"] == "task")["states"]
        drawn = {"idle": "empty"}
        for phase in phases:
            self.assertIn(drawn.get(phase["id"], phase["id"]), dict(design.SEE_STATES), "see does not draw this phase")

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
        self.assertIn("- directions[0].color.answers needs a quote", result.stderr)
        self.assertFalse((app / "docs" / "design" / "board" / "index.html").exists())

    def test_the_board_shows_each_direction_with_its_reasons_colors_and_ratios(self):
        app = self.app()
        first = copy.deepcopy(NOTEBOOK)
        first["type"].update(face="Licensed Text", answers="never[1]", why="Serifs avoid a neon look.")
        self.write(app, directions(first, INSTRUMENT))
        result = tool(app, "board")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("This project has no app to run yet", result.stdout)
        page = html.unescape((app / design.BOARD / "index.html").read_text())
        tokens = design.palette(INSTRUMENT["color"])
        for line in ("<h2>Notebook</h2>", "<h2>Instrument</h2>", "Never (never[1]) says \"neon\"",
                     "Licensed Text. The preview uses the system design serif.", "default, expanded",
                     tokens["light"]["accent"], design.sharpened(tokens)["dark_contrast"]["accent"],
                     "<th>accent on surface</th>", "<th>filled-button label on accent</th>",
                     "Check links, symbols, and filled buttons on a device",
                     "make design-choose DIRECTION=instrument", "drawn by a shader", "No direction is chosen yet."):
            self.assertIn(line, page)
        self.assertNotIn('src="shots/', page)
        self.assertFalse((app / "design/board.json").exists())

    def fake_runner(self, app):
        runner = app / "scripts" / "run.sh"
        runner.parent.mkdir(exist_ok=True)
        runner.write_text(f"#!/bin/sh\nexec {shlex.quote(sys.executable)} scripts/fake-shots.py \"$@\"\n")
        runner.chmod(0o755)
        (runner.parent / "fake-shots.py").write_text("""
import base64, json, os, sys
from pathlib import Path

assert sys.argv[1:] == ["shots"]
config = Path(os.environ["TEST_RUNNER_DESIGN_BOARD"])
assert config.is_absolute()
raw = config.read_text()
Path("runner-input.json").write_text(raw)
mode = Path("runner-mode").read_text()
if mode in ("zero", "unsupported"):
    sys.exit(3 if mode == "unsupported" else 0)
folder = config.parent / "shots"
folder.mkdir()
png = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aDRsAAAAASUVORK5CYII=")
for direction in json.loads(raw):
    for key in ("light", "dark", "contrast", "dark-contrast", "large", "results"):
        (folder / f"{direction['id']}-{key}.png").write_bytes(png)
        if mode == "partial":
            sys.exit(1)
""")
        return app / "runner-mode"

    @unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX shell execution")
    def test_the_board_takes_its_screens_from_the_apps_own_runner(self):
        app = self.app()
        self.write(app)
        mode = self.fake_runner(app)
        mode.write_text("all")
        drawn = subprocess.run([sys.executable, str(app / "tools/design.py"), "--root", f"./{app.name}", "board"],
                               check=False, cwd=app.parent, capture_output=True, text=True, timeout=limits.TOOL)
        self.assertEqual(drawn.returncode, 0, drawn.stderr)
        folder = app / design.BOARD
        page = (folder / "index.html").read_text()
        for name in ("notebook", "instrument"):
            for key in ("light", "dark", "contrast", "dark-contrast", "large", "results"):
                self.assertIn(f'src="shots/{name}-{key}.png"', page)
                self.assertEqual((folder / "shots" / f"{name}-{key}.png").read_bytes()[:8], b"\x89PNG\r\n\x1a\n")
        shots = json.loads((app / "runner-input.json").read_text())
        self.assertEqual([item["id"] for item in shots], ["notebook", "instrument"])
        self.assertEqual(shots[1]["width"], "expanded")
        self.assertEqual(set(shots[0]["accent"]), set(design.APPEARANCES))

        mode.write_text("unsupported")
        none = tool(app, "board")
        self.assertEqual(none.returncode, 0, none.stderr)
        self.assertIn("The app has no iPhone or iPad target", none.stdout)
        self.assertNotIn('src="shots/', (folder / "index.html").read_text())

    def test_design_refuses_links_on_the_way_to_each_destination(self):
        cases = (("docs", "board", "--no-screens"), ("docs/design", "board", "--no-screens"),
                 (design.BOARD, "board", "--no-screens"), (design.SPEC, "choose", "notebook"),
                 ("Shared", "icon", "fold"), (design.APP_ICON, "icon", "fold"))
        for relative, *command in cases:
            with self.subTest(link=relative), tempfile.TemporaryDirectory() as directory:
                code, app = generate(directory, spec(), starter=True)
                self.assertEqual(code, 0)
                self.write(app)
                self.icon_option(app)
                board = app / design.BOARD
                board.mkdir(parents=True)
                marker = board / "marker"
                marker.write_text("Keep this board.")
                link = app.resolve() / relative
                other = app.parent / "other" / relative
                other.parent.mkdir(parents=True)
                link.rename(other)
                link.symlink_to(other)
                result = tool(app, *command)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("symbolic link", result.stderr)
                self.assertIn(str(link), result.stderr)
                self.assertTrue(link.is_symlink())
                self.assertEqual(marker.read_text(), "Keep this board.")
                self.assertFalse((board / "index.html").exists())
                self.assertEqual(json.loads((app / design.SPEC).read_text()), spec())
                self.assertTrue((app / design.APP_ICON / "Assets/mark.svg").is_file())

    def test_board_rejects_a_link_left_in_staging_by_the_runner(self):
        app = self.app()
        self.write(app)
        marker = app.parent / "other.html"
        marker.write_text("Keep this page.")

        def leave_link(root, spec, directions, out):
            (out / "index.html").symlink_to(marker)
            return False, ""

        with patch.object(design, "draw_screens", leave_link):
            with self.assertRaisesRegex(design.DesignError, "symbolic link.*index.html"):
                design.board(app)
        self.assertEqual(marker.read_text(), "Keep this page.")
        self.assertFalse((app / design.BOARD).exists())

    @unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX shell execution")
    def test_failed_runs_keep_every_file_of_the_last_board(self):
        app = self.app()
        self.write(app)
        mode = self.fake_runner(app)
        mode.write_text("zero")
        no_board = tool(app, "board")
        self.assertEqual(no_board.returncode, 1)
        self.assertIn("did not write these screenshots", no_board.stderr)
        self.assertFalse((app / design.BOARD).exists())
        mode.write_text("all")
        self.assertEqual(tool(app, "board").returncode, 0)
        folder = app / design.BOARD

        def files():
            return {path.relative_to(folder): path.read_bytes() for path in folder.rglob("*") if path.is_file()}

        before = files()
        self.write(app, directions({**NOTEBOOK, "id": "new"}))
        for failure in ("zero", "partial"):
            with self.subTest(failure=failure):
                mode.write_text(failure)
                result = tool(app, "board")
                self.assertEqual(result.returncode, 1)
                self.assertIn("board from the previous run", result.stderr)
                self.assertIn("board --no-screens", result.stderr)
                self.assertEqual(files(), before)

        skipped = tool(app, "board", "--no-screens")
        self.assertEqual(skipped.returncode, 0, skipped.stderr)
        self.assertFalse((folder / "shots").exists())

    @unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX shell execution")
    def test_the_board_and_its_runner_use_hand_written_tokens(self):
        hand = design.palette({"accent": "#000000", "neutral": "plain"})
        app = self.app(spec(tokens=hand))
        self.write(app)
        self.fake_runner(app).write_text("all")
        result = tool(app, "board")
        self.assertEqual(result.returncode, 0, result.stderr)
        page = (app / design.BOARD / "index.html").read_text()
        self.assertLess(page.index("Hand-written tokens"), page.index("<h2>Notebook"))
        self.assertEqual(page.count("<code>#000000</code>"), 4)
        self.assertNotIn("<code>#2E6B4F</code>", page)
        shots = json.loads((app / "runner-input.json").read_text())
        effective = {name: palette["accent"] for name, palette in design.appearances(hand).items()}
        self.assertTrue(all(item["accent"] == effective for item in shots))

    def test_plan_allows_equivalent_numbers_in_a_design(self):
        direction = copy.deepcopy(INSTRUMENT)
        direction["beyond"][0]["duration"] = 1.0
        app = self.app(spec(design=direction))
        for duration in (1.0, 1):
            with self.subTest(duration=duration):
                direction["beyond"][0]["duration"] = duration
                (app / design.SPEC).write_text(json.dumps(spec(design=direction)))
                result = subprocess.run([sys.executable, "tools/readiness.py"], check=False, cwd=app, capture_output=True, text=True, timeout=limits.TOOL)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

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
        self.assertEqual(
            shlex.split(chosen.stdout.split("apply it with ", 1)[1]),
            ["make", "update", f"PROJECT={app.resolve()}", "APPLY=1"],
        )
        after = json.loads((app / "product.json").read_text())
        self.assertEqual(after, {**before, "design": NOTEBOOK})

        self.assertIn("Font.Design = .rounded", (app / "Shared" / "Typography.swift").read_text())
        self.assertEqual(scaffold.main(["update", "--project", str(app), "--apply"]), 0)
        self.assertIn("Font.Design = .serif", (app / "Shared" / "Typography.swift").read_text())
        self.assertIn("## Chosen direction\n\nNotebook", (app / "docs" / "design" / "DIRECTION.md").read_text())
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
        if os.name != "nt":
            self.assertEqual(stat.S_IMODE(selection.stat().st_mode), 0o640)
        self.assertEqual(list(app.glob(".design-*")), [])
        self.write(app, directions({**NOTEBOOK, "name": "abc\ud800"}))
        with self.assertRaisesRegex(design.DesignError, "Could not write product.json"):
            design.choose(app, "notebook")
        self.assertEqual(selection.read_bytes(), before)
        self.write(app)
        design.choose(app, "notebook")
        if os.name != "nt":
            self.assertEqual(stat.S_IMODE(selection.stat().st_mode), 0o640)

    def test_bad_product_shapes_have_named_errors(self):
        app = self.app()
        self.write(app)
        for malformed, message in (([], "product.json must be an object"),
                                   (spec(philosophy={"experience": [], "feel": ["calm"]}), "philosophy.experience"),
                                   (spec(tokens=[]), "tokens must contain light and dark"),
                                   (spec(design=[]), "design must be an object")):
            (app / design.SPEC).write_text(json.dumps(malformed))
            result = tool(app, "board")
            self.assertEqual(result.returncode, 1)
            self.assertIn(message, result.stderr)
            self.assertNotIn("Traceback", result.stderr)

    def icon_option(self, app, name="fold"):
        option = app / design.ICONS / name / "AppIcon.icon"
        (option / "Assets").mkdir(parents=True)
        (option / "icon.json").write_text('{"groups": []}')
        (option / "Assets" / "fold.svg").write_text("<svg/>")
        return option

    def test_linked_icon_sources_stop_preview_and_installation(self):
        for entry in ("design", "design/icons", "design/icons/fold", "design/icons/fold/AppIcon.icon",
                      "icon.json", "private.txt", "Assets", "Assets/fold.svg", "Assets/broken"):
            with self.subTest(entry=entry), tempfile.TemporaryDirectory() as directory:
                code, app = generate(directory, spec(), starter=True)
                self.assertEqual(code, 0)
                app = app.resolve()
                package = self.icon_option(app)
                link = (app if entry.startswith("design") else package) / entry
                other = app.parent / "outside"
                if entry == "private.txt":
                    other.write_text("Do not copy this.")
                elif entry != "Assets/broken":
                    link.rename(other)
                link.symlink_to(other)
                installed = app / design.APP_ICON

                def snapshot(installed=installed):
                    return {p.relative_to(installed): (p.stat().st_ino, p.read_bytes() if p.is_file() else None)
                            for p in installed.rglob("*")}

                before = snapshot()
                with self.subTest(action="preview"), patch.object(design, "_icon_tool", return_value=None) as renderer:
                    with self.assertRaises(design.DesignError) as caught:
                        design.draw_icons(app, app / design.BOARD)
                    self.assertIn(str(link), str(caught.exception))
                    renderer.assert_not_called()
                with self.subTest(action="install"):
                    with self.assertRaises(design.DesignError) as caught:
                        design.choose_icon(app, "fold")
                    self.assertIn(str(link), str(caught.exception))
                self.assertEqual(snapshot(), before)
                self.assertEqual(list(installed.parent.glob(".design-icon-*")), [])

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

    @unittest.skipUnless(shutil.which("make"), "GNU make is not installed")
    def test_update_keeps_a_chosen_icon_package_and_release_check_accepts_it(self):
        app = self.app(starter=True)
        self.icon_option(app)
        self.assertEqual(tool(app, "icon", "fold").returncode, 0)
        command = ["make", "update", f"PROJECT={app}", "APPLY=1"]
        for _ in range(2):
            update = subprocess.run(command, check=False, cwd=ROOT, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(update.returncode, 0, update.stderr)
            self.assertIn("0 conflict(s)", update.stdout)
            self.assertNotIn(design.APP_ICON, update.stdout)
        icon = app / design.APP_ICON
        self.assertEqual({path.relative_to(icon).as_posix(): path.read_text() for path in icon.rglob("*") if path.is_file()},
                         {"icon.json": '{"groups": []}', "Assets/fold.svg": "<svg/>"})
        release = subprocess.run(["make", "release-check"], check=False, cwd=app, capture_output=True, text=True, timeout=limits.TOOL)
        self.assertNotIn("AppIcon.icon still holds", release.stdout)
        self.assertIn("Release:", release.stdout)

    def test_board_title_and_heading_keep_the_product_name(self):
        selection = spec(product={"name": "Project One", "slug": "project-one"})
        page = design.page(selection, [NOTEBOOK], False, [], ["Fold", "Blue Sky"])
        self.assertIn("<title>Design directions: Project One</title>", page)
        self.assertIn("<h1>Design directions: Project One</h1>", page)
        self.assertIn("<h3>Blue Sky</h3>", page)

    @unittest.skipIf(os.name == "nt" or not shutil.which("make"), 'NTFS forbids quotes in filenames and this test runs make')
    def test_board_quotes_commands_and_encodes_icon_paths(self):
        app = self.app(starter=True)
        renamed = app.with_name("My Project")
        app.rename(renamed)
        self.write(renamed, directions({**NOTEBOOK, "id": "icons"}))
        self.icon_option(renamed, 'Blue Sky #&"')
        with patch.object(design, "draw_icons", return_value=(['Blue Sky #&"'], "")):
            board, _ = design.board(renamed, with_screens=False)
        markup = board.read_text()
        self.assertIn('id="icons"', markup)
        self.assertIn('id="_board-icons"', markup)
        self.assertIn('src="icons/Blue%20Sky%20%23%26%22-Default.png"', markup)
        self.assertIn('alt="Blue Sky #&amp;&quot;, Default"', markup)
        pick = html.unescape(markup.split("Choose this icon with <code>", 1)[1].split("</code>", 1)[0])
        self.assertEqual(shlex.split(pick), ["make", "icon-choose", 'ICON=Blue Sky #&"'])
        chose = subprocess.run(shlex.split(pick), check=False, cwd=renamed, capture_output=True, text=True, timeout=limits.TOOL)
        self.assertEqual(chose.returncode, 0, chose.stdout + chose.stderr)
        chosen = tool(renamed, "choose", "icons")
        self.assertEqual(chosen.returncode, 0, chosen.stderr)
        update = shlex.split(chosen.stdout.split("apply it with ", 1)[1])
        self.assertEqual(update, ["make", "update", f"PROJECT={renamed}", "APPLY=1"])
        result = subprocess.run(update, check=False, cwd=ROOT, capture_output=True, text=True, timeout=limits.TOOL)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build and test with Xcode")
    def test_make_see_draws_the_states_on_the_simulator(self):
        app = self.app(json.loads(EXAMPLE.read_text()), starter=True)
        seen = limits.xcode(self, ["make", "see"], app)
        self.assertEqual(seen.returncode, 0, seen.stdout + seen.stderr)
        pictures = {name: (app / ".build" / "see" / "shots" / name).read_bytes() for name in SEEN}
        for name, picture in pictures.items():
            self.assertEqual(picture[:8], b"\x89PNG\r\n\x1a\n", name)
        for look in ("light", "dark", "large", "rtl", "double"):
            empty = pictures[f"app-empty-{look}.png"]
            for state in ("results", "working", "failed"):
                self.assertNotEqual(pictures[f"app-{state}-{look}.png"], empty, f"{state} looks like no results, {look}")
        self.assertNotEqual(pictures["app-empty-light.png"], pictures["app-empty-dark.png"])
        # The results screen shows the product's name and the person's own words, so it has no string to double.
        for look, states in {"rtl": ("empty", "results", "working", "failed"), "double": ("empty", "working", "failed")}.items():
            for state in states:
                self.assertFalse(pictures[f"app-{state}-{look}.png"] == pictures[f"app-{state}-light.png"],
                                 f"{state} is drawn the same in {look} as in light")

    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build and test with Xcode")
    def test_the_apps_tests_draw_its_first_screen_in_each_direction(self):
        # Every module whose view the root shows, so the pictures need each object the root reads.
        app = self.app(spec(platforms=["ios", "ipados", "macos", "watchos"],
                            modules=["active-activity", "badges", "mascot", "notifications", "widgets"], options={}), starter=True)
        self.write(app)
        document = directions()
        document["directions"][0]["color"]["accent"] = "#2E6B4F"
        self.write(app, document)
        disabled = app / "design" / "disabled.json"
        disabled.write_text("[]")
        before = {path.relative_to(app): path.read_bytes() for path in disabled.parent.rglob("*") if path.is_file()}
        run = limits.xcode(self, ["make", "test", "DEVICE=iphone"], app,
                    env={**os.environ, "TEST_RUNNER_DESIGN_SHOTS": "0", "TEST_RUNNER_DESIGN_BOARD": str(disabled)})
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertEqual({path.relative_to(app): path.read_bytes() for path in disabled.parent.rglob("*") if path.is_file()}, before)
        self.assertFalse((disabled.parent / "shots").exists())
        strict = limits.xcode(self, ["make", "design"], app)
        self.assertEqual(strict.returncode, 0, strict.stdout + strict.stderr)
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
        self.assertNotEqual(pictures["notebook", "light"], pictures["notebook", "contrast"])
        self.assertNotEqual(pictures["notebook", "dark"], pictures["notebook", "dark-contrast"])
        self.assertNotEqual(pictures["notebook", "light"], pictures["notebook", "results"])


if __name__ == "__main__":
    unittest.main()
