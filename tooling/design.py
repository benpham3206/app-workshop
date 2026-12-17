#!/usr/bin/env python3
"""Turn a philosophy into design directions a builder can look at, and record the one they pick.

`product.json` holds the philosophy in the builder's words: the experience, how it should feel,
and what it must never look like. `design/directions.json` holds a few directions a model or a
person wrote from it. Each direction names a type design, an accent with a family of neutrals,
and an optional icon idea. Each choice quotes or references the philosophy. Use `beyond` to
record ideas the factory leaves for the builder.

This file checks the directions, derives each palette, draws a board of them on the app's own
first screen, and writes the pick into `product.json`. The factory imports the same functions
to resolve a plan, and `tools/readiness.py` imports them to check contrast.

    design.py brief          print what to hand a model that will write the directions
    design.py board          check the directions and write docs/design/board/index.html
    design.py choose ID      write a direction into product.json
    design.py icon NAME      make design/icons/NAME the app's icon
    design.py see            draw each state of the app into .build/see/index.html
"""

import argparse
import html
import json
import math
import os
import re
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import quote

SPEC = "product.json"
DIRECTIONS = "design/directions.json"
ICONS = "design/icons"
BOARD = "docs/design/board"
SHOT_INPUT = "directions.json"
SHOT_ENV = "TEST_RUNNER_DESIGN_BOARD"
APP_ICON = "Shared/AppIcon.icon"
RUNNER = "scripts/run.sh"
# The runner's exit code when the app has no iPhone or iPad to draw a screen on.
NO_SCREEN = 3

# Font.Design, and Font.Width. SF Pro is the only system design that has widths.
DESIGNS = ("default", "rounded", "serif", "monospaced")
WIDTHS = ("standard", "compressed", "condensed", "expanded")
# The hue each family of neutrals leans toward, in OKLCH degrees. plain has no hue; accent uses the accent's.
NEUTRALS = {"plain": None, "warm": 75.0, "cool": 255.0, "accent": "accent"}
ROLES = ("page", "surface", "line", "quiet", "text", "accent")
APPEARANCES = ("light", "dark", "light_contrast", "dark_contrast")
APPEARANCE_NAMES = {"light": "Light", "dark": "Dark", "light_contrast": "Light, Increase Contrast",
                    "dark_contrast": "Dark, Increase Contrast"}
# Lightness and chroma of each neutral, in OKLCH. Quiet text is then moved until it reads on the surface.
LIGHT = {"page": (0.985, 0.004), "surface": (0.962, 0.008), "line": (0.885, 0.012), "quiet": (0.52, 0.02), "text": (0.2, 0.015)}
DARK = {"page": (0.16, 0.006), "surface": (0.215, 0.008), "line": (0.32, 0.012), "quiet": (0.74, 0.015), "text": (0.95, 0.008)}

# Apple, Human Interface Guidelines, Accessibility, read 2026-12-13
# (https://developer.apple.com/design/human-interface-guidelines/accessibility): text up to 17
# points needs 4.5:1; text of 18 points, or bold text, needs 3:1. "If your app doesn't provide
# this minimum contrast by default, ensure it at least provides a higher contrast color scheme
# when the system setting Increase Contrast is turned on."
# Apple, Human Interface Guidelines, Dark Mode, read 2026-12-13
# (https://developer.apple.com/design/human-interface-guidelines/dark-mode): "For custom
# foreground and background colors, strive for a contrast ratio of 7:1, especially in small text."
TEXT_MINIMUM = 4.5
LARGE_MINIMUM = 3.0
STRIVE = 7.0
SOURCE = "Apple's Accessibility guidelines, read 2026-12-13"
PAIRS = (("text", "page"), ("text", "surface"), ("quiet", "page"), ("quiet", "surface"), ("accent", "page"), ("accent", "surface"))
FILLED_LABEL = ("filled-button label", "accent")
CONTRAST_PAIRS = (*PAIRS, FILLED_LABEL)
STEP = 0.004
ACHROMATIC = 1e-6
NATIVE_CONTRAST = ("The site uses these palette colors. Native controls use system backgrounds and can choose their own "
                   "label color. Check links, symbols, and filled buttons on a device in each appearance.")
CONTRAST_GUIDE = ("Use 4.5:1 for ordinary text, including links and borderless buttons, and for a regular label "
                  "against its button fill. Use 3:1 for a symbol or a large or bold label. Apple allows an ordinary "
                  "accent at 3:1 or higher when Increase Contrast improves it. The Increase Contrast text floor is 4.5:1. Aim for 7:1 "
                  "with Increase Contrast. The filled-button row uses the higher-contrast black or white label.")

HEX = re.compile(r"^#[0-9A-Fa-f]{6}$")
SLUG = re.compile(r"^[a-z][a-z0-9-]{0,40}$")
# The screens the app's tests draw for each direction, in the order the board shows them.
SCREENS = (("light", "Light"), ("dark", "Dark"), ("contrast", "Light, Increase Contrast"), ("dark-contrast", "Dark, Increase Contrast"),
           ("large", "Largest text"), ("results", "With results"))
RENDITIONS = ("Default", "Dark", "ClearLight", "ClearDark", "TintedLight", "TintedDark")
# What `see` draws: each state the app's tests can build, in each of these looks. AppTests/DesignShots.swift draws them.
SEEN = ".build/see"
SEE_STATES = (("empty", "No results yet"), ("results", "With results"), ("working", "Working"), ("failed", "Failed"))
SEE_LOOKS = (("light", "Light"), ("dark", "Dark"), ("large", "Largest text"), ("rtl", "Right to left"), ("double", "Doubled strings"))
# Foundation reads NSDoubleLocalizedStrings once, on its first lookup, so the doubled look is drawn in a run that
# starts with it. Xcode's Double-Length Pseudolanguage passes the same setting (read in IDEFoundation, Xcode 27.2,
# 2026-12-14). An environment variable did not reach it in the app on the iOS 27.2 simulator that day, so the app's
# scripts/run.sh writes it as a default on the simulator for this one run when it sees DOUBLE_STRINGS.
SEE_DOUBLED = "double"
DOUBLING_ENV = "DOUBLE_STRINGS"
# The test draws with drawHierarchy, which leaves the screen behind an alert far sharper than the Simulator's own
# screen does (compared on iOS 27.2 on 2026-12-14).
SEE_NOTES = {"failed": "Judge the alert's words and buttons here. Do not judge how they read over the screen behind it: "
                       "this picture draws that screen far sharper than the Simulator does."}


