"""Change one field of `product.json` and leave the rest of the file as it was.

A builder's `product.json` is theirs: their field order, their indent, whether a list sits on one line. This reads
the top-level members of the file as text, and a change replaces, adds, or removes the text of one member. Every
other byte stays. A file that cannot be edited this way (all on one line, or not an object) is written whole in the
factory's own layout, and `rewritten` says so.
"""

import json
import re
from json.decoder import scanstring

from errors import ScaffoldError

GAP = re.compile(r"\s*")
MISSING = object()


class Member:
    """One top-level member: where its key, its value, and its end sit in the text."""

    def __init__(self, key, start, value_start, end):
        self.key, self.start, self.value_start, self.end = key, start, value_start, end


def _skip(text, index):
    found = GAP.match(text, index)
    return found.end() if found else index


def members(text):
    """The top-level members of a JSON object, in order, with their positions. Raises ScaffoldError for anything else."""
    decoder = json.JSONDecoder()
    index = _skip(text, 0)
    if index >= len(text) or text[index] != "{":
        raise ScaffoldError("product.json is not a JSON object")
    index = _skip(text, index + 1)
    found = []
    try:
        while text[index] != "}":
            start = index
            key, index = scanstring(text, index + 1)
            index = _skip(text, index)
            if text[index] != ":":
                raise ScaffoldError("product.json has a key with no value")
            value_start = _skip(text, index + 1)
            _, end = decoder.raw_decode(text, value_start)
            found.append(Member(key, start, value_start, end))
            index = _skip(text, end)
            if text[index] == ",":
                index = _skip(text, index + 1)
    except (IndexError, ValueError) as exc:
        raise ScaffoldError(f"product.json is not valid JSON: {exc}") from exc
    return found


class Product:
    """The text of a `product.json`, with changes to its top-level fields."""

    def __init__(self, text):
        self.text = text
        self.rewritten = False
        self.eol = "\r\n" if "\r\n" in text else "\n"
        self.members = members(text)
        self.unit = self._unit()

    def _unit(self):
        """The indent of the first member, or None when the members share a line with the brace."""
        if not self.members:
            return "  "
        first = self.members[0]
        line = self.text.rfind("\n", 0, first.start)
        if line < 0:
            return None
        indent = self.text[line + 1:first.start]
        return indent if not indent.strip() else None

    def value(self, key, default=None):
        for member in self.members:
            if member.key == key:
                return json.loads(self.text[member.value_start:member.end])
        return default

    def keys(self):
        return [member.key for member in self.members]

    def _house_inline(self):
        """Whether the file writes its lists and objects on one line. Empty ones say nothing about it."""
        lines = [("\n" not in self.text[member.value_start:member.end]) for member in self.members
                 if self.text[member.value_start] in "[{" and self.text[member.value_start:member.end] not in ("[]", "{}")]
        return bool(lines) and all(lines)

    def _render(self, value, member):
        """A value as text, in the style of the member it replaces, or the file's own when that member was empty."""
        if not isinstance(value, (list, dict)) or not value:
            return json.dumps(value, ensure_ascii=False)
        old = self.text[member.value_start:member.end] if member else "[]"
        inline = self._house_inline() if old in ("[]", "{}") else "\n" not in old
        if inline:
            return json.dumps(value, ensure_ascii=False)
        unit = self.unit or "  "
        body = json.dumps(value, ensure_ascii=False, indent=unit).replace("\n", "\n" + unit)
        return body.replace("\n", self.eol)

    def _reparse(self, text):
        self.text = text
        self.members = members(text)

    def _whole(self):
        """The file in the factory's own layout, for a file that cannot be edited in place."""
        spec = json.loads(self.text)
        self.rewritten = True
        self.eol, self.unit = "\n", "  "
        self._reparse(json.dumps(spec, indent=2, ensure_ascii=False) + "\n")

    def set(self, key, value, after=()):
        """Put `value` under `key`. A new key goes after the first of `after` the file has, else last."""
        if self.unit is None:
            self._whole()
        existing = next((member for member in self.members if member.key == key), None)
        rendered = self._render(value, existing)
        if existing:
            self._reparse(self.text[:existing.value_start] + rendered + self.text[existing.end:])
            return
        place = next((member for name in after for member in self.members if member.key == name), None)
        place = place or (self.members[-1] if self.members else None)
        entry = f'"{key}": {rendered}'
        unit = self.unit or ""
        if place is None:
            self._reparse("{" + self.eol + unit + entry + self.eol + "}" + self.eol)
            return
        self._reparse(self.text[:place.end] + "," + self.eol + unit + entry + self.text[place.end:])

    def remove(self, key):
        """Take `key` out, with the comma and the line it was on. A key the file lacks changes nothing."""
        position = next((index for index, member in enumerate(self.members) if member.key == key), None)
        if position is None:
            return
        member = self.members[position]
        if position + 1 < len(self.members):
            self._reparse(self.text[:member.start] + self.text[self.members[position + 1].start:])
        elif position > 0:
            self._reparse(self.text[:self.members[position - 1].end] + self.text[member.end:])
        else:
            self._reparse(self.text[:member.start].rstrip() + self.eol + self.text[member.end:].lstrip())
