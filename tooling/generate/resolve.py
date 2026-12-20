"""Resolve a product spec against the contracts into one plan.

The plan is the single answer to "what does this selection need": targets, capabilities,
entitlements, Info.plist keys, privacy answers, public pages, gates, decisions, and tests.
The generator writes it to `resources/plan.json`. The generated app's `tools/readiness.py`
checks the app against it, and web-workshop builds the site's facts from it.
The same spec and template version give the same plan, byte for byte.
"""

from pathlib import Path

import design
import theme
from validate import product

ROOT = Path(__file__).resolve().parents[2]
PLAN_VERSION = 1
RULES_VERSION = 3
SPEC_SOURCE = "product.json"
# What every sensor owes, whichever one it is.
SENSOR_TESTS = (
    "Switch off: no reading and no permission prompt",
    "Permission denied, and permission removed later in Settings",
    "A device without the sensor",
)


def _option(module, spec):
    """The chosen option of a module, its default when the spec is silent, or None."""
    chosen = spec.get("options", {}).get(module["id"])
    for option in module["options"]:
        if option["id"] == chosen or (chosen is None and option["default"]):
            return option
    return None


# The resolved look a site draws with, so web-workshop reads it from the plan and never repeats theme.py's rules.
LOOK = ("spacing", "radius", "type_scale", "button", "motion", "layout", "rows")
# The home page a site gets when product.json names none: a feed reads like a journal, a canvas like a studio.
SITE_HOMES = {"feed": "notes", "canvas": "studio"}