class DesignError(Exception):
    pass


# Color


def _channels(value):
    return [int(value[index:index + 2], 16) / 255 for index in (1, 3, 5)]


def _linear(channel):
    return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4


def _encoded(channel):
    channel = min(1.0, max(0.0, channel))
    return 12.92 * channel if channel <= 0.0031308 else 1.055 * channel ** (1 / 2.4) - 0.055


def luminance(value):
    red, green, blue = (_linear(channel) for channel in _channels(value))
    return 0.2126 * red + 0.7152 * green + 0.0722 * blue


def contrast(first, second):
    """The WCAG contrast ratio of two colors, from 1 to 21. Apple's minimums are given in it."""
    lighter, darker = sorted((luminance(first), luminance(second)), reverse=True)
    return (lighter + 0.05) / (darker + 0.05)


def to_oklch(value):
    """Lightness (0 to 1), chroma, and hue in degrees. Equal steps of lightness look equal, which sRGB steps do not."""
    red, green, blue = (_linear(channel) for channel in _channels(value))
    long = (0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue) ** (1 / 3)
    medium = (0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue) ** (1 / 3)
    short = (0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue) ** (1 / 3)
    lightness = 0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short
    a = 1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short
    b = 0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short
    return lightness, math.hypot(a, b), math.degrees(math.atan2(b, a)) % 360


def from_oklch(lightness, chroma, hue):
    """The sRGB color at this lightness and hue. A chroma the screen cannot show is lowered until it can."""
    cosine, sine = math.cos(math.radians(hue)), math.sin(math.radians(hue))

    def channels(amount):
        a, b = amount * cosine, amount * sine
        long = (lightness + 0.3963377774 * a + 0.2158037573 * b) ** 3
        medium = (lightness - 0.1055613458 * a - 0.0638541728 * b) ** 3
        short = (lightness - 0.0894841775 * a - 1.2914855480 * b) ** 3
        return (4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short,
                -1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short,
                -0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short)

    def in_gamut(rgb):
        return all(-1e-6 <= channel <= 1 + 1e-6 for channel in rgb)

    rgb = channels(chroma)
    if not in_gamut(rgb):
        low, high = 0.0, chroma
        for _ in range(14):
            middle = (low + high) / 2
            if in_gamut(channels(middle)):
                low = middle
            else:
                high = middle
        rgb = channels(low)
    return "#" + "".join(f"{round(_encoded(channel) * 255):02X}" for channel in rgb)


def _reach(value, grounds, minimum):
    """Try both lightness directions. Keep the closest passing color or the best improvement."""
    def measure(candidate):
        foreground = luminance(candidate)
        return tuple((max(foreground, ground) + 0.05) / (min(foreground, ground) + 0.05) for ground in grounds)

    grounds = tuple(map(luminance, grounds))
    original = measure(value)
    best, score = value, min(original)
    if score >= minimum:
        return best
    lightness, chroma, hue = to_oklch(value)
    if chroma < ACHROMATIC:
        chroma = 0
    for index in range(1, math.ceil(max(lightness, 1 - lightness) / STEP) + 1):
        for step in (-STEP, STEP):
            previous = lightness + (index - 1) * step
            if not 0 <= previous <= 1:
                continue
            candidate = from_oklch(min(1.0, max(0.0, lightness + index * step)), chroma, hue)
            measured = measure(candidate)
            if min(measured) > score and all(new >= old for new, old in zip(measured, original)):
                best, score = candidate, min(measured)
        if score >= minimum:
            break
    return best


def palette(color):
    """Derive six roles from one accent. Keep its hue and as much chroma as sRGB can show."""
    accent = color["accent"].upper()
    _, chroma, hue = to_oklch(accent)
    family = NEUTRALS[color["neutral"]]
    tint = (hue if chroma >= ACHROMATIC else None) if family == "accent" else family

    def neutrals(roles):
        colors = {role: from_oklch(lightness, 0 if tint is None else amount, tint or 0)
                  for role, (lightness, amount) in roles.items()}
        grounds = [colors["page"], colors["surface"]]
        colors["quiet"] = _reach(colors["quiet"], grounds, TEXT_MINIMUM)
        colors["accent"] = _reach(accent, grounds, TEXT_MINIMUM)
        return colors

    return {"light": neutrals(LIGHT), "dark": neutrals(DARK)}


def sharpened(tokens):
    """Try for 7:1 on text and accents. Improve the divider to 3:1 where possible."""
    variants = {}
    for name in ("light", "dark"):
        base = tokens[name]
        grounds = [base["page"], base["surface"]]
        variants[f"{name}_contrast"] = {
            **base,
            "line": _reach(base["line"], grounds, LARGE_MINIMUM),
            "quiet": _reach(base["quiet"], grounds, STRIVE),
            "text": _reach(base["text"], grounds, STRIVE),
            "accent": _reach(base["accent"], grounds, STRIVE),
        }
    return variants


def appearances(tokens):
    """All four appearances of a palette: light, dark, and each with Increase Contrast on."""
    return {**{name: tokens[name] for name in ("light", "dark")}, **sharpened(tokens)}


def _label(fill):
    return max(("#000000", "#FFFFFF"), key=lambda foreground: contrast(foreground, fill))


def ratios(tokens, full=None):
    """Measure each palette use in every appearance. Return its ratio and applicable floor."""
    full = appearances(tokens) if full is None else full
    for appearance in APPEARANCES:
        colors = full[appearance]
        for role, ground in CONTRAST_PAIRS:
            foreground = _label(colors[ground]) if (role, ground) == FILLED_LABEL else colors[role]
            ratio = contrast(foreground, colors[ground])
            minimum = TEXT_MINIMUM
            if role == "accent" and not appearance.endswith("_contrast"):
                increased = full[f"{appearance}_contrast"]
                higher = contrast(increased[role], increased[ground])
                if higher > ratio:
                    minimum = LARGE_MINIMUM
            yield appearance, role, ground, ratio, minimum


