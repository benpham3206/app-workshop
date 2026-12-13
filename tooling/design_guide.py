#!/usr/bin/env python3
"""Render Apple's design coverage as two readable pages.

`core/principles/apple-design.json` is the source. `factory()` is the page for this
repository and web-workshop. `app()` is the page every generated app carries.
"""

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tooling"))
from errors import ScaffoldError  # noqa: E402
from validate import contracts  # noqa: E402

FACTORY = ROOT / "core" / "principles" / "APPLE-DESIGN.md"
APP = ROOT / "templates" / "generated-app" / "docs" / "design" / "APPLE-DESIGN.md"
EDIT = "<!-- Rendered from core/principles/apple-design.json by `make design-guide`. Edit the JSON. -->"


def _checks(side):
    names = [check.replace("gate:", "gate `") + "`" if check.startswith("gate:") else f"`{check}`" for check in side["checks"]]
    return ", ".join(names) or "A person judges it."


def _side(label, side):
    if not side["applies"]:
        return [f"- **{label}:** does not apply. {side['how']}"]
    lines = [f"- **{label}:** {side['how']}", f"  - Open first: `{side['held_by']}`", f"  - Checked by: {_checks(side)}"]
    if side["gap"]:
        lines.append(f"  - Gap: {side['gap']}")
    return lines


def factory(design):
    """Both boilerplates, with the file that holds each principle."""
    lines = [EDIT, "", "# Apple's design principles in both boilerplates", "",
             f"Eight principles and the Human Interface Guidelines foundations, last read on {design['checked']} from "
             f"[Apple's page]({design['source']}). App paths are in app-workshop. Site paths are in web-workshop.", "",
             "## Principles", ""]
    for entry in design["principles"]:
        lines += [f"### {entry['name']}", "", "Apple asks: " + "; ".join(entry["asks"]) + ".", ""]
        lines += _side("App", entry["app"]) + _side("Site", entry["site"]) + [""]
    lines += ["## Foundations", ""]
    for entry in design["foundations"]:
        lines += [f"### [{entry['name']}]({entry['source']})", ""]
        lines += _side("App", entry["app"]) + _side("Site", entry["site"]) + [""]
    gaps = [(entry["name"], label, side["gap"]) for entry in design["principles"] + design["foundations"]
            for label, side in (("app", entry["app"]), ("site", entry["site"])) if side["gap"]]
    lines += ["## Open gaps", ""] + [f"- {name} ({label}): {gap}" for name, label, gap in gaps]
    return "\n".join(lines).rstrip() + "\n"


def app(design):
    """The app side only, as questions to ask of a screen before it ships."""
    lines = [EDIT, "", "# Apple's design principles in this app", "",
             f"What the starter already does for each of [Apple's eight principles]({design['source']}), and what checks it. "
             "Keep each one true as the app grows. `make check` and the gates are in `docs/quality/`.", ""]
    for entry in design["principles"]:
        side = entry["app"]
        lines += [f"## {entry['name']}", "", "Apple asks: " + "; ".join(entry["asks"]) + ".", "", side["how"], "",
                  f"Checked by: {_checks(side)}", ""]
        if side["gap"]:
            lines += [f"Gap: {side['gap']}", ""]
    lines += ["## Foundations", "", "| Foundation | What the starter does | Checked by | Gap |", "| --- | --- | --- | --- |"]
    for entry in design["foundations"]:
        side = entry["app"]
        if side["applies"]:
            lines.append(f"| [{entry['name']}]({entry['source']}) | {side['how']} | {_checks(side)} | {side['gap']} |")
    return "\n".join(lines).rstrip() + "\n"


PAGES = {FACTORY: factory, APP: app}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args(argv)
    try:
        design = contracts.load().design
    except ScaffoldError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    for path, render in PAGES.items():
        path.write_text(render(design), encoding="utf-8")
        print(f"Rendered {path.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
