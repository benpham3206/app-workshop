"""The apps that the Xcode checks build, one function each. Each writes its app into a folder and returns where it is.

`tooling/xcode_checks.py` takes the digest of every file an app has, so an app here must come out the same each time.
A change that a check makes to its app, such as a planted fault, is made here too, so that the digest covers it.
"""

import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tooling" / "scaffold.py"
EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
# Generating an app takes under a second.
LIMIT = 120

# The questions of the audited app, with the words a person would read.
QUESTIONS = [
    {"id": "goal", "kind": "choice", "title": "What brings you here?", "help": "Pick the closest one.",
     "choices": [{"id": "work", "title": "Work"}, {"id": "home", "title": "Home"}]},
    {"id": "start-date", "kind": "date", "title": "When do you want to start?", "help": "You can change this later."},
    {"id": "name", "kind": "text", "title": "What should we call you?", "help": "This stays on your device.", "optional": True},
]

# Faults in a section at the top of Settings. The gray is a color the app chose, written as numbers so it has no higher
# contrast variant. The label is longer than the row it is fixed to. The button has no name for a person who cannot see
# it. The fixed size does not grow with the text size. The cut-off text fits at the default size and ends in an ellipsis
# at the largest. The three-to-one text is 0x95 gray on white, which is 3.0 to 1 by WCAG's formula, enough for large text
# and not for this. The symbol is as faint and has no words. The text after it is black in both appearances, so
# only dark hides it. The last button is too small to hit, which no picture shows. A section below that one holds a text
# that dark cuts to its first 90 points and that light draws whole. A mask changes no frame and no height, so the dark picture
# still has the elements of the light one in the same places, and the readings take its words from light. Only a comparison
# of the marks in the two pictures finds it.
PLANTED = """
                Section("Planted") {
                    Text("Planted gray").foregroundStyle(Color(white: 0.7))
                    Text("Planted long label that does not fit in the height it is given, so its last words are cut off")
                        .frame(height: 20)
                    Button {} label: { Color.clear.frame(width: 44, height: 44) }
                        .accessibilityIdentifier("Planted nameless button")
                    Text("Planted fixed size").font(.system(size: 17))
                    Text("Planted text cut by an ellipsis at the largest size").lineLimit(1)
                    Text("Planted three to one").foregroundStyle(Color(white: 149 / 255))
                    Button {} label: { Image(systemName: "star").foregroundStyle(Color(white: 0.8)) }
                        .accessibilityLabel("Planted faint symbol")
                    Text("Planted black in dark").foregroundStyle(Color.black)
                    HStack {
                        Text(verbatim: "Beside it")
                        Button {} label: { Color.black.frame(width: 8, height: 8) }.buttonStyle(.borderless)
                            .accessibilityLabel("Planted small target")
                    }
                }
                Section {
                    PlantedCutInDark()
                }"""

PLANTED_VIEW = """/// Whole in light. In dark a mask leaves the first 90 points of it, and its frame is the same.
private struct PlantedCutInDark: View {
    @Environment(\\.colorScheme) private var scheme

    var body: some View {
        Text("Planted cut in dark only, so the last words of it are not drawn")
            .mask(alignment: .leading) { Rectangle().frame(maxWidth: scheme == .dark ? 90 : .infinity) }
    }
}

"""

PHILOSOPHY = {
    "experience": "It is three in the afternoon and your back has been in a chair for five hours. "
                  "One minute later you are standing, breathing slower.",
    "feel": ["calm", "warm"],
    "never": ["a gym app", "neon"],
    "like": ["a paper notebook"],
    "ambitions": ["The phone becomes a breathing light"],
}
# Two directions for the design board, which differ in their type, their colors, and their icon.
DIRECTIONS = [
    {"id": "notebook", "name": "Notebook",
     "type": {"design": "serif", "answers": "a paper notebook", "why": "New York reads like a printed page."},
     "color": {"accent": "#2E6B4F", "neutral": "warm", "answers": "warm", "why": "Green ink on cream paper."},
     "icon": {"idea": "A page corner turned up like a bent knee.", "motifs": ["page", "fold"],
              "answers": "a paper notebook", "why": "The fold is the stretch."}},
    {"id": "instrument", "name": "Instrument",
     "type": {"design": "default", "width": "expanded", "answers": "breathing slower", "why": "Wide letters slow the eye."},
     "color": {"accent": "#FFD400", "neutral": "cool", "answers": "calm", "why": "One bright mark on a quiet dial."},
     "icon": {"idea": "A dial hand at rest.", "motifs": ["dial"], "answers": "calm", "why": "A hand that has stopped."},
     "beyond": [{"idea": "The screen dims to a slow pulse you breathe with, drawn by a shader.",
                 "answers": "the phone becomes a breathing light", "why": "It is the ambition, started small."}]},
]


