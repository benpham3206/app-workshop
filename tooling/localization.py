"""Find the strings a starter's Swift hands to the system's localization, and hold them to a String Catalog.

The compiler is the exact reader of these calls: with SWIFT_EMIT_LOC_STRINGS it writes each string it finds
to a .stringsdata file, and Xcode adds them to the catalog when a person builds. This reads the same calls
without a compiler, so a runner without Xcode can refuse a string that no catalog row covers. The test that
builds an app compares this reader with the compiler's own list.

What counts as a lookup is a short, written list, so a new kind of call has to be added here:
  - the first argument of the SwiftUI views and modifiers in LOOKUPS, when it has no label
  - `String(localized:)`, `LocalizedStringResource(...)`, and `LocalizedStringKey(...)`
  - a labeled argument whose label the Swift declares with LocalizedStringResource or LocalizedStringKey, and the
    labeled arguments of the system's own calls that FRAMEWORK_LABELS lists
  - the value of a constant or variable declared with one of those types, and each literal that a computed
    property of one of those types returns
  - every literal handed to a call in EVERY_LITERAL

A string that a view takes as a plain `String` is not a lookup, so SwiftUI never translates it. Nothing here can
see that mistake in the code. The doubled-strings picture from `make see` shows it: a word that stays its own
length is not looked up.
"""

import json
import re
from pathlib import Path

LOOKUPS = {
    "Text", "Button", "Label", "LabeledContent", "Section", "Toggle", "DatePicker", "Link", "TextField", "SecureField",
    "ContentUnavailableView", "Menu", "NavigationLink", "ProgressView", "Picker", "Stepper", "navigationTitle",
    "navigationSubtitle", "SharePreview", "alert", "confirmationDialog", "accessibilityLabel", "accessibilityHint", "help",
    "LocalizedStringResource", "LocalizedStringKey", "IntentDescription",
}
# Labeled arguments of the system's own calls that take a localized string, as (call, label): the placeholder of
# the search field, and what an intent tells the system about itself. The Swift of an app does not declare these,
# so the reader cannot learn them from it.
FRAMEWORK_LABELS = {
    ("searchable", "prompt"), ("TypeDisplayRepresentation", "name"), ("Parameter", "title"), ("AppShortcut", "shortTitle"),
}
# Calls whose every string literal is shown: the mascot's lines.
EVERY_LITERAL = {"say"}
LOCALIZED_TYPES = {"LocalizedStringResource", "LocalizedStringKey"}
SPECIFIER = re.compile(r"%(?:\d+\$)?(?:l{0,2}[dDuUxXoOfeEgG@sSaAcC]|%)")
CATALOG_VERSION = "1.0"


def normal(key):
    """A key with each format specifier written as %, since the reader cannot tell an Int from a String."""
    return SPECIFIER.sub("%", key)


def _opens_string(text, index):
    """Whether a string literal opens at `index`, with or without `#` delimiters."""
    while index < len(text) and text[index] == "#":
        index += 1
    return index < len(text) and text[index] == '"'


def _dedent(body):
    """A multi-line literal's text. The line breaks that open and close it are not in it, and neither is the
    indentation of the line that holds the closing quotes."""
    lines = body.split("\n")
    indent = lines[-1]
    if len(lines) < 2 or indent.strip():
        return body.strip("\n")
    return "\n".join(line.removeprefix(indent) for line in lines[1:-1])


def _string(text, start):
    """The string literal that opens at `start`: (index after it, its key with %@ for each interpolation)."""
    hashes = 0
    while text[start + hashes] == "#":
        hashes += 1
    quote = start + hashes
    multi = text.startswith('"""', quote)
    index = quote + (3 if multi else 1)
    closing = '"' * (3 if multi else 1) + "#" * hashes
    opener = "\\" + "#" * hashes + "("
    key = []
    while index < len(text):
        if text.startswith(closing, index):
            return index + len(closing), _dedent("".join(key)) if multi else "".join(key)
        if text.startswith(opener, index):
            index = _skip_interpolation(text, index + len(opener))
            key.append("%@")
            continue
        if text[index] == "\\" and hashes == 0 and index + 1 < len(text):
            escaped = text[index + 1]
            key.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\", "'": "'", "0": "\0"}.get(escaped, escaped))
            index += 2
            continue
        key.append(text[index])
        index += 1
    raise ValueError("A string literal never ends.")


