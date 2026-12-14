"""A stranger who opens the repository learns from the README whether they may reuse the code.

While the repository has no license file, the README says so near the top. Once a license file
exists, the README stops saying there is none.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
NOTICE = "This repository has no license yet, so nobody else may reuse its code until the owner chooses one."
UNDECIDED = "The owner has not decided which license that will be."
TOP = 40


class LicenseNotice(unittest.TestCase):
    def test_the_readme_says_whether_there_is_a_license(self):
        # A comment is not shown on the rendered page, so a notice inside one is a notice nobody reads.
        readme = re.sub(r"<!--.*?(-->|\Z)", "", (ROOT / "README.md").read_text(encoding="utf-8"), flags=re.S)
        licensed = any(path.is_file() and re.fullmatch(r"(LICENSE|COPYING)(\.(md|txt))?", path.name)
                       for path in ROOT.iterdir())
        if licensed:
            self.assertNotIn(NOTICE, readme, "a license file exists, so the README must stop saying there is none")
            return
        top = "\n".join(readme.splitlines()[:TOP])
        self.assertIn(NOTICE, top, f"the README's first {TOP} lines must say there is no license")
        self.assertIn(UNDECIDED, top, f"the README's first {TOP} lines must say the owner has not decided")


if __name__ == "__main__":
    unittest.main()
