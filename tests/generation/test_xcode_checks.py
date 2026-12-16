"""`make verify-xcode` itself: which checks run, which do not run again, and what its lines claim.

Each test runs the real tool in a small repository with checks of its own. `xcodebuild`, `xcrun`, `sw_vers`, and `ioreg`
are stand-ins that read what they say from files, so none of them builds or starts a simulator.
"""

import contextlib
import io
import itertools
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
for folder in ("tooling", "tests/xcode"):
    if str(ROOT / folder) not in sys.path:
        sys.path.insert(0, str(ROOT / folder))
import apps  # noqa: E402
import limits  # noqa: E402
import xcode_checks  # noqa: E402
import xcode_passes  # noqa: E402
import xcode_simulators  # noqa: E402

TOOLS = ("xcode_checks.py", "xcode_passes.py", "xcode_simulators.py", "run_limited.py")

APPS = """
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def app(folder):
    made = Path(folder) / "app"
    made.mkdir()
    (made / "App.swift").write_text((ROOT / "template.swift").read_text())
    (made / "Makefile").write_text("build:\\n\\tmkdir -p .build && echo built >> $$HOME/ran\\n")
    return made


def clone(source, target):
    shutil.copytree(source, target)


EVERY_APP = {"app": app}
"""

CHECKS = """
import os
import time
import unittest
from pathlib import Path

import helper
from harness import ROOT, XcodeTest, check

HOME = Path(os.environ["HOME"])


def note(line):
    with open(HOME / "ran", "a") as file:
        file.write(line + "\\n")


class Checks(XcodeTest):
    @check("first", part="one", seconds=2, app="app", simulator=True, reads=["named.txt"])
    def test_first(self):
        self.does("first")

    @check("second", part="two", seconds=1, app="app", simulator=True)
    def test_second(self):
        self.does("second")

    @check("mac", part="two", seconds=1, app="app")
    def test_mac(self):
        self.app()
        note("mac")

    @check("plain", part="two", seconds=1)
    def test_plain(self):
        note("plain")

    def does(self, name):
        self.app("iphone")
        note(f"{name} {os.environ['SIMULATOR_ID']} {os.environ['XCODE_LOCK']} {sorted(set(os.environ) & {'AUDIT_SCREENS', 'BUILT'})}")
        plan = HOME / f"{name}.py"
        if plan.exists():
            exec(plan.read_text())
"""

XCRUN = """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
home = Path(os.environ["HOME"])
arguments = sys.argv[2:]
with open(home / "simctl", "a") as file:
    file.write(" ".join(arguments) + "\\n")
state = json.loads((home / "simulators.json").read_text())
if arguments[0] == "list":
    print(json.dumps(state))
elif arguments[0] == "create":
    identifier = f"MADE-{arguments[1].split(',')[0].split()[-1]}"
    (home / "Library/Developer/CoreSimulator/Devices" / identifier / "data").mkdir(parents=True, exist_ok=True)
    print(identifier)
"""


def runtime(build="24B8117", name="iOS 27.2", identifier="iOS-27-2", phones=("iPhone 17 Pro", "iPhone 18 Pro", "iPhone 18 Pro Max")):
    return {"identifier": f"com.apple.CoreSimulator.SimRuntime.{identifier}", "name": name, "buildversion": build, "isAvailable": True,
            "supportedDeviceTypes": [{"name": phone, "identifier": f"type.{phone.replace(' ', '-')}"} for phone in phones]}


class Factory:
    """A repository with two checks on a simulator, one on the Mac, and one with no app, and a Mac that answers from files."""

    def __init__(self, directory):
        self.home, self.root = Path(directory).resolve() / "home", Path(directory).resolve() / "factory"
        commands = self.home / "bin"
        commands.mkdir(parents=True)
        for path, text in {"tooling/helper.py": "SAYS = 1\n", "tests/xcode/apps.py": APPS, "tests/xcode/check_all.py": CHECKS,
                           "template.swift": "let version = 1\n", "named.txt": "named\n", "other.txt": "other\n", ".gitignore": ".build/\n__pycache__/\n"}.items():
            self.write(path, text)
        for tool in TOOLS:
            shutil.copy(ROOT / "tooling" / tool, self.root / "tooling" / tool)
        shutil.copy(ROOT / "tests" / "xcode" / "harness.py", self.root / "tests" / "xcode")
        for name, text in {"xcode": "Xcode 27.2\nBuild version 27B52", "version": "27.3", "build": "26C60", "screen": "none"}.items():
            (self.home / name).write_text(text)
        self.runtimes(runtime())
        scripts = {"xcodebuild": f"#!/bin/sh\ncat '{self.home}/xcode'\n", "ioreg": f"#!/bin/sh\ncat '{self.home}/screen'\n",
                   "sw_vers": f"#!/bin/sh\n[ $1 = -buildVersion ] && cat '{self.home}/build' || cat '{self.home}/version'\n", "xcrun": XCRUN}
        for name, text in scripts.items():
            (commands / name).write_text(text)
            (commands / name).chmod(0o755)
        # On GitHub the page of a real run has a name here, and a stand-in must not write on it.
        self.environment = {**{name: value for name, value in os.environ.items() if not name.startswith(("XCODE", "SIMULATOR", "GITHUB_"))},
                            "HOME": str(self.home), "PATH": f"{commands}{os.pathsep}{os.environ['PATH']}",
                            "GIT_AUTHOR_NAME": "a", "GIT_AUTHOR_EMAIL": "a@example.com", "GIT_COMMITTER_NAME": "a", "GIT_COMMITTER_EMAIL": "a@example.com"}
        self.git("init", "--quiet")
        self.commit = self.save()

    def write(self, path, text):
        (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        (self.root / path).write_text(text)

    def append(self, path):
        self.write(path, (self.root / path).read_text() + "\n# changed\n")

    def runtimes(self, *found):
        (self.home / "simulators.json").write_text(json.dumps({"runtimes": found, "devices": {}}))

    def does(self, name, code):
        """What a check does besides noting that it ran."""
        (self.home / f"{name}.py").write_text(code)

    def git(self, *arguments):
        return subprocess.run(["git", *arguments], cwd=self.root, env=self.environment, check=True, capture_output=True, text=True,
                              timeout=limits.GIT).stdout.strip()

    def save(self):
        self.git("add", "--all")
        self.git("commit", "--quiet", "--allow-empty", "-m", "a commit")
        return self.git("rev-parse", "--short=7", "HEAD")

    def command(self, *arguments):
        return [sys.executable, str(self.root / "tooling" / "xcode_checks.py"), *arguments]

    def lines(self):
        """What each check and each build noted, since the last run began."""
        return (self.home / "ran").read_text().splitlines() if (self.home / "ran").exists() else []

    def verify(self, *arguments, **environment):
        """Run the checks. Returns the result, and the names of the checks that ran."""
        (self.home / "ran").write_text("")
        result = subprocess.run(self.command(*arguments), cwd=self.root, env={**self.environment, **environment}, check=False,
                                capture_output=True, text=True, timeout=limits.TOOL)
        return result, sorted(line.split()[0] for line in self.lines() if line != "built")

    def passes(self):
        return sorted((self.home / ".cache" / "app-workshop" / "xcode-passes").rglob("*.json"))


class WithAFactory(unittest.TestCase):
    ALL = ["first", "mac", "plain", "second"]

    def setUp(self):
        if os.name == "nt":
            self.skipTest("Xcode runs on a Mac, and the stand-ins are POSIX scripts")
        directory = tempfile.mkdtemp(prefix="factory-")
        # The tool shuts its simulators down and waits for nobody, so a stand-in can still write here for a moment.
        self.addCleanup(lambda: [shutil.rmtree(directory, ignore_errors=True) or time.sleep(0.2) for _ in range(3) if os.path.exists(directory)])
        self.factory = Factory(directory)

    def passes_once(self):
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (0, self.ALL), result.stdout + result.stderr)
        self.assertRegex(result.stdout, r"(?m)^PASSED         first, in \d+ s: built \d+, booted \d+\.$", "a pass says where its time went")
        self.assertRegex(result.stdout, r"\nRan 4 tests in [\d.]+s\n\nOK\nLeft [12] simulators of these checks running for the next run\. ")
        self.assertNotIn("shutdown", [line.split()[0] for line in (self.factory.home / "simctl").read_text().splitlines()[-3:]])


