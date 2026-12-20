#!/usr/bin/env python3
"""Validate a product spec, resolve its plan, generate an app scaffold from it, and update it.

The work is in `validate/` (schemas, contracts, the product spec) and `generate/` (the plan,
the files, the manifest). This file is the command line.
"""

import argparse
import json
import sys
from pathlib import Path

from errors import ScaffoldError
import leftover
from generate import manifest, render, resolve
from validate import contracts, product

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = manifest.MANIFEST
MERGED = manifest.MERGED
SPEC = manifest.SPEC


def catalog():
    return contracts.load()


def validate(spec):
    return product.validate(spec, catalog())


def load_config(path):
    return product.load(path, catalog())


def generate(spec, output, starter=None):
    return manifest.generate(spec, output, starter, catalog())


def update(project, apply=False):
    return manifest.update(project, apply, catalog())


def adopt(spec, project):
    return manifest.adopt(spec, project, catalog())


def init(preset, name, slug, output):
    """Write a new product.json from a preset. Never overwrites a file."""
    known = catalog()
    if preset not in known.presets:
        raise ScaffoldError(f"Unknown preset: {preset}. Choose one of: {', '.join(known.presets)}")
    chosen = known.presets[preset]
    spec = {"schema_version": product.CURRENT, "product": {"name": name, "slug": slug},
            "identity": chosen["identity"], "platforms": chosen["platforms"], "modules": chosen["modules"]}
    if chosen["options"]:
        spec["options"] = chosen["options"]
    product.validate(spec, known)
    if output.exists() or output.is_symlink():
        raise ScaffoldError(f"{output} already exists. Choose a new path with OUTPUT.")
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(product.dump(spec), encoding="utf-8")


def _write_or_print(text, output):
    if output:
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(text, encoding="utf-8")
        print(f"Wrote {output}")
    else:
        print(text, end="")


def print_update(plan, apply, project=None):
    """Say what an update did, or would do. `make features` prints the same report.

    With `project`, it also says which retired files of a module build to nothing now."""
    if plan["unbuildable"]:
        print(f"The record of the last update names something this factory no longer builds ({plan['unbuildable']}). "
              f"This update reads {SPEC} in its place.")
    if plan["reselected"]:
        print(f"The selection in {SPEC} changed since the last update.")
    if plan["retired_starter"]:
        print(f"The {plan['retired_starter']} starter this app was made from is retired. "
              "Its files stay as they are and are yours to keep.")
    if plan["unbuilt"]:
        names = " or ".join(plan["unbuilt"])
        print(f"The {plan['starter']} starter is not built for {names}. Its files stay as they are, and the "
              f"planning files update. Take {names} out of platforms in {SPEC} to get the starter's updates again.")
    if plan["floors"]:
        raises = "; ".join(f"{setting} from {own} to {factory}" for setting, own, factory in plan["floors"])
        print(f"The factory's starter now needs newer systems than this app supports: {raises}.")
        if manifest.PROJECT_FILE in plan["conflict"]:
            print(f"You edited {manifest.PROJECT_FILE}, so this update leaves your floor as it is. "
                  "Updated starter code may not build until you raise it in Xcode.")
        elif manifest.PROJECT_FILE in plan["update"]:
            if apply:
                print(f"This update raised the floor in {manifest.PROJECT_FILE}. The floor is yours to choose. "
                      "To set another, edit the deployment target in Xcode. Later updates leave an edited file alone.")
            else:
                print(f"Applying this update raises the floor in {manifest.PROJECT_FILE}. The floor is yours "
                      "to choose. To keep yours, edit the deployment target in Xcode before you apply, and the "
                      "update leaves the file alone.")
    for kind in ("add", "update", "conflict", "retired"):
        for relative in plan[kind]:
            print(f"{kind:9} {relative}")
    for diff in plan["diffs"]:
        print(diff)
    for line in leftover.words(project, plan, catalog()) if project else ():
        print(line)
    changes = len(plan["add"]) + len(plan["update"])
    print(f"{'Applied' if apply else 'Would apply'} {changes} change(s); "
          f"{len(plan['conflict'])} conflict(s) left for review; retired files are never deleted.")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    starters = sorted(path.name for path in render.STARTERS.iterdir() if path.is_dir())
    for command, text in (("validate", "check a product spec"), ("generate", "write a new project"),
                          ("plan", "print what a selection needs, as JSON"),
                          ("migrate", "print a spec in the current schema version")):
        sub = subparsers.add_parser(command, help=text)
        sub.add_argument("--config", required=True, type=Path)
        if command == "generate":
            sub.add_argument("--output", required=True, type=Path)
            sub.add_argument("--starter", choices=starters, help="also generate a runnable app starter")
        if command in ("plan", "migrate"):
            sub.add_argument("--output", type=Path, help="write to a file; otherwise print")
    sub = subparsers.add_parser("contracts", help="check every contract and schema in the factory")
    sub = subparsers.add_parser("init", help="write a new product.json from a preset")
    sub.add_argument("--preset", required=True)
    sub.add_argument("--name", required=True)
    sub.add_argument("--slug", required=True)
    sub.add_argument("--output", required=True, type=Path)
    sub = subparsers.add_parser("adopt", help="add the planning layer to an existing app")
    sub.add_argument("--config", required=True, type=Path)
    sub.add_argument("--project", required=True, type=Path)
    sub = subparsers.add_parser("update", help="dry-run by default; --apply writes only unedited files")
    sub.add_argument("--project", required=True, type=Path)
    sub.add_argument("--apply", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.command == "contracts":
            known = catalog()
            print(f"Contracts hold: {len(known.modules)} modules, {len(known.platforms)} platforms, "
                  f"{len(known.identities)} identities, {len(known.presets)} presets.")
            return 0
        if args.command == "init":
            init(args.preset, args.name, args.slug, args.output)
            print(f"Wrote {args.output}")
            return 0
        if args.command == "update":
            print_update(update(args.project, args.apply), args.apply, args.project)
            return 0
        known = catalog()
        spec = product.load(args.config, known)
        if args.command == "adopt":
            written, kept, merged = manifest.adopt(spec, args.project, known)
            print(f"Adopted {args.project}: wrote {len(written)} file(s).")
            for relative in kept:
                print(f"kept      {relative}")
            if "Makefile" in kept:
                print("Your Makefile was kept. Add: check: ; python3 tools/readiness.py")
            for relative in merged:
                print(f"appended  {relative}")
        elif args.command == "generate":
            manifest.generate(spec, args.output, args.starter, known)
            print(f"Generated {args.output}")
        elif args.command == "plan":
            _write_or_print(json.dumps(resolve.resolve(spec, known), indent=2, ensure_ascii=False) + "\n", args.output)
        elif args.command == "migrate":
            _write_or_print(product.dump(spec), args.output)
        else:
            print(f"Valid selection: {spec['product']['slug']}")
    except (ScaffoldError, OSError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
