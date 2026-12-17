"""Contracts, the product spec, the resolved plan, and the checks that read them.

`test_scaffold.py` covers generation and `test_update_histories.py` covers builder files.
This file covers the data in between: a contract that breaks its schema is refused, a
selection resolves to one plan, an old selection migrates, and a generated app's
`make check` fails when its code and its plan disagree.
"""

import copy
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402
from generate import resolve  # noqa: E402
from validate import contracts, product, schema  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
FULL = ROOT / "examples" / "every-field"
V1 = {"schema_version": 1, "project": {"name": "Neutral Preview", "slug": "neutral-preview"},
      "identity": "playful-kinetic", "platforms": ["ios", "ipados", "watchos"], "modules": ["active-activity", "widgets"]}


def spec(**changes):
    base = {"schema_version": 2, "product": {"name": "Case", "slug": "case"}, "identity": "calm-precise",
            "platforms": ["ios"], "modules": []}
    return {**base, **changes}


def check(project, *arguments):
    import contextlib
    import io
    import readiness
    argv = ["--project", str(project), *map(str, arguments)]
    stdout, stderr = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
        code = readiness.main(argv)
    return subprocess.CompletedProcess([sys.executable, str(project / "tools" / "readiness.py"), *argv],
                                       code, stdout.getvalue(), stderr.getvalue())


class Contracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()

    def test_the_design_pages_are_what_the_data_renders(self):
        import design_guide
        for path, render in design_guide.PAGES.items():
            self.assertEqual(path.read_text(), render(self.catalog), f"{path.name} is stale; run make design-guide")

    def test_the_bad_behavior_list_may_not_call_a_fault_caught_by_what_is_not_there(self):
        rules, pages = self.catalog.apple_rules, {page["slug"] for page in self.catalog.hig["pages"]}
        for change in ({"by": ["tooling/gone.py"]}, {"rules": ["no-such-rule"]}, {"by": []}, {"how": "person", "note": ""}):
            bad = copy.deepcopy(self.catalog.bad)
            bad["met"][0]["app"].update(change)
            with self.assertRaises(ScaffoldError, msg=change):
                contracts._check_bad_behavior(bad, rules, pages)

    def test_contracts_name_only_known_things(self):
        for module in self.catalog.modules.values():
            for option in module["options"]:
                for use in option["data"]:
                    self.assertIn(use["type"], self.catalog.data_types)
        self.assertEqual(len(self.catalog.data_types), 35)
        self.assertEqual(len(self.catalog.purposes), 6)
        self.assertTrue(all(item["manifest_key"].startswith("NSPrivacyCollectedDataType")
                            for item in self.catalog.data_types.values()))

