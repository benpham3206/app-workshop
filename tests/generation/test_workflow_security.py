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
                ROOT / ".github/workflows/ci.yml": {"verify", "verify-xcode", "specs"},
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
                    for name, job in zip(jobs[1::2], jobs[2::2], strict=True):
                        with self.subTest(job=name):
                            self.check_steps(job)

    def check_steps(self, job):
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
        self.assertEqual(checkouts, 1, "Each job must check out the repository once.")


class DependabotConfig(unittest.TestCase):
    # GitHub's Dependabot options reference, read on 2026-12-14, lists these keys:
    # https://docs.github.com/en/code-security/dependabot/working-with-dependabot/dependabot-options-reference
    # Python has no YAML reader, so this reads the keys of the block style the file uses.
    ALLOWED = {
        "": {"version", "updates", "registries", "multi-ecosystem-groups"},
        "updates": {"package-ecosystem", "directory", "directories", "schedule", "allow", "assignees",
                    "commit-message", "cooldown", "exclude-paths", "groups", "ignore",
                    "insecure-external-code-execution", "labels", "milestone", "multi-ecosystem-group",
                    "open-pull-requests-limit", "pull-request-branch-name", "rebase-strategy", "registries",
                    "target-branch", "vendor", "versioning-strategy"},
        "schedule": {"interval", "day", "time", "timezone", "cronjob"},
        "group": {"applies-to", "dependency-type", "exclude-patterns", "group-by", "patterns", "update-types"},
    }

    def test_dependabot_proposes_monthly_grouped_action_updates_with_documented_keys(self):
        text = (ROOT / ".github/dependabot.yml").read_text()
        parents = []
        for line in text.splitlines():
            key = re.match(r"^( *)(- )?([\w-]+):", line)
            if line.lstrip().startswith("#") or not key:
                continue
            depth = len(key[1]) + len(key[2] or "")
            parents = [(d, k) for d, k in parents if d < depth]
            parent = parents[-1][1] if parents else ""
            scope = "group" if len(parents) >= 2 and parents[-2][1] == "groups" else parent
            if parent != "groups" and scope in self.ALLOWED:
                self.assertIn(key[3], self.ALLOWED[scope], f"{key[3]} under {parent or 'the top'}")
            parents.append((depth, key[3]))
        self.assertRegex(text, r"(?m)^version: 2$")
        self.assertEqual(re.findall(r"package-ecosystem: *(\S+)", text), ["github-actions"])
        self.assertRegex(text, r"(?m)^ +interval: monthly$")
        self.assertRegex(text, r"(?m)^    directory: /$", "Read the repository's root.")
        groups = re.findall(r"(?m)^      ([\w-]+):\n        patterns: (\[.*\])\n        update-types: (\[.*\])$", text)
        self.assertEqual(groups, [("minor-and-patch", '["*"]', "[minor, patch]"), ("major", '["*"]', "[major]")],
                         "Propose minor and patch updates in one group and major updates in another, each for every action.")
