"""Load the catalog and every contract it names, and check that they agree.

`config/catalog.json` is the ordered index. Each id in it has one contract file. A contract
may only name platforms, modules, capabilities, data types, and purposes that exist.
"""

from functools import lru_cache
import json
import re
from pathlib import Path
from types import SimpleNamespace

import materials
import readiness
from errors import ScaffoldError
from validate import schema

ROOT = Path(__file__).resolve().parents[2]
SCHEMAS = ROOT / "core" / "contracts"
HOMES = {
    "identities": ("identity", "design/identity/{id}/contract.json"),
    "platforms": ("platform", "platforms/{id}/contract.json"),
    "modules": ("module", "modules/{id}/contract.json"),
    "presets": ("preset", "config/presets/{id}.json"),
}
# Gates every generated app has. A module gate may not reuse one of these ids.
BASE_GATES = ROOT / "templates" / "generated-app" / "docs" / "quality" / "gates.json"
DESIGN = "core/principles/apple-design.json"
BEHAVIORS = "core/principles/app-behaviors.json"
APPLE_RULES = "config/capabilities/apple-rules.json"
COPY_RULES = "config/capabilities/copy-rules.json"
APPLE_PAGES = "https://developer.apple.com/"
DEPRECATIONS = "config/capabilities/apple-deprecations.json"
HIG = "core/principles/hig-coverage.json"
BAD = "core/principles/bad-behavior.json"
COMMAND_CHECKS = {"make check", "make verify"}
CHART = "core/statechart/app.json"
MATERIALS = "design/materials/recipes.json"
# Swift reads these as something other than a case name. `none` and `some` are Optional's own cases.
RESERVED = {"as", "case", "default", "do", "false", "in", "init", "is", "nil", "none", "self", "some", "true", "try"}


def read(relative):
    path = ROOT / relative
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise ScaffoldError(f"Cannot read {relative}: {exc}") from exc


def checked(relative, schema_name):
    """Read a JSON file and hold it to its schema."""
    value = read(relative)
    found = schema.problems(value, read(f"core/contracts/{schema_name}.schema.json"))
    if found:
        raise ScaffoldError(f"{relative}: " + "; ".join(found))
    return value


def _known(relative, what, names, allowed):
    unknown = [name for name in names if name not in allowed]
    if unknown:
        raise ScaffoldError(f"{relative}: unknown {what}: {', '.join(unknown)}")


def _compiles(relative, pattern):
    try:
        re.compile(pattern)
    except re.error as exc:
        raise ScaffoldError(f"{relative}: bad pattern {pattern!r}: {exc}") from exc


def _check_data(relative, uses, vocabulary):
    _known(relative, "data type", [use["type"] for use in uses], vocabulary.data_types)
    _known(relative, "purpose", [purpose for use in uses for purpose in use["purposes"]], vocabulary.purposes)


def _check_design(design, gate_ids):
    """Hold the app side of the design coverage to this repository. web-workshop holds the site side."""
    entries = design["principles"] + design["foundations"]
    if len({entry["id"] for entry in entries}) != len(entries):
        raise ScaffoldError(f"{DESIGN}: an id repeats")
    for entry in entries:
        for side in (entry["app"], entry["site"]):
            if side["applies"] != bool(side["held_by"]):
                raise ScaffoldError(f"{DESIGN}: {entry['id']} names a file when it applies, and none when it does not")
        app = entry["app"]
        if app["applies"] and not (ROOT / app["held_by"]).exists():
            raise ScaffoldError(f"{DESIGN}: {entry['id']} is held by a file that does not exist: {app['held_by']}")
        for check in app["checks"]:
            if check.startswith("gate:"):
                _known(DESIGN, "gate", [check.removeprefix("gate:")], gate_ids)
            elif check not in COMMAND_CHECKS and not (ROOT / check).is_file():
                raise ScaffoldError(f"{DESIGN}: {entry['id']} names a check that does not exist: {check}")


