#!/usr/bin/env python3
"""Read the colors, type, and icon frame a builder drew in Sketch into the project's product.json.

The builder draws on Apple's UI kit in Sketch and names swatches and text styles the way the kit
does. This file opens the saved `.sketch` file and needs no running Sketch. Sketch's file format
page says a document is a ZIP archive of JSON files, `document.json` holds the shared styles, and
each page has its own JSON file (https://developer.sketch.com/file-format/, read 2026-12-14). The
names of the objects read here come from the JSON Schema that page links, read the same day.

The reader writes the light and dark palettes into `tokens`, and the type styles and any drawn
Increase Contrast colors into `sketch`. It refuses a palette below the contrast floor in
`design.py` and then writes nothing. It reports each name it looked for and did not find, and the
icon frame against what Icon Composer needs. `design/directions/README.md` lists the names.

    sketch.py DOCUMENT --project DIR
"""

import argparse
import copy
import json
import sys
import zipfile
from pathlib import Path

import design

SPEC = design.SPEC
# Each palette role and the swatch it comes from, named GROUP/APPEARANCE/LEVEL as Apple's iOS 27
# UI kit names its swatches (read through Sketch's MCP server on 2026-12-14). The kit has no
# accent swatch, so the accent is ACCENT/APPEARANCE.
ROLES = {
    "page": ("Backgrounds", "Primary"),
    "surface": ("Backgrounds", "Secondary"),
    "line": ("Separators", "Opaque"),
    "text": ("Labels", "1 Primary"),
    "quiet": ("Labels", "2 Secondary"),
    "accent": ("Accent", None),
}
GROUNDS = ("page", "surface")
APPEARANCES = {
    "light": "Light",
    "dark": "Dark",
    "light_contrast": "Light - Increase Contrast",
    "dark_contrast": "Dark - Increase Contrast",
}
BASE = {"light_contrast": "light", "dark_contrast": "dark"}
# The kit names its dark backgrounds "Dark - Base" and its dark labels "Dark".
ALSO = {("Backgrounds", "Dark"): "Dark - Base"}
# Sketch's color-space enumeration in the file format's JSON Schema: 0 unmanaged, 1 sRGB, 2 P3.
UNMANAGED, P3 = 0, 2
# The start of each system face's PostScript name, read from the font files on one Mac on
# 2026-12-14: Apple's downloads in /Library/Fonts (SFPro-, SFProText-, SFProRounded-,
# SFCompactText-) and the system's own in /System/Library/Fonts (.SFNS-, .SFNSRounded-,
# .SFNSMono-, .NewYork-). Longer prefixes come first.
FACES = (
    ("SFProRounded", "rounded"), ("SFCompactRounded", "rounded"), ("SFNSRounded", "rounded"),
    ("SFNSMono", "monospaced"), ("NewYork", "serif"),
    ("SFPro", "default"), ("SFCompact", "default"), ("SFNS", "default"),
)
# Apple, Applying custom fonts to text, read 2026-12-14
# (https://developer.apple.com/documentation/swiftui/applying-custom-fonts-to-text).
FALLBACK = ("\"If SwiftUI can't retrieve and apply your font, it renders the text view with the default system font "
            "instead.\" (Apple, Applying custom fonts to text, read 2026-12-14)")
ICON = "App Icon"
# Apple, Creating your app icon using Icon Composer, read 2026-12-14
# (https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer).
ICON_SIZES: dict[tuple[float, float], str] = {(1024, 1024): "iPhone, iPad, and Mac", (1088, 1088): "Apple Watch"}
ICON_SOURCE = "Apple's Creating your app icon using Icon Composer, read 2026-12-14"


class SketchError(Exception):
    pass


# Reading the file


def _archive(path):
    """The archive's JSON files, by name. Only document.json and the pages are read."""
    try:
        with zipfile.ZipFile(path) as archive:
            names = set(archive.namelist())
            if "document.json" not in names:
                raise SketchError(f"{path} is not a Sketch document. It has no document.json.")
            files = {name: json.loads(archive.read(name)) for name in names
                     if name in ("document.json", "meta.json") or (name.startswith("pages/") and name.endswith(".json"))}
    except (OSError, zipfile.BadZipFile) as exc:
        raise SketchError(f"{path} is not a Sketch document. A Sketch document is a ZIP archive of JSON files. {exc}") from exc
    except ValueError as exc:
        raise SketchError(f"{path} holds a JSON file that does not parse. {exc}") from exc
    return files


def _objects(container):
    return (container or {}).get("objects") or []


def _swatches(document):
    """Each swatch by name. A swatch drawn in the document wins over one taken from a library."""
    found = {}
    for item in _objects(document.get("sharedSwatches")):
        found.setdefault(item.get("name"), item.get("value"))
    for item in document.get("foreignSwatches") or []:
        local = item.get("localSwatch") or {}
        found.setdefault(local.get("name"), local.get("value"))
    return found


