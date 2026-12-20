"""Check the Swift shapes with a visible cause, motion and Liquid Glass, and the starter that ships them."""

import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
from readiness import apple_rules, glass_source, motion_source  # noqa: E402


class Motion(unittest.TestCase):
    def test_motion_rules(self):
        overlay = """List { Text("Title") }
            .overlay { if empty { Text("Nothing yet") } }
        """
        branch = """struct Screen: View {
            @State private var ready = false
            var body: some View {
                Group {
                    if ready { Text("Ready") }
                }
            }
        }"""
        cases = (
            (overlay, [(2, "motion-scroll-overlay")]),
            (overlay.replace('Text("Nothing yet")', 'Text("Nothing yet").moves(with: pull)')
             + ".reportsPull(to: pull)", []),
            (branch, [(5, "motion-conditional")]),
            (branch.replace('                }\n            }',
                            '                }.phaseMotion(value: ready)\n            }'), []),
            ("Screen().transaction { $0.disablesAnimations = true }", [(1, "motion-disabled")]),
            ('Text(".transaction { $0.animation = nil }")', []),
            ("Screen().transaction { $0.animation = nil } // allow motion-disabled: This follows keyboard input.", []),
            ('Button("Start") { Task { await start() } }', [(1, "action-unseen")]),
            ('Button("Start", role: .destructive) {\n    Task {\n        await start()\n    }\n}', [(1, "action-unseen")]),
            ("Button {\n    Task { await start() }\n} label: {\n    Text(\"Start\")\n}", [(1, "action-unseen")]),
            ('Button(action: { Task { await start() } }) { Text("Start") }', [(1, "action-unseen")]),
            ('Button("Start") { start() }', []),
            ('ActionButton("Start") { await start(); return .done }', []),
            ('Button("Done") { Task { await done() } } // allow action-unseen: The screen shows finishing and closes.', []),
            ('ActivityConfiguration(for: Run.self) { _ in ProgressView() }', [(1, "motion-still-spinner")]),
            ('struct Glance: Widget {\n    var row: some View { ProgressView("Loading") }\n}', [(2, "motion-still-spinner")]),
            ('DynamicIsland { ProgressView().progressViewStyle(.linear) }', []),
            ('DynamicIsland { ProgressView(value: 0.4); ProgressView(timerInterval: span) }', []),
            ('struct Screen: View { var body: some View { ProgressView() } }', []),
            ('DynamicIsland { ProgressView() } // allow motion-still-spinner: A test draws the still ring.', []),
        )
        for source, expected in cases:
            with self.subTest(source=source):
                self.assertEqual(list(motion_source(source)), expected)

    def test_glass_rules(self):
        glass_row = 'List {\n  Button("Add") {}.buttonStyle(.glass)\n}'
        cases = (
            (glass_row, [(2, "glass-in-list")]),
            (glass_row.replace(".glass)", ".bordered)"), []),
            (glass_row.replace("(.glass)", "(.glass)  // allow glass-in-list: The row floats over a map."), []),
            ('Form {\n  Section {\n    Text("Name").glassEffect()\n  }\n}', [(3, "glass-in-list")]),
            ('List(items) { item in Text(item.name) }\n  .glassEffect()', [(2, "glass-in-list")]),
            ('HStack {\n  Text("One").glassEffect()\n}\n.glassEffect()', [(2, "glass-on-glass")]),
            ('Button {} label: {\n  Image(systemName: "star").glassEffect()\n}\n.buttonStyle(.glass)',
             [(2, "glass-on-glass")]),
            ('GlassEffectContainer {\n  HStack {\n    Button("One") {}.buttonStyle(.glass)\n'
             '    Button("Two") {}.buttonStyle(.glassProminent)\n  }\n}\n.buttonStyle(.glass)', []),
            ('Form {\n  Text("Name")\n}\n.safeAreaBar(edge: .bottom) {\n  Button("Next") {}.buttonStyle(.glassProminent)\n}',
             []),
            ('List {\n  NavigationLink {\n    Text("Map").glassEffect()\n  } label: { Text("Map") }\n}', []),
            ('List {\n  Text("Name").sheet(isPresented: $shows) { Text("Over").glassEffect() }\n}', []),
            ('List {\n  Text("Name").glassEffect(.identity)\n}', []),
            ('Text("One").glassEffect().overlay { Text("Two").glassEffect() }', [(1, "glass-on-glass")]),
            ('List { NavigationLink(value: 1) { Text("Map").glassEffect() } }', [(1, "glass-in-list")]),
            ('List { NavigationLink { D() } label: { Text("Map").glassEffect() } }', [(1, "glass-in-list")]),
            ('List { Menu { Button("A") {} } label: { Text("M").glassEffect() } }', [(1, "glass-in-list")]),
            ('List { Text("Name").glassEffect(isOn ? .regular : .identity) }', [(1, "glass-in-list")]),
        )
        for source, expected in cases:
            with self.subTest(source=source):
                self.assertEqual(list(glass_source(source)), expected)
                if any(rule_id == "glass-on-glass" for _, rule_id in expected):
                    with tempfile.TemporaryDirectory() as directory:
                        root = Path(directory)
                        swift = root / "Screen.swift"
                        swift.write_text(source, encoding="utf-8")
                        self.assertEqual([finding.level for finding in apple_rules(root, {}, [swift])], ["note"])

    def test_starter_with_every_module(self):
        starter = ROOT / "templates" / "starters" / "apple"
        findings = [(path.relative_to(starter), finding) for path in starter.rglob("*.swift")
                    for check in (motion_source, glass_source) for finding in check(path.read_text(encoding="utf-8"))]
        self.assertEqual(findings, [])