def resolve(spec, catalog):
    identity = theme.identity_of(spec, catalog)
    look = theme.resolve(spec)
    name = spec["product"]["name"].strip()
    slug = spec["product"]["slug"]
    capabilities, plist, collected, third_parties = {}, {}, {}, {}
    modules, sensors, gates, decisions, tests, legal = [], [], [], [], [], {}
    targets, frameworks = {"app"}, set()

    def need_capability(item, module_id):
        entry = capabilities.setdefault(item["id"], {"required": False, "when": [], "modules": []})
        entry["required"] = entry["required"] or item["required"]
        if item["when"] and item["when"] not in entry["when"]:
            entry["when"].append(item["when"])
        if module_id not in entry["modules"]:
            entry["modules"].append(module_id)

    def need_key(key, value, required, when, module_id):
        entry = plist.setdefault(key, {"value": value, "required": False, "when": [], "modules": [], "sensors": []})
        entry["required"] = entry["required"] or required
        if when and when not in entry["when"]:
            entry["when"].append(when)
        if module_id not in entry["modules"]:
            entry["modules"].append(module_id)

    def read_sensor(sensor, purpose):
        """A sensor the product turned on. Two sensors behind one permission share its key and both reasons."""
        sensors.append({"id": sensor["id"], "name": sensor["name"], "symbol": sensor["symbol"], "reads": sensor["reads"],
                        "purpose": purpose, "usage_key": sensor["usage_key"], "framework": sensor["framework"]})
        frameworks.add(sensor["framework"])
        if sensor["usage_key"]:
            entry = plist.setdefault(sensor["usage_key"], {"value": "", "required": True, "when": [], "modules": [], "sensors": []})
            entry["value"] = " ".join(filter(None, [entry["value"], purpose]))
            entry["required"] = True
            entry["sensors"].append(sensor["id"])
        gates.append({"id": f"sensor-{sensor['id']}", "sensor": sensor["id"], "question":
                      f"{sensor['name']}: does it stay off until the person turns it on, and does the app still work "
                      "when it is off, denied, or missing from the device?"})
        decisions.append({"sensor": sensor["id"], "text":
                          "Whether a reading leaves the device. If it does, add its data type under data in product.json."})
        tests.extend({"sensor": sensor["id"], "scenario": text} for text in SENSOR_TESTS)

    def collect(use, source, in_app_manifest, device_only=False):
        entry = collected.setdefault(use["type"], {
            "purposes": set(), "linked": False, "tracking": False, "declared_by": [],
            "in_app_manifest": False, "notes": [], "device_only": True})
        entry["device_only"] = entry["device_only"] and device_only
        entry["purposes"].update(use["purposes"])
        entry["linked"] = entry["linked"] or use["linked"]
        entry["tracking"] = entry["tracking"] or use["tracking"]
        entry["declared_by"].append(source)
        entry["in_app_manifest"] = entry["in_app_manifest"] or in_app_manifest
        if use.get("note"):
            entry["notes"].append(use["note"])

    for module_id in sorted(spec["modules"]):
        module = catalog.modules[module_id]
        option = _option(module, spec)
        modules.append({
            "id": module_id, "summary": module["summary"],
            "option": option and option["id"], "option_name": option and option["name"],
            "third_party": option and option["third_party"],
        })
        targets.update(module["targets"])
        frameworks.update(module["frameworks"])
        for item in module["capabilities"] + (option["capabilities"] if option else []):
            need_capability(item, module_id)
        for item in module["info_plist"]:
            need_key(item["key"], item["value"], item["required"], item["when"], module_id)
        if option:
            for use in option["data"]:
                collect(use, f"{module_id} ({option['id']})", option["third_party"] is None)
            if option["third_party"]:
                party = third_parties.setdefault(option["third_party"]["name"], {"url": option["third_party"]["url"], "modules": []})
                party["modules"].append(module_id)
        for page in module["legal_pages"]:
            legal.setdefault(page["page"], []).append(page["when"])
        gates.extend({"id": gate["id"], "question": gate["question"], "module": module_id} for gate in module["gates"])
        decisions.extend({"module": module_id, "text": text} for text in module["decisions"])
        tests.extend({"module": module_id, "scenario": text} for text in module["tests"])
    for question in spec.get("first_run", []):
        if question["kind"] == "age":
            need_capability({"id": "declared-age-range", "required": True, "when": ""}, "first-run")
            frameworks.add("DeclaredAgeRange")
        if question["kind"] == "birth-date":
            sends_to = question.get("sends_to", "").strip()
            stays = ("Kept on the device. Apple's App privacy details page (read 2026-12-14) says data processed only on "
                     "the device is not collected and need not be disclosed in App Store Connect. It is listed here "
                     "because the app stores it.")
            collect({"type": "other-data-types", "purposes": ["app-functionality"],
                     "linked": question.get("linked", False), "tracking": False,
                     "note": f"Date of birth, asked by the first run. Why: {question['why'].strip()} "
                             + (f"Sent to: {sends_to}" if sends_to else stays)},
                    f"first-run ({question['id']})", True, device_only=not sends_to)
    for platform_id in spec["platforms"]:
        gates.extend({"id": gate["id"], "question": gate["question"], "platform": platform_id}
                     for gate in catalog.platforms[platform_id]["gates"])
    for sensor_id in catalog.sensors:  # the catalog's order, so related sensors stay together
        if sensor_id in spec.get("sensors", {}):
            read_sensor(catalog.sensors[sensor_id], spec["sensors"][sensor_id].strip())
    for use in spec.get("data", []):
        collect(use, SPEC_SOURCE, True)

    resolved_capabilities = []
    for capability_id in sorted(capabilities):
        entry, known = capabilities[capability_id], catalog.capabilities[capability_id]
        resolved_capabilities.append({
            "id": capability_id, "name": known["name"], "required": entry["required"],
            "when": [] if entry["required"] else entry["when"],
            "entitlements": known["entitlements"], "info_plist": known["info_plist"],
            "modules": entry["modules"], "source": known["source"],
        })
        for key in known["info_plist"]:
            for module_id in entry["modules"]:
                need_key(key, "", entry["required"], "" if entry["required"] else " ".join(entry["when"]), module_id)

    purpose_order = list(catalog.purposes)
    type_order = list(catalog.data_types)
    return {
        "plan_version": PLAN_VERSION,
        "template_version": (ROOT / "TEMPLATE_VERSION").read_text(encoding="utf-8").strip(),
        "product_digest": product.digest(spec),
        "product": {
            "name": name, "slug": slug,
            "one_line": spec["product"].get("one_line", ""),
            "status": spec["product"].get("status", "in-development"),
            "publisher": spec["product"].get("publisher", ""),
            "bundle_id": spec["product"].get("bundle_id", f"com.example.{slug}"),
        },
        "identity": {"id": spec["identity"], "name": identity["name"],
                     "settings_entry": identity["settings_entry"]},
        "type": design.type_of(spec, identity["type_design"]),
        "platforms": [{"id": item, "name": catalog.platforms[item]["name"]} for item in spec["platforms"]],
        "modules": modules,
        "sensors": sensors,
        "targets": ["app"] + sorted(targets - {"app"}),
        "frameworks": sorted(frameworks),
        "capabilities": resolved_capabilities,
        "entitlements": sorted({key for item in resolved_capabilities if item["required"] for key in item["entitlements"]}),
        "info_plist": [
            {"key": key, "value": plist[key]["value"], "required": plist[key]["required"],
             "when": [] if plist[key]["required"] else plist[key]["when"], "modules": plist[key]["modules"],
             "sensors": plist[key]["sensors"]}
            for key in sorted(plist)
        ],
        "privacy": {
            "collected": [
                {"type": item, "label": catalog.data_types[item]["label"], "category": catalog.data_types[item]["category"],
                 "manifest_key": catalog.data_types[item]["manifest_key"],
                 "purposes": [{"id": purpose, "label": catalog.purposes[purpose]["label"],
                               "manifest_key": catalog.purposes[purpose]["manifest_key"]}
                              for purpose in purpose_order if purpose in collected[item]["purposes"]],
                 "linked": collected[item]["linked"], "tracking": collected[item]["tracking"],
                 "declared_by": collected[item]["declared_by"], "in_app_manifest": collected[item]["in_app_manifest"],
                 "notes": collected[item]["notes"],
                 **({"device_only": True} if collected[item]["device_only"] else {})}
                for item in type_order if item in collected
            ],
            "third_parties": [{"name": party, "url": third_parties[party]["url"], "modules": third_parties[party]["modules"]}
                              for party in sorted(third_parties)],
            "tracking": any(item["tracking"] for item in collected.values()),
        },
        "legal_pages": [{"page": "privacy", "required": True, "when": []}, {"page": "support", "required": True, "when": []}]
                       + [{"page": page, "required": False, "when": legal[page]} for page in sorted(legal)],
        "links": spec.get("links", {}),
        "contact": spec.get("contact", {}),
        "tokens": design.tokens_of(spec),
        "look": {key: look[key] for key in LOOK},
        "site": {"world": spec.get("site", {}).get("world", False),
                 "home": spec.get("site", {}).get("home", SITE_HOMES.get(look["layout"], "page"))},
        "gates": gates,
        "decisions": decisions,
        "tests": tests,
    }


