"""`scripts/run.sh run` on a real iPhone, iPad, or Apple Watch: it builds for the device, signs with the builder's team, installs with
devicectl, and launches.

Every test runs the generated script with the stand-in `xcrun` and `xcodebuild` of device_stand_ins.py. No test reaches a
device, boots a simulator, or compiles anything, and the stand-in `xcrun` fails every call it was not told about, so a call to
`simctl` is a failure and also shows in the file of calls. What needs a real iPad, iPhone, or Watch is in this file's last test,
which says so and runs nothing.
"""

import hashlib
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import device_stand_ins as devices
import limits
from test_perf import generate

TEAM = "TESTTEAM01"
SECOND_IPAD = "00008132-000000000000BBB1"


def value(script, name):
    found = re.search(rf'^{name}="(.*)"$', script, re.MULTILINE)
    if found is None:
        raise AssertionError(f"scripts/run.sh does not set {name}")
    return found.group(1)


def tree(folder):
    """Each file of the folder outside .build, which git ignores, with its text."""
    for path in sorted(Path(folder).rglob("*")):
        if path.is_file() and ".build" not in path.relative_to(folder).parts and ".git" not in path.relative_to(folder).parts:
            yield path, path.read_bytes()


@unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX sh")
class OnDevice(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.template = generate(cls.folder.name, platforms=["ios", "ipados", "macos", "watchos"], modules=[])
        script = (cls.template / "scripts" / "run.sh").read_text(encoding="utf-8")
        cls.file = value(script, "app_file")
        cls.scheme = value(script, "app_scheme")
        cls.watch_scheme = value(script, "watch_scheme")
        cls.bundle = value(script, "bundle_id")

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()

    def go(self, *arguments, document=None, products=None, files=None, **environment):
        """Run scripts/run.sh in a copy of the generated app. Returns what ran, the app's folder, the calls the stand-ins heard,
        and the folder of the stand-ins' own files."""
        folder = Path(tempfile.mkdtemp(dir=self.folder.name))
        app = folder / "app"
        shutil.copytree(self.template, app)
        products = [f"Debug-iphoneos/{self.file}.app", f"Debug-watchos/{self.watch_scheme}.app"] if products is None else products
        stand_ins, calls = devices.stand_ins(folder / "tools", document, products)
        for name, text in (files or {}).items():
            (calls.parent / name).write_text(text, encoding="utf-8")
        stand_ins.update(environment)
        done = subprocess.run(["sh", "scripts/run.sh", *arguments], check=False, cwd=app, env=stand_ins, capture_output=True, text=True,
                              timeout=limits.TOOL)
        return SimpleNamespace(done=done, app=app, calls=devices.calls(calls), state=calls.parent, folder=folder)

    def called(self, ran, *words):
        return [call for call in ran.calls if all(word in call for word in words)]

    def test_it_builds_signs_installs_and_launches_on_the_ipad_and_starts_no_simulator(self):
        ran = self.go("run", "ipad", ON="device", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 0, ran.done.stdout + ran.done.stderr)
        [listed] = self.called(ran, "devicectl list devices")
        [built] = self.called(ran, "xcodebuild")
        [installed] = self.called(ran, "devicectl device install app")
        [launched] = self.called(ran, "devicectl device process launch")
        self.assertEqual(ran.calls, [listed, built, installed, launched], "the device is looked up, then built for, installed on, and launched, and nothing else runs")
        self.assertEqual([call for call in ran.calls if "simctl" in call], [], "simctl knows simulators only")
        self.assertIn(f"-destination id={devices.IPAD}", built)
        self.assertIn("-allowProvisioningUpdates", built)
        self.assertIn(f"DEVELOPMENT_TEAM={TEAM}", built)
        self.assertNotIn("CODE_SIGN_IDENTITY=-", built, "a build signed ad hoc cannot be installed on a device")
        self.assertNotIn("CODE_SIGNING_REQUIRED=NO", built)
        self.assertIn(f"-scheme {self.scheme} ", built)
        self.assertTrue(built.endswith(" build"), "it builds the app and no test")
        self.assertIn("-derivedDataPath .build", built, "a second run reuses what the first built")
        self.assertIn(f"--device {devices.IPAD}", installed)
        self.assertTrue(installed.endswith(f".build/Build/Products/Debug-iphoneos/{self.file}.app"), installed)
        self.assertIn(f"--device {devices.IPAD}", launched)
        self.assertIn("--terminate-existing", launched, "the new build is the one that shows")
        self.assertTrue(launched.endswith(f" {self.bundle}"), launched)
        self.assertIn("--timeout", installed + launched, "devicectl is given limits of its own")
        self.assertIn("Launched " + self.bundle + " on Test iPad", ran.done.stdout)

    def test_a_device_id_alone_is_enough_and_a_watch_gets_the_watch_scheme_and_the_watch_sdk(self):
        ran = self.go("run", DEVICE_ID=devices.WATCH, DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 0, ran.done.stdout + ran.done.stderr)
        [built] = self.called(ran, "xcodebuild")
        self.assertIn(f"-scheme {self.watch_scheme} ", built)
        self.assertIn(f"-destination id={devices.WATCH}", built)
        [installed] = self.called(ran, "devicectl device install app")
        self.assertTrue(installed.endswith(f".build/Build/Products/Debug-watchos/{self.watch_scheme}.app"), installed)
        [launched] = self.called(ran, "devicectl device process launch")
        self.assertTrue(launched.endswith(f" {self.bundle}.watchkitapp"), launched)
        self.assertNotIn("--terminate-existing", launched)
        ipad = self.go("run", DEVICE_ID=devices.IPAD, DEVELOPMENT_TEAM=TEAM)
        self.assertIn(f"-scheme {self.scheme} ", self.called(ipad, "xcodebuild")[0], "the first device of the app is the iPhone, and an id says otherwise")
        self.assertIn(f"--device {devices.IPAD}", self.called(ipad, "device install app")[0])

    def test_a_device_of_a_kind_is_found_without_its_id_when_it_is_the_only_one_ready(self):
        ran = self.go("run", "iphone", ON="device", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 0, ran.done.stdout + ran.done.stderr)
        self.assertIn(f"--device {devices.IPHONE}", self.called(ran, "device install app")[0])
        default = self.go("run", ON="device", DEVELOPMENT_TEAM=TEAM)
        self.assertIn(f"--device {devices.IPHONE}", self.called(default, "device install app")[0], "no name picks the app's first device")

    def test_without_on_device_the_simulator_path_is_the_one_it_was(self):
        for environment in ({}, {"ON": "simulator"}):
            with self.subTest(environment):
                ran = self.go("run", "ipad", **environment)
                self.assertEqual(ran.done.returncode, 1)
                self.assertIn("No available iPad simulator", ran.done.stderr)
                self.assertTrue(self.called(ran, "simctl"), "a simulator is looked for")
                self.assertEqual(self.called(ran, "devicectl"), [], "and no device is")

    def test_on_is_device_or_simulator_and_only_run_takes_it(self):
        ran = self.go("run", "ipad", ON="banana")
        self.assertEqual(ran.done.returncode, 2)
        self.assertIn("ON is device or simulator, not banana.", ran.done.stderr)
        for action in ("test", "build", "perf"):
            with self.subTest(action):
                ran = self.go(action, "ipad", ON="device")
                self.assertEqual(ran.done.returncode, 2)
                self.assertIn("ON=device is for run", ran.done.stderr)
                self.assertEqual(ran.calls, [])

    def test_the_mac_is_not_a_device_and_the_app_may_not_have_the_kind(self):
        ran = self.go("run", "mac", ON="device")
        self.assertEqual((ran.done.returncode, self.called(ran, "xcodebuild")), (2, []))
        self.assertIn("The Mac runs the app itself", ran.done.stderr)
        folder = Path(tempfile.mkdtemp(dir=self.folder.name))
        phone_only = generate(folder, platforms=["ios"], modules=[])
        stand_ins, calls = devices.stand_ins(folder / "tools")
        done = subprocess.run(["sh", "scripts/run.sh", "run", "ipad"], check=False, cwd=phone_only, capture_output=True, text=True, timeout=limits.TOOL,
                              env={**stand_ins, "ON": "device", "DEVELOPMENT_TEAM": TEAM})
        self.assertEqual(done.returncode, 2, done.stderr)
        self.assertIn("This app was generated for: iphone.", done.stderr)
        self.assertEqual([call for call in devices.calls(calls) if "xcodebuild" in call], [])

    def test_a_device_that_is_not_ready_stops_the_run_before_anything_is_built(self):
        unreachable = devices.edited(devices.recording(), devices.IPAD, ("connection", "state"), "unavailable")
        ran = self.go("run", "ipad", document=unreachable, ON="device", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 1)
        self.assertIn("Test iPad is not reachable. Connect it with a cable", ran.done.stderr)
        self.assertEqual(self.called(ran, "xcodebuild", "device"), [])
        two = devices.copied(devices.recording(), devices.IPAD, SECOND_IPAD, "Second iPad")
        ran = self.go("run", "ipad", document=two, ON="device", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 1)
        self.assertIn("More than one iPad is ready", ran.done.stderr)
        self.assertEqual(self.called(ran, "xcodebuild"), [])
        chosen = self.go("run", "ipad", document=two, DEVICE_ID=SECOND_IPAD, DEVELOPMENT_TEAM=TEAM)
        self.assertIn(f"--device {SECOND_IPAD}", self.called(chosen, "device install app")[0], "a device id settles which of two")
        ran = self.go("run", "ipad", DEVICE_ID="00008132-0000000000NOPE", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 1)
        self.assertIn("is not an iPhone, iPad, or Apple Watch that this Mac can reach", ran.done.stderr)

    def test_no_team_stops_the_run_before_the_build_and_says_what_to_do_in_plain_words(self):
        ran = self.go("run", "ipad", ON="device")
        self.assertEqual(ran.done.returncode, 1)
        self.assertEqual(self.called(ran, "xcodebuild"), [])
        for words in ("No signing team", "Xcode > Settings > Accounts", "Local.xcconfig", "export DEVELOPMENT_TEAM"):
            self.assertIn(words, ran.done.stderr)

    def test_the_team_comes_from_a_file_that_git_ignores_and_is_written_to_no_file_that_git_tracks(self):
        folder = Path(tempfile.mkdtemp(dir=self.folder.name))
        template = folder / "app"
        shutil.copytree(self.template, template)
        subprocess.run(["git", "init", "-q"], check=True, cwd=template, capture_output=True, timeout=limits.GIT)
        (template / ".gitignore").write_text("Local.xcconfig\n.build/\n", encoding="utf-8")
        (template / "Local.xcconfig").write_text(f"DEVELOPMENT_TEAM = {TEAM}\n", encoding="utf-8")
        stand_ins, calls = devices.stand_ins(folder / "tools", None, [f"Debug-iphoneos/{self.file}.app"])
        project = template / "App.xcodeproj" / "project.pbxproj"
        before = hashlib.sha256(project.read_bytes()).hexdigest()
        done = subprocess.run(["sh", "scripts/run.sh", "run", "ipad"], check=False, cwd=template, env={**stand_ins, "ON": "device"}, capture_output=True,
                              text=True, timeout=limits.TOOL)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn(f"DEVELOPMENT_TEAM={TEAM}", [call for call in devices.calls(calls) if "xcodebuild" in call][0])
        self.assertEqual(hashlib.sha256(project.read_bytes()).hexdigest(), before, "the project is not edited to hold a team")
        holders = [path.name for path, text in tree(template) if TEAM.encode() in text]
        self.assertEqual(holders, ["Local.xcconfig"], "the team id is in the one file that git ignores")
        tracked = subprocess.run(["git", "status", "--porcelain", "--ignored=no"], check=True, cwd=template, capture_output=True, text=True, timeout=limits.GIT).stdout
        self.assertNotIn("Local.xcconfig", tracked)

    def test_no_file_outside_build_holds_the_team_when_it_comes_from_the_environment(self):
        ran = self.go("run", "ipad", ON="device", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 0, ran.done.stdout + ran.done.stderr)
        self.assertEqual([path.name for path, text in tree(ran.app) if TEAM.encode() in text], [])

    def test_a_local_xcconfig_that_git_does_not_ignore_stops_the_run_and_nothing_is_built(self):
        folder = Path(tempfile.mkdtemp(dir=self.folder.name))
        app = folder / "app"
        shutil.copytree(self.template, app)
        subprocess.run(["git", "init", "-q"], check=True, cwd=app, capture_output=True, timeout=limits.GIT)
        (app / ".gitignore").write_text(".build/\n", encoding="utf-8")
        (app / "Local.xcconfig").write_text(f"DEVELOPMENT_TEAM = {TEAM}\n", encoding="utf-8")
        stand_ins, calls = devices.stand_ins(folder / "tools")
        done = subprocess.run(["sh", "scripts/run.sh", "run", "ipad"], check=False, cwd=app, env={**stand_ins, "ON": "device"}, capture_output=True, text=True,
                              timeout=limits.TOOL)
        self.assertEqual(done.returncode, 1)
        self.assertIn("Local.xcconfig is not ignored by git, so its team id would be committed", done.stderr)
        self.assertEqual([call for call in devices.calls(calls) if "xcodebuild" in call], [])

    def test_xcode_may_add_the_device_to_the_team_only_when_the_builder_says_so(self):
        asked = self.called(self.go("run", "ipad", ON="device", DEVELOPMENT_TEAM=TEAM, REGISTER_DEVICE="1"), "xcodebuild")[0]
        self.assertIn("-allowProvisioningDeviceRegistration", asked)
        self.assertNotIn("-allowProvisioningDeviceRegistration", self.called(self.go("run", "ipad", ON="device", DEVELOPMENT_TEAM=TEAM), "xcodebuild")[0],
                         "adding a device counts against the team's limit, so it is never the default")

    def test_a_run_leaves_its_logs_in_build_and_none_in_the_evidence_folder_a_project_commits(self):
        ran = self.go("run", "ipad", ON="device", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 0, ran.done.stdout + ran.done.stderr)
        self.assertTrue((ran.app / ".build" / "device" / "ipad-run.log").is_file())
        self.assertEqual(sorted(path.name for path in (ran.app / "docs" / "quality" / "evidence").glob("ipad*")), [])

    def test_a_build_that_leaves_no_app_is_said_and_nothing_is_installed(self):
        ran = self.go("run", "ipad", products=[], ON="device", DEVELOPMENT_TEAM=TEAM)
        self.assertEqual(ran.done.returncode, 1)
        self.assertIn("left no app at .build/Build/Products/Debug-iphoneos/", ran.done.stderr)
        self.assertEqual(self.called(ran, "device install app"), [])

    def test_each_failure_prints_the_tools_own_error_and_then_one_line_that_says_what_to_do(self):
        cases = (
            ("an account is missing", "xcodebuild", "error: No Accounts: Add a new account in Accounts settings.", "Xcode has no Apple account. Add yours in Xcode > Settings > Accounts"),
            ("Xcode found no team", "xcodebuild", 'error: Signing for "App" requires a development team. Select a development team in the Signing & Capabilities editor.',
             "Xcode found no signing team. Put DEVELOPMENT_TEAM"),
            ("the profile leaves the device out", "xcodebuild", 'Provisioning profile "iOS Team Provisioning Profile: com.example" doesn\'t include the currently selected device "Test iPad" (identifier 00008132-000000000000AAA1).',
             "The profile does not cover Test iPad. Run again with REGISTER_DEVICE=1"),
            ("the bundle identifier is taken", "xcodebuild", 'error: Failed Registering Bundle Identifier: The app identifier "com.example" cannot be registered to your development team because it is not available.',
             "Your team cannot register this bundle identifier"),
            ("a free team lacks a capability", "xcodebuild", 'error: Personal development teams, including "Test Team", do not support the Push Notifications capability.',
             "Your team does not support a capability this app uses"),
            ("no profile", "xcodebuild", "error: No profiles for 'com.example' were found: Xcode couldn't find any iOS App Development provisioning profiles.",
             "Xcode found no provisioning profile for this app"),
            ("a build fails for another reason", "xcodebuild", "error: the compiler stopped", "The build for Test iPad did not finish. Xcode's reason is in the log."),
            ("the screen is locked", "install", "ERROR: The operation failed since the device is locked.", "Test iPad is locked. Unlock it"),
            ("Developer Mode is off", "install", "ERROR: The operation failed since Developer Mode is turned off on the device.", "Developer Mode is off on Test iPad"),
            ("the developer is not trusted", "launch", "ERROR: The application could not be launched because the Developer App Certificate is not trusted.",
             "Test iPad does not trust this developer yet. On it, open Settings > General > VPN & Device Management"),
            ("a launch fails with words nobody expected", "launch", "ERROR: Something else happened (code 99).", "The launch on Test iPad failed. Unlock it, and check that it trusts this developer"),
            ("an install fails with words nobody expected", "install", "ERROR: Something else happened (code 98).", "The install on Test iPad failed. Unlock it"),
        )
        for name, step, text, hint in cases:
            with self.subTest(name):
                files = {f"{step}.out": text + "\n", f"{step}.status": "1"}
                ran = self.go("run", "ipad", files=files, ON="device", DEVELOPMENT_TEAM=TEAM)
                self.assertEqual(ran.done.returncode, 1, ran.done.stdout)
                self.assertIn(text, ran.done.stderr, "the tool's own error is printed")
                self.assertIn(hint, ran.done.stderr)
                self.assertLess(ran.done.stderr.index(text), ran.done.stderr.index(hint), "the hint comes after the error it explains")
                self.assertLess(ran.done.stderr.index(hint), ran.done.stderr.index("Failed; full log: .build/device/ipad-"), "the log path ends it")
                log = "run" if step == "xcodebuild" else step
                self.assertIn(text, (ran.app / ".build" / "device" / f"ipad-{log}.log").read_text(encoding="utf-8"), "and the log holds it too")
                if step == "xcodebuild":
                    self.assertEqual(self.called(ran, "device install app"), [], "nothing is installed from a build that failed")
                if step == "install":
                    self.assertEqual(self.called(ran, "device process launch"), [], "nothing is launched from an install that failed")

    def test_what_needs_a_real_device_is_not_run_here(self):
        """Not run: the install and launch on an iPhone, an iPad, or a Watch; the lock screen and the untrusted-developer prompt;
        Developer Mode off; the JSON of an unpaired device. The stand-ins hold the shape of what devicectl 699.4 wrote on
        2026-12-15 and the words that Xcode 27.3 and CoreDevice hold in their binaries, and nothing else."""
        self.assertTrue(devices.FIXTURE.is_file())


if __name__ == "__main__":
    unittest.main()
