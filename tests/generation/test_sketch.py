"""Reading a Sketch document into product.json.

A builder draws on Apple's UI kit in Sketch, and `tooling/sketch.py` reads the saved file into the
project. These tests open the fixture document that `tests/fixtures/sketch/look.py` zips, so they
need no running Sketch. They check that the colors and type reach `product.json`, that a text color
below the contrast floor is refused with its ratio, that a second read changes nothing, and that a
value the builder set by hand survives.
"""

import contextlib
import io
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
sys.path.insert(0, str(ROOT / "tests" / "fixtures" / "sketch"))
import look  # noqa: E402
import sketch  # noqa: E402
from validate import contracts, product  # noqa: E402
import limits  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
LIGHT = {"page": "#FFFFFF", "surface": "#F2F2F7", "line": "#C6C6C8", "text": "#000000", "quiet": "#636369", "accent": "#0066CC"}
DARK = {"page": "#000000", "surface": "#1C1C1E", "line": "#38383A", "text": "#FFFFFF", "quiet": "#8D8D93", "accent": "#4DA3FF"}


class Project:
    """A project folder with the neutral example's product.json and a fixture document beside it."""

    def __init__(self, spec=None, **changes):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name)
        self.spec_path = self.root / "product.json"
        if spec is None:
            shutil.copyfile(EXAMPLE, self.spec_path)
        else:
            self.spec_path.write_text(json.dumps(spec, indent=2) + "\n")
        self.document = look.write(self.root / "Look.sketch", **changes)

    def read(self):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = sketch.main([str(self.document), "--project", str(self.root)])
        return code, out.getvalue() + err.getvalue()

    def spec(self):
        return json.loads(self.spec_path.read_text())

    def close(self):
        self.folder.cleanup()


def example(**fields):
    return {**json.loads(EXAMPLE.read_text()), **fields}


def without(names):
    return {name: value for name, value in look.SWATCHES.items() if name not in names}


