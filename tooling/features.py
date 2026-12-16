#!/usr/bin/env python3
"""Show what an app has, and switch its features, sensors, and checks on or off in product.json.

    features.py                                  every feature, sensor, and check the workshop has, with none of them on
    features.py --project dist/my-app            the same list with one app's state, and each feature's tests
    features.py --config my-app.json             the same for a product.json that has no app yet
    features.py --project dist/my-app --on badges,mascot --off notifications [--apply]
    features.py --project dist/my-app --checks-off text-style --why "The dial draws digits at one size."

A switch changes `product.json` and nothing else, says what each change brings or needs, and then prints the report of
`make update`. With --apply it applies that update. No file is ever deleted: a file of a module that is off stays in
the folder and builds to nothing.
"""

import argparse
import bisect
import copy
import json
import os
import re
import sys
import tempfile
import textwrap
from pathlib import Path

import product_edit
import readiness
import scaffold
from errors import ScaffoldError
from generate import manifest, starter as starters
from validate import contracts, product

WIDTH = 100
TEST = re.compile(r"^\s*@Test\b", re.MULTILINE)
MIN_WHY = 12
# What a person reads about the three groups, once, above each.
GROUPS = (
    ("features", "Features. Each brings its code and its tests, and they go together."),
    ("sensors", "Sensors. Each stays off for a person until they turn it on."),
    ("checks", "Checks. Each holds the code to a rule of Apple's, and a reason turns one off."),
)


def ids(text):
    """The ids in a comma-separated list, in the order given and without repeats."""
    return list(dict.fromkeys(item.strip() for item in (text or "").split(",") if item.strip()))


def option_of(module, spec):
    """The option id a module has in this spec, the default when the spec is silent, or None for a module with no options."""
    chosen = (spec or {}).get("options", {}).get(module["id"])
    for option in module["options"]:
        if option["id"] == chosen or (chosen is None and option["default"]):
            return option["id"]
    return None


def count_tests(root, paths):
    """How many tests the files hold, one for each `@Test`. A file that is not there holds none."""
    total = 0
    for relative in paths:
        try:
            total += len(TEST.findall((Path(root) / relative).read_text(encoding="utf-8", errors="replace")))
        except OSError:
            continue
    return total


def brought(definition, catalog, module, option):
    """The files the starter brings with a module and its option, the module's tests among them."""
    return [path for owner, choice, path in starters.owned(definition, catalog)
            if owner == module and choice in (None, option)]


def describe(spec, catalog, project=None):
    """The state of every feature, sensor, and check as data. `spec` is None when no app is named: nothing is on.

    `tests` is the number of tests the starter brings with a feature, counted in the app's own files for a feature
    that is on and in the workshop's starter for one that is off.
    """
    starter = next(iter(catalog.starters))
    if project is not None:
        try:
            starter = json.loads((Path(project) / manifest.MANIFEST).read_text(encoding="utf-8")).get("starter")
        except (OSError, ValueError, AttributeError):
            starter = None
    definition = starters.read_definition(starter) if starter in catalog.starters else None
    platforms = set((spec or {}).get("platforms", ()))
    chosen = set((spec or {}).get("modules", ()))
    features = []
    for name, module in catalog.modules.items():
        option = option_of(module, spec) if name in chosen else None
        paths = brought(definition, catalog, name, option or option_of(module, None)) if definition else []
        tests = [path for path in paths if path.startswith(definition["tests"] + "/")] if definition else []
        looks_in = project if (name in chosen and project is not None) else starters.STARTERS / (starter or "apple")
        features.append({
            "id": name, "on": name in chosen, "summary": module["summary"],
            "option": option, "options": [{"id": item["id"], "default": item["default"]} for item in module["options"]],
            "requires": module["requires"], "hosts": module["hosts"],
            "hosted": bool(platforms.intersection(module["hosts"])) if spec else True,
            "files": paths, "tests": count_tests(looks_in, tests), "starter_code": bool(paths),
        })
    sensors = []
    for name, sensor in catalog.sensors.items():
        sensors.append({"id": name, "on": name in (spec or {}).get("sensors", {}), "name": sensor["name"],
                        "reads": sensor["reads"], "why": (spec or {}).get("sensors", {}).get(name, ""),
                        "hosted": bool(platforms.intersection(sensor["platforms"])) if spec else True})
    off = {entry["id"]: entry["why"] for entry in (spec or {}).get("checks_off", [])}
    checks = [{"id": rule["id"], "on": rule["id"] not in off, "what": rule["problem"], "why": off.get(rule["id"], ""),
               "fixed": False} for rule in catalog.apple_rules["rules"]]
    checks += [{"id": name, "on": True, "what": reason, "why": "", "fixed": True} for name, reason in readiness.KEPT.items()]
    app = None
    if spec:
        app = {"name": spec["product"]["name"], "platforms": spec["platforms"], "starter": starter}
    return {"app": app, "features": features, "sensors": sensors, "checks": checks}