def contrast_report(tokens, full=None):
    """Return blocking contrast failures and notes for the builder. `full` replaces the derived four appearances."""
    full = appearances(tokens) if full is None else full
    problems, notes = [], []
    for appearance, role, ground, ratio, minimum in ratios(tokens, full):
        colors = full[appearance]
        foreground = _label(colors[ground]) if (role, ground) == FILLED_LABEL else colors[role]
        use = role
        if role == "accent":
            use = "accent as text" if minimum == TEXT_MINIMUM else "accent as a symbol or large or bold label"
        measured = (f"{APPEARANCE_NAMES[appearance]}. {use} {foreground} on {ground} {colors[ground]} "
                    f"reads {ratio:.9f}:1")
        if ratio < minimum:
            problems.append(f"{measured}, below {minimum:g}:1. See {SOURCE}.")
        elif ratio < TEXT_MINIMUM and minimum == LARGE_MINIMUM:
            notes.append(f"{measured}. Apple allows this default because Increase Contrast improves it. Ordinary text in Increase Contrast needs 4.5:1.")
        elif appearance.endswith("_contrast") and ratio < STRIVE:
            notes.append(f"{measured}. Apple recommends aiming for 7:1. This pair meets its {minimum:g}:1 minimum.")
    return problems, notes


def contrast_problems(tokens):
    return contrast_report(tokens)[0]


# Directions


PHILOSOPHY_LISTS = {"feel": "Feel", "never": "Never", "like": "Like", "ambitions": "Ambitions"}


def _text(value):
    return isinstance(value, str) and bool(value.strip())


def _only(part, where, known):
    return [f"{where} has an unknown field {name}" for name in sorted(set(part) - set(known))]


def philosophy_problems(philosophy):
    if not isinstance(philosophy, dict):
        return ["philosophy must be an object"]
    found = _only(philosophy, "philosophy", ("experience", *PHILOSOPHY_LISTS))
    if not _text(philosophy.get("experience")):
        found.append("philosophy.experience must say what the person experiences.")
    for key in PHILOSOPHY_LISTS:
        items = philosophy.get(key, [])
        if not isinstance(items, list) or not all(_text(item) for item in items):
            found.append(f"philosophy.{key} must be a list of non-empty strings.")
        elif key == "feel" and not items:
            found.append("philosophy.feel needs at least one feeling.")
        elif len(set(items)) != len(items):
            found.append(f"philosophy.{key} repeats an item.")
    return found


def _philosophy_lines(philosophy):
    yield "experience", "Experience", philosophy["experience"]
    for key, title in PHILOSOPHY_LISTS.items():
        for index, line in enumerate(philosophy.get(key, [])):
            yield f"{key}[{index}]", title, line


def _answers(answer, lines):
    if not _text(answer):
        return []
    reference = re.fullmatch(r"(?:feel|never|like|ambitions)\[[0-9]+\]", answer)
    if answer == "experience" or reference:
        return [(key, title, line) for key, title, line in lines if key == answer]
    if len(answer.strip()) < 3 or not re.search(r"\w", answer):
        return []
    quote = re.compile(r"(?<!\w)" + re.escape(answer) + r"(?!\w)", re.IGNORECASE)
    return [(key, title, line) for key, title, line in lines if quote.search(line)]


def _reason(part, where, lines):
    found = []
    if not _answers(part.get("answers"), lines):
        found.append(f"{where}.answers needs a quote of at least three characters on word boundaries "
                     "or a philosophy reference such as feel[0] or experience.")
    why = part.get("why")
    if not _text(why) or sum(bool(re.search(r"[^\W_]", word)) for word in why.split()) < 3:
        found.append(f"{where}.why needs at least three words about how the choice answers the philosophy.")
    return found


def direction_problems(direction, philosophy, where="direction"):
    """Check a direction in the board and in product validation."""
    if not isinstance(direction, dict):
        return [f"{where} must be an object"]
    if found := philosophy_problems(philosophy):
        return found
    lines = list(_philosophy_lines(philosophy))
    found = _only(direction, where, ("id", "name", "type", "color", "icon", "beyond"))
    if not isinstance(direction.get("id"), str) or not SLUG.fullmatch(direction["id"]):
        found.append(f"{where}.id needs 1 to 41 lowercase letters, digits, or hyphens and must start with a letter.")
    if not _text(direction.get("name")):
        found.append(f"{where}.name needs a name for the board.")
    for part in ("type", "color", "icon"):
        if (part != "icon" or part in direction) and not isinstance(direction.get(part), dict):
            found.append(f"{where}.{part} must be an object.")
    if found:
        return found
    kind, color = direction["type"], direction["color"]
    found += _only(kind, f"{where}.type", ("design", "width", "face", "answers", "why"))
    if kind.get("design") not in DESIGNS:
        found.append(f"{where}.type.design needs a system design. Use {', '.join(DESIGNS)}.")
    width = kind.get("width", "standard")
    if width not in WIDTHS:
        found.append(f"{where}.type.width needs a system width. Use {', '.join(WIDTHS)}.")
    elif width != "standard" and kind.get("design") != "default":
        found.append(f"{where}.type.width is {width}. Only the default design supports that width.")
    if "face" in kind and not _text(kind["face"]):
        found.append(f"{where}.type.face needs the name of the typeface to install.")
    found += _reason(kind, f"{where}.type", lines)
    found += _only(color, f"{where}.color", ("accent", "neutral", "answers", "why"))
    if not isinstance(color.get("accent"), str) or not HEX.fullmatch(color["accent"]):
        found.append(f"{where}.color.accent must be a color such as #C2603A.")
    neutral = color.get("neutral")
    if not isinstance(neutral, str) or neutral not in NEUTRALS:
        found.append(f"{where}.color.neutral needs a family the factory can build. Use {', '.join(NEUTRALS)}.")
    found += _reason(color, f"{where}.color", lines)
    if "icon" in direction:
        icon = direction["icon"]
        found += _only(icon, f"{where}.icon", ("idea", "motifs", "answers", "why"))
        if not _text(icon.get("idea")):
            found.append(f"{where}.icon.idea must say what the icon shows.")
        motifs = icon.get("motifs")
        if not isinstance(motifs, list) or not motifs or not all(_text(item) for item in motifs):
            found.append(f"{where}.icon.motifs must list the things the icon is drawn from.")
        found += _reason(icon, f"{where}.icon", lines)
    beyond = direction.get("beyond", [])
    if not isinstance(beyond, list):
        found.append(f"{where}.beyond must be a list.")
    else:
        for index, item in enumerate(beyond):
            spot = f"{where}.beyond[{index}]"
            if not isinstance(item, dict):
                found.append(f"{spot} must be an object.")
                continue
            if not _text(item.get("idea")):
                found.append(f"{spot}.idea must say what to build.")
            found += _reason(item, spot, lines)
    return found