class NotRunAgain(WithAFactory):
    def test_a_check_with_the_same_inputs_does_not_run_and_no_line_says_that_it_did(self):
        self.passes_once()
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (0, []), result.stdout + result.stderr)
        for name in self.ALL:
            self.assertRegex(result.stdout, rf"(?m)^NOT RUN AGAIN  {name}: nothing it reads changed since it passed at {self.factory.commit} "
                                            r"on 20\d\d-\d\d-\d\d at \d\d:\d\d UTC, in \d+ s\.$")
        self.assertRegex(result.stdout, r"\nRan 0 tests in [\d.]+s\n\nNOTHING RAN \(unchanged=4\)\n\Z")
        self.assertNotIn("PASSED", result.stdout)
        self.assertNotRegex(result.stdout, r"(?m)^OK")

    def test_the_commit_it_names_is_the_one_that_passed_and_it_says_when_that_had_changes(self):
        self.passes_once()
        first = self.factory.commit
        self.factory.write("other.txt", "a file that no check reads\n")
        self.assertNotEqual(self.factory.save(), first)
        result, ran = self.factory.verify()
        self.assertEqual(ran, [], result.stdout)
        self.assertIn(f"since it passed at {first} on ", result.stdout)
        self.factory.write("template.swift", "let version = 2\n")
        self.factory.verify()
        result, ran = self.factory.verify()
        self.assertEqual(ran, [], result.stdout)
        self.assertRegex(result.stdout, r"first: nothing it reads changed since it passed at [0-9a-f]{7} with uncommitted changes on ")

    def test_a_change_to_any_input_runs_it_again_and_names_the_input(self):
        """The stale pass. Each of these would let a check read as proved when nobody asked it."""
        factory, with_an_app = self.factory, ["first", "mac", "second"]
        on_a_simulator = ["first", "second"]
        changes = {
            "its app": (lambda: factory.write("template.swift", "let version = 2\n"), with_an_app, "its app"),
            "the check": (lambda: factory.append("tests/xcode/check_all.py"), self.ALL, "the check"),
            "a module the check imports": (lambda: factory.append("tooling/helper.py"), self.ALL, "the check"),
            "a file the check names": (lambda: factory.append("named.txt"), ["first"], "the check"),
            "the harness": (lambda: factory.append("tests/xcode/harness.py"), self.ALL, "the check"),
            "the tool": (lambda: factory.append("tooling/xcode_checks.py"), self.ALL, "the check"),
            "the tool that keeps passes": (lambda: factory.append("tooling/xcode_passes.py"), self.ALL, "the check"),
            "the tool that makes simulators": (lambda: factory.append("tooling/xcode_simulators.py"), self.ALL, "the check"),
            "Xcode": (lambda: (factory.home / "xcode").write_text("Xcode 27.2\nBuild version 27B53"), self.ALL, "Xcode"),
            "macOS": (lambda: (factory.home / "build").write_text("26C61"), self.ALL, "macOS"),
            "the runtime": (lambda: factory.runtimes(runtime("24B8118")), on_a_simulator, "the simulator"),
            "the device": (lambda: factory.runtimes(runtime("24B8118", phones=("iPhone 19 Pro",))), on_a_simulator, "the simulator"),
        }
        self.passes_once()
        for name, (change, expected, said) in changes.items():
            with self.subTest(name):
                change()
                result, ran = factory.verify()
                self.assertEqual((result.returncode, ran), (0, expected), result.stdout + result.stderr)
                self.assertRegex(result.stdout, rf"(?m)^TO RUN         {expected[0]}: changed since it passed at [0-9a-f]{{7}}: {said}\.$")
                self.assertEqual(factory.verify()[1], [], "and then it has passed on the new input")

    def test_a_github_run_shows_what_did_not_run_beside_its_green_tick(self):
        self.passes_once()
        page = self.factory.home / "summary.md"
        page.write_text("")
        result, ran = self.factory.verify(GITHUB_STEP_SUMMARY=str(page))
        self.assertEqual((result.returncode, ran), (0, []))
        self.assertEqual(len(re.findall(r"(?m)^::notice title=An Xcode check did not run again::NOT RUN AGAIN  ", result.stdout)), 4)
        self.assertEqual([line.split()[4] for line in page.read_text().splitlines()], ["first:", "mac:", "plain:", "second:"])

    def test_going_back_to_an_input_that_passed_does_not_run_again(self):
        self.passes_once()
        self.factory.write("template.swift", "let version = 2\n")
        self.factory.verify()
        self.factory.write("template.swift", "let version = 1\n")
        self.assertEqual(self.factory.verify()[1], [])

    def test_again_runs_every_check(self):
        self.passes_once()
        result, ran = self.factory.verify("--again")
        self.assertEqual((result.returncode, ran), (0, self.ALL), result.stdout)
        self.assertNotIn("NOT RUN AGAIN", result.stdout)

    def test_a_record_that_is_not_whole_or_not_its_own_is_not_a_pass(self):
        self.passes_once()
        first, _, _, second = self.factory.passes()
        self.assertEqual([path.parent.name for path in (first, second)], ["first", "second"])
        whole, other = first.read_text(), json.loads(second.read_text())
        damage = {
            "cut short": whole[:-40],
            "empty": "",
            "another check's": json.dumps(other),
            "another check's under this name": json.dumps({**other, "check": "first"}),
            "an input edited": whole.replace("27B52", "27B99"),
            "no commit": json.dumps({**json.loads(whole), "commit": ""}),
            "an older form": json.dumps({**json.loads(whole), "schema": 0}),
        }
        for name, text in damage.items():
            with self.subTest(name):
                first.write_text(text)
                result, ran = self.factory.verify()
                self.assertEqual((result.returncode, ran), (0, ["first"]), result.stdout + result.stderr)
                self.assertEqual(json.loads(first.read_text())["inputs"], json.loads(whole)["inputs"], "the pass is written again")


