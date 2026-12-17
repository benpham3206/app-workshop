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
            workflows = {
                ROOT / ".github/workflows/ci.yml": {"verify", "lint", "python", "verify-mac", "verify-xcode", "verify-watch", "specs"},
                ROOT / ".github/workflows/coverage-build.yml": {"build"},
                ROOT / ".github/workflows/apple-guidance.yml": {"hig", "sdk"},
                app / ".github/workflows/ci.yml": {"check"},
                app / ".github/workflows/app-tests.yml": {"test"},
            }
            for workflow, expected_jobs in workflows.items():
                with self.subTest(workflow=workflow):
                    text = workflow.read_text()
                    self.assertRegex(text, r"(?m)^permissions:[ \t]*(?:\{[^\n]*\}|read-all|\n[ \t]+[\w-]+: +\w+)",
                                     "Set explicit workflow token permissions.")
                    jobs = re.split(r"(?m)^  ([\w-]+): *$", text.split("\njobs:\n", 1)[1])
                    self.assertCountEqual(jobs[1::2], expected_jobs)
                    for name, job in zip(jobs[1::2], jobs[2::2]):
                        with self.subTest(job=name):
                            if name == "verify":
                                self.assertIn("    needs: [lint, python, specs, verify-mac, verify-xcode, verify-watch]\n", job)
                            self.check_steps(job, checkouts_expected=int(name != "verify"))

    def check_steps(self, job, checkouts_expected):
        # Accept only the block steps these workflows use. An unfamiliar step needs review.
        steps = job.split("\n    steps:\n", 1)[1]
        checkouts = 0
        for step in re.split(r"(?m)^      - ", steps):
            if not step.strip():
                continue
            self.assertRegex(step, r"^(name|uses|run): ", "Use block steps so each action can be checked.")
            for line in step.splitlines():
                if "uses:" not in line:
                    continue
                action = re.fullmatch(r"(?:        )?uses: +([^ ]+) *(#.*)?", line)
                if action is None:
                    self.fail(line)
                ref = action[1].strip("'\"")
                if ref.startswith("./"):
                    continue
                self.assertRegex(ref, r"@[0-9a-fA-F]{40}$", "Pin remote actions to a full commit SHA.")
                self.assertRegex(action[2] or "", r"^#\s*\S+", "Record the release beside its SHA.")
                if ref.startswith("actions/checkout@"):
                    checkouts += 1
                    self.assertRegex(step, r"(?m)^        with:\n          persist-credentials: false *$")
        self.assertEqual(checkouts, checkouts_expected, "Every job except the gate must check out the repository once.")