def directions_problems(document, philosophy):
    """Check the document and keep every direction id distinct."""
    if (not isinstance(document, dict) or type(document.get("schema_version")) is not int
            or document["schema_version"] != 1 or not isinstance(document.get("directions"), list)):
        return [f'{DIRECTIONS} needs schema_version 1 and a directions array.']
    if not document["directions"]:
        return [f"{DIRECTIONS} needs at least one direction."]
    if found := philosophy_problems(philosophy):
        return found
    ids = set()
    for index, direction in enumerate(document["directions"]):
        found += direction_problems(direction, philosophy, f"directions[{index}]")
        name = direction.get("id") if isinstance(direction, dict) else None
        if isinstance(name, str):
            if name in ids:
                found.append(f"Two directions share the id {name}.")
            ids.add(name)
    return found


def type_of(spec, fallback="default"):
    """The system design and width the app's text draws in: the chosen direction's, or the fallback design."""
    chosen = (spec.get("design") or {}).get("type") or {}
    system_design = spec.get("tokens", {}).get("type_design")
    if system_design not in ("default", "rounded", "serif", "monospaced"):
        system_design = chosen.get("design", fallback)
    result = {"design": system_design, "width": chosen.get("width", "standard") if system_design == "default" else "standard"}
    if "face" in chosen:
        result["face"] = chosen["face"]
    return result


def tokens_of(spec):
    """The palette the product ships: tokens written by hand win, then the chosen direction's, then none."""
    written = spec.get("tokens", {})
    if "light" in written and "dark" in written:
        return {name: {role: written[name][role] for role in ROLES} for name in ("light", "dark")}
    chosen = spec.get("design")
    return palette(chosen["color"]) if chosen else None


# The brief


def brief(spec):
    """What to hand a model, or read yourself, before writing the directions."""
    philosophy = _project_philosophy(spec)
    product = spec["product"]

    def listed(title, key):
        items = philosophy.get(key, [])
        return [title, *(f"  {key}[{index}]  {item}" for index, item in enumerate(items)), ""] if items else []

    example = {
        "schema_version": 1,
        "directions": [{
            "id": "morning-light", "name": "Morning light",
            "type": {"design": "rounded", "width": "standard", "answers": "<quote or philosophy reference>",
                     "why": "<how this type answers the philosophy>"},
            "color": {"accent": "#C2603A", "neutral": "warm", "answers": "<quote or philosophy reference>", "why": "<one sentence>"},
            "icon": {"idea": "<what the icon shows, in one sentence>", "motifs": ["<a thing>", "<another>"],
                     "answers": "<quote or philosophy reference>", "why": "<one sentence>"},
            "beyond": [{"idea": "<anything else this direction wants built>", "answers": "<quote or philosophy reference>",
                        "why": "<one sentence>"}],
        }],
    }
    return "\n".join([
        f"Design directions for {product['name']}", "",
        *( [product["one_line"], ""] if product.get("one_line") else [] ),
        "The philosophy, in the builder's words. Everything below must come from it.", "",
        "The experience", f"  experience  {philosophy['experience']}", "",
        *listed("It should feel", "feel"),
        *listed("It must never look like", "never"),
        *listed("It is like", "like"),
        *listed("Where it could grow", "ambitions"),
        f"Write one or more directions in {DIRECTIONS}. Three or four distinct ideas work well when you want a choice.",
        "Use short names and explain each choice in a sentence when you can.", "",
        json.dumps(example, indent=2), "",
        f"- type.design takes {', '.join(DESIGNS)}. The app and preview draw in that system design.",
        f"- type.width takes {', '.join(WIDTHS)}. Only the default design has widths.",
        "- type.face is optional. Name a custom typeface here if the builder will license and install it by hand.",
        "- color.accent is a hex color. The factory derives the palette and moves an accent that falls short of 4.5:1.",
        f"- color.neutral takes {', '.join(NEUTRALS)}.",
        "- icon is optional. A few motifs that read at small size make a good brief for Icon Composer.",
        "- beyond records anything the factory does not build. Include idea, answers, and why. Add any other fields you need.",
        "- answers takes a quote of at least three characters on word boundaries or a reference such as feel[0],",
        "  never[1], like[2], ambitions[0], or experience. References use the indexes shown above.",
        "- why takes at least three words. Explain how the choice answers the line, including what it avoids for a never line.", "",
        "Then run `make design` to see every direction on the app's first screen.", "",
    ])


def needs_philosophy():
    example = {"philosophy": {
        "experience": "What it is like when this works. Write the scene, not the features.",
        "feel": ["calm", "warm"],
        "never": ["a gym app"],
        "like": ["a paper notebook"],
        "ambitions": ["Where this could grow past an app"],
    }}
    return (f"{SPEC} has no philosophy yet. Add one in your own words and run this again.\n\n"
            + json.dumps(example, indent=2)[2:-2] + "\n\nInclude experience and feel. The other fields are optional.")


# The record


def _cell(text):
    return str(text).strip().replace("|", "\\|").replace("\n", " ")


