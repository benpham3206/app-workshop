#!/usr/bin/env python3
"""Derive the deprecated-API rules from the Xcode SDK on this Mac.

Apple marks most SwiftUI deprecations `deprecated: 100000.0`. The compiler never warns about
those, whatever the deployment target, so app code keeps calling them. The SDK's
`.swiftinterface` files list every public declaration with its availability. This tool reads
them and writes `config/capabilities/apple-deprecations.json`: one rule for each name Apple
deprecated in every form, and one for each argument label that only deprecated forms take.
`make check` in an app holds its code to those rules.

Run `make apple-deprecations` after each Xcode update. `make verify-xcode` fails while the
committed rules differ from what the installed SDK says. An Xcode that states the same rules passes,
so two machines with different versions can both check the file.
"""

import argparse
import json
import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "config" / "capabilities" / "apple-deprecations.json"
PLATFORMS = {
    "iOS": ("iPhoneOS", "arm64e-apple-ios"),
    "macOS": ("MacOSX", "arm64e-apple-macos"),
    "watchOS": ("WatchOS", "arm64_32-apple-watchos"),
}
# The frameworks the starter and its modules import. A name counts as deprecated only when no
# module here still declares a current form of it.
MODULES = (
    "SwiftUI", "SwiftUICore", "WidgetKit", "ActivityKit", "AppIntents", "StoreKit", "SwiftData",
    "Charts", "TipKit", "_MapKit_SwiftUI", "Observation", "Foundation", "Swift", "_Concurrency",
)
# The import that brings each module's names into a file. A rule applies only to a file with
# that import. None means every file has the names.
IMPORTS = {"SwiftUICore": "SwiftUI", "_MapKit_SwiftUI": "MapKit", "Foundation": None, "Swift": None, "_Concurrency": None}
# Modules read for their current names only. Each has an Objective-C half this tool cannot
# read, so a name deprecated in the Swift half may still be current in the other: NSString
# keeps appendingPathComponent, which URL deprecated.
NO_RULES = {"Foundation", "StoreKit", "_MapKit_SwiftUI"}
# Names this tool leaves out, each with the reason. Every one is deprecated in the SDK, but the
# word is too common in app code for a pattern on one line to tell Apple's from the app's own.
SKIP = {
    ("var", "body"): "every view declares its own body",
    ("var", "description"): "many types declare their own description",
    ("var", "hashValue"): "the compiler writes the replacement, and app types rarely call it",
    ("func", "index"): "collections outside these modules still declare index(of:)",
    ("func", "min"): "a common name on app types",
    ("func", "max"): "a common name on app types",
    ("func", "print"): "a common name; `make check` already rejects print in shipped code",
    ("func", "customize"): "a common name on app types",
    ("func", "pre"): "a short word that app types use",
    ("func", "post"): "a short word that app types use",
}
# A word before the declaration's keyword, such as `public`, `static`, or `nonisolated(nonsending)`.
MODIFIER = re.compile(r"[a-z_]+(?:\([a-z_]+\))?")
KEYWORDS = {"func", "var", "let", "init", "subscript", "struct", "class", "enum", "protocol", "typealias",
            "actor", "extension", "case", "associatedtype", "import", "operator", "precedencegroup", "macro"}
TYPES = {"struct", "class", "enum", "protocol", "typealias", "actor"}
MEMBERS = {"func", "var", "let", "init"}
IDENT = r"`?([A-Za-z_][A-Za-z0-9_]*)`?"
# One level of nested parentheses on a line, so a label is found past `.spring(duration: 1)`.
ARGS = r"(?:[^()\n]|\((?:[^()\n]|\([^()\n]*\))*\))*?"


class SDKError(Exception):
    pass


def _attributes(text):
    """Split leading `@attribute(...)` items from a line. Returns (attributes, rest)."""
    attributes, index = [], 0
    while index < len(text) and text[index] == "@":
        start = index
        index += 1
        while index < len(text) and (text[index].isalnum() or text[index] in "_.:"):
            index += 1
        if index < len(text) and text[index] == "(":
            depth, quoted = 0, False
            while index < len(text):
                char = text[index]
                if quoted:
                    if char == "\\":
                        index += 1
                    elif char == '"':
                        quoted = False
                elif char == '"':
                    quoted = True
                elif char == "(":
                    depth += 1
                elif char == ")":
                    depth -= 1
                    if depth == 0:
                        index += 1
                        break
                index += 1
        attributes.append(text[start:index])
        while index < len(text) and text[index] == " ":
            index += 1
    return attributes, text[index:]


