"""Each shell script works on its own folder, whatever the person's shell is set to.

With CDPATH exported, `cd "$(dirname "$0")/.."` can enter a folder of the same name somewhere else,
and print it. A script that starts by finding its own folder must clear CDPATH for that `cd`.
"""

import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

import limits

ROOT = Path(__file__).resolve().parents[2]
# A `cd` to the script's own folder that does not clear CDPATH first.
OPEN = re.compile(r'(?<!CDPATH= )\bcd (?:-- )?"\$\(dirname ')


def scripts():
    listed = subprocess.run(["git", "-C", str(ROOT), "ls-files", "*.sh"], check=True, capture_output=True, text=True,
                            timeout=limits.GIT).stdout.split()
    return [ROOT / name for name in listed if not name.startswith("vendor/")]


class ShellScripts(unittest.TestCase):
    def test_a_script_that_finds_its_own_folder_clears_cdpath(self):
        found = scripts()
        self.assertTrue(found, "No shell script is tracked, so this test read nothing.")
        open_ones = [f"{path.relative_to(ROOT)}:{number}" for path in found
                     for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1) if OPEN.search(line)]
        self.assertEqual(open_ones, [], "Write CDPATH= before cd, so an exported CDPATH cannot send the script elsewhere.")

    def test_clearing_cdpath_is_what_keeps_a_script_in_its_folder(self):
        with tempfile.TemporaryDirectory() as directory:
            here, other = Path(directory).resolve() / "here", Path(directory).resolve() / "other"
            for folder in (here, other):
                (folder / "scripts").mkdir(parents=True)
            for clear, lands in (("", other), ("CDPATH= ", here)):
                (here / "scripts" / "where.sh").write_text(f'#!/bin/sh\n{clear}cd "$(dirname "$0")/.." >/dev/null\npwd -P\n')
                ran = subprocess.run(["sh", "scripts/where.sh"], cwd=here, env={**os.environ, "CDPATH": "../other"},
                                     check=True, capture_output=True, text=True, timeout=limits.TOOL)
                self.assertEqual(ran.stdout.strip(), str(lands))


if __name__ == "__main__":
    unittest.main()