def _factory(*arguments):
    result = subprocess.run([sys.executable, str(TOOL), *map(str, arguments)], check=False, cwd=ROOT, capture_output=True,
                            text=True, timeout=LIMIT)
    if result.returncode:
        raise RuntimeError(f"tooling/scaffold.py {arguments[0]} failed:\n{result.stdout}{result.stderr}")
    return result.stdout


def generate(folder, **changes):
    """The example with the starter. `changes` replace keys of its product.json."""
    selection = Path(folder) / "selection.json"
    selection.write_text(json.dumps({**json.loads(EXAMPLE.read_text(encoding="utf-8")), **changes}), encoding="utf-8")
    app = Path(folder) / "app"
    _factory("generate", "--config", selection, "--output", app, "--starter", "apple")
    return app


def edit(path, old, new):
    text = path.read_text(encoding="utf-8")
    if text.count(old) != 1:
        raise RuntimeError(f"{path.name} has {text.count(old)} of the place this edit goes: {old}")
    path.write_text(text.replace(old, new), encoding="utf-8")


def _remove_audit_sources(app):
    """Only the audited and planted fixtures run the audit tests."""
    for name in ("AccessibilityAuditTests.swift", "AuditMeasurementTests.swift", "AuditMeasurements.swift", "AuditRun.swift"):
        (app / "AppUITests" / name).unlink()


def _keep_readings_sources(app):
    """The audit runs UI tests. Its unit-test bundle supplies only the readings code."""
    readings = {"Screens.swift", "ScreenDrawing.swift", "FirstRunShots.swift", "WindowPicture.swift"}
    other_tests = app.parent / "other-unit-tests"
    other_tests.mkdir()
    for source in (app / "AppTests").glob("*.swift"):
        if source.name not in readings:
            source.rename(other_tests / source.name)


def audited(folder):
    """Four modules, whose screens the audit and the readings walk."""
    app = generate(folder, platforms=["ios"], modules=["first-run", "badges", "mascot", "app-intents"], first_run=QUESTIONS)
    _keep_readings_sources(app)
    return app


def planted(folder):
    """An app with no module and the planted faults."""
    app = generate(folder, platforms=["ios"], modules=[])
    edit(app / "App" / "AboutView.swift", "                AppSettings()", PLANTED.strip("\n"))
    edit(app / "App" / "AboutView.swift", "struct AboutView: View {", PLANTED_VIEW + "struct AboutView: View {")
    edit(app / "AppTests" / "Screens.swift", "    static var all: [Screen] {",
         '    static var all: [Screen] { everyScreen.filter { $0.name == "Settings" } }\n\n'
         "    private static var everyScreen: [Screen] {")
    edit(app / "AppUITests" / "AccessibilityAuditTests.swift", '["Version", "Your Data", "Crash Reports"]',
         '["Version", "Planted cut in dark only"]')
    _keep_readings_sources(app)
    return app


def every(folder, *, translucent_window=False):
    """Every module and sensor the starter has code for, and one first-run question of each kind, so a build covers all of it."""
    platforms = ["ios", "ipados", "macos", "watchos"]
    catalog = json.loads((ROOT / "config" / "capabilities" / "sensors.json").read_text(encoding="utf-8"))["sensors"]
    sensors = {sensor["id"]: "Places a note where you are standing." for sensor in catalog if set(sensor["platforms"]).intersection(platforms)}
    questions = [
        {"id": "goal", "kind": "choice", "title": "What brings you here?", "help": "Pick one.", "choices": [{"id": "work", "title": "Work"}]},
        {"id": "start", "kind": "date", "title": "When do you start?", "help": "Change it later."},
        {"id": "name", "kind": "text", "title": "What should we call you?", "optional": True},
        {"id": "age", "kind": "age", "title": "How old are you?", "age_gates": [13, 18]},
        {"id": "birthday", "kind": "birth-date", "title": "When is your birthday?", "why": "The summary is made on the birthday."},
    ]
    modules = json.loads((ROOT / "config" / "catalog.json").read_text(encoding="utf-8"))["modules"]
    app = generate(folder, platforms=platforms, sensors=sensors, first_run=questions, options={}, philosophy=PHILOSOPHY,
                   modules=sorted(modules), translucent_window=translucent_window,
                   links={"privacy": "https://example.com/privacy/", "support": "https://example.com/support/"})
    _remove_audit_sources(app)
    (app / "design" / "directions.json").write_text(json.dumps({"schema_version": 1, "directions": DIRECTIONS}), encoding="utf-8")
    return app


