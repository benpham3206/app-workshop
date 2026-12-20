#!/usr/bin/env python3
"""Render the design data as readable pages.

`core/principles/apple-design.json` is Apple's principles: `factory()` is the page for this
repository and web-workshop, and `app()` is the page every generated app carries.
`core/principles/app-behaviors.json` is the rules for an app people like: `behaviors()` writes
the same page for this repository and for every generated app.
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
BEHAVIORS_FACTORY = ROOT / "core" / "principles" / "APP-BEHAVIORS.md"
BEHAVIORS_APP = ROOT / "templates" / "generated-app" / "docs" / "ux" / "BEHAVIORS.md"
BEHAVIORS_EDIT = "<!-- Rendered from core/principles/app-behaviors.json by `make design-guide`. Edit the JSON. -->"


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


STARTER = "templates/starters/apple/"


def behaviors(rules, in_app):
    """The rules, each with what the starter does, what checks it, and what is left for the product.

    The app's page names the app's own files, so the starter's folder is cut from each path.
    The factory's page also says which file to open first."""
    lines = [BEHAVIORS_EDIT, "", "# What an app people like does", "",
             "An app people like behaves the way they expect, never makes them wait or wonder, never loses their work, "
             "and gets out of the way. Most of that is a short list of rules you can check. For each rule, this page says "
             "what the starter already does, what checks it, and what is left for the product. Keep each one true as the app grows.", ""]
    for group in rules["groups"]:
        lines += [f"## {group['name']}", ""]
        for rule in group["rules"]:
            title = f"[{rule['source']['title']}]({rule['source']['url']})" if "source" in rule else ""
            checks = _checks(rule).replace(STARTER, "") if in_app else _checks(rule)
            lines += [f"### {rule['rule']}", "", rule["why"], "", f"- **The starter:** {rule['how']}"]
            if not in_app:
                lines.append(f"- **Open first:** `{rule['held_by']}`")
            lines.append(f"- **Checked by:** {checks}")
            if rule["gap"]:
                lines.append(f"- **Still yours:** {rule['gap']}")
            if title:
                lines.append(f"- **Apple:** {title}, read {rule['source']['checked']}")
            lines.append("")
    return "\n".join(lines).rstrip() + "\n"


COVERAGE = ROOT / "core" / "principles" / "APPLE-COVERAGE.md"
RULES_APP = ROOT / "templates" / "generated-app" / "docs" / "engineering" / "APPLE-RULES.md"
RULES_EDIT = ("<!-- Rendered from config/capabilities/apple-rules.json, apple-deprecations.json, and "
              "core/principles/hig-coverage.json by `make design-guide`. Edit the data. -->")
SECTION_NAMES = {"getting-started": "Getting started", "foundations": "Foundations", "patterns": "Patterns",
                 "components": "Components", "inputs": "Inputs", "technologies": "Technologies"}
STATUS_WORDS = {"checked": "Checked by a rule", "held": "Held by the starter or a review", "out": "Not built here", "open": "Open"}


def _rule_table(rules):
    lines = ["| Rule | `make check` reports code that | Apple's sentence |", "| --- | --- | --- |"]
    for rule in rules:
        lines.append(f"| `{rule['id']}` | {rule['problem']} | \"{rule['apple']}\" [{rule['source']['title']}]({rule['source']['url']}), "
                     f"read {rule['source']['checked']} |")
    return lines


