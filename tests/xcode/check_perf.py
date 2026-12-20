"""`make perf` on an iPhone simulator."""

import json
import unittest

from harness import XcodeTest, check


class Performance(XcodeTest):
    @check("perf", part="perf", seconds=85, app="measured", simulator=True, configuration="Measure")
    def test_perf_measures_each_thing_once_and_sets_no_budget(self):
        """One short run: every measure the simulator reports has a number, and the record says it sets no budget.

        A build with code coverage on would measure the instrumentation too."""
        app = self.app()
        said = self.make(app, "perf", "DEVICE=iphone", "RUNS=1", BUILT="1")
        self.assertIn("Simulator run: this record compares commits on one Mac and sets no budget.", said)
        evidence = app / "docs" / "quality" / "evidence"
        record = json.loads(next(evidence.glob("perf-iphone-*.json")).read_text(encoding="utf-8"))
        measured = {row["measure"] for row in record["measures"] if "values" in row}
        self.assertEqual(measured | {"launch"}, {"launch", "first-result", "scroll", "memory"}, said)
        if "launch" not in measured:
            # XCTest gives no launch time on some runs of a virtual Mac. The record has to say so, and not leave it out.
            launch = next(row for row in record["measures"] if row["measure"] == "launch")
            self.assertIn("XCTest reported no value", json.dumps(launch), said)
        self.assertTrue(all(row.get("runs") == 1 or "not_run" in row for row in record["measures"]), "RUNS=1 records one run")
        metrics = [(row["measure"], row.get("metric", "")) for row in record["measures"] if "values" in row]
        self.assertTrue(any(measure == "scroll" and metric.startswith("CPU Instructions Retired") for measure, metric in metrics),
                        "slower rows show in the instructions the app retires during the scroll, where a simulator counts no hitches")
        log = (evidence / "iphone-perf.log").read_text(encoding="utf-8")
        self.assertNotIn("-profile-generate", log, "the measured build has no code coverage instrumentation")
        self.assertNotIn("Clone 1 of", log, "the tests run on the booted simulator, not on a clone of it")


if __name__ == "__main__":
    unittest.main()