EVERYTHING = """
import os
import unittest
from pathlib import Path

from harness import ROOT, XcodeTest, check

HOME = Path(os.environ["HOME"])


class Everything(XcodeTest):
    @check("everything", part="three", seconds=1, reads=["*"])
    def test_everything(self):
        (HOME / "ran").write_text((HOME / "ran").read_text() + "everything\\n")
        plan = HOME / "everything.py"
        if plan.exists():
            exec(plan.read_text())
"""


CHECK_THAT_READS_WHEN_IMPORTED = """
import unittest
from pathlib import Path

from harness import ROOT, XcodeTest, check

(ROOT / {!r}).read_text()


class Imports(XcodeTest):
    @check("imports", part="four", seconds=1, reads=["named.txt"])
    def test_imports(self):
        pass
"""


class WhatIsAPass(WithAFactory):
    def with_a_check_that_reads_everything(self):
        self.factory.write("tests/xcode/check_everything.py", EVERYTHING)
        self.factory.save()

    def test_a_check_that_fails_keeps_no_pass_and_shows_what_failed(self):
        self.factory.does("first", "self.assertEqual(1, 2, 'a planted failure')")
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (1, self.ALL), "the others still run")
        self.assertIn("FAILED         first, after ", result.stdout)
        self.assertIn("a planted failure", result.stdout)
        self.assertRegex(result.stdout, r"\nRan 4 tests in [\d.]+s\n\nFAILED \(failures=1\)\n")
        self.assertNotIn("PASSED         first", result.stdout)
        kept = re.search(r"Its logs are in (\S+)\.\n", result.stdout)
        self.assertTrue(kept and (self.factory.root / kept[1] / "log.txt").is_file(), result.stdout)
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (1, ["first"]), "it runs until it passes")

    def test_a_check_that_fails_on_inputs_it_once_passed_with_loses_that_pass(self):
        self.passes_once()
        self.factory.does("first", "self.fail('it fails now and then')")
        self.assertEqual(self.factory.verify("--again")[0].returncode, 1)
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (1, ["first"]), result.stdout)

    def test_a_check_that_skips_or_dies_has_not_passed(self):
        for name, code in {"skips": "self.skipTest('no reason')", "leaves": "os._exit(0)", "is killed": "os.kill(os.getpid(), 9)"}.items():
            with self.subTest(name):
                self.factory.does("first", code)
                result, ran = self.factory.verify("--part", "one")
                self.assertEqual((result.returncode, ran), (1, ["first"]), result.stdout)
                self.assertNotIn("PASSED", result.stdout)
                self.assertEqual(self.factory.passes(), [])

    def test_a_check_that_ran_with_part_of_it_left_out_has_passed_and_keeps_no_pass(self):
        """What ran passed. A pass that holds a skip says nothing about what was skipped, and on the next run it would say the
        same, so it is not kept and the totals count the check as skipped and not as passed."""
        self.with_a_check_that_reads_everything()
        self.factory.does("everything", "self.left_out('2 of its tests did not run (test_a, test_b)')")
        for _ in range(2):
            result, ran = self.factory.verify("--part", "everything")
            self.assertEqual((result.returncode, ran), (0, ["everything"]), result.stdout + result.stderr)
            self.assertRegex(result.stdout, r"(?m)^PASSED         everything, in \d+ s: 2 of its tests did not run \(test_a, test_b\)\.$")
            self.assertRegex(result.stdout, r"(?m)^               everything: it ran with part of it left out, so this pass is not kept\.$")
            self.assertRegex(result.stdout, r"\nRan 1 test in [\d.]+s\n\nOK \(skipped=1\)\n")
            self.assertEqual(self.factory.passes(), [])
        self.factory.does("everything", "pass")
        self.assertEqual(self.factory.verify("--part", "everything")[1], ["everything"])
        self.assertEqual([path.parent.name for path in self.factory.passes()], ["everything"], "a whole pass is kept")

    def test_the_version_tags_are_inputs_of_a_check_that_reads_every_file(self):
        """Tests that read the changelog and the tags skip, or hold another answer, when a checkout has no tags."""
        self.with_a_check_that_reads_everything()
        self.assertEqual(self.factory.verify("--part", "everything")[1], ["everything"])
        self.assertEqual(self.factory.verify("--part", "everything")[1], [], "nothing changed")
        self.factory.git("tag", "v0.1.0")
        result, ran = self.factory.verify("--part", "everything")
        self.assertEqual(ran, ["everything"], result.stdout)
        self.assertRegex(result.stdout, r"(?m)^TO RUN         everything: changed since it passed at [0-9a-f]{7}: the version tags\.$")
        self.assertEqual(self.factory.verify("--part", "everything")[1], [])
        self.factory.write("other.txt", "moved on\n")
        self.factory.save()
        self.factory.git("tag", "--force", "v0.1.0")
        result, ran = self.factory.verify("--part", "everything")
        self.assertEqual(ran, ["everything"], "the same name on another object is another tag")
        # A check that reads only the files it names does not run again for a tag.
        self.assertEqual(self.factory.verify("--part", "two")[1], ["mac", "plain", "second"])
        self.factory.git("tag", "v0.2.0")
        self.assertEqual(self.factory.verify("--part", "two")[1], [])

    def test_a_worker_that_dies_after_it_wrote_a_passing_report_has_not_passed(self):
        """The report is the worker's own word. A pass needs the report and an exit status of zero."""
        for name, code in {"is stopped by its own exit": "import atexit\natexit.register(lambda: os._exit(9))",
                           "is killed at its end": "import atexit\natexit.register(lambda: os.kill(os.getpid(), 9))"}.items():
            with self.subTest(name):
                self.factory.does("first", code)
                result, ran = self.factory.verify("--part", "one", "--again")
                self.assertEqual((result.returncode, ran), (1, ["first"]), result.stdout)
                self.assertNotIn("PASSED", result.stdout)
                self.assertRegex(result.stdout, r"FAILED         first, after \d+ s\..*\n-+\nIt wrote a report that says it passed, and then ended with -?\d+")
                self.assertEqual(self.factory.passes(), [])

    def test_a_check_that_reads_a_file_it_did_not_name_fails_and_says_to_name_it(self):
        """Otherwise a change to that file would not run it again. A check runs where only the files it names are."""
        self.factory.does("first", "(ROOT / 'other.txt').read_text()")
        result, _ = self.factory.verify("--part", "one")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("FileNotFoundError", result.stdout)
        self.assertRegex(result.stdout, r"it looked for other\.txt\. If that is a file of this repository, name it in `reads` in its @check")
        self.assertEqual(self.factory.passes(), [])

    def test_a_process_that_a_check_starts_can_read_the_files_it_names_and_no_others(self):
        read = "import subprocess, sys\nsubprocess.run([sys.executable, '-c', 'import sys; open(sys.argv[1]).read()', str(ROOT / {!r})], check=True)"
        self.factory.does("first", read.format("named.txt"))
        result, ran = self.factory.verify("--part", "one")
        self.assertEqual((result.returncode, ran), (0, ["first"]), result.stdout)
        self.factory.does("first", read.format("other.txt"))
        result, ran = self.factory.verify("--part", "one", "--again")
        self.assertEqual((result.returncode, ran), (1, ["first"]), "a file that no digest covers is not there to be read")
        self.assertNotIn("PASSED", result.stdout)

    def test_a_module_that_reads_a_file_when_it_is_imported_fails_its_check(self):
        """The hook that watches what a check opens is installed before the check is imported, and the folder it runs in has
        only the files it names."""
        self.factory.write("tests/xcode/check_import.py", CHECK_THAT_READS_WHEN_IMPORTED.format("other.txt"))
        result, _ = self.factory.verify("--part", "four")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertRegex(result.stdout, r"it looked for other\.txt\.")
        self.assertEqual(self.factory.passes(), [])
        self.factory.write("tests/xcode/check_import.py", CHECK_THAT_READS_WHEN_IMPORTED.format("named.txt"))
        result, ran = self.factory.verify("--part", "four")
        self.assertEqual((result.returncode, ran), (0, []), result.stdout)  # the check writes no line of its own
        self.assertEqual([path.parent.name for path in self.factory.passes()], ["imports"])

    def test_a_check_that_reads_every_file_still_fails_on_one_that_no_digest_covers(self):
        """It runs in the repository, because it needs every file, and its own hook says what it opened."""
        self.with_a_check_that_reads_everything()
        self.factory.write(".gitignore", ".build/\n__pycache__/\n*.cache\n")
        self.factory.write("notes.cache", "ignored by git\n")
        self.factory.save()
        self.factory.does("everything", "(ROOT / 'notes.cache').read_text()")
        result, _ = self.factory.verify("--part", "everything")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("FAILED         everything: it passed, and it read notes.cache, which is not among its inputs.", result.stdout)
        self.assertEqual(self.factory.passes(), [])

    def test_a_module_of_a_check_that_reads_every_file_cannot_read_at_import_what_no_digest_covers(self):
        self.factory.write("tests/xcode/check_everything.py", EVERYTHING.replace('HOME = Path(os.environ["HOME"])\n', 'HOME = Path(os.environ["HOME"])\n(ROOT / "notes.cache").read_text()\n'))
        self.factory.write(".gitignore", ".build/\n__pycache__/\n*.cache\n")
        self.factory.write("notes.cache", "ignored by git\n")
        self.factory.save()
        result, _ = self.factory.verify("--part", "everything")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("it read notes.cache, which is not among its inputs.", result.stdout)
        self.assertEqual(self.factory.passes(), [])

    def test_a_pass_is_not_kept_when_a_file_changed_while_the_check_ran(self):
        # The check runs on copies, so it changes the file of the repository by the path that the test knows.
        self.factory.does("first", f"Path({str(self.factory.root / 'named.txt')!r}).write_text('changed during the run')")
        result, _ = self.factory.verify("--part", "one")
        self.assertIn("a file it reads changed while it ran, so this pass is not kept", result.stdout)
        self.assertEqual(self.factory.passes(), [])

    def test_a_variable_in_the_shell_cannot_make_a_check_do_less(self):
        self.factory.verify(AUDIT_SCREENS="settings", BUILT="1")
        noted = [line for line in self.factory.lines() if line.startswith(("first", "second"))]
        self.assertEqual(len(noted), 2)
        self.assertTrue(all(line.endswith(" []") for line in noted), noted)

    def test_a_run_that_is_stopped_ends_its_checks_and_keeps_nothing_of_them(self):
        # The check stops the tool that started it, as Ctrl-C or the end of a GitHub job does, and would then go on for two minutes.
        self.factory.does("first", "note(f'pid {os.getpid()}'); os.kill(os.getppid(), 15); time.sleep(120)")
        result, _ = self.factory.verify("--part", "one")
        self.assertEqual(result.returncode, 128 + signal.SIGTERM, result.stdout + result.stderr)
        self.assertIn("STOPPED.", result.stdout)
        self.assertEqual(self.factory.passes(), [])
        (line,) = [line for line in self.factory.lines() if line.startswith("pid ")]
        with self.assertRaises(ProcessLookupError):
            os.kill(int(line.split()[1]), 0)

    def test_a_forced_rerun_that_is_stopped_or_killed_leaves_no_pass_to_stand_for_it(self):
        """The old pass is dropped when the check begins, and written again only after a whole pass."""
        self.passes_once()
        for name, number in {"stopped": signal.SIGTERM, "killed outright": signal.SIGKILL}.items():
            with self.subTest(name):
                self.factory.does("first", f"note(f'pid {{os.getpid()}}'); os.kill(os.getppid(), {int(number)}); time.sleep(120)")
                result, _ = self.factory.verify("--part", "one", "--again")
                self.assertEqual(result.returncode, 128 + signal.SIGTERM if number == signal.SIGTERM else -signal.SIGKILL, result.stdout + result.stderr)
                self.assertNotIn("first", [path.parent.name for path in self.factory.passes()], "the check began, so its old pass is gone")
                self.assertIn("second", [path.parent.name for path in self.factory.passes()], "a check that did not begin keeps its pass")
                self.factory.does("first", "pass")
                result, ran = self.factory.verify("--part", "one")
                self.assertEqual((result.returncode, ran), (0, ["first"]), "nothing stands for the run that did not end")
                self.assertIn("first", [path.parent.name for path in self.factory.passes()])

    def test_a_locked_screen_blocks_the_mac_app_and_fails_the_run(self):
        (self.factory.home / "screen").write_text('"IOConsoleUsers" = ({"CGSSessionScreenIsLocked"=Yes})')
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (1, ["first", "plain", "second"]), result.stdout)
        self.assertIn("NOT RUN        mac: this Mac's screen is locked", result.stdout)
        self.assertRegex(result.stdout, r"\nRan 4 tests in [\d.]+s\n\nFAILED \(skipped=1\)\n")
        self.assertEqual([path.parent.name for path in self.factory.passes()], ["first", "plain", "second"])

    def test_without_xcode_nothing_runs_and_nothing_passes(self):
        (self.factory.home / "bin" / "xcodebuild").write_text("#!/bin/sh\necho 'no developer directory' >&2\nexit 1\n")
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (2, []), result.stdout)
        self.assertIn("NOT RUN: the Xcode checks did not run, so they say nothing. xcodebuild -version failed: no developer directory", result.stderr)

    def test_one_part_runs_its_own_checks_and_an_unknown_part_runs_none(self):
        self.assertEqual(self.factory.verify("--part", "two")[1], ["mac", "plain", "second"])
        self.assertEqual(self.factory.verify("--part", "second", "--again")[1], ["second"], "a check can be asked for by its name")
        result, ran = self.factory.verify("--part", "three")
        self.assertEqual((result.returncode, ran), (2, []))
        self.assertIn("There is no part or check three. The parts are one, two, and the checks are first, mac, plain, second.", result.stderr)