def _availability(attributes, platform):
    """Return (state, since, advice) from the attributes that speak for this platform.

    state is "live", "deprecated", or "gone". since is the version Apple deprecated it in:
    "0" when the attribute names no version, which every build reports, and None when the SDK
    says 100000.0, which no build reports."""
    state, since, advice = "live", None, ""
    for attribute in attributes:
        if not attribute.startswith("@available("):
            continue
        inside = attribute[len("@available("):-1]
        bare = re.sub(r'"(?:[^"\\]|\\.)*"', '""', inside)
        parts = [part.strip() for part in bare.split(",")]
        if parts[0] not in (platform, "*", "anyAppleOS"):
            continue
        if "unavailable" in parts or any(part.startswith("obsoleted") for part in parts):
            return "gone", None, ""
        marked = next((part for part in parts if part.startswith("deprecated")), None)
        if marked is None:
            continue
        state = "deprecated"
        version = marked.partition(":")[2].strip()
        since = None if version.startswith("100000") else (version or "0")
        said = re.search(r'\b(message|renamed):\s*"((?:[^"\\]|\\.)*)"', inside)
        if said:
            words = said.group(2).replace('\\"', '"').replace("\\\\", "\\")
            advice = f"Use {words} instead." if said.group(1) == "renamed" else words
    return state, since, advice


def _labels(text):
    """The argument labels of the first parameter list in `text`."""
    start = text.find("(")
    if start < 0:
        return ()
    depth, current, parts = 0, "", []
    body = text[start + 1:].replace("->", "  ")
    for char in body:
        if char in "([<":
            depth += 1
        elif char in ")]>":
            if depth == 0:
                break
            depth -= 1
        if char == "," and depth == 0:
            parts.append(current)
            current = ""
        else:
            current += char
    parts.append(current)
    labels = []
    for part in parts:
        _, part = _attributes(part.strip())
        words = part.split(":")[0].split() if ":" in part else []
        if words and words[0] != "_":
            labels.append(words[0].strip("`"))
    return tuple(labels)


def _braces(line):
    """How many more braces a line opens than it closes, outside its string literals."""
    bare = re.sub(r'"(?:[^"\\]|\\.)*"', '""', line)
    return bare.count("{") - bare.count("}")


def declarations(text, platform):
    """Yield (kind, owner, name, labels, state, since, advice) for each public declaration."""
    owners = []    # [indent, name, is protocol, (state, since, advice), is extension]
    waiting = []   # attributes on the lines above the next declaration
    skip = 0       # open braces of an inlinable body this loop is passing over
    for raw in text.splitlines():
        line = raw.rstrip()
        stripped = line.strip()
        if not stripped or stripped.startswith(("//", "#")):
            continue
        indent = len(line) - len(line.lstrip())
        if skip > 0:
            skip += _braces(stripped)
            continue
        if stripped.startswith("}"):
            while owners and owners[-1][0] >= indent:
                owners.pop()
            waiting = []
            continue
        attributes, rest = _attributes(stripped)
        if not rest:
            waiting += attributes
            continue
        attributes, waiting = waiting + attributes, []
        words = rest.split()
        modifiers = []
        while words and MODIFIER.fullmatch(words[0]) and (
                words[0] not in KEYWORDS or (words[0] == "class" and len(words) > 1 and words[1] in ("func", "var", "subscript"))):
            modifiers.append(words.pop(0))
        if not words:
            continue
        keyword, after = words[0], " ".join(words[1:])
        opens = stripped.endswith("{")
        own = _availability(attributes, platform)
        outer = next((owner for owner in reversed(owners) if owner[3][0] != "live"), None)
        if outer is None or (outer[4] and outer[3][0] == "deprecated" and own[0] != "live"):
            state = own
        elif outer[4] and outer[3][0] == "deprecated":
            # Apple deprecates some members by marking the extension that holds them.
            state = outer[3]
        else:
            # A member of a deprecated type falls with the type. The type's own rule reports it.
            state = ("gone" if outer[3][0] == "gone" else "inherited",) + outer[3][1:]
        outer = outer[3] if outer else None
        if keyword == "extension":
            name = re.match(r"[\w.:]+", after)
            if opens and name:
                target = name.group(0).split("::")[-1]
                if target.split(".")[0] in MODULES or target.split(".")[0] in ("SwiftUICore", "CoreGraphics", "Combine"):
                    target = target.partition(".")[2] or target
                owners.append([indent, target, False, outer or own, True])
            continue
        public = bool({"public", "open"} & set(modifiers)) or (owners and owners[-1][2])
        owner = ".".join(item[1] for item in owners if not item[4] or item is owners[0]) or None
        if keyword in TYPES:
            name = re.match(IDENT, after)
            if not name:
                continue
            if public:
                yield ("type", owner, name.group(1), (), *state)
            if opens and keyword != "typealias":
                owners.append([indent, name.group(1), keyword == "protocol", outer or own, False])
            continue
        if keyword not in MEMBERS and keyword != "subscript":
            continue
        skip = max(0, _braces(stripped))
        if not public or keyword == "subscript":
            continue
        if keyword == "init":
            yield ("init", owner, "init", _labels(rest), *state)
            continue
        name = re.match(IDENT, after)
        if name:
            kind = "func" if keyword == "func" else "var"
            yield (kind, owner, name.group(1), _labels(after) if kind == "func" else (), *state)