def _line(mark, name, width, text):
    prefix = f"  [{mark}] {name:<{width}}  "
    return textwrap.fill(text, WIDTH, initial_indent=prefix, subsequent_indent=" " * len(prefix),
                         break_long_words=False, break_on_hyphens=False)


def _note(width, text):
    gap = " " * (len(f"  [x] {'':<{width}}  "))
    return textwrap.fill(text, WIDTH, initial_indent=gap, subsequent_indent=gap, break_long_words=False, break_on_hyphens=False)


def _feature_notes(item, app):
    notes = []
    if not item["hosted"]:
        notes.append("Not for this app: none of its platforms hosts it.")
    if item["requires"]:
        notes.append("Needs " + ", ".join(item["requires"]) + ", which comes with it.")
    if item["options"]:
        names = ", ".join(f"{option['id']} (default)" if option["default"] else option["id"] for option in item["options"])
        notes.append(f"Option {item['option']}; the others are " + ", ".join(
            option["id"] for option in item["options"] if option["id"] != item["option"]) + "."
            if item["on"] else f"Options: {names}.")
    if not item["starter_code"]:
        notes.append("Planning only: its contract, gates, and decisions come with it. There is no starter code yet.")
    elif not item["tests"]:
        notes.append("Starter code, with no tests of its own yet.")
    else:
        count = f"{item['tests']} test" + ("" if item["tests"] == 1 else "s")
        notes.append(f"{count} come{'s' if item['tests'] == 1 else ''} with it." if item["on"] and app
                     else f"{count} would come with it.")
    return notes


def render_text(data):
    """The checklist as plain text, wrapped to 100 columns, with no color."""
    app = data["app"]
    lines = [f"{app['name']}: {', '.join(app['platforms'])}" if app else textwrap.fill(
        "No app is named, so nothing is on. Name one with PROJECT=dist/my-app, or CONFIG=my-app.json for a file.", WIDTH)]
    for key, heading in GROUPS:
        rows = data[key]
        width = max(len(row["id"]) for row in rows)
        lines += ["", heading]
        for row in rows:
            if key == "features":
                lines.append(_line("x" if row["on"] else " ", row["id"], width, row["summary"]))
                lines += [_note(width, note) for note in _feature_notes(row, app)]
            elif key == "sensors":
                lines.append(_line("x" if row["on"] else " ", row["id"], width, f"{row['name']}. {row['reads']}"))
                if row["on"]:
                    lines.append(_note(width, f"Why: {row['why']}"))
                elif app and not row["hosted"]:
                    lines.append(_note(width, "Not for this app: none of its platforms has it."))
            else:
                text = f"Always on, and has no switch. {row['what']}" if row["fixed"] else f"Flags code that {row['what']}."
                lines.append(_line("x" if row["on"] else " ", row["id"], width, text))
                if not row["on"]:
                    lines.append(_note(width, f"Off because: {row['why']}"))
    return "\n".join(lines) + "\n"


def _closure(name, modules, seen=()):
    """The modules `name` needs, and what they need, each before the module that needs it."""
    found = []
    for needed in modules[name]["requires"]:
        if needed in seen:
            continue
        found += [item for item in _closure(needed, modules, (*seen, name)) if item not in found]
        if needed not in found:
            found.append(needed)
    return found