class SideBySide(WithAFactory):
    def test_two_checks_at_once_have_a_simulator_and_a_lock_each_and_share_one_build(self):
        # Each waits until it has seen the other running, so this passes only when both run at the same time.
        meet = ("(HOME / '{0}.here').touch()\nfor _ in range(400):\n    if (HOME / '{1}.here').exists(): break\n    time.sleep(0.05)\n"
                "else: self.fail('{1} never ran beside {0}')")
        for one, other in (("first", "second"), ("second", "first")):
            self.factory.does(one, meet.format(one, other))
        result, _ = self.factory.verify(XCODE_SIMULATORS="ID-1 ID-2")
        self.assertEqual(result.returncode, 2, "no simulator has those identifiers")
        listing = json.loads((self.factory.home / "simulators.json").read_text())
        listing["devices"] = {runtime()["identifier"]: [{"udid": f"ID-{number}", "name": f"Mine {number}", "deviceTypeIdentifier": "type.iPhone-18-Pro"}
                                                        for number in (1, 2)]}
        (self.factory.home / "simulators.json").write_text(json.dumps(listing))
        result, ran = self.factory.verify(XCODE_SIMULATORS="ID-1 ID-2")
        self.assertEqual((result.returncode, ran), (0, self.ALL), result.stdout + result.stderr)
        lines = self.factory.lines()
        self.assertEqual(lines.count("built"), 1, "one build for both")
        lanes = [line.split()[1:3] for line in lines if line.startswith(("first", "second"))]
        self.assertEqual({simulator for simulator, _ in lanes}, {"ID-1", "ID-2"})
        self.assertEqual(len({lock for _, lock in lanes}), 2, "a lock each, so that neither waits for the other")
        calls = (self.factory.home / "simctl").read_text().splitlines()
        self.assertEqual([line for line in calls if line.startswith(("create", "shutdown", "erase", "delete"))], [], "it leaves a simulator you named as it was")

    def test_naming_one_simulator_twice_stops_the_run_before_any_check_starts(self):
        listing = json.loads((self.factory.home / "simulators.json").read_text())
        listing["devices"] = {runtime()["identifier"]: [{"udid": "ID-1", "name": "Mine", "deviceTypeIdentifier": "type.iPhone-18-Pro"}]}
        (self.factory.home / "simulators.json").write_text(json.dumps(listing))
        result, ran = self.factory.verify(XCODE_SIMULATORS="ID-1 ID-1")
        self.assertEqual((result.returncode, ran), (2, []), result.stdout + result.stderr)
        self.assertIn("XCODE_SIMULATORS names ID-1 more than once", result.stderr)

    def test_a_simulator_with_our_name_that_this_tool_did_not_make_stops_the_run_and_is_never_asked_to_do_anything(self):
        kind = xcode_simulators.newest({"runtimes": [runtime()]})
        listing = json.loads((self.factory.home / "simulators.json").read_text())
        listing["devices"] = {runtime()["identifier"]: [{"udid": "THEIRS", "name": xcode_simulators.name_of(1, kind), "deviceTypeIdentifier": kind.type}]}
        (self.factory.home / "simulators.json").write_text(json.dumps(listing))
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (2, []), result.stdout + result.stderr)
        self.assertIn("did not make it", result.stderr)
        self.assertIn("xcrun simctl delete THEIRS", result.stderr, "it says what to do")
        calls = (self.factory.home / "simctl").read_text().splitlines()
        self.assertEqual([line for line in calls if "THEIRS" in line], [], "not shut down, not erased, not deleted, not booted")

    LAUNCH = "x.swift:229: error: -[A.B c] : Application 'com.example.app' does not have a process ID"

    def evidence_log(self, *lines):
        """What a check writes where `make` leaves its evidence, as the lines of one log. The form of an XCTest failure line
        is the one that this test used before, and the form of the line that ends a test is the one that run.sh looks for.
        No real Xcode log is on this Mac, so neither form is confirmed here."""
        return ("log = Path(os.environ['XCODE_CHECKS_RUN']) / 'checks/first/app/docs/quality/evidence/iphone-audit.log'\n"
                f"log.parent.mkdir(parents=True, exist_ok=True)\nlog.write_text({chr(10).join(lines)!r} + chr(10))\n")

    def only_the_first_try(self, *lines):
        """A check whose app fails to launch the first time, with `lines` in its log, and passes the second time."""
        once = "if not (HOME / 'again').exists():\n    (HOME / 'again').touch()\n    " + (
            self.evidence_log(*lines) + "self.fail('the first try')").replace("\n", "\n    ")
        self.factory.does("first", once)

    def test_a_check_whose_app_xcode_could_not_start_gets_one_second_try_that_says_so(self):
        self.only_the_first_try(self.LAUNCH, "Test Case '-[A.B c]' failed (60.0 seconds).")
        result, ran = self.factory.verify("--part", "one")
        self.assertEqual((result.returncode, ran), (0, ["first", "first"]), result.stdout)
        self.assertIn("SECOND TRY     first: Xcode could not start the app (Application 'com.example.app' does not have a process ID).", result.stdout)
        self.factory.does("first", self.evidence_log(self.LAUNCH) + "self.fail('no app')")
        result, ran = self.factory.verify("--part", "one", "--again")
        self.assertEqual((result.returncode, ran), (1, ["first", "first"]), "an app that cannot start fails")
        self.factory.does("first", "self.fail('anything else')")
        result, ran = self.factory.verify("--part", "one", "--again")
        self.assertEqual((result.returncode, ran), (1, ["first"]), "any other failure counts at once")

    def test_a_second_try_is_never_written_down_as_a_pass_and_both_reports_are_kept(self):
        self.only_the_first_try(self.LAUNCH)
        result, ran = self.factory.verify("--part", "one")
        self.assertEqual((result.returncode, ran), (0, ["first", "first"]), result.stdout)
        self.assertRegex(result.stdout, r"(?m)^PASSED         first, in \d+ s.*\.$")
        self.assertRegex(result.stdout, r"(?m)^               first: it needed a second try, so this pass is not kept\. The first try failed with: .*does not have a process ID")
        self.assertEqual(self.factory.passes(), [], "the same inputs failed once")
        kept = re.search(r"Both tries' logs are in (\S+)\.\n", result.stdout)
        self.assertTrue(kept and (self.factory.root / kept[1] / "first-try" / "log.txt").is_file(), result.stdout)
        self.assertTrue((self.factory.root / kept[1] / "log.txt").is_file())
        self.assertEqual(self.factory.verify("--part", "one")[1], ["first"], "the next run begins it again")
        self.assertIn("first", [path.parent.name for path in self.factory.passes()], "and a whole pass on the first try is kept")

    def test_a_second_try_that_fails_too_shows_what_each_try_said(self):
        self.factory.does("first", self.evidence_log(self.LAUNCH) + "self.fail('no app')")
        result, ran = self.factory.verify("--part", "one")
        self.assertEqual((result.returncode, ran), (1, ["first", "first"]), result.stdout)
        self.assertEqual(len(re.findall(r"no app", result.stdout)), 2, "the report of each try")
        self.assertIn("first try", result.stdout)
        self.assertIn("second try", result.stdout)
        kept = re.search(r"Its logs are in (\S+)\.", result.stdout)
        self.assertTrue(kept and (self.factory.root / kept[1] / "first-try" / "log.txt").is_file(), result.stdout)

    def test_a_failure_that_is_not_the_launch_is_never_tried_again(self):
        """The second try is for a launch that Xcode could not do. A test of the app that failed on its own is a real failure,
        and a pass of the second try would hide it."""
        real = "x.swift:50: error: -[A.B d] : XCTAssertEqual failed: (\"1\") is not equal to (\"2\")"
        cases = {
            "another test failed beside it": [self.LAUNCH, "Test Case '-[A.B c]' failed (60.0 seconds).", real, "Test Case '-[A.B d]' failed (3.0 seconds)."],
            "a test failed with no word of the launch": [self.LAUNCH, "Test Case '-[A.B c]' failed (60.0 seconds).", "Test Case '-[A.B d]' failed (3.0 seconds)."],
            "the same test failed in another way too": [self.LAUNCH, real.replace("A.B d", "A.B c")],
            "something else was refused first": ["x.swift:3: error: cannot find 'x' in scope", self.LAUNCH],
        }
        for name, lines in cases.items():
            with self.subTest(name):
                (self.factory.home / "again").unlink(missing_ok=True)
                self.only_the_first_try(*lines)
                result, ran = self.factory.verify("--part", "one", "--again")
                self.assertEqual((result.returncode, ran), (1, ["first"]), result.stdout)
                self.assertNotIn("SECOND TRY", result.stdout)

    def test_every_run_builds_in_the_same_empty_folder_and_leaves_nothing_there(self):
        """The path of a file is part of what Xcode keeps a compiled file under."""
        place = self.factory.home / ".cache" / "app-workshop" / "run"
        (place / "apps" / "app").mkdir(parents=True)
        (place / "apps" / "app" / "left by a run that was killed").touch()
        self.factory.does("first", "note(f\"in {os.environ['XCODE_CHECKS_RUN']} {sorted(path.name for path in (Path(os.environ['XCODE_CHECKS_RUN']) / 'apps' / 'app').iterdir())}\")")
        for _ in range(2):
            result, ran = self.factory.verify("--part", "one", "--again")
            self.assertEqual((result.returncode, ran), (0, ["first", "in"]), result.stdout + result.stderr)
            self.assertIn(f"in {place} ['app']", self.factory.lines())
            self.assertFalse(place.exists())

    def test_a_build_that_fails_fails_each_check_that_needs_it(self):
        self.factory.write("tests/xcode/apps.py", APPS.replace("mkdir -p .build && echo built >> $$HOME/ran", "echo broken >> $$HOME/ran && exit 1"))
        result, ran = self.factory.verify()
        self.assertEqual((result.returncode, ran), (1, ["broken", "mac", "plain"]), result.stdout)
        self.assertIn("FAILED (failures=2)", result.stdout)


