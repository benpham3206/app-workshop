"""Write the runnable starter app for the platforms a product selects.

A starter is a folder under templates/starters/. Its starter.json says which folders each
target compiles, which files belong to a module (and to which of its options), and where the sensor files live; a platform
contract says which target it builds in. This module copies what the selection needs, writes
the product's facts into it, and writes the Xcode project.
"""

import hashlib
import json
import plistlib
import shutil
from pathlib import Path

import design
import localization
import materials
import theme
from errors import ScaffoldError
from generate import packages, statechart, xcodeproj

ROOT = Path(__file__).resolve().parents[2]
STARTERS = ROOT / "templates" / "starters"
DEFINITION = "starter.json"
# The sample products of an app that sells something. The shared scheme runs the app against this file.
STOREKIT_FILE = "AppTests/Products.storekit"
# The pages an app links to, in the order it lists them: the key in the plan's links, the title, the symbol.
LINKS = (
    ("privacy", "Privacy Policy", "hand.raised"),
    ("support", "Support", "questionmark.circle"),
    ("terms", "Terms of Use", "doc.text"),
)


# What each string that only a product's own files hold is for, so its catalog row has a comment a translator
# can use: (file path prefix, call, label or None for any, comment).
STRING_COMMENTS = (
    ("Shared/Sensors/", "Sensor", "name",
     "Name of a sensor in the list of sensors, with a switch beside it. The product's own words, from product.json."),
    ("Shared/Sensors/", "LocalizedStringResource", None,
     "One line under a sensor's name that says why the app uses the sensor. The product's own words, from product.json."),
    ("Shared/Product.swift", "ProductLink", "title",
     "Name of a link in About or the Mac menu that opens one of the product's web pages."),
    ("App/FirstRunQuestions.swift", "FirstRunQuestion", "title",
     "A question the app asks the first time it opens. The product's own words, from product.json."),
    ("App/FirstRunQuestions.swift", "FirstRunQuestion", "help",
     "A sentence under a first-run question that says why the app asks. The product's own words, from product.json."),
    ("App/FirstRunQuestions.swift", "FirstRunChoice", "title",
     "One answer a person can pick for a first-run question. The product's own words, from product.json."),
)


def unbuilt(spec, starter, catalog):
    """The names of the selected platforms this starter has never been built for.

    The starter writes a build setting for every selected platform. It accepts only the platforms
    that `make verify-xcode` has built.
    """
    hosts = catalog.starters[starter]["platforms_any"]
    return [catalog.platforms[platform]["name"] for platform in spec["platforms"] if platform not in hosts]


def check(spec, starter, catalog):
    if starter is None:
        return
    if starter not in catalog.starters:
        raise ScaffoldError(f"Unknown starter: {starter}")
    names = unbuilt(spec, starter, catalog)
    if names:
        raise ScaffoldError(f"The {starter} starter has never been built for {' or '.join(names)}. Take it out of platforms, "
                            "or generate without --starter to get the planning files alone.")


def read_definition(starter):
    """The starter's own map: its targets, its module files, and the statechart regions it has code for."""
    return json.loads((STARTERS / starter / DEFINITION).read_text(encoding="utf-8"))


def _swift(text):
    """A Swift string literal's contents. JSON escaping matches Swift for quotes, backslashes, and controls."""
    return json.dumps(text, ensure_ascii=False)[1:-1]


# How an asset catalog names each appearance a color set can hold.
DARK = {"appearance": "luminosity", "value": "dark"}
HIGH_CONTRAST = {"appearance": "contrast", "value": "high"}
ACCENT_APPEARANCES = (("light", []), ("dark", [DARK]), ("light_contrast", [HIGH_CONTRAST]), ("dark_contrast", [DARK, HIGH_CONTRAST]))


def _accent(tokens):
    """An asset catalog color set for the product's accent: light, dark, and each with Increase Contrast on."""
    colors = []
    for name, appearances in ACCENT_APPEARANCES:
        value = design.appearances(tokens)[name]["accent"]
        entry = {"idiom": "universal", "color": {"color-space": "srgb", "components": {
            "red": f"0x{value[1:3]}", "green": f"0x{value[3:5]}", "blue": f"0x{value[5:7]}", "alpha": "1.000"}}}
        if appearances:
            entry["appearances"] = appearances
        colors.append(entry)
    return {"colors": colors, "info": {"author": "xcode", "version": 1}}


