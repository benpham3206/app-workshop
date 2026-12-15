import contextlib
import io
import json
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import test_scaffold

if str(test_scaffold.ROOT / "tooling") not in sys.path:
    sys.path.insert(0, str(test_scaffold.ROOT / "tooling"))
import readiness  # noqa: E402
import limits  # noqa: E402


ENCRYPTION = "ITSAppUsesNonExemptEncryption"
KEY = "INFOPLIST_KEY_" + ENCRYPTION
REVIEW = "Record a reviewed encryption decision"
TARGET = "A" * 24
RELEASE = "B" * 24
STORE = "C" * 24


class ReleaseEncryption(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._template_dir = tempfile.TemporaryDirectory()
        app = cls._generate(cls._template_dir.name, ["ios"])
        gates = app / "docs/quality/gates.json"
        data = json.loads(gates.read_text(encoding="utf-8"))
        for gate in data["gates"]:
            gate.update(status="done", evidence=["docs/product/BRIEF.md"])
        gates.write_text(json.dumps(data), encoding="utf-8")
        for name in json.loads((app / "resources/placeholders.json").read_text(encoding="utf-8")):
            (app / name).write_text("Replacement art fixture", encoding="utf-8")
        for args in (["init", "--quiet"], ["add", "."]):
            subprocess.run(["git", *args], cwd=app, check=True, capture_output=True, timeout=limits.GIT)
        cls._template_app = app

    @classmethod
    def tearDownClass(cls):
        cls._template_dir.cleanup()

    @staticmethod
    def _generate(directory, platforms):
        result, app = test_scaffold.ScaffoldContracts().starter(
            directory, platforms=platforms, modules=[], options={}, sensors={},
            product={"name": "Neutral Preview", "slug": "neutral-preview", "bundle_id": "app.neutral.preview"},
            links={"support": "https://neutral.app/support/", "privacy": "https://neutral.app/privacy/"})
        if result.returncode != 0:
            raise AssertionError(result.stderr)
        return app

    def generate(self, directory, platforms):
        return self._generate(directory, platforms)

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.app = Path(directory.name) / "app"
        shutil.copytree(self._template_app, self.app)
        self.project = self.app / "App.xcodeproj/project.pbxproj"
        self.checklist = self.app / "docs/release/CHECKLIST.md"
        self.original = self.checklist.read_text(encoding="utf-8")
        self.settings = {"SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
                         "GENERATE_INFOPLIST_FILE": "YES", KEY: "NO"}
        self.objects = {
            "root": {"isa": "PBXProject", "targets": [TARGET], "buildConfigurationList": "projectList"},
            "projectList": {"isa": "XCConfigurationList", "buildConfigurations": ["projectRelease", "projectStore"]},
            "projectRelease": self.configuration("Release", {}),
            "projectStore": self.configuration("AppStore", {}),
            TARGET: {"isa": "PBXNativeTarget", "name": "Phone", "buildConfigurationList": "list",
                     "productType": "com.apple.product-type.application"},
            "list": {"isa": "XCConfigurationList", "defaultConfigurationName": "Release",
                     "buildConfigurations": [RELEASE]},
            RELEASE: self.configuration("Release", self.settings),
        }
        self.write_project()

    @staticmethod
    def configuration(name, settings):
        return {"isa": "XCBuildConfiguration", "name": name, "buildSettings": settings}

    def write_project(self):
        self.project.write_bytes(plistlib.dumps({"rootObject": "root", "objects": self.objects}))

    def release(self, expected=1):
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = readiness.main(["--project", str(self.app), "--release"])
        out, err = stdout.getvalue(), stderr.getvalue()
        self.assertEqual(code, expected, out + err)
        self.assertIn("Tracked secret scan: clean", out)
        return out

    def record(self):
        self.checklist.write_text(self.original.replace("| Reviewed for this release | No |",
                                                       "| Reviewed for this release | Yes |"))

    def scheme(self, container="App.xcodeproj"):
        scheme = self.app / container / "xcshareddata/xcschemes/Store.xcscheme"
        scheme.parent.mkdir(parents=True, exist_ok=True)
        scheme.write_text(f"""<Scheme><BuildAction><BuildActionEntries>
            <BuildActionEntry buildForArchiving="YES"><BuildableReference BlueprintIdentifier="{TARGET}"
                ReferencedContainer="container:App.xcodeproj"/></BuildActionEntry>
            </BuildActionEntries></BuildAction><ArchiveAction buildConfiguration='AppStore'/></Scheme>""")
        return scheme

    def test_every_release_needs_each_review_field(self):
        self.assertIn(REVIEW, self.release())
        (self.app / "App/Encryption.swift").write_text("private import CryptoKit\n")
        self.assertIn(REVIEW, self.release())
        self.record()
        self.release(0)
        complete = self.checklist.read_text()
        for field, value in (("Reviewed for this release", "No"), (f"`{ENCRYPTION}`", "Pending"),
                             ("Review notes", "")):
            with self.subTest(field=field):
                line = next(line for line in complete.splitlines() if line.startswith(f"| {field} |"))
                self.checklist.write_text(complete.replace(line, f"| {field} | {value} |"))
                self.assertIn(REVIEW, self.release())
                self.checklist.write_text(complete)
                self.release(0)

    def test_archive_checks_only_its_target_and_requires_a_second_answer(self):
        self.record()
        self.objects["root"]["targets"].append("second")
        self.objects["second"] = dict(self.objects[TARGET], name="Other", buildConfigurationList="others")
        self.objects["others"] = dict(self.objects["list"], buildConfigurations=[RELEASE, "unused"])
        self.objects["unused"] = self.configuration("AppStore", {})
        self.scheme("Store.xcworkspace")
        self.assertIn("AppStore", self.release())
        self.objects["list"]["buildConfigurations"].append(STORE)
        settings = dict(self.settings)
        del settings[KEY]
        self.objects[STORE] = self.configuration("AppStore", settings)
        self.write_project()
        self.assertIn("Phone AppStore has no resolved", self.release())
        settings[KEY] = "YES"
        self.write_project()
        self.assertIn(f"Phone AppStore sets {ENCRYPTION} to YES", self.release())
        override = f"| `{ENCRYPTION}` Phone / AppStore | YES |"
        self.checklist.write_text(self.checklist.read_text() + f"\n{override}\n")
        self.release(0)
        self.checklist.write_text(self.checklist.read_text() + f"{override}\n")
        self.assertIn("duplicate encryption review row", self.release())

    @unittest.skipUnless(sys.platform == "darwin", "OpenStep project files need macOS plutil")
    def test_same_line_ids_and_commented_setting_in_an_openstep_project(self):
        self.record()
        self.scheme()
        self.objects["list"]["buildConfigurations"].append(STORE)
        self.objects[STORE] = self.configuration("AppStore", self.settings)
        sys.path.insert(0, str(test_scaffold.ROOT / "tooling"))
        try:
            from generate.xcodeproj import _text
        finally:
            sys.path.pop(0)
        project = _text({"rootObject": "root", "objects": self.objects})
        start = project.index(RELEASE + ",")
        end = project.index(STORE + ",", start) + len(STORE) + 1
        project = project[:start] + f"{RELEASE}, {STORE}," + project[end:]
        self.project.write_text(project)
        self.release(0)
        start = project.index(STORE + " = {")
        setting = f"{KEY} = NO;"
        self.project.write_text(project[:start] + project[start:].replace(setting, f"/*\n{setting}\n*/"))
        self.assertIn("Phone AppStore has no resolved", self.release())

    def test_generation_off_requires_a_boolean_in_the_selected_plist(self):
        self.record()
        self.settings.update(GENERATE_INFOPLIST_FILE="NO", INFOPLIST_FILE="$(SRCROOT)/Info.plist")
        self.write_project()
        plist = self.app / "Info.plist"
        for value in ({}, {ENCRYPTION: "NO"}, {ENCRYPTION: 0}):
            plist.write_bytes(plistlib.dumps(value))
            self.assertIn("has no resolved", self.release())
        plist.write_bytes(plistlib.dumps({ENCRYPTION: False}))
        self.release(0)

    def test_sdk_overrides_only_cover_matching_platforms(self):
        self.record()
        del self.settings[KEY]
        self.settings[KEY + "[sdk=iphoneos*]"] = "NO"
        self.settings[KEY + "[sdk=iphonesimulator*]"] = "NO"
        self.settings[KEY + "[sdk=macosx*]"] = "YES"
        self.write_project()
        self.release(0)
        self.settings["SUPPORTED_PLATFORMS"] += " macosx"
        self.write_project()
        self.assertIn("macosx", self.release())
        del self.settings[KEY + "[sdk=macosx*]"]
        self.write_project()
        self.assertIn("has no resolved", self.release())
        self.settings[KEY] = "NO"
        self.write_project()
        self.release(0)

    def test_unreadable_inputs_and_unresolved_settings_block_the_scan(self):
        self.record()
        self.project.write_text("broken")
        self.assertIn("Encryption: not scanned", self.release())
        self.settings[KEY] = "$(ANSWER)"
        self.write_project()
        self.assertIn("has no resolved", self.release())
        self.settings[KEY] = "NO"
        self.write_project()
        scheme = self.scheme()
        scheme.write_text("<Scheme>")
        self.assertIn("Store.xcscheme", self.release())
        scheme.write_text("<Scheme><ArchiveAction buildConfiguration='Release'/></Scheme>")
        self.assertIn("not scanned", self.release())

    def test_a_target_override_cannot_hide_unresolved_inputs(self):
        self.record()
        self.settings["SUPPORTED_PLATFORMS"] = "unknown"
        self.write_project()
        self.assertIn("not scanned", self.release())
        self.settings["SUPPORTED_PLATFORMS"] = "iphoneos"
        self.settings["INFOPLIST_FILE"] = "Info.plist"
        (self.app / "Info.plist").write_bytes(plistlib.dumps([]))
        self.write_project()
        self.assertIn("not scanned", self.release())
        del self.settings["INFOPLIST_FILE"]
        self.objects[RELEASE]["baseConfigurationReference"] = "external"
        self.write_project()
        self.assertIn("not scanned", self.release())
        del self.objects[RELEASE]["baseConfigurationReference"]
        del self.settings[KEY]
        self.objects["projectRelease"]["buildSettings"][KEY] = "NO"
        self.write_project()
        self.release(0)

    def test_a_malformed_archive_reference_cannot_hide_an_archive(self):
        self.record()
        scheme = self.scheme()
        scheme.write_text(scheme.read_text().replace(TARGET, "UNKNOWN"))
        self.assertIn("unknown archive target", self.release())
        scheme = self.scheme()
        scheme.write_text(scheme.read_text().replace("</Scheme>", "<ArchiveAction buildConfiguration='Release'/></Scheme>")
                          .replace("buildConfiguration='AppStore'", "buildConfiguration='Release'"))
        self.assertIn("not scanned", self.release())

    def test_generated_mac_app_keeps_sandbox_and_hardened_runtime(self):
        with tempfile.TemporaryDirectory() as directory:
            app = self.generate(directory, ["macos"])
            project = (app / "App.xcodeproj/project.pbxproj").read_text()
            configs = re.findall(r"(?ms)^[ \t]+[A-F0-9]{24} /\* target (\w+) (Debug|Release) \*/ = \{\n"
                                 r"(.*?)^[ \t]{2}\};", project)
            mac = {name: settings for target, name, settings in configs if not target.endswith("Tests")}
            self.assertEqual(set(mac), {"Debug", "Release"})
            for name, settings in mac.items():
                with self.subTest(configuration=name):
                    self.assertIn("SUPPORTED_PLATFORMS = macosx;", settings)
                    self.assertIn("ENABLE_APP_SANDBOX = YES;", settings)
                    self.assertIn("ENABLE_HARDENED_RUNTIME = YES;", settings)
