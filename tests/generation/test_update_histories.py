"""`update` and `adopt` keep a builder's files, whatever happened to the app before.

`update_histories.py` makes random histories of one app (edits, deletes, factory changes, runs cut short) and, after each
step, holds the rules core/specs/FactoryUpdate.tla states. A failure prints the history that broke one. `make histories`
runs more.
"""

import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import update_histories as histories

SEEDS = range(1, 51 if os.environ.get("APP_WORKSHOP_ALL") == "1" else 5)
BATCH = 5


class UpdateHistories(unittest.TestCase):
    def check_seeds(self, seeds):
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder)
        factory = histories.Factory(folder)
        failures = [(history, result[1][0][0]) for history, result in
                    (histories.generate_history(factory, seed) for seed in seeds) if result]
        if failures:
            self.fail(histories.report(factory, failures))


def history_test(seeds):
    def test(self):
        self.check_seeds(seeds)
    return test


for index in range(0, len(SEEDS), BATCH):
    batch = SEEDS[index:index + BATCH]
    setattr(UpdateHistories, f"test_seeds_{batch.start:02}_{batch.stop - 1:02}", history_test(batch))


if __name__ == "__main__":
    unittest.main()
