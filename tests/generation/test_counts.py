"""A test count in STATUS.md or RELEASE.md names the commit it was counted on.

A count with no commit reads as today's count, and it goes stale with the next test.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
COUNT = re.compile(r"\b\d+(?: \w+)? tests?\b|\bpass(?:es|ed)? all \d+\b")
COMMIT = re.compile(r"`[0-9a-f]{7,40}`")


class Counts(unittest.TestCase):
    def test_a_test_count_names_its_commit(self):
        for name in ("STATUS.md", "RELEASE.md"):
            for number, line in enumerate((ROOT / name).read_text(encoding="utf-8").splitlines(), 1):
                if COUNT.search(line):
                    with self.subTest(f"{name}:{number}"):
                        self.assertRegex(line, COMMIT, "this line counts tests and names no commit")


if __name__ == "__main__":
    unittest.main()
