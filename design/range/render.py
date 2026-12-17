#!/usr/bin/env python3
"""Render the generated Mac starter offscreen, with no window or device."""

import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "tooling"))

from generate import starter  # noqa: E402
from validate import contracts  # noqa: E402

PRODUCTS = {
    "stillroom": ("light", "The rain let up", "A walk before breakfast", "First frost"),
    "switchyard": ("light", "Reconcile incoming batches", "Index the last export", "Check the queue"),
    "pocket-zoo": ("light", "An otter named Pip", "Two sleepy red pandas", "Milo the meerkat"),
    "folio": ("light", "A room for listening", "The city after the rain", "Reading the coast"),
    "signal-room": ("dark", "Loopback available", "Channel 04 sampled", "Local capture ready"),
}


def render(name, scratch, output, catalog):
    app = scratch / name
    subprocess.run(
        [sys.executable, str(ROOT / "tooling/scaffold.py"), "generate",
         "--config", str(HERE / f"{name}.json"), "--starter", "apple", "--output", str(app)],
        check=True, timeout=30,
    )
    plan = json.loads((app / "resources/plan.json").read_text(encoding="utf-8"))
    flags = starter.conditions(plan, starter.read_definition("apple"))
    sources = sorted((*app.glob("App/**/*.swift"), *app.glob("Shared/**/*.swift")))
    entry = app / "App/AppMain.swift"
    # Use the generated settings and scene code without calling the real app entry point.
    entry.write_text(entry.read_text(encoding="utf-8").replace("@main\n", "", 1), encoding="utf-8")
    subprocess.run(
        ["xcrun", "--sdk", "macosx", "metal", str(app / "App/Materials.metal"), "-o", str(app / "default.metallib")],
        check=True, timeout=60,
    )
    exe = app / "render"
    subprocess.run(
        ["xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", "-swift-version", "6",
         "-default-isolation", "MainActor", "-target", "arm64-apple-macos26.0",
         "-enable-upcoming-feature", "InferIsolatedConformances",
         "-enable-upcoming-feature", "NonisolatedNonsendingByDefault",
         *[argument for flag in flags for argument in ("-D", flag)],
         *map(str, sources), str(HERE / "Render.swift"), "-o", str(exe)],
        check=True, timeout=180,
    )
    folder = output / name
    folder.mkdir(parents=True, exist_ok=True)
    subprocess.run([str(exe), str(folder), *PRODUCTS[name]], check=True, timeout=30)


def main():
    scratch, output = map(lambda name: Path(name).resolve(), sys.argv[1:3])
    catalog = contracts.load()
    for name in sys.argv[3:] or PRODUCTS:
        render(name, scratch, output, catalog)


if __name__ == "__main__":
    main()