def record(spec):
    """`docs/design/DIRECTION.md`: the philosophy, the direction chosen from it, and the reason for each choice."""
    name = spec["product"]["name"].strip()
    philosophy, chosen = spec.get("philosophy"), spec.get("design")
    lines = [f"# Design direction: {name}", "",
             "The philosophy this product is built from, the direction chosen from it, and why. The factory writes "
             f"this file from `{SPEC}`. To change it, edit `philosophy` there or run `make design-choose`, then run "
             "the factory's update. `docs/design/DESIGN-STEP.md` walks through the steps.", ""]
    if not philosophy:
        return "\n".join(lines + [
            "## No philosophy yet", "",
            f"`{SPEC}` has no `philosophy`, so the type comes from the identity recipe and the colors from `tokens`, "
            "if any. Write the philosophy to choose a direction of your own.", ""])
    lines += ["## Philosophy", "", *(f"> {line}" for line in philosophy["experience"].strip().splitlines()), ""]
    for title, key in (("It should feel", "feel"), ("It must never look like", "never"), ("It is like", "like"),
                       ("Where it could grow", "ambitions")):
        if philosophy.get(key):
            lines += [f"**{title}:**", "", *(f"- {item}" for item in philosophy[key]), ""]
    if not chosen:
        return "\n".join(lines + [
            "## No direction chosen yet", "",
            "Run `make design-brief`, write `design/directions.json` from what it prints, run `make design` to see "
            "each direction on the app's first screen, then `make design-choose DIRECTION=<id>`.", ""])
    rows = _choices(chosen)
    lines += ["## Chosen direction", "", chosen["name"].strip(), "", f"Id `{chosen['id']}`.", "",
              "| Choice | What | The philosophy it answers | How |", "| --- | --- | --- | --- |",
              *(f"| {title} | {_cell(what)} | {_cell(_answer_text(part, philosophy))} | {_cell(part['why'])} |"
                for title, what, part in rows), ""]
    if chosen.get("beyond"):
        lines += ["### Beyond", "", "The builder can use this record to build the remaining ideas.", "",
                  *(f"    {line}" for line in json.dumps(chosen["beyond"], indent=2, ensure_ascii=False).splitlines()), ""]
    tokens = tokens_of(spec)
    full = appearances(tokens)
    head = " | ".join(APPEARANCE_NAMES[name] for name in APPEARANCES)
    rule = " | ".join("---" for _ in APPEARANCES)
    lines += ["### Colors", "",
              ("These are the `tokens` written by hand in `product.json`, which win over the direction's color."
               if spec.get("tokens") else
               "Derived from the accent and the family of neutrals. A color moves from what you gave only when it would not read as text."), "",
              f"| Role | {head} |", f"| --- | {rule} |",
              *(f"| {role} | " + " | ".join(f"`{full[name][role]}`" for name in APPEARANCES) + " |" for role in ROLES), "",
              "### Contrast", "",
              CONTRAST_GUIDE, "", NATIVE_CONTRAST, "",
              f"| Pair | {head} |", f"| --- | {rule} |"]
    measured = {(appearance, role, ground): ratio for appearance, role, ground, ratio, _ in ratios(tokens, full)}
    lines += [f"| {role} on {ground} | " + " | ".join(
        _ratio_cell(measured[name, role, ground], role, full[name][ground]) for name in APPEARANCES) + " |"
        for role, ground in CONTRAST_PAIRS]
    problems, notes = contrast_report(tokens)
    if problems or notes:
        lines += ["", *(f"- {line}" for line in (*problems, *notes))]
    return "\n".join(lines + [""])


def _ratio_cell(ratio, role, ground):
    label = f" ({_label(ground)})" if role == FILLED_LABEL[0] else ""
    return f"{ratio:.9f}:1{label}"


def _choices(direction):
    kind, color = direction["type"], direction["color"]
    width = kind.get("width", "standard")
    system = kind["design"] + ("" if width == "standard" else f", {width}")
    face = f"{kind['face']}. The preview uses the system design {system}." if "face" in kind else system
    rows = [("Type", face, kind), ("Color", f"{color['accent'].upper()}, {color['neutral']} neutrals", color)]
    if "icon" in direction:
        icon = direction["icon"]
        rows.append(("Icon", f"{icon['idea'].strip()} Motifs include {', '.join(icon['motifs'])}.", icon))
    rows.extend(("Beyond", item["idea"], item) for item in direction.get("beyond", []))
    return rows


def _answer_text(part, philosophy):
    matches = _answers(part["answers"], _philosophy_lines(philosophy))
    return " / ".join(f'{title} ({key}) says "{line}"' for key, title, line in matches)


def icon_brief(spec, plan):
    """`design/icon-brief.json`: what `make icon-plan` reads. A chosen direction fills it in."""
    icon = (spec.get("design") or {}).get("icon", {})
    philosophy = spec.get("philosophy", {})
    tokens = tokens_of(spec)
    return {
        "schema_version": 1, "app_name": plan["product"]["name"], "identity": spec["identity"], "platforms": spec["platforms"],
        "product_promise": (plan["product"]["one_line"] or philosophy.get("experience", "")).strip(),
        "icon_idea": icon.get("idea", "").strip(),
        "accent": {name: colors["accent"] for name, colors in appearances(tokens).items()} if tokens else {},
        "feel": philosophy.get("feel", []),
        "visual_motifs": [item.strip() for item in icon.get("motifs", [])],
        "avoid": philosophy.get("never", []),
    }


# Files


def _reject_link(path):
    if path.is_symlink():
        raise DesignError(f"Cannot use a symbolic link here: {path}. Replace it with a regular file or folder.")


def _project_path(root, path):
    """Check from the resolved project root down, without following a linked parent."""
    current = root
    for part in path.relative_to(root).parts:
        current = current / part
        _reject_link(current)
    return path


