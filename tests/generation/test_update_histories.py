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

SEEDS = range(1, 51 if os.environ.get("APP_WORKSHOP_ALL") else 5)


class UpdateHistories(unittest.TestCase):
    def test_every_history_keeps_the_builders_files(self):
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder)
        factory = histories.Factory(folder)
        failures = [(history, result[1][0][0]) for history, result in
                    (histories.generate_history(factory, seed) for seed in SEEDS) if result]
        if failures:
            self.fail(histories.report(factory, failures))


if __name__ == "__main__":
    unittest.main()