def apple_rules(catalog):
    """The page each app gets: what `make check` holds its code to, and how to answer a finding."""
    rules, old = catalog.apple_rules["rules"], catalog.deprecations
    lines = [
        RULES_EDIT, "", "# Apple's rules that `make check` reads", "",
        "This page lists the guidance from Apple that `make check` holds this app's code to. A finding names the file, "
        "the line, what to do, and the rule's id in brackets.", "",
        "```sh", "python3 tools/readiness.py --explain text-style", "```", "",
        "That prints Apple's sentence, the page it is on, code the rule reports, and code that passes.", "",
        "If a line is right as it is, end it with the rule's id and the reason, at least 12 characters long:", "",
        "```swift", "let swatch = Color(red: 0.1, green: 0.2, blue: 0.3) // allow adaptive-color: a printed label's exact color",
        "```", "",
        "Some rules take an answer from anywhere in the app: a support check in another Swift file, a purpose string "
        "in the project's Info settings, or a key in an `.entitlements` file. `--explain` lists what counts for each.", "",
        "## Turning a rule off", "",
        "A line's `// allow` answers one rule on one line. To turn a guidance rule off for the whole app, name it in "
        "`product.json` with the reason, at least 12 characters long, then run the factory's update:", "",
        "```json", '"checks_off": [{"id": "text-style", "why": "The clock face draws digits that must fit the dial."}]',
        "```", "",
        "`make check` prints each rule that is off, with its reason, on every run, and counts it as off, not as "
        "passed. `make release-check` prints the same list last. A line's `// allow` keeps its reason in the code, "
        "next to the line.", "",
        "Only the rules in the table below can be turned off. The tracked secret scan, the match between the code "
        "and its entitlements, and the privacy manifest have no switch, and `make check` says why when "
        "`checks_off` names one of them.", "",
        "## Guidance", "",
        *_rule_table(rules), "",
        "## Deprecated APIs the compiler does not report", "",
        f"Apple marks many deprecations in a way no build warns about. `make check` reports {len(old['rules'])} of them, "
        f"read from the SDK in {old['xcode']}. Each rule applies to a file that imports the framework, and is skipped "
        "in a file that imports another framework with a current API of the same name.", "",
        "| Deprecated | Apple's advice |", "| --- | --- |",
        *[f"| `{rule['symbol']}` | {rule['instead'].replace('|', '/').replace(chr(10), ' ')} |" for rule in old["rules"]], "",
        "A deprecation with a real version number is the compiler's to report. It does so once the app's lowest "
        "system reaches that version.", "",
    ]
    return "\n".join(lines)


def apple_coverage(catalog):
    """The factory's page: every Human Interface Guidelines page and what holds the workshop to it."""
    import apple_hig
    found = apple_hig.coverage(catalog)
    counts = {name: sum(1 for _, status, _ in found if status == name) for name in STATUS_WORDS}
    sentences = sum(page["sentences"] for page, _, _ in found)
    old = catalog.deprecations
    lines = [
        RULES_EDIT, "", "# How much of Apple's guidance a machine checks", "",
        "This page is the ledger of Apple's design guidance against what the workshop checks. A pattern can read a "
        "small part of the guidance. The rest needs a person or a running app, and this page says which is which.", "",
        f"Apple's Human Interface Guidelines had {len(found)} pages with {sentences:,} guidance sentences on "
        f"{catalog.hig['checked']}.", "",
        "| Status | Pages | Meaning |", "| --- | --- | --- |",
        f"| Checked by a rule | {counts['checked']} | A pattern in `make check` quotes a sentence from the page. |",
        f"| Held by the starter or a review | {counts['held']} | The starter's code or a review row cites the page. No pattern reads it. |",
        f"| Not built here | {counts['out']} | The page covers a system or a kind of app the workshop does not build. |",
        f"| Open | {counts['open']} | Nothing reads the page yet. |", "",
        "A page that is checked has one or two of its sentences checked, not all of them.", "",
        "## What a machine checks", "",
        f"- {len(catalog.apple_rules['rules'])} guidance rules in `config/capabilities/apple-rules.json`. Each carries code it "
        "must report and code it must pass, and the factory's tests run both.",
        f"- {len(old['rules'])} deprecated APIs in `config/capabilities/apple-deprecations.json`, read from the SDK in "
        f"{old['xcode']} by `make apple-deprecations`. The compiler reports none of them.",
        f"- {len(catalog.copy_rules['rules'])} copy rules, {len(catalog.layout_rules['rules'])} layout rules, and the "
        "privacy rules for purpose strings and required-reason APIs.",
        "- The Swift 6 compiler, which the starter's build settings hold to strict data-race checking.", "",
        "A builder can turn a guidance rule off for one line with `// allow <id>: <why>` or for the whole app with "
        "`checks_off` in `product.json`. Both carry a reason, and `make check` prints every rule that is off for the "
        "app. The rules have no groups, so each entry names one rule.", "",
        "## When Apple changes a page", "",
        "`make hig-coverage-check` reads every page again and names each one whose guidance sentences changed since "
        "the ledger was written, with the rules that read it. `make verify-xcode` fails when the installed SDK "
        "deprecates something the committed rules do not list.", "",
        "## Guidance rules", "", *_rule_table(catalog.apple_rules["rules"]), "",
    ]
    for section, name in SECTION_NAMES.items():
        lines += [f"## {name}", "", "| Page | Sentences | Status | Read by |", "| --- | --- | --- | --- |"]
        for page, status, names in found:
            if page["section"] == section:
                read_by = names[0] if status == "out" else ", ".join(f"`{item}`" for item in names)
                lines.append(f"| [{page['title']}]({catalog.hig['source']}/{page['slug']}) | {page['sentences']} | "
                             f"{STATUS_WORDS[status]} | {read_by} |")
        lines.append("")
    return "\n".join(lines)


