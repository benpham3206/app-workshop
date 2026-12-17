"""The design step: a philosophy becomes directions, a builder picks one, and the factory builds from it.

`tooling/design.py` ships to every app as `tools/design.py`. These tests hold its color
arithmetic to known values, break a direction on purpose to show the check names what is
wrong, and follow one choice from `product.json` into the plan, the app's type and accent,
and the record of why.
"""

import copy
import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import design  # noqa: E402
import scaffold  # noqa: E402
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

class DirectionsQuoteThePhilosophy(unittest.TestCase):
    def problems(self, change):
        """What the check says about the notebook direction after `change` edits it."""
        direction = copy.deepcopy(NOTEBOOK)
        change(direction)
        return design.direction_problems(direction, PHILOSOPHY)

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

if __name__ == "__main__":
    unittest.main()