def _skip_interpolation(text, index):
    """The index after the `)` that closes an interpolation whose expression starts at `index`."""
    depth = 1
    while index < len(text):
        character = text[index]
        if _opens_string(text, index) and character in '"#':
            index, _ = _string(text, index)
            continue
        depth += {"(": 1, ")": -1}.get(character, 0)
        index += 1
        if depth == 0:
            return index
    raise ValueError("An interpolation never ends.")


def tokens(text):
    """Identifiers, string literals, and one-character punctuation, each with its line."""
    found, index, line = [], 0, 1
    while index < len(text):
        character = text[index]
        if character == "\n":
            line += 1
            index += 1
        elif character.isspace():
            index += 1
        elif text.startswith("//", index):
            index = text.find("\n", index)
            index = len(text) if index < 0 else index
        elif text.startswith("/*", index):
            end = text.find("*/", index + 2)
            end = len(text) if end < 0 else end + 2
            line += text.count("\n", index, end)
            index = end
        elif character in '"#' and _opens_string(text, index):
            end, key = _string(text, index)
            found.append(("string", key, line))
            line += text.count("\n", index, end)
            index = end
        elif character.isalpha() or character == "_":
            end = index
            while end < len(text) and (text[end].isalnum() or text[end] == "_"):
                end += 1
            found.append(("id", text[index:end], line))
            index = end
        else:
            found.append(("p", character, line))
            index += 1
    return found


def _argument_end(items, start):
    """The index of the `,` or `)` that ends the argument starting at `start`, at the call's own depth."""
    depth = 0
    for index in range(start, len(items)):
        kind, value, _ = items[index]
        if kind == "p" and value in "([{":
            depth += 1
        elif kind == "p" and value in ")]}":
            if depth == 0:
                return index
            depth -= 1
        elif kind == "p" and value == "," and depth == 0:
            return index
    return len(items)


def _literals(items, start, end):
    """The string literals between two indexes that are not inside a deeper call or collection."""
    found, depth = [], 0
    for index in range(start, end):
        kind, value, line = items[index]
        if kind == "p" and value in "([{":
            depth += 1
        elif kind == "p" and value in ")]}":
            depth -= 1
        elif kind == "string" and depth == 0:
            found.append((line, value))
    return found


def declarations(text):
    """What this Swift declares as localized: ({(type, label)}, {type}).

    A pair is a property or an argument of a type whose type is LocalizedStringResource or LocalizedStringKey,
    such as `title` in `struct Badge`. For an argument of a function the type is the function's name, since that is
    what a call names: `body` in `standing(_:body:)`. The second set holds the types and functions whose first argument has
    no label and is localized, such as `init(_ title: LocalizedStringKey)` and `func field(_ name: LocalizedStringKey)`.
    """
    items = tokens(text)
    pairs, unlabeled, owners, pending, depth, function = set(), set(), [], None, 0, None
    for index, (kind, value, _) in enumerate(items):
        if kind == "id" and value in ("struct", "class", "enum", "actor") and index + 1 < len(items):
            pending = items[index + 1][1]
        elif kind == "id" and value == "func" and index + 1 < len(items):
            function = items[index + 1][1]
        elif kind == "p" and value == "{":
            depth, function = depth + 1, None
            if pending:
                owners.append((pending, depth))
                pending = None
        elif kind == "p" and value == "}":
            if owners and owners[-1][1] == depth:
                owners.pop()
            depth -= 1
        elif kind == "id" and index + 2 < len(items) and items[index + 1][1] == ":":
            following = items[index + 3][1] if items[index + 2][1] in ("[", "(") else items[index + 2][1]
            owner = owners[-1][0] if owners else ""
            if following in LOCALIZED_TYPES and items[index + 2][1] not in ("[", "("):
                pairs.add((owner, value))
                if function:
                    pairs.add((function, value))
                if index >= 3 and items[index - 1][1] == "_" and items[index - 2][1] == "(":
                    # `init(_ title: LocalizedStringKey)` is called by its type's name, `func field(_ name: ...)` by its own.
                    if items[index - 3][1] == "init":
                        unlabeled.add(owner)
                    elif function:
                        unlabeled.add(function)
    return pairs, unlabeled


