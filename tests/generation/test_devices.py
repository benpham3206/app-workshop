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
class TheList(unittest.TestCase):
    def listed(self, document=None):
        with tempfile.TemporaryDirectory() as folder:
            done, calls = run(folder, "list", document=document)
            self.assertEqual(done.returncode, 0, done.stderr)
            return done.stdout, devices.calls(calls)

    def test_it_lists_each_device_with_its_id_and_leaves_the_simulators_out(self):
        text, calls = self.listed()
        for name, kind, link, udid in (("Test iPad", "iPad", "cable", devices.IPAD), ("Test iPhone", "iPhone", "network", devices.IPHONE),
                                       ("Test Watch", "Apple Watch", "network", devices.WATCH)):
            row = next((line for line in text.splitlines() if line.startswith(name)), "")
            self.assertTrue(row, f"{name} is not listed:\n{text}")
            self.assertIn(kind, row)
            self.assertIn(link, row)
            self.assertTrue(row.endswith(udid), row)
        for simulator in ("iPhone 17", "Apple Watch SE 3"):
            self.assertNotIn(simulator, text)
        self.assertEqual(len(calls), 1, calls)
        self.assertIn("--timeout", calls[0], "devicectl is given a limit of its own")

    def test_a_device_is_ready_unless_something_says_it_is_not(self):
        text, _ = self.listed()
        rows = {line.split("  ")[0]: line for line in text.splitlines()}
        for name in ("Test iPad", "Test iPhone", "Test Watch"):
            self.assertRegex(rows[name], r"\byes\b", rows[name])

    def test_a_watch_that_leaves_out_its_fidelity_software_and_developer_mode_is_listed_and_ready(self):
        document = devices.recording()
        watch = next(entry for entry in document["result"]["devices"] if entry["properties"]["hardware"]["udid"] == devices.WATCH)
        self.assertNotIn("fidelity", watch["properties"]["hardware"], "the recording's Watch leaves it out, as the real one did")
        self.assertNotIn("software", watch["properties"])
        self.assertNotIn("developerModeStatus", watch["properties"]["state"])
        row = next(line for line in self.listed(document)[0].splitlines() if line.startswith("Test Watch"))
        self.assertRegex(row, r"\byes\b")

    def test_only_unavailable_means_unreachable_and_a_paired_device_that_is_not_connected_is_available(self):
        document = devices.recording()
        iphone = next(entry for entry in document["result"]["devices"] if entry["properties"]["hardware"]["udid"] == devices.IPHONE)
        self.assertEqual(iphone["properties"]["connection"]["state"], "disconnected", "the recording's iPhone is paired and not connected")
        row = next(line for line in self.listed(document)[0].splitlines() if line.startswith("Test iPhone"))
        self.assertRegex(row, r"\byes\b")
        unreachable = devices.edited(document, devices.IPHONE, ("connection", "state"), "unavailable")
        text = self.listed(unreachable)[0]
        self.assertRegex(next(line for line in text.splitlines() if line.startswith("Test iPhone")), r"\bno\b")
        self.assertIn("Test iPhone is not reachable. Connect it with a cable", text)

    def test_constructed_rows_say_what_to_do(self):
        """Constructed: none of these states was in the recording."""
        base = devices.recording()
        cases = (
            ("unpaired", devices.edited(base, devices.IPAD, ("connection", "pairingState"), "unpaired"), "does not trust this Mac yet"),
            ("pairing", devices.edited(base, devices.IPAD, ("connection", "pairingState"), "pairingInProgress"), "tap Trust"),
            ("unsupported", devices.edited(base, devices.IPAD, ("connection", "pairingState"), "unsupported"), "cannot be paired"),
            ("developer mode off", devices.edited(base, devices.IPAD, ("state", "developerModeStatus"), {"disabled": {}}),
             "Settings > Privacy & Security > Developer Mode"),
            ("developer mode off, as a word", devices.edited(base, devices.IPAD, ("state", "developerModeStatus"), "disabled"), "Developer Mode is off"),
            ("switched off", devices.edited(base, devices.IPAD, ("state", "bootState"), "shutdown"), "is not running (shutdown)"),
        )
        for name, document, said in cases:
            with self.subTest(name):
                text, _ = self.listed(document)
                self.assertIn(said, text)
                self.assertRegex(next(line for line in text.splitlines() if line.startswith("Test iPad")), r"\bno\b")

    def test_a_list_in_a_shape_it_does_not_read_is_said_and_never_shown_as_no_devices(self):
        document = devices.recording()
        for entry in document["result"]["devices"]:
            entry.pop("properties")
        with tempfile.TemporaryDirectory() as folder:
            done, _ = run(folder, "list", document=document)
        self.assertEqual(done.returncode, 1)
        self.assertIn("jsonVersion 6", done.stderr)
        self.assertNotIn("No iPhone, iPad, or Apple Watch is known", done.stdout)

    def test_it_reads_the_current_keys_and_none_of_the_three_that_devicectl_deprecates(self):
        for entry in devices.recording()["result"]["devices"]:
            for old in ("hardwareProperties", "deviceProperties", "connectionProperties"):
                self.assertNotIn(old, entry)
        text, _ = self.listed()
        self.assertIn("Test iPad", text)

    def test_a_devicectl_that_writes_nothing_is_said_with_its_own_words(self):
        with tempfile.TemporaryDirectory() as folder:
            stand_ins, _ = devices.stand_ins(Path(folder) / "tools")
            (Path(folder) / "tools" / "bin" / "xcrun").write_text("#!/bin/sh\necho 'CoreDevice service is not running' >&2\nexit 1\n")
            done = subprocess.run([sys.executable, str(SCRIPT), "list"], check=False, cwd=folder, env=stand_ins, capture_output=True,
                                  text=True, timeout=limits.TOOL)
        self.assertEqual(done.returncode, 1)
        self.assertIn("devicectl wrote no list of devices: CoreDevice service is not running", done.stderr)

    def test_the_help_prints_when_python_strips_docstrings(self):
        done = subprocess.run([sys.executable, "-OO", str(SCRIPT), "--help"], check=False, capture_output=True, text=True, timeout=limits.TOOL)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("usage:", done.stdout)


