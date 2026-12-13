"""Check a JSON value against a schema, using only the keywords this factory's schemas use.

Python has no JSON Schema validator in its standard library and the factory takes no
dependency for one. `KEYWORDS` is the whole supported set. `tests/generation/test_contracts.py`
fails when a schema file uses a keyword outside it, so no rule is silently skipped.
"""

import re

KEYWORDS = {
    "$schema", "title", "description",
    "type", "const", "enum",
    "required", "properties", "additionalProperties",
    "items", "minItems", "uniqueItems",
    "minLength", "maxLength", "pattern",
}
TYPES = {
    "object": dict, "array": list, "string": str, "boolean": bool, "integer": int, "null": type(None),
}


def _is(value, name):
    if name == "integer":
        return type(value) is int
    return isinstance(value, TYPES[name])


def _search(pattern, value):
    # In Python `$` also matches before a final newline. JSON Schema, and web-workshop's copy of
    # this check, mean the true end, so "name\n" must not pass a pattern that ends in `$`.
    if pattern.endswith("$") and not pattern.endswith("\\$"):
        pattern = pattern[:-1] + r"\Z"
    return re.search(pattern, value)


def problems(value, schema, path=""):
    """Return every way `value` breaks `schema`, as plain sentences that start with the path."""
    here = path or "the file"
    found = []
    if "const" in schema and (value != schema["const"] or type(value) is not type(schema["const"])):
        return [f"{here} must be {schema['const']!r}"]
    if "enum" in schema and (not isinstance(value, str) or value not in schema["enum"]):
        return [f"{here} must be one of: {', '.join(schema['enum'])}"]
    if "type" in schema:
        names = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
        if not any(_is(value, name) for name in names):
            return [f"{here} must be {' or '.join(names)}"]
    if isinstance(value, str):
        if len(value) < schema.get("minLength", 0):
            found.append(f"{here} is too short")
        if len(value) > schema.get("maxLength", len(value)):
            found.append(f"{here} is longer than {schema['maxLength']} characters")
        if "pattern" in schema and not _search(schema["pattern"], value):
            found.append(f"{here} does not match {schema['pattern']}")
    elif isinstance(value, list):
        if len(value) < schema.get("minItems", 0):
            found.append(f"{here} needs at least {schema['minItems']} item(s)")
        if schema.get("uniqueItems") and len({repr(item) for item in value}) != len(value):
            found.append(f"{here} repeats an item")
        if "items" in schema:
            for index, item in enumerate(value):
                found.extend(problems(item, schema["items"], f"{path}[{index}]"))
    elif isinstance(value, dict):
        properties = schema.get("properties", {})
        for key in schema.get("required", ()):
            if key not in value:
                found.append(f"{here} is missing {key}")
        extra = schema.get("additionalProperties", True)
        for key, item in value.items():
            child = f"{path}.{key}" if path else key
            if key in properties:
                found.extend(problems(item, properties[key], child))
            elif extra is False:
                found.append(f"{here} has an unknown key: {key}")
            elif isinstance(extra, dict):
                found.extend(problems(item, extra, child))
    return found


def unsupported(schema):
    """Every keyword in a schema file that `problems` would ignore."""
    found = set()
    if isinstance(schema, dict):
        found |= set(schema) - KEYWORDS
        for key in ("items", "additionalProperties"):
            if isinstance(schema.get(key), dict):
                found |= unsupported(schema[key])
        for child in schema.get("properties", {}).values():
            found |= unsupported(child)
    return found