def switch_modules(chosen, on, off, modules):
    """The list of modules after `on` and `off`, and an event for each: (module, what happened, who needed it).

    What happened is "on", "off", "was-on", or "was-off". A module another one requires is turned on with it, and its
    event names that one. A module that a module staying on requires is not turned off, and the refusal names both.
    `modules` maps an id to its contract's `requires`.
    """
    after = list(chosen)
    events = []

    def add(name):
        if after == sorted(after):
            bisect.insort(after, name)
        else:
            after.append(name)

    for name in on:
        if name in after:
            events.append((name, "was-on", None))
            continue
        for needed in _closure(name, modules):
            if needed not in after and needed not in on:
                add(needed)
                events.append((needed, "on", name))
        add(name)
        events.append((name, "on", None))
    staying = [name for name in after if name not in off]
    for name in off:
        if name not in after:
            events.append((name, "was-off", None))
            continue
        needing = [other for other in staying if name in modules[other]["requires"]]
        if needing:
            raise ScaffoldError(f"{name} is needed by {', '.join(needing)}. Turn {', '.join(needing)} off in the same "
                                f"command, or keep {name}.")
        after.remove(name)
        events.append((name, "off", None))
    return after, events


def _what_comes(name, definition, catalog, spec, on):
    """What a feature brings or takes away, in a sentence."""
    paths = brought(definition, catalog, name, option_of(catalog.modules[name], spec)) if definition else []
    tests = [path for path in paths if path.startswith(definition["tests"] + "/")] if definition else []
    count = count_tests(starters.STARTERS / "apple", tests)
    noun = "test" if count == 1 else "tests"
    if not paths:
        return ("Its contract, gates, and decisions join the plan; there is no starter code yet." if on else
                "Its contract, gates, and decisions leave the plan.")
    if on:
        return f"Brings {len(paths)} starter files, {count} {noun} among them, and its place in the plan."
    return (f"Its {len(paths)} starter files and {count} {noun} stop building. The files stay in the folder, "
            "and they are yours to remove.")


