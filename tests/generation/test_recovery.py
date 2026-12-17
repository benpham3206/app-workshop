"""A run of `update` or `adopt` that is cut short can be run again.

`core/specs/FactoryUpdate.tla` proves the rule on a model. These tests cut the real code before
every write it makes, change the factory's output, run again, and compare the result with a
run that was never cut. Left out: a cut inside one write, which `os.replace` rules out.

A builder can also save a file while the tool runs. `update` and `adopt` look at each file again
right before they replace it, and the last tests here change files between the plan and the write.
"""

import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import scaffold  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
MANIFEST = scaffold.MANIFEST
EDITED = "text the builder wrote\n"


class Cut(BaseException):
    """Stands for a crash, a full disk, or Control-C."""


def factory(root, version):
    """Replace the factory's output with one small tree at the given version."""
    if root.exists():
        shutil.rmtree(root)
    for relative in ("docs/A.md", "docs/B.md", "docs/deep/C.md", "docs/D.md"):
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"{relative} at version {version}\n")
    (root / "AGENTS.md").write_text(f"# Generated rules\nRule at version {version}.\n")
    (root / "README.md").write_text("# Generated readme\n")


def snapshot(project):
    return {path.relative_to(project).as_posix(): path.read_bytes()
            for path in sorted(project.rglob("*")) if path.is_file()}