def _developer_dir():
    try:
        return Path(subprocess.run(["xcode-select", "-p"], capture_output=True, text=True, check=True).stdout.strip())
    except (OSError, subprocess.CalledProcessError) as exc:
        raise SDKError(f"Xcode is not installed or selected: {exc}") from exc


def _interface(developer, platform, module):
    sdk, triple = PLATFORMS[platform]
    base = developer / "Platforms" / f"{sdk}.platform" / "Developer" / "SDKs" / f"{sdk}.sdk"
    for folder in (base / "System" / "Library" / "Frameworks" / f"{module}.framework" / "Modules",
                   base / "usr" / "lib" / "swift"):
        path = folder / f"{module}.swiftmodule" / f"{triple}.swiftinterface"
        if path.is_file():
            return path
    return None


EXPORTED = re.compile(r"^@_exported\s+(?:public\s+)?import\s+(\w+)", re.M)


def read_sdk(developer=None):
    """Return ([(module, platform, kind, owner, name, labels, state, since, advice)], modules read, re-exports).

    re-exports maps an import to the other imports that bring its names along: a file with
    `import Charts` has SwiftUI's names too."""
    developer = developer or _developer_dir()
    found, read, carried = [], set(), defaultdict(set)
    for platform in PLATFORMS:
        for module in MODULES:
            path = _interface(developer, platform, module)
            if path is None:
                continue
            read.add(module)
            text = path.read_text(encoding="utf-8", errors="replace")
            for exported in EXPORTED.findall(text):
                if _group(module) and _group(exported) and _group(exported) != _group(module):
                    carried[_group(exported)].add(_group(module))
            for item in declarations(text, platform):
                found.append((module, platform) + item)
    if "SwiftUI" not in read:
        raise SDKError(f"No SwiftUI interface under {developer}: install the iOS, macOS, and watchOS platforms in Xcode")
    return found, sorted(read), carried


def _advice(items):
    """The advice most of these deprecated declarations give."""
    counts = defaultdict(int)
    for item in items:
        if item[8]:
            counts[item[8]] += 1
    return max(sorted(counts), key=counts.__getitem__) if counts else "Apple names no replacement. Read the symbol's documentation."


def _group(module):
    """The import that brings a module's names into a file, or None when every file has them."""
    return IMPORTS.get(module, module)