def _reported(rule, example, rules):
    """True when the check reports this example under this rule's id."""
    if rule["files"] == "project":
        return any(found[2] == rule["id"] for found in readiness.apple_project({"project": example}, rules))
    return any(found[1] == rule["id"] for found in readiness.apple_source(example, rules))


def check_copy(copy_rules):
    """Each copy rule names a listed source. A rule that quotes a sentence fails the check, so the sentence is Apple's."""
    listed = {source["url"] for source in copy_rules["sources"]}
    for rule in copy_rules["rules"]:
        _compiles(COPY_RULES, rule["pattern"])
        # The source decides whether a match fails the check or is advice, so a rule cannot leave it out.
        if rule.get("source") not in listed:
            raise ScaffoldError(f"{COPY_RULES}: the rule that {rule['problem']} names no listed source")
        if "apple" in rule and not rule["apple"].strip():
            raise ScaffoldError(f"{COPY_RULES}: the rule that {rule['problem']} quotes no sentence in `apple`")
        if "apple" in rule and not rule["source"].startswith(APPLE_PAGES):
            raise ScaffoldError(f"{COPY_RULES}: the rule that {rule['problem']} quotes a sentence, so its source is an Apple page")


def _check_apple(apple, deprecations):
    """Prove each rule on its own examples: it reports the bad code, passes the good code, and yields to a stated reason."""
    rules = apple["rules"]
    ids = [rule["id"] for rule in rules] + [rule["id"] for rule in deprecations["rules"]]
    twice = next((name for name in ids if ids.count(name) > 1), None)
    if twice:
        raise ScaffoldError(f"{APPLE_RULES}: two rules are named {twice}")
    for rule in rules:
        where = f"{APPLE_RULES}: {rule['id']}"
        for key in ("pattern", "with", "without", "inside", "not_inside"):
            if key in rule:
                _compiles(APPLE_RULES, rule[key])
        if (rule.get("where") == "call") != ("call" in rule):
            raise ScaffoldError(f"{where} names `call` exactly when its `where` is call")
        for example in rule["bad"]:
            if not _reported(rule, example, rules):
                raise ScaffoldError(f"{where} does not report its own bad example: {example!r}")
            if rule["files"] == "swift":
                # The reason goes on the line the check reports, which is where it asks for it.
                found_at = {number for number, rule_id, _, _ in readiness.apple_source(example, rules) if rule_id == rule["id"]}
                excused = "\n".join(
                    line + f" // allow {rule['id']}: this example states its reason" if number in found_at else line
                    for number, line in enumerate(example.splitlines(), 1))
                if _reported(rule, excused, rules):
                    raise ScaffoldError(f"{where} still reports a line that states its reason: {example!r}")
        for example in rule["good"]:
            if _reported(rule, example, rules):
                raise ScaffoldError(f"{where} reports its own good example: {example!r}")
        if ("without_in_app" in rule) != ("good_in_app" in rule):
            raise ScaffoldError(f"{where} names without_in_app and good_in_app together, or neither")
        for answer in rule.get("good_in_app", []):
            for example in rule["bad"]:
                if any(found[1] == rule["id"] for found in readiness.apple_source(example, rules, app=answer)):
                    raise ScaffoldError(f"{where} still reports its bad example when another file holds {answer!r}")
    for rule in deprecations["rules"]:
        where = f"{DEPRECATIONS}: {rule['id']}"
        _compiles(DEPRECATIONS, rule["pattern"])
        if set(rule["imports"]) & set(rule["unless"]):
            raise ScaffoldError(f"{where} applies to and is excused by the same import")
        for brought in rule["imports"] or [""]:
            header = f"import {brought}\n" if brought else ""

            def reported(source, rule=rule):
                return any(found[1] == rule["id"] for found in readiness.apple_source(source, [], [rule]))
            if not reported(header + rule["example"]):
                raise ScaffoldError(f"{where} does not report its own example: {rule['example']!r}")
            if reported(header + f'let text = "{rule["example"]}"') or reported(header + "// " + rule["example"]):
                raise ScaffoldError(f"{where} reports its name inside a string or a comment")
            if rule["imports"] and reported("import Foundation\n" + rule["example"]):
                raise ScaffoldError(f"{where} reports a file that does not import {brought}")
            for other in rule["unless"]:
                if reported(header + f"import {other}\n" + rule["example"]):
                    raise ScaffoldError(f"{where} reports a file that imports {other}, which still declares {rule['word']}")