def lookups(text, known=(frozenset(), frozenset())):
    """Every string the file hands to localization: a list of (line, key, call, label).

    `known` is what the app's files declare as localized, from `declarations`."""
    items = tokens(text)
    here_pairs, here_unlabeled = declarations(text)
    pairs, unlabeled = set(known[0]) | here_pairs | FRAMEWORK_LABELS, set(known[1]) | here_unlabeled
    found = []

    def add(line, key, call, label=None):
        if key:
            found.append((line, key, call, label))

    for index, (kind, value, line) in enumerate(items):
        if kind != "id":
            continue
        after = items[index + 1] if index + 1 < len(items) else ("", "", 0)
        if value in LOOKUPS and after[1] == "(":
            inner = items[index + 2] if index + 2 < len(items) else ("", "", 0)
            labeled = inner[0] == "id" and index + 3 < len(items) and items[index + 3][1] == ":"
            if not labeled:
                end = _argument_end(items, index + 2)
                for where, key in _literals(items, index + 2, end):
                    add(where, key, value)
        elif (value == "String" and after[1] == "(" and index + 3 < len(items)
              and items[index + 2][1] == "localized" and items[index + 3][1] == ":"):
            end = _argument_end(items, index + 4)
            for where, key in _literals(items, index + 4, end):
                add(where, key, "String(localized:)")
        elif value in EVERY_LITERAL and after[1] == "(":
            depth = 0
            for position in range(index + 1, len(items)):
                part = items[position]
                depth += {"(": 1, ")": -1}.get(part[1], 0) if part[0] == "p" else 0
                if part[0] == "string":
                    add(part[2], part[1], value)
                if depth == 0:
                    break
        elif value in unlabeled and after[1] == "(" and index + 2 < len(items) and items[index + 2][0] == "string":
            add(items[index + 2][2], items[index + 2][1], value)
        elif after[1] == ":" and index + 2 < len(items) and items[index + 2][0] == "string" and (
                _enclosing_call(items, index), value) in pairs:
            add(items[index + 2][2], items[index + 2][1], _enclosing_call(items, index), value)
        elif value in LOCALIZED_TYPES and index >= 2 and items[index - 1][1] == ":":
            # `let title: LocalizedStringKey = "Done"`, and the other literals on that line.
            if index + 1 < len(items) and items[index + 1][1] == "=":
                for position in range(index + 2, len(items)):
                    if items[position][2] != items[index + 1][2]:
                        break
                    if items[position][0] == "string":
                        add(items[position][2], items[position][1], value, items[index - 2][1])
        if (value in LOCALIZED_TYPES and index >= 1 and items[index - 1][1] in (":", ">") and index + 1 < len(items)
                and items[index + 1][1] == "{"):
            # `var title: LocalizedStringResource { switch self { case .gear: "Settings" } }`: each literal it returns.
            depth = 0
            for position in range(index + 1, len(items)):
                part = items[position]
                depth += {"{": 1, "}": -1}.get(part[1], 0) if part[0] == "p" else 0
                if part[0] == "string":
                    add(part[2], part[1], value, "returned")
                if depth == 0:
                    break
    return sorted(set(found), key=lambda item: (item[0], item[1]))