def measured(folder):
    """The widgets and Live Activity modules, because a UI test fails when the app's extension crashes."""
    app = generate(folder, platforms=["ios"], modules=["widgets", "active-activity"])
    _remove_audit_sources(app)
    return app


def _another_character(app):
    """The app target must compile with a new character and no Dew code. Keep Dew's own tests on the Mac too."""
    tests = app / "AppTests" / "MascotPlayTests.swift"
    host = next(line for line in tests.read_text(encoding="utf-8").splitlines() if line.startswith("@testable import "))
    for name in ("MascotPlay.swift", "MascotArt.swift"):
        source = app / "Shared" / name
        test_source = source.rename(tests.parent / name)
        edit(test_source, "import SwiftUI\n", f"import SwiftUI\n{host}\n")
    edit(tests.parent / "MascotPlay.swift", "struct MascotCharacter: View", "struct DewCharacter: View")
    edit(tests, "struct MascotPlayTests {", 'struct MascotPlayTests {\n    @Test func anotherCharacterReplacesDewInTheApp() {\n'
         '        #expect(MascotCharacter.name == "Sunny")\n    }\n')
    (app / "Shared" / "Character.swift").write_text(
        'import SwiftUI\n\nstruct MascotCharacter: View {\n    static let name = "Sunny"\n\n    let mood: MascotMood\n\n    var body: some View {\n'
        '        Image(systemName: mood == .sorry ? "cloud.rain" : "sun.max")\n    }\n}\n', encoding="utf-8")


def _edited_scene(app):
    """The builder edited the scene, so `update` keeps it and changes the file it calls.
    The scene calls a function that the older factory had as a plain one, and the new file has to keep that call working."""
    scene = app / "App" / "AppMain.swift"
    edit(scene, "WindowGroup(id: AppWindow.results) {", 'WindowGroup("My notes", id: AppWindow.results) {')
    edited = scene.read_text(encoding="utf-8")
    if "\n        CrashReports.shared.start()\n" not in edited:
        raise RuntimeError("AppMain.swift no longer calls CrashReports.shared.start() as a plain function, so this app proves nothing.")
    older = app / "App" / "CrashReports.swift"
    older.write_text("final class CrashReports { static let shared = CrashReports(); func start() {} }\n", encoding="utf-8")
    record = app / ".apple-scaffold.json"
    manifest = json.loads(record.read_text(encoding="utf-8"))
    manifest["files"]["App/CrashReports.swift"] = hashlib.sha256(older.read_bytes()).hexdigest()
    record.write_text(json.dumps(manifest), encoding="utf-8")
    _factory("update", "--project", app, "--apply")
    if scene.read_text(encoding="utf-8") != edited or "await startAndWait()" not in older.read_text(encoding="utf-8"):
        raise RuntimeError("update did not keep the edited scene and write the new CrashReports.swift, so this app proves nothing.")


def native(folder):
    """The all-module app with a translucent Mac window, edited scene, and replacement character."""
    app = every(folder, translucent_window=True)
    _edited_scene(app)
    _remove_audit_sources(app)
    _another_character(app)
    return app


EVERY_APP = {function.__name__: function for function in (audited, planted, every, measured, native)}


def clone(source, target):
    """Copy an app with its build. On a Mac's own disk the copy shares the files until one is written, and takes no time."""
    flags = ["-c", "-R"] if sys.platform == "darwin" else ["-R"]
    target.parent.mkdir(parents=True, exist_ok=True)
    result = subprocess.run(["cp", *flags, f"{source}{os.sep}", str(target)], check=False, capture_output=True, text=True, timeout=5 * LIMIT)
    if result.returncode:
        raise RuntimeError(f"The app was not copied: {result.stderr}")
