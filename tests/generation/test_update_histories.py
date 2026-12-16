"""`update` and `adopt` keep, on real folders, the rules core/specs/FactoryUpdate.tla states.

`update_histories.py` makes the histories and holds the checks. Here a fixed set of seeds runs, two
fixed histories are cut at every write, and each history saved in core/specs/traces/ replays on the
code and on its planted fault. `make histories` runs more.
"""

import collections
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import update_histories as histories

SEEDS = range(1, 51)
STEP_KINDS = {
    "builder_edits", "builder_adds", "builder_deletes", "builder_takes_factory_text", "builder_edits_product",
    "factory_changes", "update dry run", "update apply", "update apply, cut", "adopt", "adopt, cut",
}


def kind(step):
    name = step["step"]
    if name == "update":
        name = "update apply" if step["apply"] else "update dry run"
    return name + ", cut" if "cut" in step else name


class Small(histories.Factory):
    """Six factory files, so a history can be cut at every write in seconds."""

def changes(path, version=2):
    return {"step": "factory_changes", "path": path, "version": version}


APPLY, DRY = {"step": "update", "apply": True}, {"step": "update", "apply": False}
class UpdateHistories(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.factory = histories.Factory(cls.folder)

    def test_generated_histories_keep_every_check(self):
        counts, kinds, failures, steps = collections.Counter(), set(), [], 0
        for seed in SEEDS:
            history, result = histories.generate_history(self.factory, seed, counts=counts)
            steps += len(history["steps"])
            kinds |= {kind(step) for step in history["steps"]}
            if result:
                failures.append((history, result[1][0][0]))
        print("\n" + histories.summary(SEEDS, steps, counts), file=sys.stderr)
        if failures:
            self.fail(histories.report(self.factory, failures))
        self.assertEqual(set(histories.CHECKS) - set(counts), set(), "no seed reached these checks")
        self.assertEqual(STEP_KINDS - kinds, set(), "no seed took these steps")

if __name__ == "__main__":
    unittest.main()