class Simulators(unittest.TestCase):
    def test_the_newest_runtime_for_every_iphone_is_used_and_not_one_made_for_a_single_device(self):
        kind = xcode_simulators.newest({"runtimes": [
            runtime("24A434", "iOS 27.0", "iOS-27-0"), runtime(), runtime("24B91016s", "iOS 27.2", "iOS-27-2-iPhone19-4", ("iPhone Duo",)),
            {**runtime("24C1", "iOS 27.3", "iOS-27-3"), "isAvailable": False}, runtime("24R1", "watchOS 27.2", "watchOS-27-2")]})
        self.assertEqual(str(kind), "iPhone 18 Pro on iOS 27.2 (24B8117)")
        with self.assertRaisesRegex(RuntimeError, "no iOS simulator runtime"):
            xcode_simulators.newest({"runtimes": []})

    def test_simulators_you_name_must_be_one_kind(self):
        found = {"runtimes": [runtime()], "devices": {runtime()["identifier"]: [
            {"udid": "A", "name": "a", "deviceTypeIdentifier": "type.iPhone-17"}, {"udid": "B", "name": "b", "deviceTypeIdentifier": "type.iPhone-18-Pro"}]}}
        self.assertEqual(xcode_simulators.chosen(found, ["A"]).type, "type.iPhone-17")
        with self.assertRaisesRegex(RuntimeError, "different kinds"):
            xcode_simulators.chosen(found, ["A", "B"])
        with self.assertRaisesRegex(RuntimeError, "names C"):
            xcode_simulators.chosen(found, ["A", "C"])

    def test_a_simulator_named_twice_would_serve_two_lanes_so_it_is_refused(self):
        found = {"runtimes": [runtime()], "devices": {runtime()["identifier"]: [
            {"udid": "A", "name": "a", "deviceTypeIdentifier": "type.iPhone-18-Pro"}, {"udid": "B", "name": "b", "deviceTypeIdentifier": "type.iPhone-18-Pro"}]}}
        self.assertEqual(xcode_simulators.chosen(found, ["A", "B"]).type, "type.iPhone-18-Pro")
        for named in (["A", "A"], ["A", "B", "A"]):
            with self.subTest(named), self.assertRaisesRegex(RuntimeError, "names A more than once"):
                xcode_simulators.chosen(found, named)

    def test_only_a_name_like_ours_is_looked_at_and_the_name_alone_proves_nothing(self):
        name = xcode_simulators.name_of(1, xcode_simulators.newest({"runtimes": [runtime()]}))
        self.assertEqual(name, "App Workshop checks 1, iPhone 18 Pro, iOS 27.2 (24B8117)")
        found = {"devices": {"r": [{"udid": "A", "name": name}, {"udid": "B", "name": "iPhone 18 Pro"}, {"udid": "C", "name": f"My {name}"}]}}
        self.assertEqual(xcode_simulators.named(found), [(name, "A")])