@unittest.skipIf(os.name == "nt", "scripts/run.sh requires POSIX sh")
class ThePick(unittest.TestCase):
    def picked(self, *arguments, document=None):
        with tempfile.TemporaryDirectory() as folder:
            done, _ = run(folder, "pick", *arguments, document=document)
        return done

    def test_the_one_ready_device_of_a_kind_is_used(self):
        for kind, udid, name in (("ipad", devices.IPAD, "Test iPad"), ("iphone", devices.IPHONE, "Test iPhone"), ("watch", devices.WATCH, "Test Watch")):
            with self.subTest(kind):
                done = self.picked("--kind", kind)
                self.assertEqual(done.returncode, 0, done.stderr)
                self.assertEqual(done.stdout, f"{udid}\t{kind}\t{name}\n")

    def test_an_id_alone_finds_its_kind_and_so_a_watch_does_not_get_the_app_scheme(self):
        for udid, kind in ((devices.WATCH, "watch"), (devices.IPAD, "ipad"), (devices.IPHONE, "iphone")):
            with self.subTest(kind):
                done = self.picked("--id", udid)
                self.assertEqual(done.stdout.split("\t")[:2], [udid, kind], done.stdout + done.stderr)
        core = devices.recording()["result"]["devices"][0]["identifier"]
        self.assertEqual(self.picked("--id", core).stdout.split("\t")[0], devices.IPAD, "devicectl's own identifier also names a device")

    def test_two_ready_devices_of_a_kind_ask_for_a_device_id(self):
        document = devices.copied(devices.recording(), devices.IPAD, "00008132-000000000000BBB1", "Second iPad")
        done = self.picked("--kind", "ipad", document=document)
        self.assertEqual(done.returncode, 1)
        self.assertIn("More than one iPad is ready", done.stderr)
        for name in (devices.IPAD, "00008132-000000000000BBB1", "Second iPad"):
            self.assertIn(name, done.stderr)
        self.assertIn("DEVICE_ID=", done.stderr)
        self.assertEqual(self.picked("--id", "00008132-000000000000BBB1", document=document).stdout.split("\t")[2], "Second iPad\n")

    def test_a_device_that_is_not_ready_does_not_count_as_one_of_several(self):
        document = devices.copied(devices.recording(), devices.IPAD, "00008132-000000000000BBB1", "Second iPad")
        document = devices.edited(document, "00008132-000000000000BBB1", ("connection", "state"), "unavailable")
        self.assertEqual(self.picked("--kind", "ipad", document=document).stdout.split("\t")[0], devices.IPAD)

    def test_a_kind_with_no_ready_device_says_why_and_never_picks_one(self):
        document = devices.edited(devices.recording(), devices.IPAD, ("connection", "pairingState"), "unpaired")
        done = self.picked("--kind", "ipad", document=document)
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertIn("Test iPad does not trust this Mac yet", done.stderr)

    def test_a_kind_this_mac_has_not_seen_is_said(self):
        document = devices.recording()
        document["result"]["devices"] = [entry for entry in document["result"]["devices"] if entry["properties"]["hardware"]["udid"] != devices.IPAD]
        done = self.picked("--kind", "ipad", document=document)
        self.assertEqual(done.returncode, 1)
        self.assertIn("No iPad is known to this Mac", done.stderr)

    def test_a_device_id_that_is_not_a_device_or_not_the_kind_asked_for_is_refused(self):
        self.assertIn("is not an iPhone, iPad, or Apple Watch that this Mac can reach", self.picked("--id", "no-such-device").stderr)
        done = self.picked("--kind", "iphone", "--id", devices.IPAD)
        self.assertEqual(done.returncode, 2)
        self.assertIn("Test iPad, an iPad, and DEVICE is iphone", done.stderr)

    def test_a_device_id_names_the_device_even_when_it_is_not_ready(self):
        document = devices.edited(devices.recording(), devices.IPAD, ("connection", "state"), "unavailable")
        done = self.picked("--id", devices.IPAD, document=document)
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertIn("Test iPad is not reachable", done.stderr)

    def test_the_mac_and_a_missing_name_are_refused_before_devicectl_is_asked(self):
        for arguments, said in ((("--kind", "mac"), "The Mac runs the app itself"), ((), "Name the device")):
            with self.subTest(arguments), tempfile.TemporaryDirectory() as folder:
                done, calls = run(folder, "pick", *arguments)
                self.assertEqual(done.returncode, 2)
                self.assertIn(said, done.stderr)
                self.assertEqual(devices.calls(calls), [], "devicectl is not asked about a request that no list could answer")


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

    def test_the_environment_comes_first_and_is_read_without_a_file(self):
        with tempfile.TemporaryDirectory() as folder:
            done = self.team(folder, DEVELOPMENT_TEAM=TEAM)
            self.assertEqual((done.returncode, done.stdout), (0, TEAM + "\n"))

    def test_a_value_that_is_not_a_team_id_is_refused_and_not_passed_on(self):
        for value in ("not a team", "ABC", "TEAM-ID-001", '"TESTTEAM01"'):
            with self.subTest(value), tempfile.TemporaryDirectory() as folder:
                done = self.team(folder, DEVELOPMENT_TEAM=value)
                self.assertEqual((done.returncode, done.stdout), (1, ""))
                self.assertIn("is not a Team ID, which is 10 letters and digits", done.stderr)

    def test_local_xcconfig_is_read_when_git_ignores_it_and_the_last_setting_wins(self):
        with tempfile.TemporaryDirectory() as folder:
            work = self.repository(folder)
            (work / "Local.xcconfig").write_text(f"// mine\nDEVELOPMENT_TEAM = AAAAAAAAAA\nDEVELOPMENT_TEAM = {TEAM} // the second\n", encoding="utf-8")
            done = self.team(folder)
            self.assertEqual((done.returncode, done.stdout), (0, TEAM + "\n"), done.stderr)

    def test_the_environment_wins_over_local_xcconfig(self):
        with tempfile.TemporaryDirectory() as folder:
            work = self.repository(folder)
            (work / "Local.xcconfig").write_text("DEVELOPMENT_TEAM = AAAAAAAAAA\n", encoding="utf-8")
            self.assertEqual(self.team(folder, DEVELOPMENT_TEAM=TEAM).stdout, TEAM + "\n")

    def test_a_local_xcconfig_that_git_does_not_ignore_is_refused_so_no_team_id_is_committed(self):
        with tempfile.TemporaryDirectory() as folder:
            work = self.repository(folder, ignore="")
            (work / "Local.xcconfig").write_text(f"DEVELOPMENT_TEAM = {TEAM}\n", encoding="utf-8")
            done = self.team(folder)
            self.assertEqual((done.returncode, done.stdout), (1, ""))
            self.assertIn("Local.xcconfig is not ignored by git, so its team id would be committed", done.stderr)
            self.assertNotIn(TEAM, done.stderr)

    def test_a_local_xcconfig_that_is_tracked_is_refused_though_the_ignore_line_names_it(self):
        with tempfile.TemporaryDirectory() as folder:
            work = self.repository(folder)
            (work / "Local.xcconfig").write_text(f"DEVELOPMENT_TEAM = {TEAM}\n", encoding="utf-8")
            subprocess.run(["git", "add", "-f", "Local.xcconfig"], check=True, cwd=work, capture_output=True, timeout=limits.GIT)
            done = self.team(folder)
            self.assertEqual(done.returncode, 1)
            self.assertIn("git rm --cached Local.xcconfig", done.stderr)

    def test_a_folder_that_is_no_repository_has_nothing_to_commit_so_local_xcconfig_is_read(self):
        with tempfile.TemporaryDirectory() as folder:
            work = Path(folder) / "app"
            work.mkdir()
            (work / "Local.xcconfig").write_text(f"DEVELOPMENT_TEAM = {TEAM}\n", encoding="utf-8")
            env = {"GIT_CEILING_DIRECTORIES": folder}
            done, _ = run(folder, "team", environment=env)
            self.assertEqual((done.returncode, done.stdout), (0, TEAM + "\n"), done.stderr)

    def test_a_team_the_project_already_holds_is_left_to_the_project(self):
        with tempfile.TemporaryDirectory() as folder:
            project = Path(folder) / "app" / "App.xcodeproj"
            project.mkdir(parents=True)
            (project / "project.pbxproj").write_text(f"\t\t\t\tDEVELOPMENT_TEAM = {TEAM};\n", encoding="utf-8")
            done = self.team(folder)
            self.assertEqual((done.returncode, done.stdout), (0, "\n"))
            self.assertIn("git tracks that file, so its id is committed", done.stderr)
            self.assertIn("set Team to None under Signing & Capabilities", done.stderr)
            self.assertNotIn(TEAM, done.stdout + done.stderr)
            listed, _ = run(folder, "list")
            self.assertIn("Signing team: set in the Xcode project. App.xcodeproj/project.pbxproj holds a team, and git tracks that file", listed.stdout)
            (project / "project.pbxproj").write_text('\t\t\t\tDEVELOPMENT_TEAM = "";\n', encoding="utf-8")
            self.assertEqual(self.team(folder).returncode, 1, "a team that Xcode cleared is no team")

    def test_no_team_says_where_to_put_one_in_plain_words(self):
        with tempfile.TemporaryDirectory() as folder:
            done = self.team(folder)
            self.assertEqual((done.returncode, done.stdout), (1, ""))
            for words in ("No signing team", "Xcode > Settings > Accounts", "Local.xcconfig", "export DEVELOPMENT_TEAM", "Membership details"):
                self.assertIn(words, done.stderr)

    def test_the_list_says_where_the_team_is_set_and_never_prints_it(self):
        with tempfile.TemporaryDirectory() as folder:
            done, _ = run(folder, "list", environment={"DEVELOPMENT_TEAM": TEAM})
            self.assertIn("Signing team: set in the environment.", done.stdout)
            self.assertNotIn(TEAM, done.stdout + done.stderr)
        with tempfile.TemporaryDirectory() as folder:
            done, _ = run(folder, "list")
            self.assertIn("Signing team: No signing team.", done.stdout)
            self.assertEqual(done.returncode, 0, "a list without a team is still a list")


if __name__ == "__main__":
    unittest.main()