def _read(path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise DesignError(f"Cannot read {path}: {exc}") from exc


def _project_philosophy(spec):
    if not isinstance(spec, dict):
        raise DesignError(f"{SPEC} must be an object.")
    product = spec.get("product")
    if not isinstance(product, dict) or not _text(product.get("name")):
        raise DesignError(f"{SPEC} needs a product.name.")
    if "one_line" in product and not isinstance(product["one_line"], str):
        raise DesignError(f"{SPEC} product.one_line must be text.")
    if "philosophy" not in spec:
        raise DesignError(needs_philosophy())
    philosophy = spec["philosophy"]
    if found := philosophy_problems(philosophy):
        raise DesignError(f"{SPEC} needs fixing. " + " ".join(found))
    return philosophy


def load(root):
    """Load the fields the design tool uses and check each direction."""
    spec = _read(_project_path(root, root / SPEC))
    _project_philosophy(spec)
    if "tokens" in spec:
        tokens = spec["tokens"]
        if not isinstance(tokens, dict) or ("light" in tokens) != ("dark" in tokens):
            raise DesignError(f"{SPEC} tokens need both palettes when either is supplied.")
        for name in ("light", "dark"):
            if name not in tokens:
                continue
            colors = tokens[name]
            if not isinstance(colors, dict) or not all(
                isinstance(colors.get(role), str) and HEX.fullmatch(colors[role]) for role in ROLES
            ):
                raise DesignError(f"{SPEC} tokens.{name} needs one hex color for each role.")
    if "design" in spec:
        current = spec["design"]
        if not isinstance(current, dict) or not isinstance(current.get("id"), str):
            raise DesignError(f"{SPEC} design must be an object with an id.")
    path = _project_path(root, root / DIRECTIONS)
    if not path.is_file():
        raise DesignError(f"{DIRECTIONS} does not exist yet. Run `make design-brief`, hand what it prints to a model "
                          "or write the directions yourself, then run this again.")
    document = _read(path)
    found = directions_problems(document, spec["philosophy"])
    if found:
        raise DesignError(f"{DIRECTIONS} needs fixing:\n" + "\n".join(f"- {line}" for line in found))
    return spec, document["directions"]


def _icon_tool():
    try:
        developer = subprocess.run(["xcode-select", "-p"], capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return None
    tool = Path(developer).parent / "Applications" / "Icon Composer.app" / "Contents" / "Executables" / "ictool"
    return tool if tool.is_file() else None


def _check_icon_tree(path):
    """Check each entry before descending, even if it is a dangling link."""
    _reject_link(path)
    if path.is_dir():
        for child in path.iterdir():
            _check_icon_tree(child)


def icon_options(root):
    """Check sources before either Icon Composer or copytree can follow a link."""
    root = root.resolve()
    folder = _project_path(root, root / ICONS)
    options = {}
    if not folder.is_dir():
        return options
    for candidate in sorted(folder.iterdir()):
        _reject_link(candidate)
        if not candidate.is_dir():
            continue
        for package in sorted(candidate.iterdir()):
            if package.name.endswith(".icon"):
                _check_icon_tree(package)
                options.setdefault(candidate.name, package)
    return options


def draw_icons(root, out):
    """Render each icon option in the six appearances iPhone draws. Returns the names drawn and why any were not."""
    options = icon_options(root)
    tool = _icon_tool() if options else None
    if options and tool is None:
        return [], "Icon Composer is missing, so the icon options are not drawn. It ships with Xcode 26 or later."
    drawn = []
    for name, path in options.items():
        folder = _project_path(root, out / "icons")
        folder.mkdir(parents=True, exist_ok=True)
        for rendition in RENDITIONS:
            image = _project_path(root, folder / f"{name}-{rendition}.png")
            result = subprocess.run(
                [str(tool), str(path), "--export-image", "--output-file", str(image),
                 "--platform", "iOS", "--rendition", rendition, "--width", "256", "--height", "256", "--scale", "1"],
                check=False, capture_output=True, text=True)
            if result.returncode != 0:
                raise DesignError(f"Icon Composer could not draw {ICONS}/{name}. {result.stderr.strip() or result.stdout.strip()}")
            if not image.is_file():
                raise DesignError(f"Icon Composer did not write the {rendition} image for {ICONS}/{name}.")
        drawn.append(name)
    return drawn, ""


def _shoot(root, request, names, out, environment=None):
    """Ask the app's tests for the pictures `request` describes, in out/shots. False when the app has no screen for them."""
    config = _project_path(root, out / SHOT_INPUT)
    config.write_text(json.dumps(request, indent=2) + "\n", encoding="utf-8")
    result = subprocess.run([str(root / RUNNER), "shots"], check=False, cwd=root,
                            env={**os.environ, SHOT_ENV: str(config), **(environment or {})})
    config.unlink()
    if result.returncode == NO_SCREEN:
        return False
    if result.returncode:
        raise DesignError("The app's tests could not draw the screens. See the runner output above.")
    missing = [name for name in names
               if not (out / "shots" / name).is_file() or not (out / "shots" / name).stat().st_size]
    if missing:
        raise DesignError("The app's tests did not write these screenshots. " + ", ".join(missing))
    return True


def draw_screens(root, spec, directions, out):
    """Ask the app to draw each appearance into this run's private folder."""
    if not (root / RUNNER).is_file():
        return False, "This project has no app to run yet. The board shows the type and colors."
    request = [{"id": item["id"], **type_of({"design": item}),
                "accent": {name: colors["accent"] for name, colors in appearances(_candidate_tokens(spec, item)).items()}}
               for item in directions]
    names = [f"{item['id']}-{key}.png" for item in directions for key, _ in SCREENS]
    if not _shoot(root, request, names, out):
        return False, "The app has no iPhone or iPad target to draw for."
    return True, ""


def _candidate_tokens(spec, direction):
    return tokens_of({**spec, "design": direction})


def _image_url(folder, name):
    return html.escape(f"{folder}/{quote(name, safe='')}")


def _command(*args):
    return shlex.join(map(str, args))


# The board


def _swatch(value):
    return f'<span class="swatch" style="background:{value}"></span><code>{value}</code>'


def _reason_row(title, what, part, philosophy):
    what = html.escape(what)
    if title == "Beyond":
        extra = {key: value for key, value in part.items() if key not in {"idea", "answers", "why"}}
        if extra:
            what += f"<pre>{html.escape(json.dumps(extra, indent=2, ensure_ascii=False))}</pre>"
    answer = html.escape(_answer_text(part, philosophy))
    return (f"<tr><th>{title}</th><td>{what}</td>"
            f"<td>{answer}. {html.escape(part['why'].strip())}</td></tr>")


def _direction(spec, direction, screens):
    tokens = _candidate_tokens(spec, direction)
    colors = appearances(tokens)
    rows = [_reason_row(title, what, part, spec["philosophy"]) for title, what, part in _choices(direction)]
    shots = []
    if screens:
        for key, label in SCREENS:
            src = _image_url("shots", f"{direction['id']}-{key}.png")
            alt = html.escape(f"{direction['name']}, {label}")
            shots.append(f'<figure><img src="{src}" alt="{alt}"><figcaption>{label}</figcaption></figure>')
    palette_rows = "".join(
        f"<tr><th>{role}</th>" + "".join(f"<td>{_swatch(colors[name][role])}</td>" for name in APPEARANCES) + "</tr>"
        for role in ROLES)
    measured = {(appearance, role, ground): ratio for appearance, role, ground, ratio, _ in ratios(tokens, colors)}
    ratio_rows = "".join(
        f"<tr><th>{role} on {ground}</th>"
        + "".join(f"<td>{_ratio_cell(measured[name, role, ground], role, colors[name][ground])}</td>"
                  for name in APPEARANCES) + "</tr>"
        for role, ground in CONTRAST_PAIRS)
    head = "".join(f"<th>{APPEARANCE_NAMES[name]}</th>" for name in APPEARANCES)
    problems, notes = contrast_report(tokens)
    feedback = "".join(f'<p class="note">{html.escape(line)}</p>' for line in (*problems, *notes))
    pick = html.escape(_command("make", "design-choose", f"DIRECTION={direction['id']}"))
    return f"""<section id="{direction['id']}">
<h2>{html.escape(direction['name'])}</h2>
<table class="reasons">{''.join(rows)}</table>
{f'<div class="screens">{"".join(shots)}</div>' if shots else ''}
<table class="colors"><tr><th></th>{head}</tr>{palette_rows}</table>
<table class="colors"><tr><th>Contrast</th>{head}</tr>{ratio_rows}</table>
{feedback}
<p class="pick">Choose this direction with <code>{pick}</code>.</p>
</section>"""


STYLE = """
:root{color-scheme:light dark;--line:color-mix(in srgb,currentColor 18%,transparent);--quiet:color-mix(in srgb,currentColor 62%,transparent)}
body{margin:0 auto;max-width:1120px;padding:32px 24px 64px;font:15px/1.5 system-ui,sans-serif}
h1{font-size:28px;line-height:1.2;margin:0 0 8px}h2{font-size:22px;margin:0 0 12px}
section{border-top:1px solid var(--line);padding:32px 0}
.note,.pick,figcaption{color:var(--quiet)}
blockquote{margin:16px 0;padding:0 0 0 16px;border-left:2px solid var(--line);max-width:68ch}
table{border-collapse:collapse;margin:16px 0;width:100%}th,td{text-align:left;vertical-align:top;padding:6px 16px 6px 0;font-weight:400}
th{color:var(--quiet);white-space:nowrap}.reasons td:first-of-type{width:34%}
pre{white-space:pre-wrap;overflow-wrap:anywhere;margin:0}
.colors td{font-variant-numeric:tabular-nums;white-space:nowrap}
.swatch{display:inline-block;width:14px;height:14px;border-radius:3px;border:1px solid var(--line);margin-right:8px;vertical-align:-2px}
code{font:13px ui-monospace,monospace}
.screens{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:16px;padding:8px 0}
.icons{display:flex;flex-wrap:wrap;gap:16px;padding:8px 0}
figure{margin:0}figure img{display:block;border:1px solid var(--line)}
.screens img{width:100%;border-radius:9% / 4.2%}.icons img{width:96px;height:96px;border:0}.icons img.small{width:32px;height:32px}
figcaption{font-size:13px;margin-top:6px}
@media (max-width:640px){.screens{grid-template-columns:repeat(2,minmax(0,1fr))}table{display:block;overflow-x:auto}}
"""


def page(spec, directions, screens, notes, icons):
    """The board as one HTML page: the philosophy, each direction with its reasons, screens and colors, then the icon options."""
    philosophy = spec["philosophy"]
    name = html.escape(spec["product"]["name"])
    lists = "".join(
        f"<p><span class=\"note\">{title}:</span> {html.escape(', '.join(philosophy[key]))}</p>"
        for title, key in (("It should feel", "feel"), ("Never", "never"), ("Like", "like"), ("Where it could grow", "ambitions"))
        if philosophy.get(key))
    chosen = (spec.get("design") or {}).get("id")
    status = (f"<p>Chosen: <code>{html.escape(chosen)}</code>.</p>" if chosen
              else "<p>No direction is chosen yet.</p>")
    override = ("<p>Hand-written tokens in product.json override every direction's palette here and in the app.</p>"
                if spec.get("tokens") else "")
    sections = [_direction(spec, direction, screens) for direction in directions]
    if icons:
        figures = []
        for option in icons:
            icon_name = html.escape(option)
            figures.append(f'<h3>{icon_name}</h3><div class="icons">')
            for rendition in RENDITIONS:
                src = _image_url("icons", f"{option}-{rendition}.png")
                figures.append(f'<figure><img src="{src}" alt="{icon_name}, {rendition}">'
                               f"<figcaption>{rendition}</figcaption></figure>")
            src = _image_url("icons", f"{option}-Default.png")
            pick = html.escape(_command("make", "icon-choose", f"ICON={option}"))
            figures.append(f'<figure><img class="small" src="{src}" alt="{icon_name}, small">'
                           "<figcaption>At 32 points</figcaption></figure></div>"
                           f'<p class="pick">Choose this icon with <code>{pick}</code>.</p>')
        sections.append(f'<section id="_board-icons"><h2>Icon options</h2>{"".join(figures)}</section>')
    sections_html = "\n".join(sections)
    return f"""<!doctype html>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Design directions: {name}</title>
<style>{STYLE}</style>
<h1>Design directions: {name}</h1>
<blockquote>{html.escape(philosophy['experience'])}</blockquote>
{lists}
{status}
{override}
<p class="note">{html.escape(CONTRAST_GUIDE)} {html.escape(NATIVE_CONTRAST)}</p>
{''.join(f'<p class="note">{html.escape(note)}</p>' for note in notes)}
{sections_html}
"""


def _swap_directory(staged, target):
    """Install a staged directory and put the old directory back if the install fails."""
    backup = staged.parent / "previous"
    try:
        if target.exists() or target.is_symlink():
            target.replace(backup)
        staged.replace(target)
    except BaseException:
        if backup.exists() or backup.is_symlink():
            try:
                backup.replace(target)
            except OSError as exc:
                raise DesignError(f"Could not restore {target}. The previous copy is at {backup}. {exc}") from exc
        raise
    if backup.is_symlink() or backup.is_file():
        backup.unlink()
    elif backup.is_dir():
        shutil.rmtree(backup)


def _clean_stage(stage):
    # A backup remains only if restoring or removing it failed.
    if not (stage / "previous").exists() and not (stage / "previous").is_symlink():
        shutil.rmtree(stage)


def board(root, with_screens=True):
    root = root.resolve()
    out = _project_path(root, root / BOARD)
    stage = None
    try:
        spec, directions = load(root)
        out.parent.mkdir(parents=True, exist_ok=True)
        stage = Path(tempfile.mkdtemp(prefix=".design-board-", dir=out.parent))
        fresh = stage / "board"
        fresh.mkdir()
        screens, screen_note = draw_screens(root, spec, directions, fresh) if with_screens else (False, "")
        icons, icon_note = draw_icons(root, fresh)
        notes = [note for note in (screen_note, icon_note) if note]
        index = _project_path(root, fresh / "index.html")
        index.write_text(page(spec, directions, screens, notes, icons), encoding="utf-8")
        _swap_directory(fresh, out)
    except (DesignError, OSError, UnicodeError) as exc:
        previous = f" {out / 'index.html'} is the board from the previous run." if (out / "index.html").is_file() else ""
        retry = _command(sys.executable, root / "tools/design.py", "--root", root, "board", "--no-screens")
        raise DesignError(f"{exc}{previous} To draw the board without screenshots, run {retry}") from exc
    finally:
        if stage is not None:
            _clean_stage(stage)
    return out / "index.html", notes


# Seeing


def seen_page(name):
    """One page with each state of the app, in each look."""
    sections = []
    for state, title in SEE_STATES:
        figures = "".join(
            f'<figure><img src="{_image_url("shots", f"app-{state}-{look}.png")}" alt="{title}, {label}">'
            f"<figcaption>{label}</figcaption></figure>" for look, label in SEE_LOOKS)
        note = f'<p class="note">{html.escape(SEE_NOTES[state], quote=False)}</p>' if state in SEE_NOTES else ""
        sections.append(f'<section><h2>{title}</h2>{note}<div class="screens">{figures}</div></section>')
    name = html.escape(name)
    return f"""<!doctype html>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{name}: each state</title>
<style>{STYLE}</style>
<h1>{name}: each state</h1>
<p class="note">Look at each picture before you call a change done. <code>make see</code> draws them from the app's tests.</p>
<p class="note">Right to left flips the layout and keeps the English words. Doubled strings doubles every word the app looks up in its String Catalog, so a word that stays its own length is not localized.</p>
{''.join(sections)}
"""


def see(root):
    """Draw each state the app's tests can build, as the app is now, and write one page of the pictures."""
    root = root.resolve()
    if not (root / RUNNER).is_file():
        raise DesignError("This project has no app to run yet.")
    product = _read(root / SPEC).get("product") or {}
    out = _project_path(root, root / SEEN)
    out.parent.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix=".see-", dir=out.parent))
    try:
        fresh = stage / "see"
        fresh.mkdir()
        # Two runs: one for the looks that need no setting, and one that starts with strings doubled.
        plain = [look for look, _ in SEE_LOOKS if look != SEE_DOUBLED]
        for looks, environment in ((plain, None), ([SEE_DOUBLED], {DOUBLING_ENV: "YES"})):
            names = [f"app-{state}-{look}.png" for state, _ in SEE_STATES for look in looks]
            request = [{"id": "app", "states": True, "looks": looks}]
            if not _shoot(root, request, names, fresh, environment):
                raise DesignError("The app has no iPhone or iPad target to draw for.")
        _project_path(root, fresh / "index.html").write_text(seen_page(str(product.get("name", "The app"))), encoding="utf-8")
        _swap_directory(fresh, out)
    finally:
        _clean_stage(stage)
    return out / "index.html"


