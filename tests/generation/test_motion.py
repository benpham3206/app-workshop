"""Check the Swift shapes with a visible cause and the starter that ships them."""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
from readiness import motion_source  # noqa: E402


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
        )
        for source, expected in cases:
            with self.subTest(source=source):
                self.assertEqual(list(motion_source(source)), expected)

    def test_starter_with_every_module(self):
        starter = ROOT / "templates" / "starters" / "apple"
        findings = [(path.relative_to(starter), finding) for path in starter.rglob("*.swift")
                    for finding in motion_source(path.read_text(encoding="utf-8"))]
        self.assertEqual(findings, [])