class ProductSpec(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()

    def rejects(self, value, expected, catalog=None):
        with self.assertRaises(ScaffoldError) as caught:
            product.validate(value, catalog or self.catalog)
        self.assertIn(expected, str(caught.exception))

    def test_examples_and_presets_are_valid(self):
        for path in sorted((ROOT / "examples").glob("*/product.json")):
            product.load(path, self.catalog)
        with tempfile.TemporaryDirectory() as directory:
            for name in self.catalog.presets:
                output = Path(directory) / f"{name}.json"
                scaffold.init(name, "From Preset", "from-preset", output)
                written = product.load(output, self.catalog)
                self.assertEqual(written["modules"], self.catalog.presets[name]["modules"])
                with self.assertRaises(ScaffoldError):
                    scaffold.init(name, "From Preset", "from-preset", output)
            with self.assertRaises(ScaffoldError):
                scaffold.init("no-such-preset", "X", "x", Path(directory) / "x.json")

    def test_requires_and_conflicts_are_enforced(self):
        catalog = copy.deepcopy(self.catalog)
        catalog.modules["widgets"]["requires"] = ["app-intents"]
        catalog.modules["share"]["conflicts"] = ["sync"]
        self.rejects(spec(modules=["widgets"]), "widgets requires app-intents; add it to modules", catalog)
        product.validate(spec(modules=["widgets", "app-intents"]), catalog)
        self.rejects(spec(modules=["share", "sync"]), "share conflicts with sync; select one", catalog)

class Plan(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()
        cls.full = resolve.resolve(product.load(FULL / "product.json", cls.catalog), cls.catalog)

    def test_the_committed_plan_is_what_the_factory_resolves(self):
        """A contract change shows up as a diff in examples/every-field/plan.json. Run `make example-plan`."""
        self.assertEqual(json.loads((FULL / "plan.json").read_text()), self.full)
        again = resolve.resolve(product.load(FULL / "product.json", self.catalog), self.catalog)
        self.assertEqual(json.dumps(again), json.dumps(self.full))

    def test_every_plan_holds_to_the_plan_schema(self):
        """The plan is the interface web-workshop reads, so its shape is a contract too."""
        plan_schema = json.loads((ROOT / "core" / "contracts" / "plan.schema.json").read_text())
        for path in sorted((ROOT / "examples").glob("*/product.json")):
            plan = resolve.resolve(product.load(path, self.catalog), self.catalog)
            self.assertEqual(schema.problems(plan, plan_schema), [], path)
        for name, preset in self.catalog.presets.items():
            plan = resolve.resolve(spec(platforms=preset["platforms"], modules=preset["modules"], options=preset["options"]), self.catalog)
            self.assertEqual(schema.problems(plan, plan_schema), [], name)
        every = spec(platforms=list(self.catalog.platforms), modules=list(self.catalog.modules))
        for module in self.catalog.modules.values():
            for option in module["options"]:
                chosen = {**every, "options": {module["id"]: option["id"]}}
                self.assertEqual(schema.problems(resolve.resolve(chosen, self.catalog), plan_schema), [], option["id"])
        without_gates = {key: value for key, value in self.full.items() if key != "gates"}
        self.assertEqual(schema.problems(without_gates, plan_schema), ["the file is missing gates"])

class UpdateFromTheSpec(unittest.TestCase):
    def generate(self, directory, config=EXAMPLE, starter=None):
        output = Path(directory) / "app"
        arguments = ["generate", "--config", str(config), "--output", str(output)]
        self.assertEqual(scaffold.main(arguments + (["--starter", starter] if starter else [])), 0)
        return output

    def test_a_version_1_project_migrates_on_update(self):
        with tempfile.TemporaryDirectory() as directory:
            output = self.generate(directory)
            # Put the project back to what an older factory left: a version 1 manifest and no spec or plan.
            manifest_path = output / scaffold.MANIFEST
            manifest = json.loads(manifest_path.read_text())
            manifest["selection"] = copy.deepcopy(V1)
            for relative in ("resources/plan.json", "resources/rules.json", "docs/engineering/RESOLVED-PLAN.md"):
                (output / relative).unlink()
                del manifest["files"][relative]
            (output / "product.json").unlink()
            manifest_path.write_text(json.dumps(manifest))
            self.assertEqual(check(output).returncode, 2)
            dry = scaffold.update(output)
            self.assertEqual(sorted(dry["add"]), ["docs/engineering/RESOLVED-PLAN.md", "product.json",
                                                  "resources/plan.json", "resources/rules.json"])
            self.assertFalse(dry["reselected"])
            self.assertFalse((output / "product.json").exists())
            scaffold.update(output, apply=True)
            self.assertEqual(json.loads(manifest_path.read_text())["selection"], json.loads(EXAMPLE.read_text()))
            self.assertEqual(json.loads((output / "product.json").read_text()), json.loads(EXAMPLE.read_text()))
            self.assertEqual(check(output).returncode, 0, check(output).stdout)
            self.assertEqual(scaffold.update(output), {"add": [], "update": [], "conflict": [], "retired": [],
                                                       "diffs": [], "reselected": False,
                                                       "retired_starter": None, "starter": None, "unbuilt": [],
                                                       "unbuildable": None, "floors": []})

    def test_editing_product_json_reselects_without_touching_edits(self):
        with tempfile.TemporaryDirectory() as directory:
            output = self.generate(directory)
            brief = output / "docs" / "product" / "BRIEF.md"
            brief.write_text("The builder's brief.\n")
            chosen = json.loads((output / "product.json").read_text())
            chosen["modules"] = ["commerce", "widgets"]
            chosen["options"] = {"commerce": "revenuecat"}
            # Any formatting the builder likes: update reads the file and never rewrites it.
            (output / "product.json").write_text(json.dumps(chosen))
            stale = check(output)
            self.assertEqual(stale.returncode, 2)
            self.assertIn("product.json changed after resources/plan.json was resolved", stale.stdout)

            dry = scaffold.update(output)
            self.assertTrue(dry["reselected"])
            self.assertIn("modules/commerce/CONTRACT.md", dry["add"])
            self.assertIn("docs/quality/gates.json", dry["update"])
            self.assertEqual(dry["retired"], ["modules/active-activity/CONTRACT.md"])
            self.assertNotIn("product.json", dry["add"] + dry["update"] + dry["conflict"])
            scaffold.update(output, apply=True)
            self.assertEqual((output / "product.json").read_text(), json.dumps(chosen))
            self.assertEqual(brief.read_text(), "The builder's brief.\n")
            self.assertTrue((output / "modules" / "active-activity" / "CONTRACT.md").is_file())  # retired, never deleted
            gates = [gate["id"] for gate in json.loads((output / "docs" / "quality" / "gates.json").read_text())["gates"]]
            self.assertIn("commerce-purchase-paths", gates)
            self.assertNotIn("active-activity-ends", gates)
            self.assertEqual(json.loads((output / scaffold.MANIFEST).read_text())["selection"]["modules"], ["commerce", "widgets"])
            self.assertEqual(check(output).returncode, 0, check(output).stdout)

    def test_an_invalid_product_json_stops_update_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as directory:
            output = self.generate(directory)
            before = {path: path.read_bytes() for path in output.rglob("*") if path.is_file()}
            (output / "product.json").write_text('{"schema_version": 2, "modules": ["teleport"]}')
            before[output / "product.json"] = (output / "product.json").read_bytes()
            with self.assertRaises(ScaffoldError) as caught:
                scaffold.update(output, apply=True)
            self.assertIn("product.json:", str(caught.exception))
            self.assertEqual({path: path.read_bytes() for path in output.rglob("*") if path.is_file()}, before)

if __name__ == "__main__":
    unittest.main()