def rules(catalog):
    """What `tools/readiness.py` checks app code against. The same for every selection."""
    owners = {}
    for module_id, module in catalog.modules.items():
        for holder in [module] + module["options"]:
            for item in holder["capabilities"]:
                owners.setdefault(item["id"], set()).add(module_id)
    return {
        "rules_version": RULES_VERSION,
        "purpose_strings": catalog.privacy_rules["purpose_strings"]["rules"],
        "required_reason_apis": catalog.privacy_rules["required_reason_apis"]["rules"],
        "layout": catalog.layout_rules["rules"],
        "copy": catalog.copy_rules["rules"],
        "apple": catalog.apple_rules["rules"],
        "deprecations": {"xcode": catalog.deprecations["xcode"], "rules": catalog.deprecations["rules"]},
        "capabilities": [
            {"id": item["id"], "name": item["name"], "detect": item["detect"],
             "entitlements": item["entitlements"], "modules": sorted(owners.get(item["id"], ()))}
            for item in catalog.capabilities.values() if item["detect"]
        ],
        "info_plist": [
            {"key": item["key"], "detect": item["detect"], "module": module_id}
            for module_id, module in catalog.modules.items() for item in module["info_plist"] if item["detect"]
        ],
    }


def _owner(item):
    """The module, platform, or sensor a gate, decision, or test came from."""
    return item.get("module") or item.get("platform") or f"{item['sensor']} sensor"


def _needed(item):
    return "Yes" if item["required"] else "When: " + " ".join(item["when"])


def _table(header, rows):
    if not rows:
        return ["None.", ""]
    return ["| " + " | ".join(header) + " |", "| " + " | ".join("---" for _ in header) + " |",
            *("| " + " | ".join(row) + " |" for row in rows), ""]