BAD = ROOT / "core" / "principles" / "BAD-BEHAVIOR.md"
BAD_EDIT = "<!-- Rendered from core/principles/bad-behavior.json by `make design-guide`. Edit the JSON. -->"
HOW = {"impossible": "Impossible", "caught": "Caught", "person": "A person looks"}
HIG_PAGES = "https://developer.apple.com/design/human-interface-guidelines"


def bad_behavior(catalog):
    """Both workshops' list of what a person sees go wrong, and which of three ways stops each."""
    bad, found = catalog.bad, catalog.bad["apple"]
    rules = {rule["id"]: rule for rule in catalog.apple_rules["rules"]}
    titles = {page["slug"]: page["title"] for page in catalog.hig["pages"]}
    lines = [
        BAD_EDIT, "", "# Bad behavior, and what stops it", "",
        "Each entry is something a person sees, and what stops it in an app and on a website. There are three ways.", "",
        "- **Impossible:** the shared code leaves no way to do it.",
        "- **Caught:** a check fails and names the place.",
        "- **A person looks:** no check decides it. It is never a pass.", "",
        "| Stopped by | App | Website |", "| --- | --- | --- |",
    ]
    for how, label in HOW.items():
        counts = [sum(1 for entry in bad["met"] if entry.get(where, {}).get("how") == how) for where in ("app", "web")]
        lines.append(f"| {label} | {counts[0]} | {counts[1]} |")
    lines += ["", "Nothing here is impossible yet. A builder can write around every shared view and style.", "",
              "## What Ben has met", "",
              "A side is missing where the fault cannot happen there. App files are in app-workshop, and website files "
              "are in web-workshop.", ""]
    for entry in bad["met"]:
        lines += [f"### {entry['sees']}", "", f"Met by {entry['day']}.", ""]
        for where, label in (("app", "App"), ("web", "Website")):
            side = entry.get(where)
            if side:
                named = [f"rule `{name}`" for name in side.get("rules", [])] + [f"check `{name}`" for name in side.get("checks", [])]
                named += [f"`{path}`" for path in side.get("by", [])]
                held = f" By {', '.join(named)}." if named else ""
                lines.append(" ".join(part for part in (f"- **{label}: {HOW[side['how']]}.**{held}", side["note"]) if part))
        lines.append("")
    link = lambda slug: f"[{titles[slug]}]({HIG_PAGES}/{slug})"
    lines += [
        "## Apple's sentences", "",
        f"Apple's Human Interface Guidelines held {bad['avoid_sentences']} sentences that say what to avoid on {bad['read']}. "
        f"The first {len(found['built'])} below were built that day, in order of how much a person would notice. "
        "The sentences that are not listed here turn on judgment or a running app, and nothing checks them.", "",
        f"### Built on {bad['read']}", "", "| Rule | Apple says | Page | Read |", "| --- | --- | --- | --- |",
    ]
    for name in found["built"]:
        source = rules[name]["source"]
        lines.append(f"| `{name}` | \"{rules[name]['apple']}\" | {link(source['url'].rsplit('/', 1)[1])} | {source['checked']} |")
    lines += ["", "### Checked before then", "", "| Rule | Apple says | Page | Read |", "| --- | --- | --- | --- |"]
    for item in found["already"]:
        lines.append(f"| `{item['rule']}` | \"{item['sentence']}\" | {link(item['page'])} | {rules[item['rule']]['source']['checked']} |")
    lines += ["", "### Not built, in order of how much a person would notice", "",
              "| Apple says | Page | Read | What it needs |", "| --- | --- | --- | --- |"]
    for item in found["waiting"]:
        lines.append(f"| \"{item['sentence']}\" | {link(item['page'])} | {bad['read']} | {item['needs']} |")
    return "\n".join(lines) + "\n"


# Each page, and the function that renders it from the loaded contracts.
PAGES = {
    FACTORY: lambda catalog: factory(catalog.design),
    APP: lambda catalog: app(catalog.design),
    BEHAVIORS_FACTORY: lambda catalog: behaviors(catalog.behaviors, in_app=False),
    BEHAVIORS_APP: lambda catalog: behaviors(catalog.behaviors, in_app=True),
    COVERAGE: apple_coverage,
    RULES_APP: apple_rules,
    BAD: bad_behavior,
}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args(argv)
    try:
        catalog = contracts.load()
    except ScaffoldError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    for path, render in PAGES.items():
        path.write_text(render(catalog), encoding="utf-8")
        print(f"Rendered {path.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