class MakingSimulators(unittest.TestCase):
    """`prepare` with a stand-in for simctl that keeps its devices in a list and their data in folders."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder, self.calls, self.devices, self.numbers = Path(directory.name), [], [], itertools.count(1)
        for name, value in (("DEVICES", self.folder / "Devices"), ("REGISTRY", self.folder / "registry" / "xcode-simulators.json"),
                            ("simctl", self.simctl)):
            patched = mock.patch.object(xcode_simulators, name, value)
            patched.start()
            self.addCleanup(patched.stop)
        self.found = {"runtimes": [runtime()], "devices": {}}
        self.kind = xcode_simulators.newest(self.found)

    def simctl(self, *arguments, **_):
        self.calls.append(arguments[0])
        if arguments[0] == "create":
            identifier = f"ID-{next(self.numbers)}"
            (self.folder / "Devices" / identifier / "data").mkdir(parents=True)
            self.devices.append({"name": arguments[1], "udid": identifier, "deviceTypeIdentifier": arguments[2]})
            return identifier + "\n"
        if arguments[0] == "bootstatus":
            (self.folder / "Devices" / arguments[1] / "data" / "booted").write_text("the work of a first boot")
        if arguments[0] == "erase":
            shutil.rmtree(self.folder / "Devices" / arguments[1] / "data")
            (self.folder / "Devices" / arguments[1] / "data").mkdir()
        return ""

    def prepare(self, count=1, **environment):
        self.calls.clear()
        self.found["devices"] = {self.kind.runtime: list(self.devices)}
        said = []
        with mock.patch.dict(os.environ, environment):
            return xcode_simulators.prepare(count, self.found, self.kind, said.append), said

    def device(self, name, identifier, mark=None):
        """A simulator that is on this Mac already, with a file of its own, and a setup marker when `mark` says what it holds."""
        data = self.folder / "Devices" / identifier / "data"
        data.mkdir(parents=True, exist_ok=True)
        (data / "theirs.txt").write_text("what its owner made")
        (data / xcode_simulators.MARK).unlink(missing_ok=True)
        if mark is not None:
            (data / xcode_simulators.MARK).write_text(mark if isinstance(mark, str) else json.dumps(mark))
        self.devices.append({"name": name, "udid": identifier, "deviceTypeIdentifier": self.kind.type})

    def name(self, number=1):
        return xcode_simulators.name_of(number, self.kind)

    def untouched(self, identifier):
        return (self.folder / "Devices" / identifier / "data" / "theirs.txt").read_text() == "what its owner made"

    def test_a_simulator_with_our_name_that_this_tool_did_not_make_is_an_error_and_is_never_reset(self):
        self.device(self.name(), "THEIRS")
        with self.assertRaises(RuntimeError) as raised:
            self.prepare()
        message = str(raised.exception)
        self.assertIn(f'"{self.name()}"', message)
        self.assertIn("did not make it", message)
        self.assertIn("xcrun simctl delete THEIRS", message, "it says what to do")
        self.assertIn("xcrun simctl rename THEIRS", message)
        self.assertEqual(self.calls, [], "it did not even shut it down")
        self.assertTrue(self.untouched("THEIRS"))
        self.assertEqual(xcode_simulators.registered(), {}, "and it is not registered")

    def test_a_simulator_that_is_not_registered_is_not_erased_whatever_called_for_it(self):
        self.device(self.name(), "THEIRS")
        with self.assertRaisesRegex(RuntimeError, "will not erase THEIRS"):
            xcode_simulators._set_up(self.name(), "THEIRS", self.kind, None, print)
        self.assertEqual(self.calls, [])
        self.assertTrue(self.untouched("THEIRS"))

    def test_the_one_this_tool_made_is_used_beside_another_that_has_its_name(self):
        self.device(self.name(), "THEIRS")
        self.device(self.name(), "OURS-0")
        xcode_simulators.register("OURS-0", self.name())
        (self.folder / "Devices" / "OURS-0" / "data" / xcode_simulators.MARK).write_text(json.dumps(xcode_simulators._mark()))
        self.assertEqual(self.prepare()[0], ["OURS-0"])
        self.assertEqual(self.calls, [])
        self.assertTrue(self.untouched("THEIRS"))

    def test_a_simulator_of_the_version_before_is_taken_up_only_when_its_own_setup_marker_says_it_made_it(self):
        current = xcode_simulators._mark()
        self.device(self.name(1), "OLD-1", current)
        self.device(self.name(2), "OLD-2", {"version": 0, "off": []})
        first, said = self.prepare(2)
        self.assertEqual(first[0], "OLD-1")
        self.assertEqual(first[1], "OLD-2", "set up again, as one of an older setup is")
        self.assertEqual([call for call in self.calls if call in ("create", "delete", "erase")], ["erase"], "only the one of an older setup")
        self.assertEqual(set(xcode_simulators.registered()), {"OLD-1", "OLD-2"})
        self.assertEqual(sum("was made by an earlier version of this tool" in line for line in said), 2, "and it says so")
        self.assertTrue(self.untouched("OLD-1"))
        for mark in ("not json", "[]", {"version": "1", "off": []}, {"version": 1}, {"off": []}):
            with self.subTest(mark):
                self.devices.clear()
                self.device(self.name(), "NO-MARK", mark)
                with mock.patch.object(xcode_simulators, "REGISTRY", self.folder / "other" / "registry.json"):
                    with self.assertRaisesRegex(RuntimeError, "did not make it"):
                        self.prepare()
                    self.assertEqual(xcode_simulators.registered(), {})
                self.assertTrue(self.untouched("NO-MARK"))

    def test_a_simulator_that_was_erased_has_no_marker_and_cannot_be_taken_up(self):
        self.device(self.name(), "ERASED")
        with self.assertRaisesRegex(RuntimeError, "did not make it"):
            self.prepare()
        self.assertTrue(self.untouched("ERASED"))

    def test_each_one_that_is_made_is_registered_at_once_even_when_three_are_made_together(self):
        made, _ = self.prepare(3)
        self.assertEqual(set(xcode_simulators.registered()), set(made), "no registration was lost to another")
        self.assertEqual(sorted(xcode_simulators.registered().values()), sorted(self.name(number) for number in (1, 2, 3)))
        self.assertFalse(list(xcode_simulators.REGISTRY.parent.glob("*.part")), "no half-written file is left")

    def test_stop_and_delete_touch_only_what_this_tool_made(self):
        self.device(self.name(1), "THEIRS")
        self.device(self.name(2), "OLD", xcode_simulators._mark())
        self.device(self.name(3), "OURS")
        xcode_simulators.register("OURS", self.name(3))
        self.found["devices"] = {self.kind.runtime: list(self.devices)}
        for action, expected in (("stop", ["shutdown OLD", "shutdown OURS"]), ("delete", ["shutdown OLD", "delete OLD", "shutdown OURS", "delete OURS"])):
            with self.subTest(action):
                asked, shown = [], io.StringIO()
                with mock.patch.object(xcode_simulators, "listed", lambda: self.found), \
                        mock.patch.object(xcode_simulators, "simctl", lambda *arguments, **_: asked.append(" ".join(arguments[:2]))), \
                        contextlib.redirect_stdout(shown):
                    self.assertEqual(xcode_simulators.main([action]), 0)
                self.assertEqual(asked, expected)
                self.assertIn("THEIRS", shown.getvalue())
                self.assertIn("xcrun simctl delete THEIRS", shown.getvalue(), "it says what is left, and what to do")
                self.assertTrue(self.untouched("THEIRS"))
        self.assertEqual(xcode_simulators.registered(), {}, "what was deleted is no longer registered")

    def test_one_is_made_once_then_found_by_its_name_and_never_deleted(self):
        first, _ = self.prepare(2)
        self.assertEqual(len(set(first)), 2)
        self.assertEqual(self.calls.count("spawn"), 2 * len(xcode_simulators.OFF), "each service is turned off in each")
        self.assertEqual(self.prepare(2), (first, []))
        self.assertEqual(self.calls, [], "nothing to do")
        (self.folder / "Devices" / first[0] / "data" / xcode_simulators.MARK).unlink()  # as `simctl erase` leaves it
        self.assertEqual(self.prepare(2)[0], first, "the same one, set up again")
        self.assertEqual([call for call in self.calls if call in ("create", "delete", "erase", "bootstatus")], ["erase", "bootstatus"])
        self.found["runtimes"] = [runtime("24B8118")]
        self.kind = xcode_simulators.newest(self.found)
        newer, _ = self.prepare(2)
        self.assertEqual(set(newer) & set(first), set(), "another runtime has simulators of its own")
        self.assertNotIn("delete", self.calls)

    @unittest.skipUnless(sys.platform == "darwin", "the archive is made with the tar of macOS")
    def test_the_data_of_a_first_boot_goes_to_the_next_machine_and_to_no_other_kind(self):
        archive = self.folder / "simulator.tar.gz"
        self.prepare(SIMULATOR_DATA=str(archive))
        self.assertTrue(archive.is_file())
        self.devices.clear()  # another machine
        (identifier,), _ = self.prepare(SIMULATOR_DATA=str(archive))
        self.assertNotIn("bootstatus", self.calls, "the first boot was not done again")
        self.assertEqual((self.folder / "Devices" / identifier / "data" / "booted").read_text(), "the work of a first boot")
        self.devices.clear()
        self.found["runtimes"] = [runtime("24B8118")]
        self.kind = xcode_simulators.newest(self.found)
        _, said = self.prepare(SIMULATOR_DATA=str(archive))
        self.assertIn("bootstatus", self.calls, "data of another runtime is not used")
        self.assertIn("holds data for iPhone 18 Pro on iOS 27.2 (24B8117)", " ".join(said))
        archive.write_bytes(b"not an archive")
        self.devices.clear()
        self.prepare(SIMULATOR_DATA=str(archive))
        self.assertIn("bootstatus", self.calls, "an archive that cannot be read is made again")
        self.assertGreater(archive.stat().st_size, 100)


class TheChecks(unittest.TestCase):
    def test_every_check_has_a_job_in_the_workflow_and_every_job_has_a_check(self):
        workflow = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        parts = re.findall(r"(?m)^        part: \[([\w, -]+)\]$", workflow)
        self.assertEqual(len(parts), 1, "the workflow names its parts on one line")
        checks = [check for check, _ in xcode_checks.load().values()]
        self.assertEqual(sorted(parts[0].split(", ")), sorted({check.part for check in checks}))
        self.assertEqual({check.name for check in checks}, {"audit-start", "audit-settings", "planted-faults", "iphone", "perf", "sdk-rules", "mac",
                                                           "mac-another-character", "mac-edited-scene", "factory"})

    def test_the_mac_job_gets_the_version_tags_before_it_runs_the_factorys_tests(self):
        """The pass of the check `factory` is kept by the tags, so a checkout that has none would keep a pass that skipped the
        tests which read them."""
        workflow = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        job = workflow[workflow.index("  verify-xcode:\n"):workflow.index("  specs:\n")]
        fetch = "git fetch --no-tags --depth=1 origin '+refs/tags/v*:refs/tags/v*'"
        self.assertEqual(job.count(fetch), 1)
        self.assertLess(job.index(fetch), job.index("make verify-xcode PART="))

    def test_each_app_comes_out_the_same_twice_so_that_its_digest_means_something(self):
        for name, make in apps.EVERY_APP.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as one, tempfile.TemporaryDirectory() as other:
                self.assertEqual(xcode_passes.digest_of_tree(make(one)), xcode_passes.digest_of_tree(make(other)))

    def test_each_planted_fault_has_a_check_that_must_name_it(self):
        named = re.findall(r'"(Planted [a-z -]+)"', (ROOT / "tests" / "xcode" / "check_audit.py").read_text(encoding="utf-8"))
        planted = re.findall(r'\("(Planted [a-z -]+)', apps.PLANTED)
        self.assertGreaterEqual(len(planted), 9)
        for words in planted:
            with self.subTest(words):
                self.assertTrue(any(words.startswith(name) for name in named), "nothing looks for it")

    def test_the_iphone_check_still_asserts_that_the_tests_draw_no_board_when_it_is_off(self):
        """It ran as a test in test_scaffold.py before 6ab126f moved it here, and the move dropped this line. The check cannot
        run without a simulator, so what this reads is the line itself."""
        source = (ROOT / "tests" / "xcode" / "check_iphone.py").read_text(encoding="utf-8")
        self.assertRegex(source, r'self\.assertFalse\(\(disabled\.parent / "shots"\)\.exists\(\)')

    def test_a_digest_tells_a_moved_byte_a_renamed_file_and_a_new_mode_apart(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "a").write_text("xy")
            (root / "b").write_text("z")
            seen = {xcode_passes.digest_of_tree(root)}
            (root / "a").write_text("x")
            (root / "b").write_text("yz")
            seen.add(xcode_passes.digest_of_tree(root))
            (root / "b").rename(root / "c")
            seen.add(xcode_passes.digest_of_tree(root))
            if os.name != "nt":
                (root / "c").chmod(0o755)
                seen.add(xcode_passes.digest_of_tree(root))
            self.assertEqual(len(seen), 4 if os.name != "nt" else 3)
            with self.assertRaises(ValueError):
                xcode_passes.digest_of_tree(root / "none")
        with self.assertRaises(ValueError):
            xcode_passes.digest_of({"Xcode": ""})


if __name__ == "__main__":
    unittest.main()