# The app's switches (crash reports, sensors, the reminder) remember what the person chose in
# UserDefaults, which the privacy manifest must give a reason for. CA92.1: the app reads and
# writes its own values.
SWITCH_STORAGE = """<array>
		<dict>
			<key>NSPrivacyAccessedAPIType</key>
			<string>NSPrivacyAccessedAPICategoryUserDefaults</string>
			<key>NSPrivacyAccessedAPITypeReasons</key>
			<array>
				<string>CA92.1</string>
			</array>
		</dict>
	</array>"""


# Written beside the project, outside the folders the targets compile, so it is never copied into the app.
ENTITLEMENTS = "App.entitlements"
# The widget extension's own: it takes the app group and nothing the app needs a team for, such as the age range.
EXTENSION_ENTITLEMENTS = "Extension.entitlements"
GROUP_ENTITLEMENT = "com.apple.security.application-groups"


def asks_age(plan):
    """Whether a first-run question asks an age, which brings Apple's framework and its entitlement."""
    return any(item["id"] == "declared-age-range" and item["required"] for item in plan["capabilities"])


def uses_group(plan):
    """Whether a selected module shares files between the app and its extension, which takes an app group."""
    return any(item["id"] == "app-groups" and item["required"] for item in plan["capabilities"])


def group(bundle_id):
    """The app group's id, which the app and each extension of it name. The same id is in `Product.appGroup`."""
    return f"group.{bundle_id}"


def charts(plan, definition, catalog):
    """The statechart regions this app has code for. A region named for a module needs that module, and one that
    belongs to a module under another name says which in `chart_modules`."""
    selected = {item["id"] for item in plan["modules"]}
    owners = definition.get("chart_modules", {})
    return {
        region: path
        for region, path in definition["charts"].items()
        if owners.get(region, region) not in catalog.modules or owners.get(region, region) in selected}


def _collected_data(plan):
    """The privacy manifest's collected data types that the starter's own code stores: the first run's."""
    entries = []
    for item in plan["privacy"]["collected"]:
        if not any(source.startswith("first-run ") for source in item["declared_by"]):
            continue
        purposes = "".join(f"\n\t\t\t\t<string>{purpose['manifest_key']}</string>" for purpose in item["purposes"])
        entries.append(
            f"\t\t<dict>\n\t\t\t<key>NSPrivacyCollectedDataType</key>\n\t\t\t<string>{item['manifest_key']}</string>\n"
            f"\t\t\t<key>NSPrivacyCollectedDataTypeLinked</key>\n\t\t\t<{str(item['linked']).lower()}/>\n"
            f"\t\t\t<key>NSPrivacyCollectedDataTypeTracking</key>\n\t\t\t<{str(item['tracking']).lower()}/>\n"
            f"\t\t\t<key>NSPrivacyCollectedDataTypePurposes</key>\n\t\t\t<array>{purposes}\n\t\t\t</array>\n\t\t</dict>")
    return "<array>\n" + "\n".join(entries) + "\n\t</array>" if entries else "<array/>"


def _question(question):
    """One first-run question as the Swift that FirstRunQuestions.swift lists."""
    def text(value):
        return f'"{_swift(value)}"'
    kind = {"date": ".date", "birth-date": ".birthDate", "text": ".text"}.get(question["kind"])
    if question["kind"] == "choice":
        choices = "".join(f"\n                FirstRunChoice(id: {text(item['id'])}, title: {text(item['title'])}),"
                          for item in question["choices"])
        kind = f".choice([{choices}\n            ])"
    if question["kind"] == "age":
        kind = f".age([{', '.join(str(age) for age in question['age_gates'])}])"
    optional = ", isOptional: true" if question.get("optional") else ""
    help_line = f"            help: {text(question['help'])},\n" if "help" in question else ""
    return (f"        FirstRunQuestion(\n            id: {text(question['id'])},\n"
            f"            title: {text(question['title'])},\n{help_line}"
            f"            kind: {kind}{optional}),")


# The system blue that Icon Composer starts a new icon with.
DEFAULT_ICON_FILL = "extended-srgb:0.00000,0.53333,1.00000,1.00000"