def _text_styles(document):
    found = {}
    for item in _objects(document.get("layerTextStyles")):
        found.setdefault(item.get("name"), item.get("value"))
    for item in document.get("foreignTextStyles") or []:
        local = item.get("localSharedStyle") or {}
        found.setdefault(local.get("name"), local.get("value"))
    return found


def _hex(channels):
    return "#" + "".join(f"{round(min(1.0, max(0.0, channel)) * 255):02X}" for channel in channels)


def _channels(color):
    return [float(color[name]) for name in ("red", "green", "blue")]


def _names(role, appearance):
    group, level = ROLES[role]
    labels = [APPEARANCES[appearance]]
    if (group, labels[0]) in ALSO:
        labels.append(ALSO[(group, labels[0])])
    return ["/".join(part for part in (group, label, level) if part) for label in labels]


def _colors(document, notes, missing):
    space = document.get("colorSpace", 1)
    if space == P3:
        notes.append("This document's color profile is Display P3, and tokens hold sRGB hex colors, so no colors were read. "
                     "Change the document's color profile to sRGB in Sketch and save it again.")
        return {}
    if space == UNMANAGED:
        notes.append("This document has no color profile. The reader read its colors as sRGB.")
    swatches = _swatches(document)
    colors = {}
    for appearance in APPEARANCES:
        drawn = colors.setdefault(appearance, {})
        for role in ROLES:
            names = _names(role, appearance)
            name = next((candidate for candidate in names if isinstance(swatches.get(candidate), dict)), None)
            if name is None:
                missing.append(" or ".join(names))
                continue
            color = swatches[name]
            try:
                channels, alpha = _channels(color), float(color.get("alpha", 1))
            except (KeyError, TypeError, ValueError):
                notes.append(f"{name} has no red, green, and blue values, so it was not read.")
                continue
            if alpha < 1:
                ground = drawn.get("page") or colors.get(BASE.get(appearance), {}).get("page")
                if role in GROUNDS or ground is None:
                    notes.append(f"{name} has alpha {alpha:g} and nothing opaque to sit on, so it was not read.")
                    continue
                under = [int(ground[index:index + 2], 16) / 255 for index in (1, 3, 5)]
                channels = [alpha * value + (1 - alpha) * below for value, below in zip(channels, under, strict=True)]
                notes.append(f"{name} has alpha {alpha:g}, so the reader blended it over the {APPEARANCES[appearance]} page "
                             f"{ground} to {_hex(channels)}.")
            drawn[role] = _hex(channels)
    return {appearance: drawn for appearance, drawn in colors.items() if drawn}


def _number(value):
    return int(value) if isinstance(value, float) and value.is_integer() else value


def _face(font):
    name = font.lstrip(".")
    return next((design_name for prefix, design_name in FACES if name.startswith(prefix)), None)


def _type(document, notes):
    entries = []
    for name, style in sorted(_text_styles(document).items(), key=lambda item: str(item[0])):
        attributes = (((style or {}).get("textStyle") or {}).get("encodedAttributes")) or {}
        font = ((attributes.get("MSAttributedStringFontAttribute") or {}).get("attributes")) or {}
        if not isinstance(name, str) or not isinstance(font.get("name"), str) or not isinstance(font.get("size"), (int, float)):
            notes.append(f"The text style {name} has no font name and size, so it was not read.")
            continue
        entry = {"style": name, "font": font["name"], "size": _number(font["size"])}
        line = (attributes.get("paragraphStyle") or {}).get("maximumLineHeight")
        if isinstance(line, (int, float)) and line > 0:
            entry["line_height"] = _number(line)
        face = _face(font["name"])
        if face:
            entry["design"] = face
        else:
            notes.append(f"{name} uses {font['name']}, which is not a system font. An app shows it only when it bundles "
                         f"a licensed copy, as docs/design/TYPE.md says. On a device without it: {FALLBACK}")
        entries.append(entry)
    return entries


