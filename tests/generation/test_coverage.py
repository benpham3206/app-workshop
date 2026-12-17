import tempfile
import unittest
from pathlib import Path

from test_scaffold import ROOT
import coverage_check
from validate import contracts


class CoverageExamples(unittest.TestCase):
    def test_covered_core_capability_generates_without_optional_switches(self):
        inventory = contracts.read("config/coverage/inventory.json")
        saved = contracts.read("config/coverage/lists.json")
        catalog = contracts.load()
        capabilities, present = coverage_check.check_inventory(ROOT, inventory, saved, set(catalog.modules))
        example = {"id": "list", "name": "Example list", "example": "examples/kinds/list/product.json", "needs": ["records"]}
        with tempfile.TemporaryDirectory() as output:
            counts, projects = coverage_check.check_examples(
                ROOT, {"app_categories": [example]}, capabilities, present, catalog, Path(output),
            )
            self.assertEqual(counts["app_categories"], (1, 0, 0))
            [(project, scheme)] = projects
            self.assertEqual(scheme, "List")
            self.assertTrue((project / "App.xcodeproj/project.pbxproj").is_file())