def derive(found, carried=None):
    """Turn declarations into rules. Each rule holds a pattern, a line that must match it, and Apple's advice.

    A deprecation with a real version is left to the compiler: it knows the type, and it
    reports the call once the app's lowest system reaches that version. A rule here is for a
    deprecation dated 100000.0, which no build ever reports. A pattern cannot see a type, so a
    rule applies only to a file that imports the module (`imports`) and none of the modules
    that still declare a current form of the name (`unless`)."""
    names, inits = defaultdict(list), defaultdict(list)
    for item in found:
        kind, owner, name, state = item[2], item[3], item[4], item[6]
        if state in ("gone", "inherited") or name.startswith("_"):
            continue
        if kind == "init":
            inits[owner].append(item)
        else:
            names[(kind, name)].append(item)
    # A type with no current form. Its members fall with it, in the type or in an extension of it.
    fallen = {name for (kind, name), items in names.items()
              if kind == "type" and all(item[6] == "deprecated" for item in items)}
    rules, ruled = [], set()

    def stands(item):
        return item[3] is None or item[3].split(".")[0] not in fallen

    def add(rule_id, symbol, word, pattern, example, old, live):
        """Add a rule where every form is deprecated and no build reports any of them."""
        old = [item for item in old if item[0] not in NO_RULES]
        if not old or any(item[7] is not None for item in old):
            return False
        imports = {_group(item[0]) for item in old}
        current = {_group(item[0]) for item in live}
        if None in current or imports & current:
            return False
        rules.append({
            "id": rule_id, "symbol": symbol, "word": word,
            "imports": [] if None in imports else sorted(
                imports | {other for name in imports for other in (carried or {}).get(name, ())} - current),
            "unless": sorted(current),
            "pattern": pattern, "example": example, "instead": _advice(old),
        })
        return True

    for (kind, name), items in sorted(names.items()):
        if (kind, name) in SKIP:
            continue
        old = [item for item in items if item[6] == "deprecated" and (kind == "type" or stands(item))]
        live = [item for item in items if item[6] == "live"]
        owners = {item[3] for item in old}
        if kind == "type":
            # A nested type falls with its owner. A top-level type gets its own rule.
            if None in owners and add(f"type-{name}", name, name, rf"(?<![\w.]){name}\b", f"let value = {name}()", old, live):
                ruled.add(("type", name))
        elif kind == "func":
            free = None in owners
            if add(f"func-{name}", f"{name}()", name, rf"(?<![\w.]){name}\(" if free else rf"\.{name}\(",
                   f"{name}()" if free else f"value.{name}()", old, live):
                ruled.add(("func", name))
        elif None not in owners:
            add(f"var-{name}", name, name, rf"\.{name}\b(?!\s*[(:])", f"value.{name}", old, live)

    def labels(prefix, symbol, word, opening, example, items):
        """Add a rule for each argument label that only deprecated forms take."""
        current = {label for item in items if item[6] == "live" for label in item[5]}
        old = defaultdict(list)
        for item in items:
            if item[6] == "deprecated" and stands(item):
                for label in item[5]:
                    if label not in current:
                        old[label].append(item)
        for label, holders in sorted(old.items()):
            add(f"{prefix}-{label}", symbol.format(label=label), word, rf"{opening}{ARGS}\b{label}:",
                example.format(label=label), holders, [])

    for (kind, name), items in sorted(names.items()):
        if kind == "func" and ("func", name) not in ruled and ("func", name) not in SKIP:
            labels(f"func-{name}", name + "({label}:)", name, rf"\.{name}\(", "value." + name + "({label}: argument)", items)
    for owner, items in sorted(inits.items(), key=lambda pair: pair[0] or ""):
        if owner and "." not in owner and owner not in fallen:
            labels(f"init-{owner}", owner + "({label}:)", owner, rf"(?<![\w.]){owner}\(",
                   "let value = " + owner + "({label}: argument)", items)
    return sorted(rules, key=lambda rule: rule["id"])


def xcode_version():
    try:
        out = subprocess.run(["xcodebuild", "-version"], capture_output=True, text=True, check=True).stdout.split("\n")
        return " ".join(part.strip() for part in out[:2] if part.strip())
    except (OSError, subprocess.CalledProcessError) as exc:
        raise SDKError(f"xcodebuild is not available: {exc}") from exc


def build():
    found, modules, carried = read_sdk()
    return {
        "schema_version": 1,
        "note": "Written by tooling/apple_sdk.py from the Xcode SDK's .swiftinterface files. Do not edit by hand: "
                "run `make apple-deprecations`. Each rule is a name Apple deprecated in every form, or an argument "
                "label only deprecated forms take, where the SDK dates the deprecation 100000.0, which no build ever "
                "reports. A rule applies to a file that imports "
                "one of `imports` and none of `unless`, the modules that still declare a current form of the name.",
        "xcode": xcode_version(),
        "modules": modules,
        "skipped": [{"kind": kind, "name": name, "why": why} for (kind, name), why in sorted(SKIP.items())],
        "rules": derive(found, carried),
    }


def render(data):
    return json.dumps(data, indent=2, ensure_ascii=False) + "\n"


def same_rules(held, fresh):
    """Whether two readings state the same, whatever Xcode each was read from."""
    return {**held, "xcode": None} == {**fresh, "xcode": None}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail when the committed file differs from the installed SDK")
    args = parser.parse_args(argv)
    try:
        fresh = build()
    except SDKError as exc:
        print(f"apple-deprecations: {exc}", file=sys.stderr)
        return 2
    if args.check:
        held = json.loads(OUTPUT.read_text(encoding="utf-8")) if OUTPUT.is_file() else {}
        if same_rules(held, fresh):
            read = "" if held["xcode"] == fresh["xcode"] else f". They were read from {held['xcode']}"
            print(f"apple-deprecations: {len(fresh['rules'])} rules match {fresh['xcode']}{read}")
            return 0
        before = {rule["id"] for rule in held.get("rules", [])}
        after = {rule["id"] for rule in fresh["rules"]}
        print(f"apple-deprecations: the committed rules are from {held.get('xcode', 'no Xcode')}; this Mac has {fresh['xcode']}.")
        for name in sorted(after - before)[:20]:
            print(f"  + {name}")
        for name in sorted(before - after)[:20]:
            print(f"  - {name}")
        print("Run `make apple-deprecations`, read the diff, and commit it.")
        return 1
    OUTPUT.write_text(render(fresh), encoding="utf-8")
    print(f"apple-deprecations: wrote {len(fresh['rules'])} rules from {fresh['xcode']} ({', '.join(fresh['modules'])})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
