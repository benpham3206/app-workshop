"""Read, migrate, and check a product spec (`product.json`).

The schema in `config/schema/product.schema.json` holds the shape. This file holds the rules
a schema cannot say: a module or a sensor needs a platform that hosts it, an option must belong
to a selected module, a declared data type must be one Apple names, a chosen design must
quote or reference the philosophy, and a rule turned off must be one that can be, with a reason.
"""

import hashlib
import json

import canonical_json
import design
import readiness
from errors import ScaffoldError
from validate import contracts, schema

SCHEMA = "config/schema/product.schema.json"
CURRENT = 2


def migrate(spec):
    """Return a current spec from any version this factory has written. Same input, same output."""
    if isinstance(spec, dict) and type(spec.get("schema_version")) is int and spec["schema_version"] == 1:
        if set(spec) != {"schema_version", "project", "identity", "platforms", "modules"}:
            raise ScaffoldError("A version 1 selection must contain exactly: schema_version, project, identity, platforms, modules")
        return {"schema_version": CURRENT, "product": spec["project"], "identity": spec["identity"],
                "platforms": spec["platforms"], "modules": spec["modules"]}
    return spec


def validate(spec, catalog):
    """Return the migrated spec, or raise ScaffoldError that names what to fix."""
    spec = migrate(spec)
    if not isinstance(spec, dict) or type(spec.get("schema_version")) is not int or spec["schema_version"] != CURRENT:
        raise ScaffoldError("Unsupported schema_version")
    canonical(spec)  # Refuse values a plan cannot hash, including in open-ended design fields.
    found = schema.problems(spec, contracts.read(SCHEMA))
    if found:
        raise ScaffoldError("; ".join(found))
    platforms = set(spec["platforms"])
    modules = spec["modules"]
    for name in modules:
        module = catalog.modules[name]
        if not platforms.intersection(module["hosts"]):
            names = " or ".join(catalog.platforms[host]["name"] for host in module["hosts"])
            raise ScaffoldError(f"{name} needs {names}. {module.get('hosts_note', '')}".rstrip())
        missing = [needed for needed in module["requires"] if needed not in modules]
        if missing:
            raise ScaffoldError(f"{name} requires {', '.join(missing)}; add it to modules")
        clash = [other for other in module["conflicts"] if other in modules]
        if clash:
            raise ScaffoldError(f"{name} conflicts with {', '.join(clash)}; select one")
    for name, choice in spec.get("options", {}).items():
        if name not in modules:
            raise ScaffoldError(f"options names a module that is not selected: {name}")
        allowed = [option["id"] for option in catalog.modules[name]["options"]]
        if choice not in allowed:
            raise ScaffoldError(f"options.{name} must be one of: {', '.join(allowed) or 'this module has no options'}")
    # The name and each sensor's reason are written into Xcode build settings, and Xcode replaces
    # $(NAME) there with a build setting's value: "$(HOME)" would ship as the builder's home folder.
    written = {"product.name": spec["product"]["name"], **{f"sensors.{name}": reason for name, reason in spec.get("sensors", {}).items()}}
    for where, text in written.items():
        if "$(" in text or "${" in text:
            raise ScaffoldError(f"{where} contains $( or ${{, which Xcode reads as a build setting. Write it another way")
    site = spec.get("site", {})
    if site.get("home") == "place" and not site.get("world"):
        raise ScaffoldError("site.home is place, and a place is drawn by the world canvas; set site.world to true")
    for name in spec.get("sensors", {}):
        if name not in catalog.sensors:
            raise ScaffoldError(f"sensors names an unknown sensor: {name}. The ids are in config/capabilities/sensors.json")
        hosts = catalog.sensors[name]["platforms"]
        if not platforms.intersection(hosts):
            raise ScaffoldError(f"The {name} sensor needs {' or '.join(catalog.platforms[host]['name'] for host in hosts)} in platforms")
    if problems := readiness.checks_off(spec.get("checks_off", []), {rule["id"] for rule in catalog.apple_rules["rules"]})[1]:
        raise ScaffoldError(" ".join(problems))
    declared = spec.get("data", [])
    for use in declared:
        if use["type"] not in catalog.data_types:
            raise ScaffoldError(f"data names an unknown type: {use['type']}")
        unknown = [purpose for purpose in use["purposes"] if purpose not in catalog.purposes]
        if unknown:
            raise ScaffoldError(f"data {use['type']} names an unknown purpose: {', '.join(unknown)}")
    if len({use["type"] for use in declared}) != len(declared):
        raise ScaffoldError("data lists a type twice")
    if "philosophy" in spec and "design" not in spec:
        if found := design.philosophy_problems(spec["philosophy"]):
            raise ScaffoldError(" ".join(found))
    if "design" in spec:
        if "philosophy" not in spec:
            raise ScaffoldError("design was chosen from a philosophy, and product.json has none; add philosophy or remove design")
        found = design.direction_problems(spec["design"], spec["philosophy"], "design")
        if found:
            raise ScaffoldError("; ".join(found))
    return spec


def load(path, catalog):
    try:
        spec = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise ScaffoldError(f"Cannot read configuration: {exc}") from exc
    return validate(spec, catalog)


def canonical(spec):
    """The one byte form of a spec. web-workshop builds the same bytes to check a plan against a spec."""
    try:
        return canonical_json.canonical(spec)
    except ValueError as exc:
        raise ScaffoldError(str(exc)) from exc


def digest(spec):
    return hashlib.sha256(canonical(spec)).hexdigest()


def dump(spec):
    return json.dumps(spec, indent=2, ensure_ascii=False) + "\n"
