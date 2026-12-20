"""The material a product draws behind its empty list and first run: layers applied in order.

A layer is a texture, which paints ink, or a finish, which takes everything before it as a relief and lights it,
splits light into colors on it, or shows it on a screen. `design/materials/recipes.json` holds the named recipes. An
identity names one. `material` in product.json takes a recipe's name, "none", or a list of layers of the builder's
own. The shaders are `App/Materials.metal` in the starter.
"""

NONE = "none"
TEXTURES = ("grain", "cloud", "lines", "dots", "cells", "waves")
# The knobs each texture or finish reads, besides `strength` and, for a texture, `ink`.
KNOBS = {
    "grain": ("scale",),
    "cloud": ("scale", "stretch", "angle"),
    "lines": ("scale", "weight", "angle"),
    "dots": ("scale", "weight", "angle", "wave"),
    "cells": ("scale", "weight"),
    "waves": ("scale", "angle", "bend"),
    "light": ("sun", "angle", "depth", "gloss"),
    "foil": ("pitch", "angle", "depth", "gloss"),
    "screen": ("curve", "fringe", "lines", "glow"),
}
# The knobs a texture or finish cannot draw without.
NEEDED = {
    "grain": ("strength", "scale"),
    "cloud": ("strength", "scale"),
    "lines": ("strength", "scale", "weight"),
    "dots": ("strength", "scale", "weight"),
    "cells": ("strength", "scale", "weight"),
    "waves": ("strength", "scale"),
    "light": ("sun", "angle", "depth"),
    "foil": ("pitch",),
    "screen": ("curve",),
}
# The lowest and highest value of each knob, and why. Every number is an integer.
RANGES = {
    "strength": (1, 100, "a percentage"),
    "scale": (1, None, "points, and finer than one shimmers"),
    "weight": (1, 100, "a percentage of scale"),
    "stretch": (1, None, "how many times longer than wide"),
    "wave": (0, 100, "a percentage of the dot's size"),
    "bend": (0, 200, "a percentage of scale that a ridge is pushed out of line"),
    "sun": (1, 90, "degrees above the horizon"),
    "depth": (0, 200, "points of height where the ink is solid"),
    "gloss": (0, 100, "a percentage"),
    "pitch": (300, 2000, "grooves to the millimeter, and outside this range no visible color leaves the foil"),
    "curve": (0, 100, "a percentage"),
    "fringe": (0, 8, "points, and wider splits the image in three"),
    "lines": (2, 16, "points between scanlines"),
    "glow": (0, 100, "a percentage"),
}


def problems(layers, where):
    """What is wrong with a list of layers that the schema cannot say. `where` names the list in each sentence."""
    found = []
    textured = False
    for index, layer in enumerate(layers):
        name = f"{where}[{index}]"
        if ("texture" in layer) == ("finish" in layer):
            found.append(f"{name}: a layer is one texture or one finish")
            continue
        kind = layer.get("texture", layer.get("finish"))
        if "texture" in layer:
            common, textured = ("texture", "ink", "strength"), True
        else:
            common = ("finish", "strength")
            if not textured:
                found.append(f"{name}: {kind} needs a texture before it to work on")
        unread = [key for key in layer if key not in (*common, *KNOBS[kind])]
        if unread:
            found.append(f"{name}: {kind} does not read {', '.join(unread)}; it reads {', '.join((*common[1:], *KNOBS[kind]))}")
        missing = [key for key in NEEDED[kind] if key not in layer]
        if missing:
            found.append(f"{name}: {kind} needs {', '.join(missing)}")
        for key, (low, high, meaning) in RANGES.items():
            if key in layer and key in (*common, *KNOBS[kind]) and (layer[key] < low or (high is not None and layer[key] > high)):
                bounds = f"from {low} to {high}" if high is not None else f"at least {low}"
                found.append(f"{name}.{key} must be {bounds}: it is {meaning}")
    return found


def layers_of(spec, identity, recipes):
    """The layers this product draws: its own choice, or else its identity's. None at all for "none"."""
    chosen = spec.get("tokens", {}).get("material", spec.get("material", identity["material"]))
    if isinstance(chosen, list):
        return chosen
    recipe = recipes.get(chosen)
    return recipe["layers"] if recipe else []


def _number(value):
    return f"{value:g}"


def _layer(layer):
    """One layer as the Swift that `Product.material` lists. Lengths become points and percentages a share of 1."""

    def number(key, otherwise=0):
        return _number(layer.get(key, otherwise))

    def share(key, otherwise=0):
        return _number(layer.get(key, otherwise) / 100)

    kind = layer.get("texture", layer.get("finish"))
    thickness = _number(layer.get("scale", 0) * layer.get("weight", 0) / 100)
    value = {
        "grain": lambda: f".grain(size: {number('scale')})",
        "cloud": lambda: f".cloud(size: {number('scale')}, stretch: {number('stretch', 1)}, angle: {number('angle')})",
        "lines": lambda: f".lines(spacing: {number('scale')}, width: {thickness}, angle: {number('angle')})",
        "dots": lambda: f".dots(spacing: {number('scale')}, diameter: {thickness}, angle: {number('angle')}, wave: {share('wave')})",
        "cells": lambda: f".cells(size: {number('scale')}, bevel: {thickness})",
        "waves": lambda: f".waves(size: {number('scale')}, angle: {number('angle')}, bend: {share('bend')})",
        "light": lambda: f".light(sun: {number('sun')}, angle: {number('angle')}, depth: {number('depth')}, gloss: {share('gloss')})",
        "foil": lambda: f".foil(pitch: {number('pitch')}, angle: {number('angle')}, depth: {number('depth')}, gloss: {share('gloss')})",
        "screen": lambda: (f".screen(curve: {share('curve')}, fringe: {number('fringe')}, lines: {number('lines', 4)}, "
                           f"glow: {share('glow')})"),
    }[kind]()
    if "finish" in layer:
        return f".finish({value}, strength: {share('strength', 100)})"
    return f".texture({value}, ink: .{layer.get('ink', 'text')}, strength: {share('strength')})"


def swift(layers):
    if not layers:
        return "[]"
    return "[\n" + "\n".join(f"        {_layer(layer)}," for layer in layers) + "\n    ]"
