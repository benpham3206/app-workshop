"""The material a product draws behind its empty list and first run: small textures, stacked in order.

`design/materials/recipes.json` holds the named recipes. An identity names one. `material` in product.json takes a
recipe's name, "none", or a list of layers of the builder's own. The textures are `App/Textures.metal` in the starter.
"""

NONE = "none"
# The knobs each texture reads, besides `texture`, `ink`, and `strength`, which every layer takes.
KNOBS = {
    "grain": ("scale",),
    "cloud": ("scale", "stretch", "angle"),
    "lines": ("scale", "weight", "angle"),
    "dots": ("scale", "weight", "angle", "wave"),
}
# The knobs a texture cannot draw without.
NEEDED = {"grain": ("scale",), "cloud": ("scale",), "lines": ("scale", "weight"), "dots": ("scale", "weight")}
# The lowest and highest value of each knob, and why. Every number is an integer.
RANGES = {
    "strength": (1, 100, "a percentage of the ink's opacity"),
    "scale": (1, None, "points, and finer than one shimmers"),
    "weight": (1, 100, "a percentage of scale"),
    "stretch": (1, None, "how many times longer than wide"),
    "wave": (0, 100, "a percentage of the dot's size"),
}


def problems(layers, where):
    """What is wrong with a list of layers that the schema cannot say. `where` names the list in each sentence."""
    found = []
    for index, layer in enumerate(layers):
        name, texture = f"{where}[{index}]", layer["texture"]
        unread = [key for key in layer if key not in ("texture", "ink", "strength", *KNOBS[texture])]
        if unread:
            found.append(f"{name}: {texture} does not read {', '.join(unread)}. It takes {', '.join(KNOBS[texture])}")
        missing = [key for key in NEEDED[texture] if key not in layer]
        if missing:
            found.append(f"{name}: {texture} needs {', '.join(missing)}")
        for key, (low, high, meaning) in RANGES.items():
            if key in layer and (layer[key] < low or (high is not None and layer[key] > high)):
                bounds = f"from {low} to {high}" if high is not None else f"at least {low}"
                found.append(f"{name}.{key} must be {bounds}: it is {meaning}")
    return found


def layers_of(spec, identity, recipes):
    """The layers this product draws: its own choice, or else its identity's. None at all for "none"."""
    chosen = spec.get("material", identity["material"])
    if isinstance(chosen, list):
        return chosen
    return [] if chosen == NONE else recipes[chosen]["layers"]


def _number(value):
    return f"{value:g}"


def _layer(layer):
    """One layer as the Swift that `Product.material` lists. Lengths become points and percentages a share of 1."""
    scale, angle = _number(layer["scale"]), _number(layer.get("angle", 0))
    thickness = _number(layer["scale"] * layer.get("weight", 0) / 100)
    texture = {
        "grain": f".grain(size: {scale})",
        "cloud": f".cloud(size: {scale}, stretch: {_number(layer.get('stretch', 1))}, angle: {angle})",
        "lines": f".lines(spacing: {scale}, width: {thickness}, angle: {angle})",
        "dots": f".dots(spacing: {scale}, diameter: {thickness}, angle: {angle}, wave: {_number(layer.get('wave', 0) / 100)})",
    }[layer["texture"]]
    return f"TextureLayer(texture: {texture}, ink: .{layer.get('ink', 'text')}, strength: {_number(layer['strength'] / 100)})"


def swift(layers):
    if not layers:
        return "[]"
    return "[\n" + "\n".join(f"        {_layer(layer)}," for layer in layers) + "\n    ]"