def switch_text(text, catalog, on=(), off=(), choose=(), checks_on=(), checks_off=(), why=None):
    """The text of product.json after the switches, and what was done, in lines. Raises ScaffoldError and changes nothing."""
    try:
        raw = json.loads(text)
    except ValueError as exc:
        raise ScaffoldError(f"product.json is not valid JSON: {exc}") from exc
    if not isinstance(raw, dict) or raw.get("schema_version") != product.CURRENT:
        raise ScaffoldError("product.json is not in the current schema. Print it in the current one with "
                            "`python3 tooling/scaffold.py migrate --config product.json`, then try again.")
    modules, sensors = catalog.modules, catalog.sensors
    unknown = [name for name in (*on, *off) if name not in modules and name not in sensors]
    if unknown:
        raise ScaffoldError(f"{', '.join(unknown)}: not a feature or a sensor. Features: {', '.join(modules)}. "
                            f"Sensors: {', '.join(sensors)}.")
    both = [name for name in on if name in off]
    if both:
        raise ScaffoldError(f"{', '.join(both)} is in both ON and OFF.")
    if "first-run" in on and not raw.get("first_run"):
        raise ScaffoldError("first-run needs at least one question under first_run in product.json, and the questions are "
                            "yours to write. modules/first-run/README.md shows the shape. Add one, then turn it on.")
    if "first-run" in off and raw.get("first_run"):
        raise ScaffoldError(f"first-run has {len(raw['first_run'])} question(s) of yours under first_run in product.json. "
                            "Take first_run out by hand to turn first-run off. This command does not delete your words.")
    # The questions are the builder's, so the file they leave while they write or take out `first_run` has the questions
    # and not the module, or the module and not the questions. That is the file this command is for, and it must read it.
    probe = copy.deepcopy(raw)
    if isinstance(probe.get("modules"), list):
        if "first-run" in off and "first-run" in probe["modules"]:
            probe["modules"].remove("first-run")
        if "first-run" in on and "first-run" not in probe["modules"]:
            probe["modules"].append("first-run")
    spec = product.validate(probe, catalog)
    lines = []
    definition = starters.read_definition(next(iter(catalog.starters)))
    reasons = [name for name in on if name in sensors and name not in raw.get("sensors", {})]
    if reasons and (len(reasons) > 1 or checks_off):
        raise ScaffoldError("One WHY is the reason for one thing. Turn on one sensor, or turn off one check, in a command.")

    doc = product_edit.Product(text)
    order = list(contracts.read(product.SCHEMA)["properties"])

    def put(key, value):
        before = list(reversed(order[:order.index(key)]))
        if value in ({}, []):
            doc.remove(key)
        else:
            doc.set(key, value, after=before)

    # Features, and the option each one that has options takes.
    chosen_now = list(raw["modules"])
    after, events = switch_modules(chosen_now, [name for name in on if name in modules],
                                   [name for name in off if name in modules], modules)
    options = dict(raw.get("options", {}))
    for name, kind, by in events:
        if kind in ("was-on", "was-off"):
            lines.append(f"{name}: already {kind[4:]}.")
        elif kind == "on":
            lines.append(f"{name}: turned on" + (f", because {by} needs it." if by else "."))
            lines.append(f"  {_what_comes(name, definition, catalog, spec, True)}")
            if modules[name]["options"] and name not in options:
                taken = option_of(modules[name], spec)
                others = [item["id"] for item in modules[name]["options"] if item["id"] != taken]
                lines.append(f"  Its option is {taken}, the default. To take another: CHOOSE={name}=<{'|'.join(others)}>.")
        else:
            lines.append(f"{name}: turned off.")
            lines.append(f"  {_what_comes(name, definition, catalog, spec, False)}")
            options.pop(name, None)
    for pair in choose:
        name, _, option = pair.partition("=")
        if name not in after or name not in modules:
            raise ScaffoldError(f"CHOOSE names {name}, which is not on. Turn it on first, or in the same command.")
        allowed = [item["id"] for item in modules[name]["options"]]
        if option not in allowed:
            raise ScaffoldError(f"{name} has " + (f"the options {', '.join(allowed)}; {option or 'nothing'} is not one."
                                                  if allowed else "no options."))
        options[name] = option
        lines.append(f"{name}: option {option}.")
    if after != chosen_now:
        doc.set("modules", after)
    if options != raw.get("options", {}):
        put("options", options)

    # Sensors, each with the reason a person reads in the permission prompt.
    wanted = dict(raw.get("sensors", {}))
    for name in on:
        if name in sensors:
            if name in wanted:
                lines.append(f"{name}: already on.")
                continue
            if not why or len(why.strip()) < MIN_WHY:
                raise ScaffoldError(f"The {sensors[name]['name']} sensor needs the reason a person reads in its permission "
                                    f"prompt: WHY=\"...\", at least {MIN_WHY} characters.")
            wanted[name] = why.strip()
            lines.append(f"{name}: turned on. It still starts off for each person until they turn it on.")
    for name in off:
        if name in sensors:
            if wanted.pop(name, None) is None:
                lines.append(f"{name}: already off.")
            else:
                lines.append(f"{name}: turned off. Its permission string and prompt leave the plan.")
    if wanted != raw.get("sensors", {}):
        put("sensors", wanted)

    # Checks. The rules about which can be off, and the reason each needs, are readiness's.
    rule_ids = {rule["id"] for rule in catalog.apple_rules["rules"]}
    entries = copy.deepcopy(raw.get("checks_off", []))
    for name in checks_on:
        if name in readiness.KEPT:
            lines.append(f"{name}: always on.")
        elif name not in rule_ids:
            raise ScaffoldError(f"{name}: not a check. These are: {', '.join(sorted(rule_ids))}.")
        elif any(entry["id"] == name for entry in entries):
            entries = [entry for entry in entries if entry["id"] != name]
            lines.append(f"{name}: turned on. The code is held to it again.")
        else:
            lines.append(f"{name}: already on.")
    for name in checks_off:
        if any(entry["id"] == name for entry in entries):
            lines.append(f"{name}: already off. Its reason stays.")
        else:
            entries.append({"id": name, "why": (why or "").strip()})
            lines.append(f"{name}: turned off, with a reason that `make check` prints on each run.")
    if entries != raw.get("checks_off", []):
        problems = readiness.checks_off(entries, rule_ids)[1]
        if problems:
            raise ScaffoldError(" ".join(problems) + " Give the reason with WHY=\"...\".")
        put("checks_off", entries)

    # Whatever was written must be a product.json the workshop accepts, with every other field as it was.
    product.validate(json.loads(doc.text), catalog)
    return doc.text, lines, doc.rewritten


