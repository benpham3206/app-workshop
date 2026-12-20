"""`tools/readiness.py --json`: findings an agent can act on without reading a sentence.

The document is held to `core/contracts/findings.schema.json`. An id is a promise to whoever
reads it: HELD and RULE_IDS list every one, so renaming one is a visible change.
"""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import limits  # noqa: E402
import scaffold  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
SCHEMA = ROOT / "core" / "contracts" / "findings.schema.json"
PROJECT = "App.xcodeproj/project.pbxproj"
CHECKLIST = "docs/release/CHECKLIST.md"

# A palette whose quiet text does not read, with an accent that reads only as a large label in Dark.
FAINT = {
    "light": {"page": "#FFFFFF", "surface": "#F6F3EC", "line": "#DCD6C8", "quiet": "#9A9A9A",
              "text": "#0E0E0D", "accent": "#C83E2B"},
    "dark": {"page": "#0E0E0D", "surface": "#1C1C1A", "line": "#3A3936", "quiet": "#DCD6C8",
             "text": "#F6F3EC", "accent": "#C83E2B"},
}
def git(app, *arguments):
    subprocess.run(["git", "-C", str(app), *arguments], check=True, capture_output=True, timeout=limits.GIT)


def run(app, *arguments, env=None):
    return subprocess.run([sys.executable, str(app / "tools" / "readiness.py"), *arguments],
                          check=False, cwd=app, capture_output=True, text=True, env=env, timeout=limits.TOOL)


def edit(app, relative, old, new):
    path = app / relative
    text = path.read_text(encoding="utf-8")
    assert old in text, f"{relative} has no {old!r}"
    path.write_text(text.replace(old, new, 1), encoding="utf-8")


def rewrite(app, relative, change):
    path = app / relative
    data = json.loads(path.read_text(encoding="utf-8"))
    change(data)
    path.write_text(json.dumps(data), encoding="utf-8")


def reviewed(app):
    edit(app, CHECKLIST, "| Reviewed for this release | No |", "| Reviewed for this release | Yes |")


class App(unittest.TestCase):
    """A starter app with the mascot, whose art is a placeholder, staged in Git."""

    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory()
        config = Path(cls.directory.name) / "selection.json"
        config.write_text(json.dumps({**json.loads(EXAMPLE.read_text()), "modules": ["mascot"], "options": {}}))
        cls.template = Path(cls.directory.name) / "app"
        assert scaffold.main(["generate", "--config", str(config), "--output", str(cls.template), "--starter", "apple"]) == 0
        git(cls.template, "init", "--quiet")
        git(cls.template, "add", ".")

    @classmethod
    def tearDownClass(cls):
        cls.directory.cleanup()

    def app(self, tracked=True):
        """A fresh copy of the app, with or without its Git repository."""
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        app = Path(directory.name) / "app"
        shutil.copytree(self.template, app, ignore=None if tracked else shutil.ignore_patterns(".git"))
        return app

if __name__ == "__main__":
    unittest.main()
