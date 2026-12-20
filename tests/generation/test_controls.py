"""Check that a control has its name on screen, and that focus and the caret stay in view."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
from readiness import apple_source, control_source  # noqa: E402
from validate import contracts  # noqa: E402


class Controls(unittest.TestCase):
    def test_control_rules(self):
        slider = 'Section {\n    Slider(value: $level) { Text("Level") }\n}'
        hidden = 'VStack {\n    Toggle("Level", isOn: $on).labelsHidden()\n}'
        cases = (
            (slider, [(2, "control-unnamed")]),
            (slider.replace("Section {", 'Section("Level") {'), []),
            (slider + ' header: { Text("Level") }', []),
            ('VStack {\n    Text("Level")\n    HStack { Slider(value: $level) }\n}', []),
            ('LabeledContent("Level") { Slider(value: $level) }', []),
            ('Form { Slider(value: $level) { Text("Level") } minimumValueLabel: { Text("Off") } '
             'maximumValueLabel: { Text("Full") } }', []),
            (hidden, [(2, "control-unnamed")]),
            (hidden.replace("VStack {", 'HStack {\n    Text("Level")'), []),
            # With no container in the file, the screen that shows the control may name it.
            ('var body: some View { Slider(value: $level) { Text("Level") } }', []),
            ('knob.accessibilityRepresentation { VStack { Slider(value: $level) } }', []),
            (slider.replace("\n}", " // allow control-unnamed: The screen title names it.\n}"), []),
            ('TextField("Name", text: $name).focusEffectDisabled()', [(1, "focus-hidden")]),
            ("list.focusEffectDisabled(false)", []),
            ('TextField("Name", text: $name).tint(.clear)', [(1, "focus-hidden")]),
            ('Button("Go") { go() }.tint(.clear)', []),
        )
        for source, expected in cases:
            with self.subTest(source=source):
                self.assertEqual(list(control_source(source)), expected)

    def test_starter_names_every_control(self):
        starter = ROOT / "templates" / "starters" / "apple"
        findings = [(path.relative_to(starter), finding) for path in starter.rglob("*.swift")
                    for finding in control_source(path.read_text(encoding="utf-8"))]
        self.assertEqual(findings, [])

    def test_a_design_rule_reads_no_test_code_and_no_system_it_does_not_speak_of(self):
        rules = contracts.load().apple_rules["rules"]
        thin = "Text(word).font(.body.weight(.thin))"
        self.assertEqual([found[1] for found in apple_source(thin, rules)], ["light-weight"])
        self.assertEqual(list(apple_source(thin, rules, test=True)), [])
        tabs = "TabView {\n" + '    Tab("T", systemImage: "circle") { Screen() }\n' * 6 + "}"
        self.assertEqual([found[1] for found in apple_source(tabs, rules)], ["tab-overflow"])
        self.assertEqual(list(apple_source(f"#if os(macOS)\n{tabs}\n#endif", rules)), [])


if __name__ == "__main__":
    unittest.main()
