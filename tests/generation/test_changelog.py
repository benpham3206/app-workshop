"""A builder on an old version can find what changed since, so the changelog cannot fall behind.

Its first version heading is Unreleased or the version in TEMPLATE_VERSION. The version in
TEMPLATE_VERSION and every tagged version have a section.
"""

import re
import subprocess
import unittest
from pathlib import Path
import limits

ROOT = Path(__file__).resolve().parents[2]
HEADING = re.compile(r"^## (Unreleased|\d+\.\d+\.\d+)[ \t]*$", re.MULTILINE)


def sections():
    return HEADING.findall((ROOT / "CHANGELOG.md").read_text(encoding="utf-8"))


RULES = (
    "which number a change raises", "what breaks `product.json`.", "what breaks `plan.json`.", "what breaks a generated app",
    "what a builder is told", "the order of a release",
)


def tagged_versions():
    try:
        tags = subprocess.run(["git", "tag", "--list", "v*"], cwd=ROOT, capture_output=True, text=True, check=True, timeout=limits.GIT).stdout
    except (OSError, subprocess.CalledProcessError):
        return None
    return [tag[1:] for tag in tags.split() if re.fullmatch(r"v\d+\.\d+\.\d+", tag)]


class Changelog(unittest.TestCase):
    def test_the_first_section_is_unreleased_or_the_current_version(self):
        version = (ROOT / "TEMPLATE_VERSION").read_text(encoding="utf-8").strip()
        found = sections()
        self.assertTrue(found, "CHANGELOG.md has no '## Unreleased' or '## X.Y.Z' heading")
        self.assertIn(found[0], ("Unreleased", version), f"the first section must be Unreleased or {version}")
        self.assertIn(version, found, f"TEMPLATE_VERSION reads {version}, and CHANGELOG.md has no section for it")

    def test_every_tagged_version_has_a_section(self):
        versions = tagged_versions()
        if versions is None:
            self.skipTest("git could not list the tags")
        if not versions:
            self.skipTest("this checkout has no version tags; fetch them with `git fetch --tags`")
        missing = sorted(set(versions) - set(sections()))
        self.assertEqual(missing, [], "add a CHANGELOG.md section for each tagged version")

    def test_every_released_version_says_what_changed(self):
        parts = re.split(r"(?m)^## (\d+\.\d+\.\d+)[ \t]*$", (ROOT / "CHANGELOG.md").read_text(encoding="utf-8"))
        self.assertGreater(len(parts), 1, "CHANGELOG.md has no released version")
        for version, body in zip(parts[1::2], parts[2::2], strict=True):
            self.assertRegex(re.split(r"(?m)^## ", body)[0], r"(?m)^- \S", f"CHANGELOG.md says nothing changed in {version}")

    def test_release_md_keeps_the_release_rules(self):
        text = (ROOT / "RELEASE.md").read_text(encoding="utf-8")
        rules = re.search(r"(?ms)^## Release rules\n(.*?)(?=^## )", text)
        if rules is None:
            self.fail("RELEASE.md has no '## Release rules' section")
        self.assertRegex(rules.group(1), r"(?m)^### What the code already holds\n\n(- .+\n)+")
        proposals = re.split(r"(?m)^### Proposals\n", rules.group(1))
        self.assertEqual(len(proposals), 2, "the release rules have no '### Proposals' section")
        for subject in RULES:
            self.assertRegex(proposals[1], r"(?m)^- (Decision|Decided on \d{4}-\d{2}-\d{2}): " + re.escape(subject),
                             f"the release rules have lost: {subject}")


if __name__ == "__main__":
    unittest.main()