def _icon_fill(tokens):
    """The placeholder icon's background: the product's light accent, or the system blue."""
    if not tokens:
        return DEFAULT_ICON_FILL
    accent = tokens["light"]["accent"]
    red, green, blue = (int(accent[index:index + 2], 16) / 255 for index in (1, 3, 5))
    return f"extended-srgb:{red:.5f},{green:.5f},{blue:.5f},1.00000"


def _member(identifier):
    """A Swift member name for a catalog id: heart-rate becomes heartRate."""
    first, *rest = identifier.split("-")
    return first + "".join(part.capitalize() for part in rest)


def _brought(files, option):
    """The paths one module brings with its chosen option. A list belongs to every option, and a table
    names each option's paths, so an option that is not in the table brings none."""
    return files if isinstance(files, list) else files.get(option, [])


def _could_bring(files):
    """Every path the module could bring, whichever option is chosen."""
    return files if isinstance(files, list) else [path for option in files.values() for path in option]


def _condition(*parts):
    """MODULE_SYNC from ("sync",), and MODULE_SYNC_CLOUDKIT from ("sync", "cloudkit")."""
    return "_".join(("MODULE", *(part.upper().replace("-", "_") for part in parts)))


def conditions(plan, definition):
    """The Swift compilation conditions the selection turns on, so one file can serve every selection.

    A module sets its own, and a module with an option sets one more for the option it chose, so code that only one
    option brings can sit behind its own condition: MODULE_SYNC for the module and MODULE_SYNC_CLOUDKIT for the option.
    """
    chosen = [item for item in plan["modules"] if item["id"] in definition["module_files"]]
    return ([_condition(item["id"]) for item in chosen]
            + [_condition(item["id"], item["option"]) for item in chosen if item["option"]]
            + (["SENSORS"] if plan["sensors"] else []) + (["FIRST_RUN_AGE"] if asks_age(plan) else []))


def owned(definition, catalog):
    """Every Swift file a module owns in the starter, as (module, option, path). `option` is None for a file the module
    brings whatever option is chosen. The file waits for the condition `condition(module, option)` names.

    That is the module's own files, the age question's file for the first run, and the phase file of each
    statechart region the module owns. Every one is wrapped in its condition, so one that stays behind builds to nothing.

    A file that is not Swift, such as a haptic pattern, has no condition to sit behind, so it is not listed here. It still
    comes only with its module, because `_selected` reads `module_files` itself.
    """
    found = []
    for module, files in definition["module_files"].items():
        for option, paths in ({None: files} if isinstance(files, list) else files).items():
            found.extend((module, option, path) for path in paths if path.endswith(".swift"))
    if definition.get("age"):
        found.append(("first-run", None, definition["age"]))
    owners = definition.get("chart_modules", {})
    found.extend((owners.get(region, region), None, path) for region, path in definition.get("charts", {}).items()
                 if owners.get(region, region) in catalog.modules)
    return sorted(set(found), key=lambda item: (item[0], item[1] or "", item[2]))


def condition(module, option=None):
    """The Swift compilation condition a module's files wait for: MODULE_SYNC, or MODULE_SYNC_CLOUDKIT for an option's."""
    return _condition(module, *([option] if option else []))


def _selected(relative, plan, definition, catalog):
    """Whether a starter file belongs in this product: a module's file needs the module, a sensor's file the sensor."""
    path = relative.as_posix()
    if path == definition["age"]:
        return asks_age(plan)
    chosen_options = {item["id"]: item["option"] for item in plan["modules"]}
    for module, files in definition["module_files"].items():
        if path in _could_bring(files):
            return module in chosen_options and path in _brought(files, chosen_options[module])
    if relative.parent.as_posix() == definition["sensors"]:
        chosen = {item["id"] for item in plan["sensors"]}
        return relative.stem in chosen if relative.stem in catalog.sensors else bool(chosen)
    return True


