"""Scratch only: generate the apps the hanging and failing tests build, into a folder that stays."""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"


def generate(directory, name, **changes):
    config = {**json.loads(EXAMPLE.read_text()), **changes}
    selection = directory / f"{name}.json"
    selection.write_text(json.dumps(config))
    output = directory / name
    subprocess.run([sys.executable, str(ROOT / "tooling" / "scaffold.py"), "generate", "--config", str(selection),
                    "--output", str(output), "--starter", "apple"], cwd=ROOT, check=True)
    return output


directory = Path(sys.argv[1])
directory.mkdir(parents=True, exist_ok=True)

mascot = generate(directory, "mascot", platforms=["macos"], modules=["mascot"], options={}, sensors={})
for path in ("Shared/MascotPlay.swift", "Shared/MascotArt.swift", "AppTests/MascotPlayTests.swift"):
    (mascot / path).unlink()
(mascot / "Shared" / "Character.swift").write_text(
    'import SwiftUI\n\nstruct MascotCharacter: View {\n    static let name = "Sunny"\n\n    let mood: MascotMood\n\n    var body: some View {\n'
    '        Image(systemName: mood == .sorry ? "cloud.rain" : "sun.max")\n    }\n}\n')

generate(directory, "plain", platforms=["macos"], modules=[], options={}, sensors={})

platforms = ["ios", "ipados", "macos", "watchos"]
catalog = json.loads((ROOT / "config" / "capabilities" / "sensors.json").read_text())["sensors"]
sensors = {sensor["id"]: "Places a note where you are standing." for sensor in catalog
           if set(sensor["platforms"]).intersection(platforms)}
generate(directory, "every", platforms=platforms, modules=["active-activity", "widgets"], options={}, sensors=sensors)