class Recovery(unittest.TestCase):
    def setUp(self):
        self.directory = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.directory)
        self.factory = self.directory / "factory"
        self.config = scaffold.load_config(EXAMPLE)
        build, replace = scaffold.render.build, scaffold.manifest._replace
        self.replace = replace
        self.addCleanup(setattr, scaffold.render, "build", build)
        self.addCleanup(setattr, scaffold.manifest, "_replace", replace)
        scaffold.render.build = lambda spec, starter, temporary, catalog: shutil.copytree(
            self.factory, temporary, dirs_exist_ok=True)

    def cut_before_write(self, number):
        """Let `number - 1` writes through, then stop the run. Returns a count of the writes."""
        writes = []

        def replace(destination, fill):
            writes.append(destination)
            if len(writes) == number:
                raise Cut
            self.replace(destination, fill)

        scaffold.manifest._replace = replace
        return writes

    def uncut(self):
        scaffold.manifest._replace = self.replace

    def generated(self, name):
        """A project at version 1 where the builder edited D and removed C."""
        factory(self.factory, 1)
        project = self.directory / name
        scaffold.generate(self.config, project)
        (project / "docs/D.md").write_text(EDITED)
        (project / "docs/deep/C.md").unlink()
        return project

    def test_a_cut_update_recovers_after_the_factory_changes_again(self):
        writes = self.cut_before_write(0)
        project = self.generated("count")
        factory(self.factory, 2)
        del writes[:]
        scaffold.update(project, apply=True)
        total = len(writes)
        self.assertEqual(total, 6, "one log, four files, one manifest")

        for number in range(1, total + 1):
            with self.subTest(cut_before_write=number):
                self.uncut()
                project = self.generated(f"cut-{number}")
                factory(self.factory, 2)
                self.cut_before_write(number)
                with self.assertRaises(Cut):
                    scaffold.update(project, apply=True)
                self.assertEqual((project / "docs/D.md").read_text(), EDITED)
                json.loads((project / MANIFEST).read_text())

                self.uncut()
                factory(self.factory, 3)
                plan = scaffold.update(project, apply=True)
                self.assertEqual(plan["conflict"], ["docs/D.md"])
                self.assertEqual((project / "docs/D.md").read_text(), EDITED)
                for relative in ("docs/A.md", "docs/B.md", "docs/deep/C.md"):
                    self.assertEqual((project / relative).read_text(), f"{relative} at version 3\n")
                self.assertIn("version 3", (project / "AGENTS.md").read_text())
                again = scaffold.update(project)
                self.assertEqual(again["add"] + again["update"], [])
                self.assertNotIn("pending", json.loads((project / MANIFEST).read_text()))
                self.assertEqual([path.name for path in project.rglob(".scaffold-*")], [])

    def existing(self, name):
        project = self.directory / name
        (project / "Sources").mkdir(parents=True)
        (project / "Sources/main.swift").write_text("print(1)\n")
        (project / "README.md").write_text("# Existing app\n")
        (project / "AGENTS.md").write_text("# Existing rules\nKeep this.\n")
        return project

    def test_a_cut_adopt_ends_where_an_uncut_adopt_ends(self):
        factory(self.factory, 1)
        writes = self.cut_before_write(0)
        whole = self.existing("whole")
        scaffold.adopt(self.config, whole)
        total = len(writes)
        self.assertEqual(total, 7, "one merge, one log, four files, one manifest")
        expected = snapshot(whole)
        self.assertEqual(expected["AGENTS.md"].count(scaffold.manifest.MERGE_HEADING.encode()), 1)

        for number in range(1, total + 1):
            with self.subTest(cut_before_write=number):
                project = self.existing(f"cut-{number}")
                self.cut_before_write(number)
                with self.assertRaises(Cut):
                    scaffold.adopt(self.config, project)
                self.assertEqual((project / "Sources/main.swift").read_text(), "print(1)\n")

                self.uncut()
                if (project / MANIFEST).exists():
                    with self.assertRaisesRegex(scaffold.ScaffoldError, "use update"):
                        scaffold.adopt(self.config, project)
                    scaffold.update(project, apply=True)
                else:
                    scaffold.adopt(self.config, project)
                self.assertEqual(snapshot(project), expected)


    def while_it_runs(self, change):
        """Call `change` once, after the plan is made and before the first file is replaced."""
        done = []

        def replace(destination, fill):
            if destination.name != MANIFEST and not done:
                done.append(change())
            self.replace(destination, fill)

        scaffold.manifest._replace = replace

    def test_an_edit_saved_while_an_update_runs_is_kept_and_reported(self):
        for change, kept in (
            (lambda project: (project / "docs/A.md").write_text(EDITED), EDITED),
            (lambda project: (project / "docs/A.md").unlink(), None),
        ):
            with self.subTest(kept=kept):
                project = self.generated(f"edited-{kept is None}")
                factory(self.factory, 2)
                self.while_it_runs(lambda change=change, project=project: change(project))
                plan = scaffold.update(project, apply=True)
                self.uncut()
                now = (project / "docs/A.md").read_text() if (project / "docs/A.md").exists() else None
                self.assertEqual(now, kept)
                self.assertIn("docs/A.md", plan["conflict"])
                self.assertNotIn("docs/A.md", plan["update"])
                # The rest of the update went on, and the next run says the same about the file.
                self.assertEqual((project / "docs/B.md").read_text(), "docs/B.md at version 2\n")
                again = scaffold.update(project, apply=False)
                self.assertIn("docs/A.md", again["conflict"] + again["add"])
                self.assertNotIn("docs/A.md", again["update"])

    def test_a_file_made_while_an_update_runs_is_kept_and_reported(self):
        project = self.generated("made")
        factory(self.factory, 2)
        self.while_it_runs(lambda: (project / "docs/deep/C.md").write_text(EDITED))
        plan = scaffold.update(project, apply=True)
        self.uncut()
        self.assertEqual((project / "docs/deep/C.md").read_text(), EDITED)
        self.assertIn("docs/deep/C.md", plan["conflict"])
        self.assertNotIn("docs/deep/C.md", plan["add"])
        self.assertIn("docs/deep/C.md", scaffold.update(project, apply=False)["conflict"])

    def test_rules_saved_while_an_app_is_adopted_are_kept_and_appended_to(self):
        factory(self.factory, 1)
        project = self.directory / "merged"
        project.mkdir()
        (project / "AGENTS.md").write_text("original\n")
        saves = iter(["saved while adopting\n", "saved again\n"])

        def replace(destination, fill):
            # The builder saves after adopt read the file and before the merged text takes its place.
            text = next(saves, None) if destination.name == "AGENTS.md" else None
            if text:
                (project / "AGENTS.md").write_text(text)
            self.replace(destination, fill)

        scaffold.manifest._replace = replace
        _, _, merged = scaffold.adopt(self.config, project)
        self.uncut()
        self.assertEqual(merged, ["AGENTS.md"])
        text = (project / "AGENTS.md").read_text()
        self.assertTrue(text.startswith("saved again\n"), text)
        self.assertEqual(text.count(scaffold.manifest.MERGE_HEADING), 1)
        self.assertIn("Rule at version 1.", text)

    def test_a_file_made_while_an_app_is_adopted_is_kept_and_named(self):
        factory(self.factory, 1)
        project = self.directory / "adopted"
        (project / "docs").mkdir(parents=True)
        self.while_it_runs(lambda: (project / "docs/A.md").write_text(EDITED))
        with self.assertRaisesRegex(scaffold.ScaffoldError, r"docs/A\.md"):
            scaffold.adopt(self.config, project)
        self.uncut()
        self.assertEqual((project / "docs/A.md").read_text(), EDITED)
        # Everything else was written, and `update` says what is left.
        self.assertEqual((project / "docs/B.md").read_text(), "docs/B.md at version 1\n")
        plan = scaffold.update(project, apply=False)
        self.assertEqual((plan["conflict"], plan["add"], plan["update"]), (["docs/A.md"], [], []))


if __name__ == "__main__":
    unittest.main()