def _acknowledgements(local_packages, platforms):
    """Put a package's license only in the app builds that can use it."""
    selected = {platform["id"] for platform in platforms}
    swift_os = {"ios": "iOS", "ipados": "iOS", "macos": "macOS", "watchos": "watchOS"}
    credits, limited = [], []
    for item in local_packages:
        credit = f'(name: "{_swift(item["name"])}", license: "{_swift(item["license_text"])}")'
        supported = selected.intersection(item["platforms"])
        if supported == selected:
            credits.append(credit)
        else:
            conditions = " || ".join(f"os({name})" for name in sorted({swift_os[p] for p in supported}))
            limited.extend((f"        #if {conditions}", f"        entries.append({credit})", "        #endif"))
    indent = "        " if limited else "    "
    entries = "[\n" + "".join(f"{indent}    {credit},\n" for credit in credits) + indent + "]" if credits else "[]"
    if not limited:
        return entries
    return ("{\n        var entries: [(name: String, license: String)] = " + entries
            + "\n" + "\n".join(limited) + "\n        return entries\n    }()")


def build(spec, plan, starter, output, catalog, write, write_json):
    """Write the starter into `output`. `write(source, destination, tokens)` renders one template."""
    source = STARTERS / starter
    definition = read_definition(starter)
    platforms = [catalog.platforms[item] for item in spec["platforms"]]
    name = "".join(part.capitalize() for part in plan["product"]["slug"].split("-"))
    accent = plan["tokens"] or None
    layers = materials.layers_of(spec, theme.identity_of(spec, catalog), catalog.materials)
    expression = theme.resolve(spec)
    local_packages = packages.selected(source, spec, expression, platforms, starter)
    project = xcodeproj.plan(name, plan["product"]["name"], plan["product"]["bundle_id"], platforms, definition, accent,
                             modules=spec["modules"], info_plist=plan["info_plist"],
                             conditions=conditions(plan, definition),
                             entitlements=ENTITLEMENTS if asks_age(plan) or uses_group(plan) else "",
                             extension_entitlements=EXTENSION_ENTITLEMENTS if uses_group(plan) else "",
                             packages=local_packages)

    schemes = {target: name + definition["targets"][target]["suffix"]
               for target in ("app", "watch") if any(p["build"]["target"] == target for p in platforms)}
    links = [f'        ProductLink(title: "{title}", symbol: "{symbol}", address: "{_swift(plan["links"][key])}"),'
             for key, title, symbol in LINKS if plan["links"].get(key)]
    tokens = {
        "SWIFT_NAME": _swift(plan["product"]["name"]),
        "TARGET_NAME": name,
        "BUNDLE_ID": plan["product"]["bundle_id"],
        "PRODUCT_LINKS": "[\n" + "\n".join(links) + "\n    ]" if links else "[]",
        "SENSOR_LIST": ", ".join("." + _member(item["id"]) for item in plan["sensors"]),
        # Every app keeps settings in UserDefaults: the crash-report switch at least.
        "ACCESSED_APIS": SWITCH_STORAGE,
        "COLLECTED_DATA": _collected_data(plan),
        "MAC_UNSIGNED": "CODE_SIGN_ENTITLEMENTS=" if asks_age(plan) or uses_group(plan) else "",
        "FIRST_RUN_QUESTIONS": "\n".join(_question(question) for question in spec.get("first_run", [])),
        "FONT_DESIGN": plan["type"]["design"],
        "SETTINGS_ENTRY": plan["identity"]["settings_entry"],
        "THEME_SPACING": str(expression["spacing"]),
        "THEME_GAP_FACTOR": str(expression["spacing"] / 12 if "spacing" in spec.get("tokens", {}) else 1),
        "THEME_RADIUS": str(expression["radius"]),
        "THEME_SCALE": str(expression["type_scale"] / 100),
        "THEME_FACE": _swift(expression["face"]),
        "THEME_BUTTON": expression["button"],
        "THEME_MOTION": expression["motion"],
        "THEME_LAYOUT": expression["layout"],
        "THEME_ROWS": expression["rows"],
        "THEME_LOADING": expression["loading"],
        "ACKNOWLEDGEMENTS": _acknowledgements(local_packages, platforms),
        "THEME_HAPTICS": expression["haptics"],
        "THEME_COLORS": theme.swift_colors(accent),
        "TRANSLUCENT_WINDOW": "true" if spec.get("translucent_window") else "false",
        "MATERIAL": materials.swift(layers),
        # nil leaves each platform its own width, which matters on Apple Watch, where the system face is SF Compact.
        "FONT_WIDTH": "nil" if plan["type"]["width"] == "standard" else "." + plan["type"]["width"],
        "ICON_FILL": _icon_fill(accent),
        "RUN_DEVICES": " ".join(p["build"]["run"] for p in platforms if p["build"]["run"]),
        "APP_SCHEME": schemes.get("app", ""),
        "APP_FILE": project["targets"][0].get("product", ""),
        "WATCH_SCHEME": schemes.get("watch", ""),
        "TEST_SCHEME": project["targets"][0]["name"],
        "TEST_HOST_NAME": project["targets"][0]["name"],
    }
    sensors = {item["id"]: {"SENSOR_NAME": _swift(item["name"]), "SENSOR_SYMBOL": item["symbol"],
                            "SENSOR_READS": item["reads"], "SENSOR_PURPOSE": _swift(item["purpose"])}
               for item in plan["sensors"]}

    used = {folder for target in project["targets"] for folder in target["folders"]}
    owned = {folder for target in definition["targets"].values() for folder in target["folders"]} | {definition["tests"]}
    for path in sorted(source.rglob("*")):
        relative = path.relative_to(source)
        skipped = (relative.parts[0] == "Packages" or relative.parts[0] in owned - used or relative.as_posix() in (DEFINITION, definition.get("catalog"))
                   # A plain app ships no shader, so it builds without Xcode's Metal Toolchain.
                   or (relative.as_posix() == definition["materials"] and not layers)
                   or not _selected(relative, plan, definition, catalog))
        if path.is_file() and not skipped:
            write(path, output / relative, {**tokens, **sensors.get(relative.stem, {})})
    if definition.get("catalog"):
        # The catalog holds a row for each string the selected files show, and no row for a module left out.
        template = localization.read_catalog(source / definition["catalog"])
        found = localization.folder_lookups(output)
        (output / definition["catalog"]).write_text(
            localization.dump_catalog(localization.assemble(template, found, STRING_COMMENTS)), encoding="utf-8")
    for package in local_packages:
        path = package["path"]
        shutil.copytree(source / path, output / path)
    regions = {region["id"]: region for region in catalog.statechart["regions"]}
    for region, path in charts(plan, definition, catalog).items():
        text = statechart.swift(regions[region])
        owner = definition.get("chart_modules", {}).get(region, region)
        # A region a module owns is left behind with the module when it is turned off, so it builds to nothing then.
        (output / path).write_text(f"#if {_condition(owner)}\n{text}#endif\n" if owner in catalog.modules else text, encoding="utf-8")
    if asks_age(plan) or uses_group(plan):
        entitlements: dict[str, object] = {key: True for key in plan["entitlements"] if key == "com.apple.developer.declared-age-range"}
        if uses_group(plan):
            entitlements[GROUP_ENTITLEMENT] = [group(plan["product"]["bundle_id"])]
        (output / ENTITLEMENTS).write_bytes(plistlib.dumps(entitlements))
    if uses_group(plan):
        (output / EXTENSION_ENTITLEMENTS).write_bytes(
            plistlib.dumps({GROUP_ENTITLEMENT: [group(plan["product"]["bundle_id"])]}))
    (output / "App.xcodeproj").mkdir(parents=True, exist_ok=True)
    (output / "App.xcodeproj" / "project.pbxproj").write_text(xcodeproj.render("App", project), encoding="utf-8")
    if (output / STOREKIT_FILE).is_file():
        # An app that sells something runs against the sample products, not the App Store. Xcode makes no scheme that says so.
        schemes_folder = output / "App.xcodeproj" / "xcshareddata" / "xcschemes"
        schemes_folder.mkdir(parents=True, exist_ok=True)
        (schemes_folder / f"{project['targets'][0]['name']}.xcscheme").write_text(
            xcodeproj.scheme("App", project, STOREKIT_FILE), encoding="utf-8")
    # The starter's icon and mascot are placeholders. Their hashes let `make release-check` see
    # that a file is unchanged.
    art = []
    for item in definition["placeholders"]:
        path = output / item
        art += sorted(path.rglob("*")) if path.is_dir() else [path]
    write_json(output / "resources" / "placeholders.json", {
        path.relative_to(output).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in art if path.is_file()})
    if accent:
        # Shared is compiled into every target, so one color set gives each of them the accent.
        catalog_folder = output / "Shared" / "Assets.xcassets"
        write_json(catalog_folder / "Contents.json", {"info": {"author": "xcode", "version": 1}})
        write_json(catalog_folder / "AccentColor.colorset" / "Contents.json", _accent(accent))
