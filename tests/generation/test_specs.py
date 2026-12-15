"""Each check in core/specs has a row in its README, and the row names every mutant that must fail it.

A mutant proves that one check can fail. A mutant config that lists many checks proves only that
some check failed, and a README row that names the wrong mutant claims a proof that does not exist.
"""

import re
import unittest
from pathlib import Path

SPECS = Path(__file__).resolve().parents[2] / "core/specs"
ONE_CHECK = re.compile(r"^(?:INVARIANT|PROPERTY) (\w+)$", re.MULTILINE)
CHECK_LIST = re.compile(r"^(?:INVARIANTS|PROPERTIES)\n((?:  \w+\n)+)", re.MULTILINE)
ROW = re.compile(r"^\| `(\w+)` \| [^|]+ \| ([^|]+) \|$", re.MULTILINE)


def checks(config):
    text = config.read_text(encoding="utf-8")
    listed = {name for block in CHECK_LIST.findall(text) for name in block.split()}
    return listed | set(ONE_CHECK.findall(text))


def spec_of(config):
    return config.name.split(".", 1)[0]


class Specs(unittest.TestCase):
    def test_each_mutant_names_one_check_that_its_spec_runs(self):
        mutants = sorted((SPECS / "mutants").glob("*.cfg"))
        self.assertTrue(mutants, "core/specs has no mutants")
        for mutant in mutants:
            with self.subTest(mutant.name):
                text = mutant.read_text(encoding="utf-8")
                self.assertEqual(len(ONE_CHECK.findall(text)), 1, "a mutant names one check with INVARIANT or PROPERTY")
                self.assertNotRegex(text, CHECK_LIST, "a mutant lists no other checks")
                named = ONE_CHECK.search(text)
                if named is None:
                    self.fail(f"{mutant.name} names no check with INVARIANT or PROPERTY")
                self.assertIn(named[1], checks(SPECS / f"{spec_of(mutant)}.cfg"))

    def test_the_readme_names_every_check_and_the_mutants_that_fail_it(self):
        rows = {check: set(re.findall(r"`([\w.-]+\.cfg)`", cell)) for check, cell in ROW.findall((SPECS / "README.md").read_text(encoding="utf-8"))}
        failing = {}
        for mutant in (SPECS / "mutants").glob("*.cfg"):
            for check in ONE_CHECK.findall(mutant.read_text(encoding="utf-8")):
                failing.setdefault(check, set()).add(mutant.name)
        run = set().union(*(checks(config) for config in SPECS.glob("*.cfg")))
        self.assertEqual(set(rows), run, "the README has a row for each check a config runs, and no other")
        for check in sorted(run):
            with self.subTest(check):
                self.assertEqual(rows[check], failing.get(check, set()))


if __name__ == "__main__":
    unittest.main()
