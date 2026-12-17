#!/usr/bin/env python3
"""Draw each material recipe into identities.png and others.png in this folder. Needs macOS, Xcode, and the Metal
Toolchain (`xcodebuild -downloadComponent MetalToolchain`).

It compiles the starter's shaders and material code with `Render.swift`, so the pictures show what an app ships.
It exits with an error if a recipe draws nothing, or if a material changes a pixel of the message over it.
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
    return (f"enum Recipes {{\n    static let identities: [(caption: String, layers: [TextureLayer])] = {listed(identities)}\n"
            f"    static let others: [(caption: String, layers: [TextureLayer])] = {listed(others)}\n}}\n")


def main():
    catalog = contracts.load()
    with tempfile.TemporaryDirectory() as folder:
        build = Path(folder)
        (build / "Recipes.swift").write_text(recipes_swift(catalog), encoding="utf-8")
        # The default shader library of a command line tool is the default.metallib beside it.
        subprocess.run(["xcrun", "--sdk", "macosx", "metal", str(STARTER / "App" / "Textures.metal"),
                        "-o", str(build / "default.metallib")], check=True)
        subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", "-swift-version", "6",
                        "-default-isolation", "MainActor", "-target", "arm64-apple-macos26.0",
                        *sorted(str(path) for path in (STARTER / "Shared" / "Materials").glob("*.swift")),
                        str(HERE / "Render.swift"), str(build / "Recipes.swift"), "-o", str(build / "render")], check=True)
        return subprocess.run([str(build / "render"), str(HERE)], check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