def _check_behaviors(behaviors, gate_ids):
    """Hold each rule to this repository: the file that holds it exists, and so does each check."""
    rules = [rule for group in behaviors["groups"] for rule in group["rules"]]
    ids = [group["id"] for group in behaviors["groups"]] + [rule["id"] for rule in rules]
    if len(set(ids)) != len(ids):
        raise ScaffoldError(f"{BEHAVIORS}: an id repeats")
    for rule in rules:
        if not (ROOT / rule["held_by"]).exists():
            raise ScaffoldError(f"{BEHAVIORS}: {rule['id']} is held by a file that does not exist: {rule['held_by']}")
        for check in rule["checks"]:
            if check.startswith("gate:"):
                _known(BEHAVIORS, "gate", [check.removeprefix("gate:")], gate_ids)
            elif check not in COMMAND_CHECKS and not (ROOT / check).is_file():
                raise ScaffoldError(f"{BEHAVIORS}: {rule['id']} names a check that does not exist: {check}")


def _check_bad_behavior(bad, apple_rules, pages):
    """The list may call something caught only while the file and the rule it names are there."""
    rules = {rule["id"]: rule for rule in apple_rules["rules"]}
    ids = [entry["id"] for entry in bad["met"]]
    if len(ids) != len(set(ids)):
        raise ScaffoldError(f"{BAD}: an id repeats")
    for entry in bad["met"]:
        for where in ("app", "web"):
            side = entry.get(where)
            if side is None:
                continue
            if side["how"] == "person":
                if not side["note"]:
                    raise ScaffoldError(f"{BAD}: {entry['id']} leaves {where} to a person and does not say why")
                continue
            if not side.get("by"):
                raise ScaffoldError(f"{BAD}: {entry['id']} says {where} is {side['how']} and names no file")
            # The website's files and checks are in web-workshop, whose own tests hold them.
            if where == "app":
                _known(BAD, "file", [path for path in side["by"] if not (ROOT / path).is_file()], ())
                _known(BAD, "rule", side.get("rules", []), {*rules, *readiness.SOURCE_RULES})
    found = bad["apple"]
    _known(BAD, "rule", found["built"] + [item["rule"] for item in found["already"]], rules)
    for item in found["already"]:
        if item["sentence"] not in rules[item["rule"]]["apple"]:
            raise ScaffoldError(f"{BAD}: {item['rule']} does not quote the sentence listed beside it")
    _known(BAD, "Human Interface Guidelines page", [item["page"] for item in found["already"] + found["waiting"]], pages)


def check_chart(chart):
    """Hold the statechart to the rules its schema cannot say. A chart that breaks one would compile
    into a model with a phase nobody can reach or leave."""
    seen = set()
    for region in chart["regions"]:
        where = f"{CHART}: region {region['id']}"
        states = [state["id"] for state in region["states"]]
        events = [event["id"] for event in region["events"]]
        moves = region["transitions"]
        if region["id"] in seen or len(set(states)) != len(states) or len(set(events)) != len(events):
            raise ScaffoldError(f"{where}: an id repeats")
        seen.add(region["id"])
        _known(where, "reserved word", sorted(RESERVED.intersection(states + events)), ())
        _known(where, "state", [region["initial"]] + [name for move in moves for name in (move["from"], move["to"])], states)
        _known(where, "event", [move["on"] for move in moves], events)
        pairs = [(move["from"], move["on"]) for move in moves]
        twice = sorted({pair for pair in pairs if pairs.count(pair) > 1})
        if twice:
            raise ScaffoldError(f"{where}: {twice[0][0]} has two answers to {twice[0][1]}")
        reached = {region["initial"]}
        while True:
            more = {move["to"] for move in moves if move["from"] in reached} - reached
            if not more:
                break
            reached |= more
        for problem, names in (
            ("no event reaches", [name for name in states if name not in reached]),
            ("no event leaves", [name for name in states if name not in {move["from"] for move in moves}]),
            ("no state answers", [name for name in events if name not in {move["on"] for move in moves}]),
        ):
            if names:
                raise ScaffoldError(f"{where}: {problem} {names[0]}")


