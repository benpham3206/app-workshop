#!/usr/bin/env python3
"""Draw each material recipe into identities.png, others.jpg, and finishes.jpg in this folder, or in the folder given
as the one argument. Needs macOS, Xcode, and the Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`).

It compiles the starter's shaders and material code with `Render.swift`, so the pictures show what an app ships.
It exits with an error if a recipe draws nothing, if a material changes a pixel of the message over it, or if the two
settings of a showpiece look the same.
"""

import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "tooling"))

import materials  # noqa: E402
from validate import contracts  # noqa: E402

STARTER = ROOT / "templates" / "starters" / "apple"
# Each showpiece at two settings, to show what a knob or an input does: the recipe, the appearance it is shown in, and
# for each setting a caption, the knobs changed on its finish, and the tilt.
SHOWPIECES = [
    ("sunset", "dark", ("sun 4 degrees", {"sun": 4}, (0, 0)), ("sun 25 degrees", {"sun": 25}, (0, 0))),
    ("holofoil", "dark", ("tipped left", {}, (-0.3, -0.2)), ("tipped right", {}, (0.4, 0.25))),
    ("leather", "dark", ("lamp upper left", {}, (0, 0)), ("lamp lower right", {"angle": 135}, (0, 0))),
    ("arcade", "dark", ("flat tube", {"curve": 0}, (0, 0)), ("curved tube", {"curve": 100}, (0, 0))),
]


def shot(catalog, name, scheme, setting):
    caption, knobs, (x, y) = setting
    layers = [{**layer, **knobs} if "finish" in layer else layer for layer in catalog.materials[name]["layers"]]
    return (f'Shot(caption: "{name}: {caption}", layers: {materials.swift(layers)}, '
            f"tilt: CGSize(width: {x}, height: {y}), scheme: .{scheme})")


def recipes_swift(catalog):
    """The recipes as Swift, through the same code that writes `Product.material`."""
    identities = {identity["material"]: name for name, identity in catalog.identities.items() if identity["material"] != materials.NONE}

    def listed(names):
        rows = []
        for name in names:
            caption = f"{identities[name]}: {name}" if name in identities else name
            rows.append(f'        ("{caption}", {materials.swift(catalog.materials[name]["layers"])}),')
        return "[\n" + "\n".join(rows) + "\n    ]"

    others = [name for name in catalog.materials if name not in identities]
    pairs = ",\n".join(f"        ({shot(catalog, name, scheme, first)}, {shot(catalog, name, scheme, second)})"
                       for name, scheme, first, second in SHOWPIECES)
    return (f"import SwiftUI\n\nenum Recipes {{\n    static let identities: [(caption: String, layers: [MaterialLayer])] = {listed(identities)}\n"
            f"    static let others: [(caption: String, layers: [MaterialLayer])] = {listed(others)}\n"
            f"    static let showpieces: [(Shot, Shot)] = [\n{pairs},\n    ]\n}}\n")


def main():
    catalog = contracts.load()
    output = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else HERE
    with tempfile.TemporaryDirectory() as folder:
        build = Path(folder)
        (build / "Recipes.swift").write_text(recipes_swift(catalog), encoding="utf-8")
        # The default shader library of a command line tool is the default.metallib beside it.
        subprocess.run(["xcrun", "--sdk", "macosx", "metal", str(STARTER / "App" / "Materials.metal"),
                        "-o", str(build / "default.metallib")], check=True)
        subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", "-swift-version", "6",
                        "-default-isolation", "MainActor", "-target", "arm64-apple-macos26.0",
                        *sorted(str(path) for path in (STARTER / "Shared" / "Materials").glob("*.swift")),
                        str(HERE / "Render.swift"), str(build / "Recipes.swift"), "-o", str(build / "render")], check=True)
        return subprocess.run([str(build / "render"), str(output)], check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