def privacy_rows(plan):
    """Rows for `docs/privacy/PLAN.md`: one per collected data type, ready for the builder to finish."""
    rows = []
    for item in plan["privacy"]["collected"]:
        recipients = [party["name"] for party in plan["privacy"]["third_parties"]
                      if any(source.startswith(f"{module} (") for module in party["modules"] for source in item["declared_by"])]
        rows.append("| " + " | ".join((
            item["label"], ", ".join(purpose["label"] for purpose in item["purposes"]),
            ", ".join(recipients), "",
            f"`{item['manifest_key']}`; {'linked' if item['linked'] else 'not linked'}; {'tracking' if item['tracking'] else 'no tracking'}",
        )) + " |")
    return "\n".join(rows) or "| Pending | | | | |"


def render(plan):
    """The plan as a page a person can read. `resources/plan.json` holds the same facts as data."""
    lines = [
        f"# Resolved plan: {plan['product']['name']}", "",
        "What this selection needs, resolved from `product.json` and the module contracts. Do not edit this file. "
        "Change `product.json`, then run the factory's `make update`. The same facts are in `resources/plan.json`. "
        "`make check` compares app code with them.", "",
        "A row marked Yes is needed as soon as the module is built. A row marked When is needed only in that case. "
        "A plan does not prove the app does any of this; the gates in `docs/quality/gates.json` do.", "",
        "## Targets", "",
        *(f"- {target}" for target in plan["targets"]), "",
        "## Modules", "",
        *_table(("Module", "Option", "Third party"),
                [(item["id"], item["option_name"] or "", (item["third_party"] or {}).get("name", "")) for item in plan["modules"]]),
        "## Sensors", "",
        "A sensor not listed here is off: the app has no code, no Info.plist key, and no permission prompt for it. "
        "A listed sensor still starts off for each person.", "",
        *_table(("Sensor", "Reads", "Why this product reads it", "Permission key"),
                [(item["name"], item["reads"], item["purpose"], f"`{item['usage_key']}`" if item["usage_key"] else "none")
                 for item in plan["sensors"]]),
        "## Capabilities", "",
        *_table(("Capability", "Needed", "Entitlements", "For"),
                [(item["name"], _needed(item), ", ".join(f"`{key}`" for key in item["entitlements"]) or "none",
                  ", ".join(item["modules"])) for item in plan["capabilities"]]),
        "## Info.plist keys", "",
        *_table(("Key", "Value", "Needed", "For"),
                [(f"`{item['key']}`", item["value"] or "set per app", _needed(item), ", ".join(item["modules"] + item["sensors"]))
                 for item in plan["info_plist"]]),
        "## Privacy", "",
        "Data the app collects, as the selection declares it. The App Store privacy answers, the privacy manifest, "
        "and the site's privacy page must all say this. Add a type under `data` in `product.json` when the app collects more.", "",
        *_table(("Data", "Purposes", "Linked", "Tracking", "Declared by", "In the app's privacy manifest"),
                [(item["label"], ", ".join(purpose["label"] for purpose in item["purposes"]),
                  "Yes" if item["linked"] else "No", "Yes" if item["tracking"] else "No",
                  ", ".join(item["declared_by"]), "Yes" if item["in_app_manifest"] else "No, the SDK's own manifest covers it")
                 for item in plan["privacy"]["collected"]]),
        *(f"- Note on {item['label']}: {note}" for item in plan["privacy"]["collected"] for note in item["notes"]),
        *([""] if any(item["notes"] for item in plan["privacy"]["collected"]) else []),
        "Third parties that receive data: "
        + (", ".join(f"{party['name']} ({', '.join(party['modules'])})" for party in plan["privacy"]["third_parties"]) or "none") + ".", "",
        "## Public pages", "",
        *_table(("Page", "Needed"), [(item["page"], _needed(item)) for item in plan["legal_pages"]]),
    ]
    for title, key, field in (("Decisions to record before building", "decisions", "text"),
                              ("Tests each module and sensor owes", "tests", "scenario")):
        lines += [f"## {title}", ""]
        if not plan[key]:
            lines += ["None.", ""]
        for owner in dict.fromkeys(_owner(item) for item in plan[key]):
            lines += [f"### {owner}", "", *(f"- {item[field]}" for item in plan[key] if _owner(item) == owner), ""]
    lines += ["## Gates the selection adds", "",
              *_table(("Gate", "Question", "From"),
                      [(f"`{gate['id']}`", gate["question"], _owner(gate)) for gate in plan["gates"]])]
    return "\n".join(lines).rstrip() + "\n"