# Choosing


def _write_spec(root, spec):
    destination = root / SPEC
    content = (json.dumps(spec, indent=2, ensure_ascii=False, allow_nan=False) + "\n").encode("utf-8")
    permissions = stat.S_IMODE(destination.stat().st_mode)
    handle, name = tempfile.mkstemp(prefix=".design-", dir=destination.parent)
    os.close(handle)
    temporary = Path(name)
    try:
        temporary.write_bytes(content)
        temporary.chmod(permissions)
        temporary.replace(destination)
    finally:
        temporary.unlink(missing_ok=True)


def choose(root, direction_id):
    """Write one direction into product.json as `design`. Returns what the builder should know next."""
    root = root.resolve()
    spec, directions = load(root)
    chosen = next((item for item in directions if item["id"] == direction_id), None)
    if chosen is None:
        raise DesignError(f"No direction is named {direction_id}. The ids are: {', '.join(item['id'] for item in directions)}")
    spec["design"] = chosen
    try:
        _write_spec(root, spec)
    except (OSError, ValueError) as exc:
        raise DesignError(f"Could not write {SPEC}. {exc}") from exc
    notes = [f"Wrote {chosen['name']} into {SPEC} as design."]
    if spec.get("tokens"):
        notes.append(f"{SPEC} also has tokens written by hand, and those win over the direction's color. "
                     "Remove tokens to use the direction's palette.")
    notes.append("From the app-workshop checkout, apply it with "
                 + _command("make", "update", f"PROJECT={root}", "APPLY=1"))
    return notes


