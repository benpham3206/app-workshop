"""Reconcile the saved app taxonomy with the catalog and generated examples."""

import argparse
import re
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

from errors import ScaffoldError
from generate import manifest
from validate import contracts, product

DATA = "config/coverage"
STARTER = "apple"
GROUPS = {"app_categories": "App categories", "games_subcategories": "Games subcategories"}


def require(condition, rule, detail):
    if not condition:
        raise ScaffoldError(f"{rule}: {detail}")


def index(rows, key, label):
    indexed = {row[key]: row for row in rows}
    require(len(indexed) == len(rows), "unique entry", label)
    return indexed


def check_lists(groups, saved):
    names = {
        "app_categories": [
            *(name.removesuffix(" (iOS and iPadOS only)") for name in saved["categories"]["values"]),
            *saved["extra_app_category"]["values"],
        ],
        "games_subcategories": saved["games"]["values"],
    }
    require(set(groups) == set(GROUPS), "saved kind list", "expected app categories and Games subcategories")
    for group, expected in names.items():
        actual = index(groups[group], "name", GROUPS[group])
        missing = set(expected) - actual.keys()
        extra = actual.keys() - set(expected)
        require(not missing and not extra and len(expected) == len(actual), "saved kind list",
                f"{GROUPS[group]} missing {sorted(missing)}, extra {sorted(extra)}")


def check_inventory(root, inventory, saved, modules):
    groups = inventory["groups"]
    check_lists(groups, saved)
    capabilities = index(inventory["capabilities"], "id", "capabilities")
    gaps = index(inventory["gaps"], "rank", "gap ranks")
    index(inventory["gaps"], "id", "gap ids")
    exclusions = index(inventory["not_provided"], "what", "not provided")
    present = set()
    for cap in capabilities.values():
        cap_id = cap["id"]
        require(cap["status"] in {"code", "guidance", "stub", "absent"}, "capability status", cap_id)
        if cap["status"] != "code":
            continue
        missing = set(cap["modules"]) - modules
        require(not missing, "present module", f"{cap_id} needs catalog modules {sorted(missing)}")
        require(cap["files"], "present file", f"{cap_id} names no implementation file")
        for file in cap["files"]:
            path = (root / file).resolve()
            require(path.is_relative_to(root) and path.is_file(), "present file", f"{cap_id} needs {file}")
        present.add(cap_id)

    for rank, gap in gaps.items():
        require(type(rank) is int and rank > 0 and gap["contents"].strip() and gap["capabilities"],
                "ranked gap", gap["id"])
        require(set(gap["capabilities"]) <= capabilities.keys() - present,
                "ranked gap", f"{gap['id']} names an unknown or present capability")

    ranked = {cap_id for gap in gaps.values() for cap_id in gap["capabilities"]}
    excluded = set()
    for group, kinds in groups.items():
        index(kinds, "id", GROUPS[group])
        for kind in kinds:
            label = f"{GROUPS[group]} / {kind['name']}"
            require("covered" not in kind and "missing" not in kind, "computed coverage", label)
            needs = set(kind["needs"])
            require(needs and needs <= capabilities.keys(), "known need",
                    f"{label} has unknown capabilities {sorted(needs - capabilities.keys())} or no needs")
            if "not_provided" in kind:
                entry = exclusions.get(kind["not_provided"])
                require(entry and re.search(r"\b\d+\.\d+", entry["why"])
                        and entry["source"]["url"] == "https://developer.apple.com/app-store/review/guidelines/"
                        and entry["source"]["read"], "App Review exclusion", label)
                require(needs - present, "App Review exclusion", f"{label} has every need")
                excluded.update(needs - present)
            else:
                require(needs <= present | ranked, "ranked gap", f"{label} lacks gaps for {sorted(needs - present - ranked)}")
    require(capabilities.keys() <= present | ranked | excluded, "ranked gap",
            f"capabilities without gaps {sorted(capabilities.keys() - present - ranked - excluded)}")
    return capabilities, present


def check_examples(root, groups, capabilities, present, catalog, output):
    generated = {}
    results = {}
    covered_outputs = set()
    for group, kinds in groups.items():
        covered_count = gap_count = excluded_count = 0
        for kind in kinds:
            label = f"{GROUPS[group]} / {kind['name']}"
            path = (root / kind["example"]).resolve()
            require(path.is_relative_to(root / "examples/kinds") and path.name == "product.json",
                    "example generation", f"{label} needs a product.json under examples/kinds")
            try:
                spec = product.load(path, catalog)
                digest = product.digest(spec)
                if digest not in generated:
                    destination = output / digest
                    manifest.generate(spec, destination, STARTER, catalog)
                    generated[digest] = destination
            except (ScaffoldError, OSError, ValueError) as error:
                raise ScaffoldError(f"example generation: {label}: {error}") from error

            needs = set(kind["needs"])
            if "not_provided" in kind:
                excluded_count += 1
            elif not needs <= present:
                gap_count += 1
            else:
                destination = generated[digest]
                for cap_id in needs:
                    cap = capabilities[cap_id]
                    enabled = all(set(cap.get(field, [])) <= set(spec.get(field, ())) for field in ("modules", "sensors", "platforms"))
                    delivered = all((destination / file.removeprefix(f"templates/starters/{STARTER}/")).is_file()
                                    for file in cap["files"] if file.startswith(f"templates/starters/{STARTER}/"))
                    require(enabled and delivered, "covered example activation", f"{label} needs {cap_id}")
                covered_count += 1
                covered_outputs.add((destination, "".join(part.capitalize() for part in spec["product"]["slug"].split("-"))))
        results[group] = (covered_count, gap_count, excluded_count)
    return results, covered_outputs


def build_examples(projects):
    """Build each covered example. With none covered nothing was built, and that is a failure, not a pass."""
    if not projects:
        raise ScaffoldError("Xcode built nothing: no app kind meets every need yet, so there is no covered example to build.")
    for path, scheme in sorted(projects):
        subprocess.run(["xcodebuild", "-project", str(path / "App.xcodeproj"), "-scheme", scheme,
                        "-destination", "generic/platform=iOS", "CODE_SIGNING_ALLOWED=NO", "build"], cwd=path, check=True)
    print(f"Xcode built {len(projects)} covered example projects.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--xcode", action="store_true", help="also build covered examples in CI")
    args = parser.parse_args()
    root = contracts.ROOT
    try:
        inventory = contracts.read(f"{DATA}/inventory.json")
        saved = contracts.read(f"{DATA}/lists.json")
        capabilities, present = check_inventory(root, inventory, saved, set(contracts.read("config/catalog.json")["modules"]))
        catalog = contracts.load()
        with TemporaryDirectory(prefix="app-workshop-coverage-") as temp:
            results, projects = check_examples(root, inventory["groups"], capabilities, present, catalog, Path(temp))
            for group, (covered, gaps, excluded) in results.items():
                suffix = f", {excluded} not provided" if excluded else ""
                print(f"{GROUPS[group]}: {covered} of {covered + gaps + excluded} covered, {gaps} with named gaps{suffix}")
            if args.xcode:
                build_examples(projects)
    except (ScaffoldError, OSError, subprocess.CalledProcessError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