def _icon(files, document, missing):
    """Check the frame named App Icon against Icon Composer's guidance. A file read cannot export its layers."""
    pages = [files.get(f"{reference.get('_ref')}.json") or {} for reference in document.get("pages") or []]
    frame = next((layer for page in pages for layer in page.get("layers") or [] if layer.get("name") == ICON), None)
    if frame is None:
        missing.append(f"a frame named {ICON}")
        return []
    size = (_number(frame["frame"]["width"]), _number(frame["frame"]["height"]))
    target = ICON_SIZES.get(size)
    notes = [f"Icon. {ICON} is {size[0]} by {size[1]}" + (f", the canvas for {target}." if target else
             ". Icon Composer's canvas is 1024 by 1024 for iPhone, iPad, and Mac, and 1088 by 1088 for Apple Watch.")]
    if frame.get("hasBackgroundColor"):
        notes.append(f"Icon. {ICON} has a background color. Leave the background to Icon Composer.")
    for layer in frame.get("layers") or []:
        name = layer.get("name", "")
        style = layer.get("style") or {}
        if not name[:1].isdigit():
            notes.append(f"Icon. {name} has no number in its name. Number the layers from back to front.")
        if layer.get("_class") == "text":
            notes.append(f"Icon. {name} is text. SVG keeps no fonts, so convert it to outlines before you export it.")
        if any(item.get("isEnabled") for item in style.get("shadows") or []):
            notes.append(f"Icon. {name} has a shadow. Remove it and set shadows in Icon Composer.")
        if any(item.get("isEnabled") for item in style.get("blurs") or []):
            notes.append(f"Icon. {name} has a blur. Remove it and set effects in Icon Composer.")
    notes.append(f"Icon. Export each layer from Sketch as SVG, or PNG where SVG cannot hold it, without the canvas mask, "
                 f"and drag the files into Icon Composer. See {ICON_SOURCE}.")
    return notes


def read(path):
    """What the document holds: its colors in each appearance, its text styles, and notes for the builder."""
    path = Path(path)
    files = _archive(path)
    document = files["document.json"]
    notes, missing = [], []
    colors = _colors(document, notes, missing)
    kinds = _type(document, notes)
    icon = _icon(files, document, missing)
    return {"document": path.name, "version": (files.get("meta.json") or {}).get("appVersion"),
            "colors": colors, "type": kinds, "notes": notes + icon, "missing": missing}


# Writing into product.json


def apply(spec, reading):
    """Return the spec with what was read, and notes. Raise SketchError for a palette below the contrast floor."""
    result = copy.deepcopy(spec)
    notes = []
    drawn = reading["colors"]
    record = dict(result.get("sketch") or {})
    record["document"] = reading["document"]
    if reading["type"]:
        record["type"] = reading["type"]
    if drawn.get("light") or drawn.get("dark"):
        existing = result.get("tokens") or {}
        tokens = {appearance: {**existing.get(appearance, {}), **drawn.get(appearance, {})} for appearance in ("light", "dark")}
        short = [f"tokens.{appearance}.{role}" for appearance in tokens for role in design.ROLES if role not in tokens[appearance]]
        if short:
            notes.append(f"Did not write tokens, because neither the document nor product.json has {', '.join(short)}.")
        else:
            full = design.appearances(tokens)
            contrast = {name: drawn[name] for name in BASE if drawn.get(name)}
            for name, colors in contrast.items():
                full[name] = {**full[name], **colors}
            problems, _ = design.contrast_report(tokens, full)
            if problems:
                raise SketchError("Refused, and product.json is unchanged. " + " ".join(problems))
            kept = [f"tokens.{appearance}.{role}" for appearance in tokens for role in design.ROLES
                    if role not in drawn.get(appearance, {})]
            if kept:
                notes.append(f"Kept {', '.join(kept)} from product.json, because the document does not have it.")
            result["tokens"] = {appearance: {role: tokens[appearance][role] for role in design.ROLES} for appearance in tokens}
            if contrast:
                previous = record.get("contrast") or {}
                record["contrast"] = {name: {**previous.get(name, {}), **contrast.get(name, {})}
                                      for name in BASE if previous.get(name) or contrast.get(name)}
    result["sketch"] = record
    return result, notes


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("document", type=Path)
    parser.add_argument("--project", type=Path, default=Path("."))
    args = parser.parse_args(argv)
    root = args.project.resolve()
    try:
        spec = design._read(design._project_path(root, root / SPEC))
        if not isinstance(spec, dict):
            raise SketchError(f"{root / SPEC} must hold an object.")
        reading = read(args.document)
        version = f" from Sketch {reading['version']}" if reading["version"] else ""
        print(f"Read {reading['document']}{version}.")
        for line in reading["notes"]:
            print(line)
        for name in reading["missing"]:
            print(f"Not found: {name}")
        updated, notes = apply(spec, reading)
    except (SketchError, design.DesignError) as exc:
        print(exc, file=sys.stderr)
        return 1
    for line in notes:
        print(line)
    if updated == spec:
        print(f"{SPEC} already matches {reading['document']}.")
        return 0
    try:
        design._write_spec(root, updated)
    except (OSError, ValueError) as exc:
        print(f"Could not write {SPEC}. {exc}", file=sys.stderr)
        return 1
    print(f"Wrote {reading['document']} into {SPEC}. From the app-workshop checkout, apply it with "
          + design._command("make", "update", f"PROJECT={root}", "APPLY=1"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