def choose_icon(root, name):
    """Make one icon option the app's icon. The option's folder replaces Shared/AppIcon.icon."""
    options = icon_options(root)
    if name not in options:
        raise DesignError(f"No icon option is named {name}. " + (f"The options are: {', '.join(options)}" if options
                          else f"Put each option in its own folder under {ICONS}/, as an Icon Composer file."))
    source = options[name]
    if not source.is_dir() or not (source / "icon.json").is_file():
        raise DesignError(f"{ICONS}/{name} needs an Icon Composer package containing icon.json.")
    root = root.resolve()
    target = _project_path(root, root / APP_ICON)
    if not target.parent.is_dir():
        raise DesignError(f"This project needs a Shared folder to hold its icon at {target}.")
    stage = Path(tempfile.mkdtemp(prefix=".design-icon-", dir=target.parent))
    try:
        staged = stage / "icon"
        shutil.copytree(source, staged)
        _swap_directory(staged, target)
    finally:
        _clean_stage(stage)
    return [f"Copied {ICONS}/{name} into {APP_ICON}. Run `make icon-preview` to see it in every appearance."]




def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=Path("."))
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("brief")
    sub = commands.add_parser("board")
    sub.add_argument("--no-screens", action="store_true", help="skip drawing the app's first screen")
    commands.add_parser("choose").add_argument("id")
    commands.add_parser("icon").add_argument("name")
    commands.add_parser("see")
    args = parser.parse_args(argv)
    try:
        args.root = args.root.resolve()
        if args.command == "brief":
            print(brief(_read(args.root / SPEC)), end="")
        elif args.command == "board":
            path, notes = board(args.root, not args.no_screens)
            for note in notes:
                print(note)
            print(f"Wrote {path}. Open it to compare the directions.")
        elif args.command == "choose":
            print("\n".join(choose(args.root, args.id)))
        elif args.command == "see":
            print(f"Wrote {see(args.root)}. Open it and look at each state.")
        else:
            print("\n".join(choose_icon(args.root, args.name)))
    except (DesignError, OSError, UnicodeError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
