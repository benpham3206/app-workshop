"""`update` and `adopt` keep, on real folders, the rules core/specs/FactoryUpdate.tla states.

`update_histories.py` makes the histories and holds the checks. Here a fixed set of seeds runs, two
fixed histories are cut at every write, and each history saved in core/specs/traces/ replays on the
code and on its planted fault. `make histories` runs more.
"""

import collections
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import update_histories as histories  # noqa: E402
from test_specs import SPECS, checks  # noqa: E402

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

    def output(self, spec):
        paths = ("AGENTS.md", "README.md", "docs/A.md", "docs/B.md", "docs/D.md", "docs/deep/C.md")
        files = {path: f"# {path}\nThe factory's text.\n".encode() for path in paths}
        return {**files, histories.SPEC: histories.spec_text(spec)}


def changes(path, version=2):
    return {"step": "factory_changes", "path": path, "version": version}


APPLY, DRY = {"step": "update", "apply": True}, {"step": "update", "apply": False}
ADOPT = {"step": "adopt"}
# Each row: the start, the steps before the run that is cut, that run, the steps after it, and where
# each of its writes lands. The adopt rows reach the AGENTS.md merge, which few seeds do.
CUT_EVERYWHERE = {
    "update": (
        {"app": "generated"},
        [{"step": "builder_edits", "path": "docs/D.md", "text": "the builder's text\n"},
         {"step": "builder_deletes", "path": "docs/deep/C.md"},
         changes("docs/A.md"), changes("docs/B.md"), changes("AGENTS.md")],
        APPLY,
        [changes("docs/A.md", 3), APPLY, DRY],
        ["the log", "a file", "a file", "a file", "a file", "the final manifest"]),
    "adopt": (
        {"app": "existing", "files": {"Sources/main.swift": "print(1)\n", "README.md": "# Mine\n",
                                      "AGENTS.md": "# My rules\nKeep this.\n"}},
        [],
        ADOPT,
        [ADOPT, APPLY, changes("docs/A.md"), APPLY, DRY],
        ["the merge", "the log", "a file", "a file", "a file", "a file", "a file", "the final manifest"]),
}


class UpdateHistories(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, cls.folder)
        cls.factory = histories.Factory(cls.folder)

    def test_the_checks_carry_the_model_s_names_and_each_has_a_fault(self):
        self.assertEqual(set(histories.MODEL_CHECKS), checks(SPECS / "FactoryUpdate.cfg"))
        self.assertEqual({fault[0] for fault in histories.FAULTS.values()}, set(histories.CHECKS))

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

    def test_a_history_cut_at_every_write_keeps_every_check(self):
        factory = Small(self.folder)
        product = histories.products()[0]
        for name, (start, before, cut_run, after, places) in CUT_EVERYWHERE.items():
            for write in range(1, len(places) + 2):
                for moment in ("before", "during"):
                    with self.subTest(name, write=write, moment=moment):
                        cut = {**cut_run, "cut": {"write": write, "moment": moment}}
                        history = {"start": {**start, "product": product}, "steps": [*before, cut, *after]}
                        counts = collections.Counter()
                        result = histories.replay(factory, history, counts=counts)
                        if result:
                            self.fail(histories.printed(history, result[1]))
                        # One write past the last one cuts nothing, so the list of places is complete.
                        landed = [key for key in counts if key.startswith("cut ")]
                        self.assertEqual(landed, [f"cut {moment} {places[write - 1]}"] if write <= len(places) else [])

    def test_each_saved_history_passes_on_the_code_and_fails_with_its_fault(self):
        saved = {path.stem: path for path in histories.TRACES.glob("*.json")}
        self.assertEqual(set(saved), set(histories.FAULTS), "one history for each fault; `make histories` writes them")
        for name, path in sorted(saved.items()):
            with self.subTest(name):
                history = json.loads(path.read_text(encoding="utf-8"))
                self.assertEqual((history["format"], history["version"], history["fault"], history["check"]),
                                 ("factory-update-history", 1, name, histories.FAULTS[name][0]))
                result = histories.replay(self.factory, history)
                if result:
                    self.fail(histories.printed(history, result[1]))
                result = histories.replay(self.factory, history, histories.planted(name))
                if result is None:
                    self.fail("its fault no longer breaks this history; run `make histories`")
                self.assertIn(history["check"], dict(result[1]))


if __name__ == "__main__":
    unittest.main()