def write(path, text):
    """Replace the file whole or not at all. The bytes are the text's own: no line ending is changed."""
    handle, name = tempfile.mkstemp(prefix=".features-", dir=path.parent)
    try:
        with os.fdopen(handle, "wb") as out:
            out.write(text.encode("utf-8"))
        os.chmod(name, path.stat().st_mode & 0o7777)
        os.replace(name, path)
    except BaseException:
        Path(name).unlink(missing_ok=True)
        raise


def _read(path):
    try:
        return path.read_bytes().decode("utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise ScaffoldError(f"Cannot read {path}: {exc}") from exc


def run(args):
    catalog = scaffold.catalog()
    if args.project and args.config:
        raise ScaffoldError("Name one app: PROJECT, or CONFIG for a file, not both.")
    path = args.project / manifest.SPEC if args.project else args.config
    switches = {"on": ids(args.on), "off": ids(args.off), "choose": ids(args.choose),
                "checks_on": ids(args.checks_on), "checks_off": ids(args.checks_off)}
    if not any(switches.values()):
        spec = product.load(path, catalog) if path else None
        data = describe(spec, catalog, args.project)
        print(json.dumps(data, indent=2, ensure_ascii=False) if args.json else render_text(data), end="" if not args.json else "\n")
        return 0
    if path is None:
        raise ScaffoldError("Say which app to change: PROJECT=dist/my-app, or CONFIG=my-app.json for a file.")
    if args.project and not (args.project / manifest.MANIFEST).is_file():
        raise ScaffoldError(f"{args.project} has no {manifest.MANIFEST}, so it is not an app the workshop made. "
                            "Use CONFIG=product.json to change a file alone.")
    text = _read(path)
    try:
        updated, lines, rewritten = switch_text(text, catalog, why=args.why, **switches)
    except ScaffoldError as exc:
        raise ScaffoldError(f"{exc} Nothing was changed.") from exc
    if updated != text:
        write(path, updated)
    result = {"file": str(path), "changed": updated != text, "lines": lines}
    if rewritten:
        lines.append("product.json could not be edited in place, so it was written in the workshop's own layout.")
    plan = None
    if args.project:
        plan = scaffold.update(args.project, args.apply)
    if args.json:
        print(json.dumps({**result, "update": plan}, indent=2, ensure_ascii=False))
        return 0
    print(f"{'Changed' if updated != text else 'Left as it was'}: {path}")
    for line in lines:
        print(f"  {line}")
    if plan is None:
        print(f"This file has no app yet. `make generate CONFIG={path} OUTPUT=dist/<name>` makes one from it.")
        return 0
    print()
    print(f"The report of `make update`, {'applied' if args.apply else 'not applied'}:")
    scaffold.print_update(plan, args.apply, args.project)
    if not args.apply:
        print(f"To apply it: make update PROJECT={args.project} APPLY=1, or repeat this command with APPLY=1.")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description="Show what an app has, and switch its features, sensors, and checks in product.json.")
    parser.add_argument("--project", type=Path, help="an app the workshop made")
    parser.add_argument("--config", type=Path, help="a product.json with no app yet")
    parser.add_argument("--on", default="", help="features and sensors to turn on, separated by commas")
    parser.add_argument("--off", default="", help="features and sensors to turn off")
    parser.add_argument("--choose", default="", help="module=option, to take an option other than the default")
    parser.add_argument("--checks-on", default="", help="checks to turn on again")
    parser.add_argument("--checks-off", default="", help="checks to turn off; --why gives the reason")
    parser.add_argument("--why", default=os.environ.get("WHY") or None, help="the reason, for a check turned off or a sensor turned on")
    parser.add_argument("--apply", action="store_true", help="apply the update after the change")
    parser.add_argument("--json", action="store_true", help="print data instead of text")
    args = parser.parse_args(argv)
    try:
        return run(args)
    except (ScaffoldError, OSError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