def shortcut_phrases(text):
    """The phrases of the App Shortcuts in the file: a list of (line, phrase), with %@ for the app's name.

    The compiler writes these to a table of its own, AppShortcuts, so they are not lookups of the String Catalog and
    `lookups` leaves them out. The test that builds an app reads them here to compare with the compiler's list."""
    items = tokens(text)
    found = []
    for index in range(len(items) - 2):
        if items[index][1] == "phrases" and items[index + 1][1] == ":" and items[index + 2][1] == "[":
            depth = 0
            for part in items[index + 2:]:
                depth += {"[": 1, "]": -1}.get(part[1], 0) if part[0] == "p" else 0
                if part[0] == "string":
                    found.append((part[2], part[1]))
                if depth == 0:
                    break
    return found


def folder_phrases(folder, folders=("App", "Shared")):
    """The App Shortcut phrases of every Swift file under `folder`'s code folders."""
    folder = Path(folder)
    return sorted({phrase for name in folders for path in (folder / name).rglob("*.swift")
                   for _, phrase in shortcut_phrases(path.read_text(encoding="utf-8"))})


def _enclosing_call(items, index):
    """The name of the call whose argument list holds items[index], or an empty string."""
    depth = 0
    for position in range(index - 1, -1, -1):
        kind, value, _ = items[position]
        if kind == "p" and value == ")":
            depth += 1
        elif kind == "p" and value == "(":
            if depth == 0:
                return items[position - 1][1] if position and items[position - 1][0] == "id" else ""
            depth -= 1
    return ""


# The catalog


def read_catalog(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def dump_catalog(catalog):
    """The catalog in Xcode's own layout, so that opening it in Xcode and saving changes nothing."""
    return json.dumps(catalog, indent=2, separators=(",", " : "), ensure_ascii=False, sort_keys=True) + "\n"


def entry_comment(entry):
    return (entry.get("comment") or "").strip()


def folder_lookups(folder, folders=("App", "Shared", "Watch", "Widgets")):
    """The lookups of every Swift file under `folder`'s code folders, by the file's path from `folder`."""
    folder = Path(folder)
    files = sorted(path for name in folders for path in (folder / name).rglob("*.swift"))
    texts = {path: path.read_text(encoding="utf-8") for path in files}
    declared = [declarations(text) for text in texts.values()]
    known = (set().union(*(pairs for pairs, _ in declared)), set().union(*(types for _, types in declared)))
    return {path.relative_to(folder).as_posix(): lookups(text, known) for path, text in texts.items()}


def problems(catalog, found):
    """What is wrong between a catalog and the lookups in `found`: strings with no row, rows no file uses, rows with no comment."""
    keys = {normal(key): key for key in catalog["strings"]}
    used = {normal(key) for rows in found.values() for _, key, _, _ in rows}
    missing = sorted({f"{path}:{line}: {key!r} is not in the catalog" for path, rows in found.items()
                      for line, key, _, _ in rows if normal(key) not in keys})
    stale = sorted(f"{key!r} is in the catalog and no file uses it" for short, key in keys.items() if short not in used)
    uncommented = sorted(f"{key!r} has no comment for a translator" for key, entry in catalog["strings"].items()
                         if not entry_comment(entry))
    return missing + stale + uncommented


def assemble(template, found, comments):
    """The catalog for one app: the template's rows that the app's files use, and a row for each string that
    only the app's own files hold, such as a first-run question. `comments` maps a (file, call, label) test to
    the comment for such a row. A string in neither place is an error, so no row ever goes in without a comment."""
    keys = {normal(key): key for key in template["strings"]}
    strings, errors = {}, []
    for path, rows in sorted(found.items()):
        for line, key, call, label in rows:
            if normal(key) in keys:
                strings[keys[normal(key)]] = template["strings"][keys[normal(key)]]
                continue
            comment = next((text for where, name, tag, text in comments
                            if path.startswith(where) and name == call and tag in (label, None)), None)
            if comment is None:
                errors.append(f"{path}:{line}: {key!r} is not in the catalog and no comment says what it is for")
            else:
                strings.setdefault(key, {"comment": comment})
    if errors:
        raise ValueError("\n".join(errors))
    return {**template, "strings": dict(sorted(strings.items()))}
