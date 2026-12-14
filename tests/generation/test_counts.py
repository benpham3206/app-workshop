"""A test count in STATUS.md or RELEASE.md names the commit it was counted on.

A count with no commit reads as today's count, and it goes stale with the next test.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
KIND = r"(?:(?:new|more|factory|unit|generation|starter|skipped|Xcode|Dew) ){0,3}"
COUNT = re.compile(rf"\b\d+ {KIND}tests?\b|\b(?:all|of) \d+ pass|\bpass(?:es|ed)? all \d+\b|\b\d+ passed\b|\btest count\W+\d+", re.IGNORECASE)
COMMIT = re.compile(r"`[0-9a-f]{7,40}`")


class Counts(unittest.TestCase):
    def test_the_pattern_reads_a_count_however_it_is_phrased(self):
        for line in ("Passes all 189 on Xcode 27.2 by hand.", "It passes all 171.", "190 factory unit tests", "186 passed, 3 skipped",
                     "all 189 pass", "189 of 189 pass", "Test count: 190", "16 tests on its model", "1 test"):
            with self.subTest(line):
                self.assertRegex(line, COUNT)
        for line in ("It checks all 166 Human Interface Guidelines pages.", "Xcode 27.2 on macOS 27", "13 rules, each with a test",
                     "Xcode 27 runs the tests"):
            with self.subTest(line):
                self.assertNotRegex(line, COUNT)

    def test_a_test_count_names_its_commit(self):
        for name in ("STATUS.md", "RELEASE.md"):
            for number, line in enumerate((ROOT / name).read_text(encoding="utf-8").splitlines(), 1):
                if COUNT.search(line):
                    with self.subTest(f"{name}:{number}"):
                        self.assertRegex(line, COMMIT, "this line counts tests and names no commit")


if __name__ == "__main__":
    unittest.main()
