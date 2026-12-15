"""An app made by a released version takes an update to today's code.

Each version tag's own code makes the app, from that version's own example products. An app that nobody
edited must become, byte for byte, the app a new builder gets today. An app whose builder edited a file
must keep that file and name it as a conflict. GOAL.md promises both.

The tests read the tags, so a checkout without them skips with the reason. The CI workflow fetches them.
"""

import io
import json
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

import limits
from test_changelog import tagged_versions

ROOT = Path(__file__).resolve().parents[2]
RECORD = ".apple-scaffold.json"
PRODUCTS = ("neutral-preview", "every-field")


def factory(root, *arguments):
    return subprocess.run([sys.executable, str(root / "tooling/scaffold.py"), *map(str, arguments)], capture_output=True, text=True,
                          check=False, timeout=limits.TOOL)


def files(app):
    """Every file's bytes. The record's keys may be in another order, so it is compared as JSON."""
    found = {path.relative_to(app).as_posix(): path.read_bytes() for path in app.rglob("*") if path.is_file()}
    return {**found, RECORD: json.loads(found[RECORD])}


class FromEachRelease(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.versions = tagged_versions() or []
        if not cls.versions:
            raise unittest.SkipTest("this checkout has no version tags; fetch them with `git fetch --tags`")
        directory = tempfile.TemporaryDirectory()
        cls.addClassCleanup(directory.cleanup)
        cls.folder = Path(directory.name).resolve()
        cls.released = {}
        for version in cls.versions:
            packed = subprocess.run(["git", "archive", "--format=zip", f"v{version}"], cwd=ROOT, capture_output=True, check=True, timeout=limits.GIT)
            cls.released[version] = cls.folder / version
            with zipfile.ZipFile(io.BytesIO(packed.stdout)) as archive:
                archive.extractall(cls.released[version])

    def app(self, version, product, name):
        """An app of `product`, made by the code of `version`."""
        root = self.released[version]
        app = self.folder / f"{version}-{product}-{name}"
        made = factory(root, "generate", "--config", root / "examples" / product / "product.json", "--output", app, "--starter", "apple")
        self.assertEqual(made.returncode, 0, made.stdout + made.stderr)
        return app

    def each(self, check):
        for version in self.versions:
            for product in PRODUCTS:
                with self.subTest(version=version, product=product):
                    check(version, product)

    def test_an_app_nobody_edited_becomes_the_app_a_new_builder_gets(self):
        def check(version, product):
            app = self.app(version, product, "untouched")
            # The new app is made from the product as it was. From the updated one, a fault in it would be in both apps.
            product_before = self.folder / f"{version}-{product}.json"
            product_before.write_bytes((app / "product.json").read_bytes())
            updated = factory(ROOT, "update", "--project", app, "--apply")
            self.assertEqual(updated.returncode, 0, updated.stdout + updated.stderr)
            self.assertIn(" 0 conflict(s) ", updated.stdout)
            fresh = self.folder / f"{version}-{product}-fresh"
            made = factory(ROOT, "generate", "--config", product_before, "--output", fresh, "--starter", "apple")
            self.assertEqual(made.returncode, 0, made.stdout + made.stderr)
            old, new = files(app), files(fresh)
            self.assertEqual(sorted(set(old) ^ set(new)), [], "one of the two apps has a file the other lacks")
            self.assertEqual([path for path in new if old[path] != new[path]], [], "a file is not the one a new app gets")

        self.each(check)

    def test_a_builder_s_edit_is_kept_and_named_and_a_second_update_changes_nothing(self):
        def check(version, product):
            app = self.app(version, product, "edited")
            edited, added = app / "App/RootView.swift", app / "App/Mine.swift"
            edited.write_text(edited.read_text(encoding="utf-8") + "\n// The builder's own line.\n", encoding="utf-8")
            added.write_text("enum Mine {}\n", encoding="utf-8")
            before = edited.read_bytes()
            updated = factory(ROOT, "update", "--project", app, "--apply")
            self.assertEqual(updated.returncode, 0, updated.stdout + updated.stderr)
            self.assertIn("conflict  App/RootView.swift", updated.stdout)
            self.assertIn(" 1 conflict(s) ", updated.stdout)
            self.assertEqual(edited.read_bytes(), before)
            self.assertEqual(added.read_text(encoding="utf-8"), "enum Mine {}\n")
            after = files(app)
            again = factory(ROOT, "update", "--project", app, "--apply")
            self.assertEqual(again.returncode, 0, again.stdout + again.stderr)
            self.assertIn("Applied 0 change(s); 1 conflict(s) ", again.stdout)
            self.assertEqual(files(app), after)

        self.each(check)


if __name__ == "__main__":
    unittest.main()
