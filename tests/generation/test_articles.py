"""Exercise the same Swift feed reader that the starter uses for refresh and seeding."""

import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from test_features import generate, spec


@unittest.skipUnless(sys.platform == "darwin", "The article reader uses Apple's Foundation and CryptoKit.")
class ArticleFeed(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.app = generate(folder.name, spec(["articles"], links={"site": "https://example.org/"}))
        cls.seed = cls.app / "App" / "Articles" / "ArticleSeed.json"
        subprocess.run(["make", ".build/article-seed"], cwd=cls.app, check=True, capture_output=True, text=True, timeout=60)

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.notes = Path(folder.name)
        self.post = {"id": "first", "title": "First", "summary": "This is the first post.", "date": "2026-12-16",
                     "sha256": hashlib.sha256(b"# First\n").hexdigest()}
        (self.notes / "first.md").write_bytes(b"# First\n")
        self.write_index()
        self.assertEqual((first := self.seed_from(self.notes)).returncode, 0, first.stdout + first.stderr)
        self.good = self.seed.read_bytes()

    def write_index(self, version=1):
        (self.notes / "index.json").write_text(json.dumps({"version": version, "posts": [self.post]}), encoding="utf-8")

    def seed_from(self, source):
        return subprocess.run(["make", "articles", f"FROM={source}"], cwd=self.app, capture_output=True, text=True, check=False, timeout=60)

    def refused(self, reason):
        result = self.seed_from(self.notes)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(reason, result.stderr)
        self.assertEqual(self.seed.read_bytes(), self.good)

    def test_an_id_cannot_leave_the_notes_folder(self):
        self.post["id"] = "../first"
        self.write_index()
        self.refused("invalid or repeated article ID")

    def test_a_wrong_hash_keeps_the_good_copy(self):
        (self.notes / "first.md").write_bytes(b"# Wrong\n")
        self.refused("does not match the index")

    def test_a_newer_format_keeps_the_good_copy(self):
        self.write_index(version=2)
        self.refused("format 2 is unsupported")

    @unittest.skipUnless(os.environ.get("ARTICLE_SITE_DIST"), "Set ARTICLE_SITE_DIST to the built example site.")
    def test_the_site_build_bundles_with_the_app_reader(self):
        source = Path(os.environ["ARTICLE_SITE_DIST"])
        index = json.loads((source / "notes" / "index.json").read_bytes())
        self.assertTrue(index["posts"], "The example site built no articles.")
        result = self.seed_from(source)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        bundled = json.loads(self.seed.read_bytes())
        self.assertEqual(bundled["index"], index)
        for post in index["posts"]:
            article = post["id"]
            self.assertEqual(bundled["bodies"][article].encode(), (source / "notes" / f"{article}.md").read_bytes())
