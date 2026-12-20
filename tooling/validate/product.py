"""Read, migrate, and check a product spec (`product.json`).

The schema in `config/schema/product.schema.json` holds the shape. This file holds the rules
a schema cannot say: a module or a sensor needs a platform that hosts it, an option must belong
to a selected module, a declared data type must be one Apple names, a chosen design must
quote or reference the philosophy, and a rule turned off must be one that can be, with a reason.
"""

import difflib
import hashlib
import json
import re

import canonical_json
import design
import materials
import readiness
import theme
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
    _first_run(spec)
    _material(spec, catalog)
    _identity(spec, catalog)
    theme.resolve(spec)
    written = spec.get("tokens", {})
    if ("light" in written) != ("dark" in written):
        raise ScaffoldError("tokens needs both light and dark palettes when either is supplied")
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


# Keys that only one kind of question takes.
KIND_KEYS = (("choices", "choice", "a choice"), ("age_gates", "age", "an age"), ("why", "birth-date", "a birth-date"),
             ("sends_to", "birth-date", "a birth-date"), ("linked", "birth-date", "a birth-date"))
# A date or text question that asks a birth date would store it with no reason and no privacy answer.
# The wordings it catches are a floor, not every way to ask.
ASKS_A_BIRTH_DATE = re.compile(
    r"date of birth|\bbirth ?date\b|\b(were|was) (you|they|your \w+) born\b|\b(your|their|child's|friend's) birth ?day\b",
    re.IGNORECASE)


def _material(spec, catalog):
    """Check the inputs of material layers the starter draws, and that a named recipe exists."""
    chosen = spec.get("tokens", {}).get("material", spec.get("material", materials.NONE))
    if isinstance(chosen, list):
        if found := materials.problems(chosen, "material"):
            raise ScaffoldError("; ".join(found))
    elif chosen != materials.NONE and chosen not in catalog.materials:
        raise ScaffoldError(f"material {chosen!r} is not a recipe. Use one of: {', '.join([*sorted(catalog.materials), materials.NONE])}, "
                            "or a list of layers")


def _identity(spec, catalog):
    """Any identity name is allowed, and one a letter or two from a built-in one is taken for a typo."""
    name = spec["identity"]
    close = difflib.get_close_matches(name, list(catalog.identities), n=1, cutoff=0.85)
    if name not in catalog.identities and close:
        raise ScaffoldError(f"identity {name!r} is close to {close[0]!r}. Use that name for its defaults, "
                            "or a name of your own that is not a near miss")



def _first_run(spec):
    """Hold the first-run questions to what a person and Apple need: the keys each kind takes, age
    ranges Apple accepts, and a reason for a date of birth."""
    questions = spec.get("first_run", [])
    if "first-run" in spec["modules"] and not questions:
        raise ScaffoldError("first-run needs at least one question under first_run")
    if questions and "first-run" not in spec["modules"]:
        raise ScaffoldError("first_run has questions, so add first-run to modules")
    seen = set()
    for question in questions:
        name, kind = question["id"], question["kind"]
        if name in seen:
            raise ScaffoldError(f"first_run names {name} twice")
        seen.add(name)
        for key, owner, article in KIND_KEYS:
            if key in question and kind != owner:
                raise ScaffoldError(f"first_run {name}: {key} belongs to {article} question")
        if kind == "choice":
            choices = [choice["id"] for choice in question.get("choices", [])]
            if not choices:
                raise ScaffoldError(f"first_run {name}: a choice question needs choices")
            if len(set(choices)) != len(choices):
                raise ScaffoldError(f"first_run {name}: a choice id repeats")
        if kind == "age":
            _age_gates(name, question.get("age_gates", []))
        if kind == "birth-date":
            if not question.get("why", "").strip():
                raise ScaffoldError(f"first_run {name}: a birth-date question needs why, the reason the service needs "
                                    "the date. If a range is enough, use the age kind, which collects no date of birth")
            if "sends_to" in question and "linked" not in question:
                raise ScaffoldError(f"first_run {name}: sends_to needs linked, true when the date is tied to an account or identity")
            if "linked" in question and "sends_to" not in question:
                raise ScaffoldError(f"first_run {name}: linked needs sends_to, where the date goes")
        if kind in ("date", "text") and ASKS_A_BIRTH_DATE.search(f"{question['title']} {question.get('help', '')}"):
            raise ScaffoldError(f"first_run {name} asks for a birth date: use the birth-date kind and say why, or the age kind")


def _age_gates(name, gates):
    """Apple takes up to three gates, and each range must span at least two years
    (Requesting people share their age range with your app, read 2026-12-14)."""
    if not gates:
        raise ScaffoldError(f"first_run {name}: an age question needs age_gates, such as [13, 16]")
    if len(gates) > 3:
        raise ScaffoldError(f"first_run {name}: age_gates takes at most 3 ages")
    if not all(2 <= age <= 120 for age in gates):
        raise ScaffoldError(f"first_run {name}: age_gates are ages between 2 and 120")
    if any(later - earlier < 2 for earlier, later in zip(gates, gates[1:])):
        raise ScaffoldError(f"first_run {name}: age_gates rise, at least two years apart")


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
