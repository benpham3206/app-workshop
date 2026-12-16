"""What the starter's other files add to running on a device: `make devices`, `make run ON=device`, the ignore line for
Local.xcconfig, the rule for agents, and the troubleshooting guide. scripts/run.sh itself is in test_run_on_device.py.

The stand-in `xcrun` and `xcodebuild` of device_stand_ins.py answer every call, and no test reaches a device.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import device_stand_ins as devices
import limits
from test_perf import generate
from test_run_on_device import TEAM, value


@unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX sh")
class Wired(unittest.TestCase):
    """`make devices`, `make run ON=device`, the ignore line for Local.xcconfig, the rule for agents, and the guide."""

    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.template = generate(cls.folder.name, platforms=["ios", "ipados", "macos", "watchos"], modules=[])
        script = (cls.template / "scripts" / "run.sh").read_text(encoding="utf-8")
        cls.file = value(script, "app_file")
        cls.watch_scheme = value(script, "watch_scheme")

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()

    def make(self, *arguments, **environment):
        folder = Path(tempfile.mkdtemp(dir=self.folder.name))
        app = folder / "app"
        shutil.copytree(self.template, app)
        stand_ins, calls = devices.stand_ins(folder / "tools", None, [f"Debug-iphoneos/{self.file}.app", f"Debug-watchos/{self.watch_scheme}.app"])
        stand_ins.update(environment)
        done = subprocess.run(["make", *arguments], check=False, cwd=app, env=stand_ins, capture_output=True, text=True, timeout=limits.TOOL)
        return done, devices.calls(calls)

    def test_make_devices_lists_what_this_mac_can_reach_and_asks_devicectl_once(self):
        done, calls = self.make("devices")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        for name in ("Test iPad", "Test iPhone", "Test Watch", devices.IPAD, "Signing team: No signing team."):
            self.assertIn(name, done.stdout)
        self.assertEqual(len(calls), 1, calls)

    def test_make_run_with_on_device_builds_installs_and_launches_there(self):
        done, calls = self.make("run", "DEVICE=ipad", "ON=device", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual([call for call in calls if "simctl" in call], [])
        self.assertTrue(any(f"devicectl device install app --device {devices.IPAD}" in call for call in calls), calls)
        self.assertTrue(any(f"-destination id={devices.IPAD}" in call and f"DEVELOPMENT_TEAM={TEAM}" in call for call in calls), calls)

    def test_make_run_with_a_device_id_alone_goes_to_that_device_and_reaches_the_watch_scheme(self):
        done, calls = self.make("run", f"DEVICE_ID={devices.WATCH}", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertTrue(any(f"-destination id={devices.WATCH}" in call and f"-scheme {self.watch_scheme} " in call for call in calls), calls)

    def test_make_run_without_on_device_still_looks_for_a_simulator_and_never_for_a_device(self):
        done, calls = self.make("run", "DEVICE=ipad")
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("No available iPad simulator", done.stderr)
        self.assertEqual([call for call in calls if "devicectl" in call], [])

    def test_make_run_passes_register_device_to_xcode_only_when_asked(self):
        _, calls = self.make("run", "DEVICE=ipad", "ON=device", "REGISTER_DEVICE=1", DEVELOPMENT_TEAM=TEAM)
        self.assertTrue(any("-allowProvisioningDeviceRegistration" in call for call in calls), calls)
        _, calls = self.make("run", "DEVICE=ipad", "ON=device", DEVELOPMENT_TEAM=TEAM)
        self.assertFalse(any("-allowProvisioningDeviceRegistration" in call for call in calls), calls)

    def test_a_new_app_ignores_local_xcconfig_and_ships_the_script_that_reads_it(self):
        self.assertTrue((self.template / "scripts" / "devices.py").is_file())
        folder = Path(tempfile.mkdtemp(dir=self.folder.name))
        app = folder / "app"
        shutil.copytree(self.template, app)
        subprocess.run(["git", "init", "-q"], check=True, cwd=app, capture_output=True, timeout=limits.GIT)
        (app / "Local.xcconfig").write_text(f"DEVELOPMENT_TEAM = {TEAM}\n", encoding="utf-8")
        ignored = subprocess.run(["git", "check-ignore", "-q", "Local.xcconfig"], check=False, cwd=app, capture_output=True, timeout=limits.GIT)
        self.assertEqual(ignored.returncode, 0, "git ignores Local.xcconfig in an app that was just generated")

    def test_the_agent_rules_and_the_guide_tell_each_what_run_on_device_is_and_when_it_may_be_used(self):
        agents = (self.template / "AGENTS.md").read_text(encoding="utf-8")
        for words in ("make devices", "ON=device", "only when the builder asked", "Local.xcconfig", "never in a tracked file"):
            self.assertIn(words, agents)
        guide = (self.template / "docs" / "TROUBLESHOOTING.md").read_text(encoding="utf-8")
        self.assertIn("The app will not install or launch on my iPhone, iPad, or Apple Watch", guide)
        mac = Path(tempfile.mkdtemp(dir=self.folder.name))
        self.assertNotIn("The app will not install or launch on my iPhone, iPad, or Apple Watch",
                         (generate(mac, platforms=["macos"], modules=[]) / "docs" / "TROUBLESHOOTING.md").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
