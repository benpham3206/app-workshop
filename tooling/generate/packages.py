"""Validate and select the local Swift packages a starter can ship."""

import json
import re
from pathlib import Path

from errors import ScaffoldError

INDEX = Path(__file__).resolve().parents[2] / "config" / "third-party.json"
LICENSES = {"MIT", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "Zlib"}


def selected(source, spec, tokens, platforms, starter):
    """Read the pins and select packages by module, sensor, or resolved token."""
    if starter != "apple":
        return []
    entries = json.loads(INDEX.read_text(encoding="utf-8"))
    folders = source / "Packages"
    actual = {f"Packages/{path.name}" for path in folders.iterdir()} if folders.exists() else set()
    registered = {entry["path"] for entry in entries}
    if actual != registered:
        raise ScaffoldError(f"Local package folders and pins differ: {', '.join(sorted(actual ^ registered))}")
    if len(registered) != len(entries) or len({entry["id"] for entry in entries}) != len(entries):
        raise ScaffoldError("Local package pins repeat a path or id")
    chosen = []
    for entry in entries:
        path = source / entry["path"]
        if path.is_symlink() or any(not (path / name).is_file() or (path / name).is_symlink()
                                    for name in ("Package.swift", "LICENSE")):
            raise ScaffoldError(f"{entry['path']} needs its original Package.swift and LICENSE")
        if entry["license"] not in LICENSES or not re.fullmatch(r"[a-f0-9]{40}", entry["commit"]):
            raise ScaffoldError(f"{entry['path']} needs an allowed license and a full commit hash")
        if any(item.is_symlink() for item in path.rglob("*")):
            raise ScaffoldError(f"{entry['path']} must contain only local files")
        license_text = (path / "LICENSE").read_bytes().decode("utf-8")
        if not license_text.strip():
            raise ScaffoldError(f"{entry['path']}/LICENSE is empty")
        selection = entry["selection"]
        if "module" in selection:
            enabled = selection["module"] in spec["modules"]
        elif "sensor" in selection:
            enabled = selection["sensor"] in spec.get("sensors", {})
        else:
            key = selection["token"]
            value = spec.get("tokens", {}).get(key, tokens.get(key))
            enabled = value not in (None, selection["except"]) if "except" in selection else value == selection["value"]
        supported = [platform for platform in platforms if platform["id"] in entry["platforms"]]
        if enabled and supported:
            chosen.append({**entry, "license_text": license_text,
                           "sdks": sorted({sdk for platform in supported for sdk in platform["build"]["sdks"]})})
    return chosen