def _materials(identities):
    """The named recipes, each a list of layers a product could write itself, and every identity naming one."""
    recipes = checked(MATERIALS, "materials")
    shape = read("config/schema/product.schema.json")["properties"]["material"]
    for name, recipe in recipes.items():
        layers = recipe["layers"]
        if found := schema.problems(layers, shape, name) or materials.problems(layers, name):
            raise ScaffoldError(f"{MATERIALS}: " + "; ".join(found))
    for name, identity in identities.items():
        _known(HOMES["identities"][1].format(id=name), "material", [identity["material"]], {*recipes, materials.NONE})
    return recipes


@lru_cache(maxsize=1)
def load():
    """Return the whole catalog. Raises ScaffoldError on the first file that breaks a rule."""
    index = read("config/catalog.json")
    capabilities = checked("config/capabilities/capabilities.json", "capabilities")
    data = checked("config/capabilities/data-types.json", "data-types")
    privacy_rules = read("config/capabilities/privacy-rules.json")
    for group in ("purpose_strings", "required_reason_apis"):
        for rule in privacy_rules[group]["rules"]:
            _compiles("config/capabilities/privacy-rules.json", rule["pattern"])
    layout_rules = read("config/capabilities/layout-rules.json")
    for rule in layout_rules["rules"]:
        _compiles("config/capabilities/layout-rules.json", rule["pattern"])
    copy_rules = read(COPY_RULES)
    check_copy(copy_rules)
    apple_rules = checked(APPLE_RULES, "apple-rules")
    deprecations = checked(DEPRECATIONS, "apple-deprecations")
    _check_apple(apple_rules, deprecations)
    sensors = checked("config/capabilities/sensors.json", "sensors")
    catalog = SimpleNamespace(
        schema_version=index["schema_version"],
        starters=index["starters"],
        capabilities={item["id"]: item for item in capabilities["capabilities"]},
        data_types={item["id"]: item for item in data["types"]},
        purposes={item["id"]: item for item in data["purposes"]},
        privacy_rules=privacy_rules,
        layout_rules=layout_rules,
        copy_rules=copy_rules,
        apple_rules=apple_rules,
        deprecations=deprecations,
        sensors={item["id"]: item for item in sensors["sensors"]},
    )
    for capability in catalog.capabilities.values():
        _compiles("config/capabilities/capabilities.json", capability["detect"])
    for group, (schema_name, home) in HOMES.items():
        contracts = {}
        for name in index[group]:
            relative = home.format(id=name)
            contract = checked(relative, schema_name)
            if contract["id"] != name:
                raise ScaffoldError(f"{relative}: id must be {name}")
            contracts[name] = contract
        setattr(catalog, group, contracts)
    catalog.materials = _materials(catalog.identities)

    gate_ids = {gate["id"] for gate in read(BASE_GATES.relative_to(ROOT).as_posix())["gates"]}
    for name, platform in catalog.platforms.items():
        for gate in platform["gates"]:
            if gate["id"] in gate_ids:
                raise ScaffoldError(f"{HOMES['platforms'][1].format(id=name)}: gate id is already used: {gate['id']}")
            gate_ids.add(gate["id"])
    catalog.statechart = checked(CHART, "statechart")
    check_chart(catalog.statechart)
    catalog.design = checked(DESIGN, "apple-design")
    _check_design(catalog.design, gate_ids)
    catalog.behaviors = checked(BEHAVIORS, "app-behaviors")
    _check_behaviors(catalog.behaviors, gate_ids)
    catalog.hig = checked(HIG, "hig-coverage")
    pages = {page["slug"] for page in catalog.hig["pages"]}
    for rule in apple_rules["rules"]:
        marker = "human-interface-guidelines/"
        if marker in rule["source"]["url"] and rule["source"]["url"].split(marker)[1].split("#")[0] not in pages:
            raise ScaffoldError(f"{APPLE_RULES}: {rule['id']} quotes a Human Interface Guidelines page that {HIG} does not list")
    catalog.bad = checked(BAD, "bad-behavior")
    _check_bad_behavior(catalog.bad, apple_rules, pages)
    if len(catalog.sensors) != len(sensors["sensors"]):
        raise ScaffoldError("config/capabilities/sensors.json: a sensor id repeats")
    for sensor in catalog.sensors.values():
        _known("config/capabilities/sensors.json", "platform", sensor["platforms"], catalog.platforms)
        if bool(sensor["usage_key"]) != bool(sensor["source"]):
            raise ScaffoldError(f"config/capabilities/sensors.json: {sensor['id']} names a usage key and its source page, or neither")
    for name, module in catalog.modules.items():
        relative = HOMES["modules"][1].format(id=name)
        _known(relative, "platform", module["hosts"], catalog.platforms)
        _known(relative, "module", module["requires"] + module["conflicts"], catalog.modules)
        if name in module["requires"] + module["conflicts"]:
            raise ScaffoldError(f"{relative}: a module cannot require or conflict with itself")
        options = module["options"]
        if options and [option["default"] for option in options].count(True) != 1:
            raise ScaffoldError(f"{relative}: exactly one option must be the default")
        if len({option["id"] for option in options}) != len(options):
            raise ScaffoldError(f"{relative}: an option id repeats")
        for holder in [module] + options:
            _known(relative, "capability", [item["id"] for item in holder["capabilities"]], catalog.capabilities)
            for item in holder["capabilities"]:
                if item["required"] == bool(item["when"]):
                    raise ScaffoldError(f"{relative}: capability {item['id']} is required, or it says when; not both")
        for option in options:
            _check_data(relative, option["data"], catalog)
        for item in module["info_plist"]:
            _compiles(relative, item["detect"])
            if item["required"] == bool(item["when"]):
                raise ScaffoldError(f"{relative}: {item['key']} is required, or it says when; not both")
        for gate in module["gates"]:
            if gate["id"] in gate_ids:
                raise ScaffoldError(f"{relative}: gate id is already used: {gate['id']}")
            gate_ids.add(gate["id"])
    for name in catalog.modules:
        for other in catalog.modules[name]["conflicts"]:
            if other in catalog.modules[name]["requires"]:
                raise ScaffoldError(f"modules/{name}/contract.json: requires and conflicts both name {other}")
    _no_cycle(catalog.modules)
    for name, preset in catalog.presets.items():
        relative = HOMES["presets"][1].format(id=name)
        _known(relative, "identity", [preset["identity"]], catalog.identities)
        _known(relative, "platform", preset["platforms"], catalog.platforms)
        _known(relative, "module", preset["modules"], catalog.modules)
    for name, starter in catalog.starters.items():
        if not (ROOT / "templates" / "starters" / name).is_dir():
            raise ScaffoldError(f"config/catalog.json: starter has no folder: {name}")
        _known("config/catalog.json", "platform", starter["platforms_any"], catalog.platforms)
    return catalog


def _no_cycle(modules):
    def visit(name, trail):
        if name in trail:
            raise ScaffoldError("Module requirements form a loop: " + " -> ".join(trail + [name]))
        for needed in modules[name]["requires"]:
            visit(needed, trail + [name])
    for name in modules:
        visit(name, [])
