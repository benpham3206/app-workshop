"""Each checkpoint in RELEASE.md has the six parts that the file's own list names.

A checkpoint sets the bar before its work starts. A missing part is a bar nobody set.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PARTS = ("A builder can", "Pieces", "Checks", "Review", "Decisions", "The tag")
SAMPLE = """## Checkpoint 9.9

**A builder can** do one new thing.

### Pieces

| Piece | The test that fails without it |
| --- | --- |
| A piece | Its test |

### Checks

None has run.

### Review

Not done.

### Decisions

- Decision: one call.

### The tag

Not given.
"""
CUTS = {
    "A builder can": "**A builder can** do one new thing.\n",
    "Pieces": "| Piece | The test that fails without it |\n",
    "Checks": "### Checks\n\nNone has run.\n",
    "Review": "### Review\n\nNot done.\n",
    "Decisions": "- Decision: one call.\n",
    "The tag": "### The tag\n\nNot given.\n",
}


def checkpoints(text):
    return dict(re.findall(r"^## Checkpoint (\d+(?:\.\d+)+)[^\n]*\n(.*?)(?=^## |\Z)", text, re.M | re.S))


def missing_parts(body):
    intro, *rest = re.split(r"^### (.+)\n", body, flags=re.M)
    sections = {rest[i].strip(): rest[i + 1].strip() for i in range(0, len(rest), 2)}
    found = {
        "A builder can": re.search(r"^\*\*A builder can\*\* \S", intro, re.M),
        "Pieces": re.search(r"^\|.*The test that fails without it.*\n\|[ \t:|-]+\n\|[ \t]*[^|\s]",
                            sections.get("Pieces", ""), re.M | re.I),
        "Checks": sections.get("Checks"),
        "Review": sections.get("Review"),
        "Decisions": re.search(r"^- Decision: \S", sections.get("Decisions", ""), re.M),
        "The tag": sections.get("The tag"),
    }
    return [part for part in PARTS if not found[part]]


class Checkpoints(unittest.TestCase):
    text = (ROOT / "RELEASE.md").read_text(encoding="utf-8")

    def test_the_list_near_the_top_names_the_six_parts_in_order(self):
        section = re.search(r"^## What every checkpoint holds\n(.*?)(?=^## )", self.text, re.M | re.S)
        if section is None:
            self.fail("RELEASE.md has no '## What every checkpoint holds' section")
        self.assertEqual(tuple(re.findall(r"^\d+\. \*\*(.+?)\.\*\*", section.group(1), re.M)), PARTS)

    def test_each_checkpoint_has_the_six_parts(self):
        found = checkpoints(self.text)
        self.assertTrue(found, "RELEASE.md has no '## Checkpoint' section")
        # Add a version here when its checkpoint is written. A checkpoint stays in the file after its tag.
        for version in ("0.2.1", "0.3"):
            self.assertIn(version, found, f"RELEASE.md has lost checkpoint {version}")
        for version, body in found.items():
            with self.subTest(version):
                self.assertEqual(missing_parts(body), [], f"checkpoint {version} is missing a part")

    def test_a_checkpoint_without_one_part_is_caught(self):
        self.assertEqual(missing_parts(checkpoints(SAMPLE)["9.9"]), [])
        for part, cut in CUTS.items():
            with self.subTest(part):
                self.assertEqual(missing_parts(checkpoints(SAMPLE.replace(cut, ""))["9.9"]), [part])

    def test_a_pieces_table_with_no_row_is_caught(self):
        self.assertEqual(missing_parts(checkpoints(SAMPLE.replace("| A piece | Its test |\n", ""))["9.9"]), ["Pieces"])


if __name__ == "__main__":
    unittest.main()