class ReadTests(unittest.TestCase):
    def project(self, spec=None, **changes):
        project = Project(spec, **changes)
        self.addCleanup(project.close)
        return project

    def test_the_fixture_colors_and_type_reach_product_json(self):
        project = self.project()
        code, report = project.read()
        self.assertEqual(code, 0, report)
        spec = project.spec()
        self.assertEqual(spec["tokens"], {"light": LIGHT, "dark": DARK})
        self.assertEqual(spec["sketch"]["document"], "Look.sketch")
        self.assertEqual(spec["sketch"]["type"], [
            {"style": "01 LargeTitle/1 Default", "font": "SFPro-Regular", "size": 34, "line_height": 41, "design": "default"},
            {"style": "06 Body/1 Default", "font": "SFPro-Regular", "size": 17, "line_height": 22, "design": "default"},
            {"style": "09 Footnote/1 Default", "font": "SFPro-Regular", "size": 13, "line_height": 18, "design": "default"},
            {"style": "Brand/Display", "font": "Brand-Regular", "size": 28},
        ])
        self.assertEqual(spec["sketch"]["contrast"], {"light_contrast": {"text": "#000000", "accent": "#004C99"}})
        product.validate(spec, contracts.load())

    def test_the_report_names_each_thing_it_looked_for_and_did_not_find(self):
        code, report = self.project().read()
        self.assertEqual(code, 0, report)
        self.assertIn("Not found: Accent/Dark - Increase Contrast", report)
        self.assertIn("Not found: Labels/Dark - Increase Contrast/1 Primary", report)
        self.assertIn("Labels/Light/2 Secondary has alpha 0.8", report)

    def test_a_font_the_system_does_not_ship_is_reported_with_its_fallback(self):
        code, report = self.project().read()
        self.assertEqual(code, 0, report)
        self.assertIn("Brand/Display uses Brand-Regular, which is not a system font", report)
        self.assertIn("default system font", report)
        self.assertNotIn("06 Body/1 Default uses", report)

    def test_a_text_color_below_the_floor_is_refused_with_both_colors_and_the_ratio(self):
        project = self.project(swatches={**look.SWATCHES, "Labels/Light/1 Primary": (150, 150, 150, 1)})
        before = project.spec_path.read_bytes()
        code, report = project.read()
        self.assertEqual(code, 1, report)
        self.assertIn("text #969696 on page #FFFFFF reads 2.957852178:1", report)
        self.assertIn("below 4.5:1", report)
        self.assertEqual(project.spec_path.read_bytes(), before)

    def test_a_drawn_increase_contrast_color_is_held_to_the_floor(self):
        project = self.project(swatches={**look.SWATCHES, "Accent/Light - Increase Contrast": (120, 170, 230, 1)})
        code, report = project.read()
        self.assertEqual(code, 1, report)
        self.assertIn("Light, Increase Contrast. accent as text #78AAE6 on page #FFFFFF", report)

    def test_a_second_read_changes_nothing(self):
        project = self.project()
        self.assertEqual(project.read()[0], 0)
        first = project.spec_path.read_bytes()
        written = project.spec_path.stat().st_mtime_ns
        code, report = project.read()
        self.assertEqual(code, 0, report)
        self.assertEqual(project.spec_path.read_bytes(), first)
        self.assertEqual(project.spec_path.stat().st_mtime_ns, written)
        self.assertIn("product.json already matches", report)

    def test_a_value_set_by_hand_that_the_document_does_not_carry_is_kept(self):
        hand = {"light": {**LIGHT, "accent": "#8A3B12"}, "dark": {**DARK, "accent": "#FF9F0A"}}
        project = self.project(example(tokens=hand, site={"home": "page"}), swatches=without({"Accent/Dark"}))
        code, report = project.read()
        self.assertEqual(code, 0, report)
        spec = project.spec()
        self.assertEqual(spec["tokens"]["dark"]["accent"], "#FF9F0A")
        self.assertEqual(spec["tokens"]["light"]["accent"], "#0066CC")
        self.assertEqual(spec["site"], {"home": "page"})
        self.assertIn("Kept tokens.dark.accent", report)

    def test_without_a_whole_palette_no_tokens_are_written(self):
        project = self.project(swatches=without({"Accent/Dark"}))
        code, report = project.read()
        self.assertEqual(code, 0, report)
        spec = project.spec()
        self.assertNotIn("tokens", spec)
        self.assertIn("Did not write tokens", report)
        self.assertIn("Not found: Accent/Dark", report)
        self.assertEqual(spec["sketch"]["type"][1]["style"], "06 Body/1 Default")

    def test_a_display_p3_document_gives_no_colors(self):
        project = self.project(color_space=2)
        code, report = project.read()
        self.assertEqual(code, 0, report)
        self.assertNotIn("tokens", project.spec())
        self.assertIn("Display P3", report)

    def test_the_icon_frame_is_reported_against_icon_composer(self):
        code, report = self.project().read()
        self.assertEqual(code, 0, report)
        self.assertIn("App Icon is 1024 by 1024", report)
        self.assertIn("1 Sun has a shadow", report)
        self.assertIn("3 Name is text", report)

    def test_a_file_that_is_not_a_sketch_document_is_refused(self):
        project = self.project()
        project.document.write_text("not a zip")
        before = project.spec_path.read_bytes()
        code, report = project.read()
        self.assertEqual(code, 1)
        self.assertIn("is not a Sketch document", report)
        self.assertEqual(project.spec_path.read_bytes(), before)

    def test_make_reads_a_document_into_a_project(self):
        project = self.project()
        result = subprocess.run(["make", "--no-print-directory", "sketch-read", f"SKETCH={project.document}",
                                 f"PROJECT={project.root}"], check=False, cwd=ROOT, capture_output=True, text=True, timeout=limits.TOOL)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(project.spec()["tokens"]["light"], LIGHT)


if __name__ == "__main__":
    unittest.main()
