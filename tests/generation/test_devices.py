"""scripts/devices.py: which iPhones, iPads, and Apple Watches this Mac can reach, which one `make run ON=device` uses, and
which team signs the build.

Every test runs the script with the stand-in `xcrun` of device_stand_ins.py, which answers from a recording of devicectl's
JSON and fails any other call. None of them reaches a device. A row that the recording does not hold is built from it and
named as constructed: the recording has no device that is unpaired, has Developer Mode off, or is switched off, so each of
those follows the enumerations in Xcode 27.3's CoreDevice.framework and was never seen on a device.
"""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import device_stand_ins as devices
import limits

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "templates" / "starters" / "apple" / "scripts" / "devices.py"
TEAM = "TESTTEAM01"


def run(folder, *arguments, document=None, environment=None):
    """Run devices.py with the stand-ins first on PATH. Returns the result and the file of calls."""
    stand_ins, calls = devices.stand_ins(Path(folder) / "tools", document)
    stand_ins.update(environment or {})
    work = Path(folder) / "app"
    work.mkdir(exist_ok=True)
    return subprocess.run([sys.executable, str(SCRIPT), *arguments], check=False, cwd=work, env=stand_ins, capture_output=True,
                          text=True, timeout=limits.TOOL), calls


@unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX sh")
class TheTeam(unittest.TestCase):
    """The team id is set once, outside every tracked file."""

    def team(self, folder, **environment):
        done, _ = run(folder, "team", environment=environment)
        return done

    def repository(self, folder, ignore="Local.xcconfig\n"):
        work = Path(folder) / "app"
        work.mkdir(exist_ok=True)
        subprocess.run(["git", "init", "-q"], check=True, cwd=work, capture_output=True, timeout=limits.GIT)
        (work / ".gitignore").write_text(ignore, encoding="utf-8")
        return work

    def test_a_local_xcconfig_that_git_does_not_ignore_is_refused_so_no_team_id_is_committed(self):
        with tempfile.TemporaryDirectory() as folder:
            work = self.repository(folder, ignore="")
            (work / "Local.xcconfig").write_text(f"DEVELOPMENT_TEAM = {TEAM}\n", encoding="utf-8")
            done = self.team(folder)
            self.assertEqual((done.returncode, done.stdout), (1, ""))
            self.assertIn("Local.xcconfig is not ignored by git, so its team id would be committed", done.stderr)
            self.assertNotIn(TEAM, done.stderr)

if __name__ == "__main__":
    unittest.main()
