import re
import tempfile
import unittest
from pathlib import Path

from test_scaffold import EXAMPLE, ROOT, invoke


class WorkflowSecurity(unittest.TestCase):
    def test_factory_and_generated_workflows_pin_actions_and_set_permissions(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "app"
            generated = invoke("generate", "--config", EXAMPLE, "--output", app, "--starter", "apple")
            self.assertEqual(generated.returncode, 0, generated.stderr)
            workflows = [
                ROOT / ".github/workflows/ci.yml",
                app / ".github/workflows/ci.yml",
                app / ".github/workflows/app-tests.yml",
            ]
            for workflow in workflows:
                with self.subTest(workflow=workflow):
                    text = workflow.read_text()
                    self.assertRegex(text, r"(?m)^permissions:[ \t]*(?:\{[^\n]*\}|read-all|\n[ \t]+[\w-]+: +\w+)",
                                     "Set explicit workflow token permissions.")
                    for use in re.finditer(r"(?m)^( *)-?[ \t]*uses:[ \t]*(\S+)([^\n]*)", text):
                        ref = use[2].strip("'\"")
                        if ref.startswith("./"):
                            continue
                        with self.subTest(action=ref):
                            self.assertRegex(ref, r"@[0-9a-fA-F]{40}$", "Pin remote actions to a publisher's full commit SHA.")
                            self.assertRegex(use[3], r"^\s*#\s*\S+", "Record the publisher release beside its SHA.")
                            if ref.startswith("actions/checkout@"):
                                tail = text[use.end():].splitlines()
                                nearest_step = next((i for i, line in enumerate(tail)
                                                     if line.strip() and len(line) - len(line.lstrip()) <= len(use[1])), len(tail))
                                self.assertRegex("\n".join(tail[:nearest_step]),
                                                 r"(?m)^\s+persist-credentials:[ \t]*false[ \t]*$",
                                                 "Read-only checkout steps must release the Git credentials.")
