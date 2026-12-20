"""Resolve the subset of product tokens the Apple starter draws."""

import design
from errors import ScaffoldError

# An identity supplies defaults. Every entry can be overridden in the product's tokens.
IDENTITIES = {
    "calm-precise": {"spacing": 16, "radius": 12, "motion": "gentle", "rows": "ruled"},
    "playful-kinetic": {"spacing": 20, "radius": 26, "motion": "spring", "rows": "card"},
    "dark-technical": {"spacing": 8, "radius": 4, "motion": "quick", "rows": "ledger"},
}
CHOICES = {
    "button": ("native", "filled", "outline"),
    "motion": ("gentle", "spring", "quick", "none"),
    "layout": ("split", "sidebar", "tabs", "canvas", "feed"),
    "rows": ("card", "ruled", "ledger", "tile"),
    "haptics": ("system", "custom", "off"),
    "loading": ("system", "default", "arcs", "rotatingDots", "flickeringDots", "scalingDots",
                "opacityDots", "equalizer", "growingArc", "growingCircle", "gradient"),
}
NUMBERS = {"spacing": (0, 96), "radius": (0, 100), "type_scale": (75, 175)}
DEFAULT = {
    "spacing": 12, "radius": 10, "type_scale": 100, "face": "",
    "button": "native", "motion": "gentle", "layout": "split", "rows": "card", "haptics": "custom", "loading": "system",
}


def identity_of(spec, catalog):
    name = spec["identity"]
    return catalog.identities.get(name, {"name": name, "settings_entry": "gear", "type_design": "default", "material": "none"})


def resolve(spec):
    """Unknown keys stay in the copied product.json. A known key with a value the starter cannot draw is refused."""
    raw = spec.get("tokens", {})
    result = {**DEFAULT, **IDENTITIES.get(spec["identity"], {})}
    for key, choices in CHOICES.items():
        if key in raw:
            if raw[key] not in choices:
                raise ScaffoldError(f"tokens.{key} is {raw[key]!r}; the starter draws {', '.join(choices)}")
            result[key] = raw[key]
    for key, (low, high) in NUMBERS.items():
        if key in raw:
            if not low <= raw[key] <= high:
                raise ScaffoldError(f"tokens.{key} must be between {low} and {high} for a usable starter layout")
            result[key] = raw[key]
    result["face"] = raw.get("face", "")
    return result


def swift_colors(palette):
    if palette is None:
        return "nil"
    appearances = design.appearances(palette)
    rows = []
    for name in design.APPEARANCES:
        colors = appearances[name]
        values = ", ".join(f"{role}: 0x{colors[role][1:]}" for role in design.ROLES)
        rows.append(f"        Theme.Palette({values})")
    return "[\n" + ",\n".join(rows) + "\n    ]"
