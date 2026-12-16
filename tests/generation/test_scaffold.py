import contextlib
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / "tooling") not in sys.path:
    sys.path.insert(0, str(ROOT / "tooling"))
import scaffold  # noqa: E402
import limits  # noqa: E402

TOOL = ROOT / "tooling" / "scaffold.py"
TROUBLESHOOT = ROOT / "tooling" / "troubleshoot.py"
ICON_PLAN = ROOT / "tooling" / "icon_plan.py"
EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"


def invoke(*arguments):
    argv = list(map(str, arguments))
    stdout, stderr = io.StringIO(), io.StringIO()
    returncode = 0
    try:
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            returncode = scaffold.main(argv)
    except SystemExit as exc:
        returncode = exc.code if isinstance(exc.code, int) else (1 if exc.code else 0)
    return subprocess.CompletedProcess([sys.executable, str(TOOL), *argv], returncode, stdout.getvalue(), stderr.getvalue())


class ScaffoldContracts(unittest.TestCase):
    def test_process_actions_have_stable_unique_ids(self):
        process = json.loads((ROOT / "config" / "process.json").read_text())
        self.assertEqual(process["version"], 2)
        ids = [action["id"] for phase in process["phases"] for action in phase["actions"]]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertTrue(all(action["text"] for phase in process["phases"] for action in phase["actions"]))

    def test_catalog_choices_have_navigable_sources(self):
        catalog = json.loads((ROOT / "config" / "catalog.json").read_text())
        schema = json.loads((ROOT / "config" / "schema" / "product.schema.json").read_text())
        self.assertEqual(catalog["platforms"], ["ios", "ipados", "macos", "watchos", "visionos"])
        for item in catalog["identities"]:
            self.assertTrue((ROOT / "design" / "identity" / item / "README.md").is_file(), item)
        for item in catalog["platforms"]:
            self.assertTrue((ROOT / "platforms" / item / "README.md").is_file(), item)
        for item in catalog["modules"]:
            self.assertTrue((ROOT / "modules" / item / "README.md").is_file(), item)
        self.assertEqual(catalog["identities"], schema["properties"]["identity"]["enum"])
        self.assertEqual(catalog["platforms"], schema["properties"]["platforms"]["items"]["enum"])
        self.assertEqual(catalog["modules"], schema["properties"]["modules"]["items"]["enum"])

    def test_neutral_example_generates_selected_structure(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            result = invoke("generate", "--config", EXAMPLE, "--output", output)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue((output / "AGENTS.md").is_file())
            self.assertTrue((output / "PRINCIPLES.md").is_file())
            self.assertTrue((output / "docs" / "agents" / "NAVIGATION.md").is_file())
            navigation = (output / "docs" / "agents" / "NAVIGATION.md").read_text()
            self.assertIn("platforms/ios/PROFILE.md", navigation)
            self.assertIn("platforms/watchos/PROFILE.md", navigation)
            self.assertIn("modules/active-activity/CONTRACT.md", navigation)
            self.assertIn("compatibility/IPHONE-DUO.md", navigation)
            self.assertNotIn("platforms/" + "tvos/PROFILE.md", navigation)
            self.assertNotIn("{{", navigation)
            for destination in re.findall(r"\]\(([^)]+)\)", navigation):
                if not destination.startswith("http"):
                    self.assertTrue((output / "docs" / "agents" / destination).resolve().is_file(), destination)
            self.assertEqual(list(output.rglob("*_TASK.md")), [])
            self.assertEqual(list(output.rglob("*PACKET.md")), [])
            self.assertFalse((output / (".engineering" + "-manifest")).exists())
            for path in output.rglob("*"):
                if path.is_file():
                    self.assertNotIn(b"agent-" + b"engineering", path.read_bytes(), path)
            self.assertIn("https://github.com/benpham3206/principles", (output / "AGENTS.md").read_text())
            self.assertTrue((output / "docs" / "product" / "BRIEF.md").is_file())
            self.assertTrue((output / "docs" / "START-TO-SHIP.md").is_file())
            self.assertTrue((output / "docs" / "BEGINNER-GUIDE.md").is_file())
            self.assertTrue((output / "resources" / "process.json").is_file())
            self.assertTrue((output / "docs" / "OPERATING-SYSTEM.md").is_file())
            self.assertTrue((output / "docs" / "operations" / "WORKBOARD.md").is_file())
            self.assertTrue((output / "docs" / "quality" / "TEST-MATRIX.md").is_file())
            self.assertTrue((output / "docs" / "quality" / "GLASS-AND-PERFORMANCE.md").is_file())
            self.assertTrue((output / "docs" / "engineering" / "SECURE-FAST-DEFAULTS.md").is_file())
            self.assertIn("Liquid Glass", (output / "docs" / "quality" / "GLASS-AND-PERFORMANCE.md").read_text())
            self.assertIn("Representative physical devices", (output / "docs" / "quality" / "TEST-MATRIX.md").read_text())
            self.assertTrue((output / "docs" / "quality" / "AUTOMATION.md").is_file())
            self.assertTrue((output / "docs" / "engineering" / "ECOSYSTEM.md").is_file())
            self.assertTrue((output / "docs" / "release" / "CHECKLIST.md").is_file())
            self.assertFalse((output / "docs" / "release" / "STORE-PAGE.md").exists())
            self.assertFalse((output / "docs" / "operations" / "MEASUREMENT.md").exists())
            self.assertFalse((output / "docs" / "legal").exists())
            self.assertTrue((output / "platforms" / "ios" / "PROFILE.md").is_file())
            self.assertTrue((output / "platforms" / "watchos" / "PROFILE.md").is_file())
            self.assertTrue((output / "modules" / "active-activity" / "CONTRACT.md").is_file())
            self.assertTrue((output / "modules" / "widgets" / "CONTRACT.md").is_file())
            self.assertTrue((output / "docs" / "ux" / "interactions" / "BUTTONS.md").is_file())
            self.assertTrue((output / "docs" / "ux" / "interactions" / "MENUS.md").is_file())
            self.assertTrue((output / "docs" / "ux" / "interactions" / "RENDERING.md").is_file())
            self.assertTrue((output / "docs" / "ux" / "patterns" / "ONBOARDING.md").is_file())
            self.assertTrue((output / "docs" / "ux" / "patterns" / "PERMISSIONS.md").is_file())
            self.assertTrue((output / "docs" / "ux" / "patterns" / "SETTINGS-AND-HELP.md").is_file())
            self.assertTrue((output / "docs" / "design" / "APP-ICON.md").is_file())
            self.assertTrue((output / "docs" / "design" / "NATIVE-REVIEW.md").is_file())
            self.assertTrue((output / "docs" / "compatibility" / "REVIEW.md").is_file())
            self.assertTrue((output / "docs" / "compatibility" / "IPHONE-DUO.md").is_file())
            self.assertIn("current scene or container", (output / "docs" / "compatibility" / "IPHONE-DUO.md").read_text())
            self.assertIn("Adaptive iPhone", (output / "docs" / "quality" / "TEST-MATRIX.md").read_text())
            self.assertTrue((output / "design" / "icon-brief.json").is_file())
            self.assertTrue((output / "tools" / "icon_plan.py").is_file())
            self.assertTrue((output / "tools" / "readiness.py").is_file())
            self.assertTrue((output / "Makefile").is_file())
            self.assertFalse((output / "platforms" / "tvos").exists())
            self.assertFalse((output / "tooling").exists())
            self.assertIn("paired Watch", (output / "modules" / "active-activity" / "CONTRACT.md").read_text())
            self.assertIn("separate module", (output / "modules" / "active-activity" / "CONTRACT.md").read_text())
            manifest = json.loads((output / ".apple-scaffold.json").read_text())
            self.assertEqual(manifest["selection"], json.loads(EXAMPLE.read_text()))
            self.assertEqual(json.loads((output / "design" / "icon-brief.json").read_text())["product_promise"], "")
            guide = (output / "docs" / "TROUBLESHOOTING.md").read_text()
            self.assertIn("Liquid Glass is hard to read", guide)
            self.assertIn("slow or hot on another", guide)
            self.assertIn("Duo opens or closes", guide)
            self.assertIn("Live Activity does not appear", guide)
            self.assertIn("iPhone activity does not look right on Apple Watch", guide)
            self.assertIn("Widget is missing or refreshes later than expected", guide)
            self.assertNotIn("Purchase succeeds", guide)
            self.assertNotIn("Apple TV navigation", guide)

    def test_troubleshooting_cli_filters_for_different_selection(self):
        config = json.loads(EXAMPLE.read_text())
        config["platforms"] = ["macos"]
        config["modules"] = ["commerce"]
        with tempfile.TemporaryDirectory() as directory:
            selection = Path(directory) / "selection.json"
            output = Path(directory) / "guide.md"
            selection.write_text(json.dumps(config))
            result = subprocess.run(
                [sys.executable, str(TROUBLESHOOT), "--config", str(selection), "--output", str(output)],
                cwd=ROOT, capture_output=True, text=True, check=False, timeout=limits.TOOL
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            guide = output.read_text()
            self.assertIn("Purchase succeeds", guide)
            self.assertNotIn("Live Activity does not appear", guide)
            self.assertNotIn("Duo opens or closes", guide)

    def test_agent_map_only_lists_selected_profiles_and_existing_paths(self):
        config = json.loads(EXAMPLE.read_text())
        config["platforms"] = ["macos"]
        config["modules"] = []
        with tempfile.TemporaryDirectory() as directory:
            selection = Path(directory) / "selection.json"
            output = Path(directory) / "generated"
            selection.write_text(json.dumps(config))
            result = invoke("generate", "--config", selection, "--output", output)
            self.assertEqual(result.returncode, 0, result.stderr)
            navigation = (output / "docs" / "agents" / "NAVIGATION.md").read_text()
            self.assertIn("platforms/macos/PROFILE.md", navigation)
            self.assertIn("None selected; add a capability", navigation)
            self.assertNotIn("platforms/ios/PROFILE.md", navigation)
            self.assertNotIn("modules/widgets/CONTRACT.md", navigation)
            self.assertNotIn("IPHONE-DUO.md", navigation)
            self.assertTrue((output / "platforms" / "macos" / "PROFILE.md").is_file())
            self.assertFalse((output / "docs" / "compatibility" / "IPHONE-DUO.md").exists())
            self.assertNotIn("Adaptive iPhone", (output / "docs" / "quality" / "TEST-MATRIX.md").read_text())

    def test_icon_plan_requires_product_and_generates_concept_directions(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            result = invoke("generate", "--config", EXAMPLE, "--output", output)
            self.assertEqual(result.returncode, 0, result.stderr)
            brief = output / "design" / "icon-brief.json"
            plan = output / "docs" / "design" / "ICON-PLAN.md"
            command = [sys.executable, str(output / "tools" / "icon_plan.py"), "--brief", str(brief), "--output", str(plan)]
            result = subprocess.run(command, cwd=output, capture_output=True, text=True, check=False, timeout=limits.TOOL)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(plan.exists())
            data = json.loads(brief.read_text())
            data["product_promise"] = "Help people finish a recurring task"
            data["visual_motifs"] = ["path", "spark"]
            data["icon_idea"] = "A light at the end of a folded path."
            data["accent"] = dict.fromkeys(("light", "dark", "light_contrast", "dark_contrast"), "#335588")
            data["feel"] = ["quiet"]
            brief.write_text(json.dumps(data))
            result = subprocess.run(command, cwd=output, capture_output=True, text=True, check=False, timeout=limits.TOOL)
            self.assertEqual(result.returncode, 0, result.stderr)
            text = plan.read_text()
            self.assertIn("Single symbol", text)
            self.assertIn("Relationship", text)
            self.assertIn("Distinctive geometry", text)
            self.assertIn("not final app assets", text)
            self.assertIn("Product promise.** Help people finish a recurring task", text)
            self.assertIn("Icon idea.** A light at the end of a folded path.", text)
            self.assertIn("dark_contrast #335588", text)
            self.assertIn("The icon should feel quiet.", text)
            data["platforms"] = ["tvos"]
            brief.write_text(json.dumps(data))
            unsupported = subprocess.run(command, cwd=output, capture_output=True, text=True, check=False, timeout=limits.TOOL)
            self.assertEqual(unsupported.returncode, 1)
            self.assertIn("supported platform", unsupported.stderr)
            data["platforms"] = ["ios"]
            data["identity"] = ["playful-kinetic"]
            brief.write_text(json.dumps(data))
            malformed = subprocess.run(command, cwd=output, capture_output=True, text=True, check=False, timeout=limits.TOOL)
            self.assertEqual(malformed.returncode, 1)
            self.assertIn("Unknown identity", malformed.stderr)
            self.assertNotIn("Traceback", malformed.stderr)

    def test_generated_project_checks_itself(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            result = invoke("generate", "--config", EXAMPLE, "--output", output)
            self.assertEqual(result.returncode, 0, result.stderr)
            checker = output / "tools" / "readiness.py"
            result = subprocess.run([sys.executable, str(checker)], check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("Structure: checked", result.stdout)
            self.assertIn("Tracked secret scan: not run", result.stdout)
            self.assertIn("Gates: 0 of 13 done", result.stdout)
            self.assertIn("Next: product-brief", result.stdout)
            strict = subprocess.run([sys.executable, str(checker), "--strict"], check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(strict.returncode, 1)
            gates_path = output / "docs" / "quality" / "gates.json"
            gates = json.loads(gates_path.read_text())
            gates["gates"][0]["status"] = "done"
            gates_path.write_text(json.dumps(gates))
            unproven = subprocess.run([sys.executable, str(checker)], check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(unproven.returncode, 2)
            self.assertIn("done needs at least one evidence path", unproven.stdout)
            gates["gates"][0]["evidence"] = ["docs/product/BRIEF.md"]
            gates_path.write_text(json.dumps(gates))
            proven = subprocess.run([sys.executable, str(checker)], check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(proven.returncode, 0, proven.stdout)
            self.assertIn("Gates: 1 of 13 done", proven.stdout)
            (output / "docs" / "ux" / "FLOWS.md").unlink()
            broken = subprocess.run([sys.executable, str(checker)], check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(broken.returncode, 2)
            self.assertIn("Missing docs/ux/FLOWS.md", broken.stdout)

    def test_rejects_invalid_selections(self):
        base = json.loads(EXAMPLE.read_text())
        cases = (
            {**base, "identity": "unknown"},
            {**base, "identity": ["playful-kinetic"]},
            {**base, "platforms": ["ios", "ios"]},
            {**base, "platforms": ["watchos"]},
            {**base, "platforms": ["tvos"], "modules": []},
            {**base, "unexpected": True},
            {**base, "product": {"name": "Neutral Preview", "slug": "../escape"}},
        )
        with tempfile.TemporaryDirectory() as directory:
            for index, config in enumerate(cases):
                with self.subTest(index=index):
                    path = Path(directory) / f"case-{index}.json"
                    path.write_text(json.dumps(config))
                    result = invoke("validate", "--config", path)
                    self.assertNotEqual(result.returncode, 0)

    def test_does_not_overwrite_nonempty_target(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            output.mkdir()
            marker = output / "keep.txt"
            marker.write_text("untouched")
            result = invoke("generate", "--config", EXAMPLE, "--output", output)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(marker.read_text(), "untouched")

    def test_same_selection_has_deterministic_contents(self):
        with tempfile.TemporaryDirectory() as directory:
            first = Path(directory) / "first"
            second = Path(directory) / "second"
            for output in (first, second):
                result = invoke("generate", "--config", EXAMPLE, "--output", output)
                self.assertEqual(result.returncode, 0, result.stderr)
            def files(root):
                return {str(path.relative_to(root)): path.read_bytes() for path in root.rglob("*") if path.is_file()}
            self.assertEqual(files(first), files(second))


    def starter(self, directory, **changes):
        """Generate the example with the starter and return (result, output). `changes` replace keys of the selection."""
        config = {**json.loads(EXAMPLE.read_text()), **changes}
        selection = Path(directory) / "selection.json"
        selection.write_text(json.dumps(config))
        output = Path(directory) / "generated"
        return invoke("generate", "--config", selection, "--output", output, "--starter", "apple"), output

    def test_starter_renders_a_runnable_project(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, product={"name": 'Say "Hi"', "slug": "neutral-preview"})
            self.assertEqual(result.returncode, 0, result.stderr)
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertIn("name = NeutralPreview;", project)
            self.assertIn("SWIFT_VERSION = 6.0;", project)
            self.assertIn('INFOPLIST_KEY_CFBundleDisplayName = "Say \\"Hi\\"";', project)
            self.assertIn('static let name = "Say \\"Hi\\""', (output / "Shared" / "Product.swift").read_text())
            self.assertIn("@testable import NeutralPreview", (output / "AppTests" / "FirstTaskTests.swift").read_text())
            self.assertTrue(os.access(output / "scripts" / "run.sh", os.X_OK))
            for path in output.rglob("*"):
                if path.is_file() and path.suffix in {".swift", ".pbxproj", ".sh", ".mk"}:
                    self.assertNotIn("{{", path.read_text(), path)
            self.assertFalse((output / "starter.json").exists(), "the starter's target map is the factory's")
            self.assertEqual(json.loads((output / ".apple-scaffold.json").read_text())["starter"], "apple")
            self.assertTrue((output / ".github" / "workflows" / "app-tests.yml").is_file())
            checker = subprocess.run([sys.executable, str(output / "tools" / "readiness.py")], check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(checker.returncode, 0, checker.stdout)

    def test_starter_builds_one_target_per_kind_of_platform(self):
        """iPhone, iPad, and Mac share the app target. Apple Watch has its own, carried inside the iPhone build."""
        with tempfile.TemporaryDirectory() as directory:
            # Every module and sensor the starter has code for, so the build covers all of it.
            platforms = ["ios", "ipados", "macos", "watchos"]
            catalog = json.loads((ROOT / "config" / "capabilities" / "sensors.json").read_text())["sensors"]
            sensors = {sensor["id"]: "Places a note where you are standing." for sensor in catalog
                       if set(sensor["platforms"]).intersection(platforms)}
            result, output = self.starter(directory, platforms=platforms, modules=["active-activity", "widgets"],
                                          options={}, sensors=sensors)
            self.assertEqual(result.returncode, 0, result.stderr)
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertIn('SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx";', project)
            self.assertIn('TARGETED_DEVICE_FAMILY = "1,2";', project)
            self.assertIn('SUPPORTED_PLATFORMS = "watchos watchsimulator";', project)
            self.assertIn('INFOPLIST_KEY_WKCompanionAppBundleIdentifier = "com.example.neutral-preview";', project)
            self.assertIn('name = "Embed Watch Content";', project)
            for setting in ("IPHONEOS_DEPLOYMENT_TARGET", "MACOSX_DEPLOYMENT_TARGET", "WATCHOS_DEPLOYMENT_TARGET"):
                self.assertEqual(set(re.findall(setting + r" = ([0-9.]+);", project)), {"26.0"}, setting)
            self.assertIn('devices="iphone ipad mac watch"', (output / "scripts" / "run.sh").read_text())
            for folder in ("App", "Shared", "Watch", "AppTests"):
                self.assertTrue((output / folder).is_dir(), folder)

    def test_starter_refuses_a_platform_it_has_never_built(self):
        """No check has built the starter for visionOS, so the starter does not claim it. The planning files still generate."""
        hosts = json.loads((ROOT / "config" / "catalog.json").read_text())["starters"]["apple"]["platforms_any"]
        self.assertEqual(hosts, ["ios", "ipados", "macos", "watchos"])
        for platforms in (["ios", "visionos"], ["visionos"]):
            with self.subTest(platforms=platforms), tempfile.TemporaryDirectory() as directory:
                result, output = self.starter(directory, platforms=platforms, modules=[], options={}, sensors={})
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("The apple starter has never been built for visionOS", result.stderr)
                self.assertFalse(output.exists())
        with tempfile.TemporaryDirectory() as directory:
            selection = Path(directory) / "selection.json"
            selection.write_text(json.dumps({**json.loads(EXAMPLE.read_text()), "platforms": ["ios", "visionos"],
                                             "modules": [], "options": {}, "sensors": {}}))
            planned = invoke("generate", "--config", selection, "--output", Path(directory) / "planned")
            self.assertEqual(planned.returncode, 0, planned.stderr)

    def test_starter_leaves_out_what_the_selection_does_not_build(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, platforms=["macos"], modules=[])
            self.assertEqual(result.returncode, 0, result.stderr)
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertIn("SUPPORTED_PLATFORMS = macosx;", project)
            self.assertNotIn("Watch", project)
            self.assertNotIn("UILaunchScreen", project)
            self.assertFalse((output / "Watch").exists())
            self.assertIn('devices="mac"', (output / "scripts" / "run.sh").read_text())

    def test_a_watch_only_selection_is_a_watch_only_app(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, platforms=["watchos"], modules=[])
            self.assertEqual(result.returncode, 0, result.stderr)
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertIn("INFOPLIST_KEY_WKWatchOnly = YES;", project)
            self.assertNotIn("Embed Watch Content", project)
            self.assertFalse((output / "App").exists())
            self.assertIn("@testable import NeutralPreviewWatch", (output / "AppTests" / "FirstTaskTests.swift").read_text())
            crash_tests = (output / "AppTests/CrashReportsTests.swift").read_text().strip()
            self.assertTrue(crash_tests.startswith("#if !os(watchOS)\n"))
            self.assertTrue(crash_tests.endswith("\n#endif"))

    def test_update_preserves_a_synchronous_crash_report_call_in_an_edited_scene(self):
        with tempfile.TemporaryDirectory() as directory:
            result, app = self.starter(directory, platforms=["macos"], modules=[])
            self.assertEqual(result.returncode, 0, result.stderr)
            scene = app / "App/AppMain.swift"
            edited = scene.read_text().replace("Task { await CrashReports.shared.start() }",
                                               "CrashReports.shared.start()")
            edited = edited.replace("WindowGroup {", 'WindowGroup("My notes") {')
            self.assertIn("        CrashReports.shared.start()\n", edited)
            scene.write_text(edited)
            store = app / "App/CrashReports.swift"
            store.write_text("final class CrashReports { static let shared = CrashReports(); func start() {} }\n")
            record = app / ".apple-scaffold.json"
            manifest = json.loads(record.read_text())
            manifest["files"]["App/CrashReports.swift"] = hashlib.sha256(store.read_bytes()).hexdigest()
            record.write_text(json.dumps(manifest))
            updated = invoke("update", "--project", app, "--apply")
            self.assertEqual(updated.returncode, 0, updated.stderr)
            self.assertIn("conflict  App/AppMain.swift", updated.stdout)
            self.assertIn("update    App/CrashReports.swift", updated.stdout)
            self.assertEqual(scene.read_text(), edited)
            self.assertIn("func start() {\n        Task { await startAndWait() }", store.read_text())
            if os.environ.get("APP_WORKSHOP_XCODE") == "1":
                build = limits.xcode(self, ["make", "test", "DEVICE=mac"], app)
                self.assertEqual(build.returncode, 0, build.stdout + build.stderr)

    def test_run_picks_a_simulator_on_a_runtime_made_for_every_device(self):
        """With nothing booted, the last iPhone listed was the only device of a runtime made for one device.

        GitHub's xcode-27 runner listed it in run 49408153244 on 2026-12-14, and Xcode logged that it could not
        read that runtime's build number.
        """
        runtime = "com.apple.CoreSimulator.SimRuntime."
        # The order and the names are the runner's: the runtime made for iPhone Duo comes last.
        listed = [
            ("iOS-27-0", "iOS 27.0", ["iPhone 17", "iPad (A16)"]),
            ("iOS-27-1", "iOS 27.1", ["iPhone Duo"]),
            ("iOS-27-2", "iOS 27.2", ["iPhone 17", "iPhone 18 Pro", "iPad mini (A20 Pro)"]),
            ("iOS-27-2-iPhone19-4", "iOS 27.2", ["iPhone Duo"]),
            ("watchOS-27-2", "watchOS 27.2", ["Apple Watch SE 3 (40mm)"]),
        ]
        devices, text, ids = {}, [], {}
        for key, header, names in listed:
            text.append(f"-- {header} --")
            for name in names:
                udid = "{:08X}-0000-0000-0000-000000000000".format(len(ids) + 1)
                ids[key, name] = udid
                devices.setdefault(runtime + key, []).append({"name": name, "udid": udid, "isAvailable": True})
                text.append(f"    {name} ({udid}) (Shutdown)")
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            commands = Path(directory) / "bin"
            commands.mkdir()
            listing = Path(directory) / "devices.json"
            booted = Path(directory) / "booted.txt"
            (Path(directory) / "devices.txt").write_text("\n".join(text) + "\n")
            booted.write_text("")
            stand_ins = {
                "xcrun": 'case "$*" in\n'
                         '  *booted*) cat "$STAND_IN/booted.txt" ;;\n'
                         '  *-j*) cat "$STAND_IN/devices.json" ;;\n'
                         '  *"list devices available"*) cat "$STAND_IN/devices.txt" ;;\n'
                         "esac\n",
                "xcodebuild": '[ "$1" = "-version" ] && exit 0\n'
                              'while [ "$#" -gt 0 ]; do [ "$1" = "-destination" ] && echo "$2" > "$STAND_IN/destination"; shift; done\n'
                              # A run that tested nothing is not a pass, so the stand-in says it ran one test.
                              'echo "	 Executed 1 test, with 0 failures (0 unexpected)"\n',
            }
            for name, body in stand_ins.items():
                (commands / name).write_text("#!/bin/sh\n" + body)
                (commands / name).chmod(0o755)
            listing.write_text(json.dumps({"devices": devices}))

            def chosen(device, **environment):
                run = subprocess.run(
                    ["sh", "scripts/run.sh", "test" if device == "iphone" else "run", device], check=False, cwd=output,
                    capture_output=True, text=True,
                    env={**os.environ, "SIMULATOR_ID": "", "STAND_IN": directory, "XCODE_LOCK": f"{directory}/xcode.lock",
                         "PATH": f"{commands}{os.pathsep}{os.environ['PATH']}", **environment}, timeout=limits.TOOL)
                self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
                destination = Path(directory) / "destination"
                self.assertTrue(destination.exists(), run.stdout + run.stderr)
                value = destination.read_text().strip()
                destination.unlink()
                return value

            self.assertEqual(chosen("iphone"), "id=" + ids["iOS-27-2", "iPhone 18 Pro"])
            self.assertEqual(chosen("ipad"), "id=" + ids["iOS-27-2", "iPad mini (A20 Pro)"])
            self.assertEqual(chosen("watch"), "id=" + ids["watchOS-27-2", "Apple Watch SE 3 (40mm)"])
            # A device the person named or booted is theirs to choose, whatever its runtime.
            duo = ids["iOS-27-2-iPhone19-4", "iPhone Duo"]
            self.assertEqual(chosen("iphone", SIMULATOR_ID=duo), "id=" + duo)
            booted.write_text(f"-- iOS 27.2 --\n    iPhone Duo ({duo}) (Booted)\n")
            self.assertEqual(chosen("iphone"), "id=" + duo)
            booted.write_text("")
            # A runtime made for one device is still used when it has the only iPhone.
            listing.write_text(json.dumps({"devices": {runtime + "iOS-27-2-iPhone19-4": devices[runtime + "iOS-27-2-iPhone19-4"]}}))
            (Path(directory) / "devices.txt").write_text(f"-- iOS 27.2 --\n    iPhone Duo ({duo}) (Shutdown)\n")
            self.assertEqual(chosen("iphone"), "id=" + duo)
            # A simctl that answers nothing leaves the builder the way forward, with no traceback.
            listing.write_text("")
            run = subprocess.run(["sh", "scripts/run.sh", "test", "iphone"], check=False, cwd=output, capture_output=True, text=True,
                                 env={**os.environ, "SIMULATOR_ID": "", "STAND_IN": directory, "XCODE_LOCK": f"{directory}/xcode.lock",
                                      "PATH": f"{commands}{os.pathsep}{os.environ['PATH']}"}, timeout=limits.TOOL)
            self.assertEqual(run.returncode, 1, run.stdout + run.stderr)
            self.assertIn("No available iPhone simulator.", run.stderr)
            self.assertNotIn("Traceback", run.stderr)

    def test_starter_takes_its_accent_and_links_from_the_product(self):
        with tempfile.TemporaryDirectory() as directory:
            tokens = {mode: {"page": "#FFFFFF", "surface": "#F6F3EC", "line": "#DCD6C8", "quiet": "#52504B",
                             "text": "#0E0E0D", "accent": accent}
                      for mode, accent in (("light", "#C83E2B"), ("dark", "#E0563F"))}
            result, output = self.starter(directory, tokens=tokens, links={"privacy": "https://example.com/privacy/"})
            self.assertEqual(result.returncode, 0, result.stderr)
            accent = json.loads((output / "Shared" / "Assets.xcassets" / "AccentColor.colorset" / "Contents.json").read_text())
            self.assertEqual(accent["colors"][0]["color"]["components"]["red"], "0xC8")
            self.assertEqual(accent["colors"][1]["appearances"][0]["value"], "dark")
            self.assertIn("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;",
                          (output / "App.xcodeproj" / "project.pbxproj").read_text())
            product = (output / "Shared" / "Product.swift").read_text()
            self.assertIn('ProductLink(title: "Privacy Policy", symbol: "hand.raised", address: "https://example.com/privacy/")', product)
            self.assertNotIn("Support", product)

    def test_settings_have_their_own_button_and_never_sit_in_an_overflow_menu(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            root = (output / "App" / "RootView.swift").read_text()
            items = [item for item in root.split("ToolbarItem(placement: ")[1:]]
            entry = [item for item in items if "Label(Product.settingsEntry.title, systemImage: Product.settingsEntry.symbol)" in item]
            self.assertEqual(len(entry), 1, "one button opens the settings")
            # A secondary action moves into the system's overflow menu when space is short.
            self.assertTrue(entry[0].startswith(".topBarLeading)"), entry[0][:40])
            self.assertIn("showsSettings = true", entry[0])
            # A short list of settings opens at half height, so it does not sit over an empty page.
            self.assertIn("AboutView().presentationDetents([.medium, .large])", root)
            about = (output / "App" / "AboutView.swift").read_text()
            self.assertIn(".navigationTitle(Text(Product.settingsEntry.title))", about, "the sheet is named for the button that opened it")
            self.assertIn(".navigationBarTitleDisplayMode(.inline)", about, "a large title crowds a half-height sheet")
            self.assertLess(about.index("AppSettings()"), about.index('LabeledContent("Version"'), "settings come first")
            # On Mac the same settings are the Settings window in the app menu.
            main = (output / "App" / "AppMain.swift").read_text()
            self.assertIn("Settings {\n            Form { AppSettings() }", main)

    def test_the_identity_chooses_a_gear_or_three_lines_for_the_settings_button(self):
        # A technical app shows a gear. An app led by its look shows three lines and calls the sheet Menu.
        for identity, entry in (("dark-technical", "gear"), ("calm-precise", "lines"), ("playful-kinetic", "lines")):
            with self.subTest(identity=identity), tempfile.TemporaryDirectory() as directory:
                result, output = self.starter(directory, identity=identity)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                product = (output / "Shared" / "Product.swift").read_text()
                self.assertIn(f"static let settingsEntry = SettingsEntry.{entry}", product)
                # Each case carries its own picture and name. Swapping them would show a gear named Menu.
                self.assertEqual(product.count('case .gear: "Settings"'), 1)
                self.assertEqual(product.count('case .lines: "Menu"'), 1)
                self.assertEqual(product.count('case .gear: "gearshape"'), 1)
                self.assertEqual(product.count('case .lines: "line.3.horizontal"'), 1)
                self.assertNotIn("{{", product)
                plan = json.loads((output / "resources" / "plan.json").read_text())
                self.assertEqual(plan["identity"]["settings_entry"], entry)

    def test_the_one_prominent_button_is_the_first_action(self):
        # Apple's Buttons page, read 2026-12-13: "use a button that has a prominent visual style for
        # the most likely action in a view." One prominent button on the first screen, and it starts the task.
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            views = (output / "Shared" / "EntryViews.swift").read_text()
            empty = views.split("struct EmptyEntries", 1)[1].split("\nstruct ", 1)[0]
            self.assertEqual(empty.count(".buttonStyle(.borderedProminent)"), 1)
            self.assertIn('Button("Start") { task.start() }\n                .buttonStyle(.borderedProminent)\n                .controlSize(.large)', empty)
            self.assertNotIn("borderedProminent", (output / "App" / "RootView.swift").read_text())

    def test_the_last_result_leaves_the_list_as_every_other_one_does(self):
        """A video of an iPad showed the last row gone in one frame, and a gray block behind each row that was dragged.

        No test here can see a frame. The two lines that fixed it look like leftovers, so this says what they are for.
        """
        text = (ROOT / "templates/starters/apple/App/RootView.swift").read_text(encoding="utf-8")
        results = text.split("List(selection: $selection) {", 1)[1].split("            .overlay {", 1)[0]
        self.assertRegex(results, r"(?s)^\s*Section \{.*\.onDelete \{.*\} footer: \{.*Color\.clear",
                         "a list drops a section with nothing in it, so the last row has nothing to slide out of")
        self.assertEqual(results.count("Section {"), 1, "the results share one card with the row that says Working")
        self.assertIn(".listRowBackground(background(of: entry))", results)
        self.assertIn("widthClass == .regular && selection != entry.id ? .clear : nil", text,
                      "a row in a sidebar is clear unless it is selected, and a row on iPhone keeps its card")

    def test_the_docs_name_only_starters_that_exist(self):
        # The quick start once said STARTER=ios, and the first command a reader copied failed.
        starters = {path.name for path in (ROOT / "templates" / "starters").iterdir() if path.is_dir()}
        tracked = subprocess.run(["git", "ls-files", "*.md"], check=True, cwd=ROOT, capture_output=True, text=True, timeout=limits.GIT).stdout.split()
        for name in tracked:
            text = (ROOT / name).read_text(encoding="utf-8")
            for starter in re.findall(r"(?:STARTER=|--starter[ =])([A-Za-z-]+)", text):
                self.assertIn(starter, starters, f"{name} names a starter the factory does not have")

    def test_every_app_gets_an_icon_its_identitys_type_and_crash_reports_that_start_off(self):
        with tempfile.TemporaryDirectory() as directory:
            tokens = {mode: {"page": "#FFFFFF", "surface": "#F6F3EC", "line": "#DCD6C8", "quiet": "#52504B",
                             "text": "#0E0E0D", "accent": "#C83E2B"} for mode in ("light", "dark")}
            result, output = self.starter(directory, tokens=tokens)
            self.assertEqual(result.returncode, 0, result.stderr)
            # The example is playful-kinetic, whose contract names the rounded design.
            self.assertIn("static let design: Font.Design = .rounded", (output / "Shared" / "Typography.swift").read_text())
            icon = json.loads((output / "Shared" / "AppIcon.icon" / "icon.json").read_text())
            self.assertEqual(icon["fill"]["automatic-gradient"], "extended-srgb:0.78431,0.24314,0.16863,1.00000")
            # Two groups, so the placeholder shows the depth an icon gets from layers of glass.
            self.assertEqual([group["layers"][0]["image-name"] for group in icon["groups"]], ["mark.svg", "back.svg"])
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            # The app and its watch app carry the icon; only the app the store lists answers the encryption question.
            # Each target has three configurations: Debug, Release, and Measure.
            self.assertEqual(project.count("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;"), 6)
            self.assertEqual(project.count("INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO;"), 3)
            self.assertTrue((output / "App" / "CrashReports.swift").is_file())
            self.assertTrue((output / "AppTests" / "CrashReportsTests.swift").is_file())
            self.assertIn("NSPrivacyAccessedAPICategoryUserDefaults", (output / "App" / "PrivacyInfo.xcprivacy").read_text())
            self.assertFalse((output / "App" / "Reminder.swift").exists(), "the reminder needs the notifications module")
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, modules=["notifications"])
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue((output / "App" / "Reminder.swift").is_file())
            self.assertTrue((output / "AppTests" / "ReminderTests.swift").is_file())
            self.assertIn("MODULE_NOTIFICATIONS", (output / "App.xcodeproj" / "project.pbxproj").read_text())
            self.assertIn("extended-srgb:0.00000,0.53333,1.00000", (output / "Shared" / "AppIcon.icon" / "icon.json").read_text())

    def test_release_check_lists_each_placeholder_until_the_builder_replaces_it(self):
        def release(output):
            return subprocess.run([sys.executable, str(output / "tools" / "readiness.py"), "--release"],
                                  check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            fresh = release(output)
            self.assertEqual(fresh.returncode, 1, fresh.stdout)
            for line in ("The bundle id is com.example.neutral-preview.", "needs a Support URL", "needs a Privacy Policy URL",
                         "Shared/AppIcon.icon still holds the starter's placeholder (Assets/back.svg, Assets/mark.svg, icon.json)",
                         "Gate product-brief is open"):
                self.assertIn(line, fresh.stdout)
        with tempfile.TemporaryDirectory() as directory:
            # A link copied from an example is as good as no link.
            links = {"support": "https://example.com/support/", "privacy": "https://www.example.org/privacy/"}
            result, output = self.starter(directory, links=links)
            self.assertEqual(result.returncode, 0, result.stderr)
            copied = release(output)
            for line in ("needs a Support URL; links.support in product.json is https://example.com/support/",
                         "needs a Privacy Policy URL; links.privacy in product.json is https://www.example.org/privacy/"):
                self.assertIn(line, copied.stdout)
        with tempfile.TemporaryDirectory() as directory:
            product = {"name": "Neutral Preview", "slug": "neutral-preview", "bundle_id": "app.neutral.preview"}
            links = {"support": "https://neutral.app/support/", "privacy": "https://neutral.app/privacy/"}
            result, output = self.starter(directory, product=product, links=links)
            self.assertEqual(result.returncode, 0, result.stderr)
            answered = release(output)
            for line in ("bundle id", "Support URL", "Privacy Policy URL"):
                self.assertNotIn(line, answered.stdout)
            icon = output / "Shared" / "AppIcon.icon"
            for layer in ("back.svg", "mark.svg"):
                (icon / "Assets" / layer).write_text('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"/>')
            (icon / "icon.json").write_text((icon / "icon.json").read_text().replace("0.53333", "0.60000"))
            gates_file = output / "docs" / "quality" / "gates.json"
            gates = json.loads(gates_file.read_text())
            for gate in gates["gates"]:
                gate.update(status="done", evidence=["docs/product/BRIEF.md"])
            gates_file.write_text(json.dumps(gates))
            unscanned = release(output)
            self.assertEqual(unscanned.returncode, 1, unscanned.stdout)
            if sys.platform == "darwin":
                self.assertIn("Record a reviewed encryption decision", unscanned.stdout)
            else:
                self.assertIn("Encryption: not scanned", unscanned.stdout)
            checklist = output / "docs/release/CHECKLIST.md"
            checklist.write_text(checklist.read_text().replace("| Reviewed for this release | No |",
                                                               "| Reviewed for this release | Yes |"))
            self.assertIn("Complete the tracked secret scan before release.", unscanned.stdout)
            subprocess.run(["git", "init", "--quiet"], cwd=output, check=True, capture_output=True, timeout=limits.GIT)
            subprocess.run(["git", "add", "."], cwd=output, check=True, capture_output=True, timeout=limits.GIT)
            done = release(output)
            if sys.platform == "darwin":
                self.assertEqual(done.returncode, 0, done.stdout)
                self.assertIn("nothing in the files stops an upload", done.stdout)
            else:
                self.assertEqual(done.returncode, 1, done.stdout)
                self.assertIn("Encryption: not scanned", done.stdout)
                self.assertIn("Release: 1 to do.", done.stdout)

    def test_badges_and_a_mascot_come_only_with_their_modules(self):
        def release(output):
            return subprocess.run([sys.executable, str(output / "tools" / "readiness.py"), "--release"],
                                  check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL).stdout
        chosen = ("App/Badges.swift", "AppTests/BadgesTests.swift", "Shared/Mascot.swift", "Shared/MascotArt.swift",
                  "Shared/MascotPlay.swift", "AppTests/MascotTests.swift", "AppTests/MascotPlayTests.swift",
                  "modules/badges/CONTRACT.md", "modules/mascot/CONTRACT.md")
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            for path in chosen:
                self.assertFalse((output / path).exists(), path)
            self.assertNotIn("MascotArt", (output / "resources" / "placeholders.json").read_text())
            # Every app saves its results and carries the rules page, with or without a module.
            self.assertTrue((output / "Shared" / "EntryStore.swift").is_file())
            self.assertIn("## Never lose their work", (output / "docs" / "ux" / "BEHAVIORS.md").read_text())
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, modules=["badges", "mascot"])
            self.assertEqual(result.returncode, 0, result.stderr)
            for path in chosen:
                self.assertTrue((output / path).is_file(), path)
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            for condition in ("MODULE_BADGES", "MODULE_MASCOT"):
                self.assertIn(condition, project)
            gates = {gate["id"] for gate in json.loads((output / "docs" / "quality" / "gates.json").read_text())["gates"]}
            self.assertLessEqual({"badges-mark-results", "mascot-stays-out-of-the-way"}, gates)
            # A person can turn the mascot off, and every place it stands obeys the switch.
            mascot = (output / "Shared" / "Mascot.swift").read_text()
            self.assertIn('Toggle("Show \\(MascotCharacter.name)", isOn: $showsMascot)', mascot)
            self.assertEqual(re.findall(r'"[^"\n]*Dew[^"\n]*"', mascot), [], "the settings name Dew after a builder replaces it")
            placed = [(output / path).read_text() for path in ("App/RootView.swift", "Shared/EntryViews.swift")]
            for text in placed:
                self.assertIn("TaskPicture(task: task, symbol:", text)
                self.assertNotIn("TaskMascot(task: task)", text, "a mascot placed directly ignores the switch")
            settings = (output / "App" / "AppMain.swift").read_text()
            self.assertIn("#if MODULE_MASCOT\n        MascotSection()\n        #endif", settings)
            # Hiding needs a way back. Apple Watch has no settings screen, so it gets no Hide Dew.
            play = (output / "Shared" / "MascotPlay.swift").read_text()
            self.assertIn('#if !os(watchOS)', play.split('Button("Nudge Dew")', 1)[1].split('Button("Hide Dew")', 1)[0])
            # The module is the moods and where the mascot stands. How Dew plays is one example file,
            # and the module reaches it only through MascotCharacter, so a builder can delete the play.
            self.assertLess(len(mascot.splitlines()), 120, "the module's file holds more than the moods and TaskMascot")
            self.assertEqual(re.findall(r"\bdew\b|\bDew\(|struct Dew\b|MascotArt\(", mascot), [], "the module's file knows how Dew plays")
            self.assertEqual(mascot.count("MascotCharacter(mood: mood)"), 1)
            self.assertIn("struct Dew {", play)
            self.assertIn("struct MascotCharacter: View {\n    /// What the settings switch calls the character.\n    static let name = \"Dew\"\n\n    let mood: MascotMood\n", play)
            moods, played = [(output / "AppTests" / name).read_text() for name in ("MascotTests.swift", "MascotPlayTests.swift")]
            self.assertNotIn("Dew()", moods, "a test of the moods needs the play file")
            self.assertEqual(played.count("@Test func"), 16)
            self.assertIn("if showsMascot {\n            TaskMascot(task: task)", mascot)
            # Badges has its own button. Alone in a More menu it would cost a tap and hide its name.
            root = (output / "App" / "RootView.swift").read_text()
            self.assertNotIn(".secondaryAction", root)
            self.assertIn('Label("Badges", systemImage: "rosette")', root)
            # The placeholder mascot blocks a release until the builder draws their own.
            placeholder = "Shared/MascotArt.swift is still the starter's placeholder"
            self.assertIn(placeholder, release(output))
            art = output / "Shared" / "MascotArt.swift"
            art.write_text(art.read_text() + "// drawn\n")
            drawn = release(output)
            self.assertIn("Release:", drawn, "The release check printed no verdict, so it did not run.")
            self.assertNotIn(placeholder, drawn)

    def test_starter_without_tokens_keeps_the_system_accent(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((output / "Shared" / "Assets.xcassets").exists())
            self.assertNotIn("AccentColor", (output / "App.xcodeproj" / "project.pbxproj").read_text())

    def test_a_sensor_is_off_until_the_product_names_it(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertFalse((output / "Shared" / "Sensors").exists())
            self.assertNotIn("UsageDescription", project)
            self.assertNotIn("SENSORS", project)
            self.assertEqual(json.loads((output / "resources" / "plan.json").read_text())["sensors"], [])
            self.assertIn("<array/>", (output / "App" / "PrivacyInfo.xcprivacy").read_text())

    def test_a_named_sensor_brings_its_file_its_reason_and_its_gate(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, sensors={
                "hinge": "Lays the page out across the fold.", "depth": "Measures the room to place a note."})
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(sorted(path.name for path in (output / "Shared" / "Sensors").iterdir()),
                             ["Sensor.swift", "SensorsSection.swift", "depth.swift", "hinge.swift"])
            # The catalog's order, not the spec's.
            self.assertIn("static let all: [Sensor] = [.depth, .hinge]", (output / "Shared" / "Sensors" / "Sensor.swift").read_text())
            self.assertIn('depthPurpose: LocalizedStringResource = "Measures the room to place a note."', (output / "Shared" / "Sensors" / "depth.swift").read_text())
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertIn('INFOPLIST_KEY_NSCameraUsageDescription = "Measures the room to place a note.";', project)
            self.assertIn("SENSORS $(inherited)", project)
            self.assertIn("NSPrivacyAccessedAPICategoryUserDefaults", (output / "App" / "PrivacyInfo.xcprivacy").read_text())
            gates = [gate["id"] for gate in json.loads((output / "docs" / "quality" / "gates.json").read_text())["gates"]]
            self.assertLess({"sensor-depth", "sensor-hinge"}, set(gates))
            self.assertIn("| Depth |", (output / "docs" / "engineering" / "RESOLVED-PLAN.md").read_text())

    def test_two_sensors_behind_one_permission_share_its_reason(self):
        with tempfile.TemporaryDirectory() as directory:
            _, output = self.starter(directory, sensors={
                "camera": "Photographs the page you are writing on.", "depth": "Measures the room to place a note."})
            self.assertIn('INFOPLIST_KEY_NSCameraUsageDescription = "Photographs the page you are writing on. Measures the room to place a note.";',
                          (output / "App.xcodeproj" / "project.pbxproj").read_text())

    def test_a_sensor_must_exist_and_have_a_platform_that_carries_it(self):
        with tempfile.TemporaryDirectory() as directory:
            result, _ = self.starter(directory, sensors={"sonar": "Listens for the sea floor."})
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("sensors names an unknown sensor: sonar", result.stderr)
        with tempfile.TemporaryDirectory() as directory:
            result, _ = self.starter(directory, platforms=["macos"], modules=[],
                                     sensors={"hinge": "Lays the page out across the fold."})
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("The hinge sensor needs iOS in platforms", result.stderr)

    def test_a_value_that_looks_like_a_token_is_written_as_it_is(self):
        from errors import ScaffoldError
        from generate import render
        self.assertEqual(render._render("name: {{SWIFT_NAME}}", {"SWIFT_NAME": "{{TARGET_NAME}} & {{X}}", "TARGET_NAME": "App"}),
                         "name: {{TARGET_NAME}} & {{X}}")
        with self.assertRaisesRegex(ScaffoldError, "does not fill: ..MISSING.."):
            render._render("{{MISSING}}", {})

    def test_the_built_app_is_named_after_the_product_and_the_module_is_not(self):
        from generate import xcodeproj
        self.assertEqual(xcodeproj.product_file("Field Notes", "FieldNotes"), "Field Notes")
        self.assertEqual(xcodeproj.product_file("Ben's Notes & Lists", "X"), "Ben's Notes & Lists")
        # A path separator, a build-setting reference, a quote, and an emoji are not part of a file name.
        self.assertEqual(xcodeproj.product_file('a/b: $(HOME) "c" 🌊', "X"), "a b HOME c")
        self.assertEqual(xcodeproj.product_file("..", "Fallback"), "Fallback")
        self.assertEqual(xcodeproj.product_file("🌊", "Fallback"), "Fallback")
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, modules=[], options={})
            self.assertEqual(result.returncode, 0, result.stderr)
            project = (output / "App.xcodeproj" / "project.pbxproj").read_text()
            self.assertIn('PRODUCT_NAME = "Neutral Preview";', project)
            self.assertIn("PRODUCT_MODULE_NAME = NeutralPreview;", project)
            # The signed executable keeps a plain name whatever the product is called.
            self.assertIn("EXECUTABLE_NAME = NeutralPreview;", project)
            self.assertIn('TEST_HOST = "$(BUILT_PRODUCTS_DIR)/Neutral Preview.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/NeutralPreview";', project)
            self.assertIn('path = "Neutral Preview.app";', project)
            self.assertIn('app_file="Neutral Preview"', (output / "scripts" / "run.sh").read_text())

    def test_a_module_that_runs_outside_the_app_adds_one_extension(self):
        def generated(directory, modules):
            result, output = self.starter(directory, modules=modules, options={})
            self.assertEqual(result.returncode, 0, result.stderr)
            return output, (output / "App.xcodeproj" / "project.pbxproj").read_text()

        with tempfile.TemporaryDirectory() as directory:
            output, project = generated(directory, [])
            self.assertFalse((output / "Widgets").exists())
            self.assertNotIn("app-extension", project)
            self.assertNotIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS = \"MODULE", project)
        with tempfile.TemporaryDirectory() as directory:
            output, project = generated(directory, ["widgets"])
            self.assertIn("com.apple.product-type.app-extension", project)
            self.assertIn('name = "Embed Foundation Extensions";', project)
            self.assertIn("INFOPLIST_FILE = Widgets/Info.plist;", project)
            self.assertIn("PRODUCT_BUNDLE_IDENTIFIER = \"com.example.neutral-preview.widgets\";", project)
            # Info.plist is read by the build setting, so the synchronized folder leaves it out.
            self.assertIn("membershipExceptions", project)
            self.assertTrue((output / "Widgets" / "ProductWidget.swift").is_file())
            self.assertFalse((output / "Widgets" / "TaskLiveActivity.swift").exists())
            self.assertFalse((output / "App" / "TaskActivity.swift").exists())
        with tempfile.TemporaryDirectory() as directory:
            output, project = generated(directory, ["active-activity"])
            self.assertIn("INFOPLIST_KEY_NSSupportsLiveActivities = YES;", project)
            self.assertIn("MODULE_ACTIVE_ACTIVITY", project)
            self.assertTrue((output / "Widgets" / "TaskLiveActivity.swift").is_file())
            self.assertTrue((output / "App" / "TaskActivity.swift").is_file())
            self.assertFalse((output / "Widgets" / "ProductWidget.swift").exists())

    def test_the_project_file_is_the_same_on_every_run(self):
        with tempfile.TemporaryDirectory() as first, tempfile.TemporaryDirectory() as second:
            texts = [(self.starter(directory)[1] / "App.xcodeproj" / "project.pbxproj").read_text() for directory in (first, second)]
            self.assertEqual(texts[0], texts[1])

    def test_starter_writes_each_chart_region_as_swift_and_on_the_states_page(self):
        chart = json.loads((ROOT / "core" / "statechart" / "app.json").read_text())
        files = json.loads((ROOT / "templates" / "starters" / "apple" / "starter.json").read_text())["charts"]
        self.assertEqual(set(files), {region["id"] for region in chart["regions"]}, "a region needs code, and code needs a region")
        with tempfile.TemporaryDirectory() as directory:
            # A region named for a module is in an app only with that module.
            question = {"id": "name", "kind": "text", "title": "What should we call you?", "help": "It stays on your device."}
            result, output = self.starter(directory, modules=["first-run", "app-intents"], options={}, first_run=[question])
            self.assertEqual(result.returncode, 0, result.stderr)
            page = (output / "docs" / "ux" / "STATES.md").read_text()
            for region in chart["regions"]:
                swift = (output / files[region["id"]]).read_text()
                for state in region["states"]:
                    self.assertIn(f"    /// {state['sees']}\n    case {state['id']}\n", swift)
                    self.assertIn(f"| `{state['id']}` | {state['sees']} | {state['action']} |", page)
                for move in region["transitions"]:
                    self.assertIn(f"case (.{move['from']}, .{move['on']}): .{move['to']}\n", swift)
                    self.assertIn(f"{move['from']} --> {move['to']}: {move['on']}\n", page)
            # The model changes phase in one place, through the chart's function.
            model = (output / "Shared" / "FirstTask.swift").read_text()
            self.assertEqual(re.findall(r"phase = (?!TaskPhase\.idle\n).*", model), ["phase = next }"])
            first_run = (output / "App" / "FirstRun.swift").read_text()
            self.assertEqual(re.findall(r"phase = (?!FirstRunPhase\.asking\n).*", first_run), ["phase = next"])
            index = (output / "App" / "SearchIndex.swift").read_text()
            self.assertEqual(re.findall(r"phase = (?!SearchIndexPhase\.off\n).*", index), ["phase = next"])

            plain = Path(directory) / "plain"
            self.assertEqual(invoke("generate", "--config", EXAMPLE, "--output", plain).returncode, 0)
            page = (plain / "docs" / "ux" / "STATES.md").read_text()
            self.assertNotIn("mermaid", page, "an app with no starter has no code for the chart to describe")
            self.assertNotIn("{{", page)

    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build and test with Xcode")
    def test_starter_passes_its_tests_on_iphone_and_mac(self):
        with tempfile.TemporaryDirectory() as directory:
            # Every module and sensor the starter has code for, so the build covers all of it.
            platforms = ["ios", "ipados", "macos", "watchos"]
            catalog = json.loads((ROOT / "config" / "capabilities" / "sensors.json").read_text())["sensors"]
            sensors = {sensor["id"]: "Places a note where you are standing." for sensor in catalog
                       if set(sensor["platforms"]).intersection(platforms)}
            # One first-run question of each kind, so both builds compile every control and the age request.
            questions = [{"id": "goal", "kind": "choice", "title": "What brings you here?", "help": "Pick one.",
                          "choices": [{"id": "work", "title": "Work"}]},
                         {"id": "start", "kind": "date", "title": "When do you start?", "help": "Change it later."},
                         {"id": "name", "kind": "text", "title": "What should we call you?", "optional": True},
                         {"id": "age", "kind": "age", "title": "How old are you?", "age_gates": [13, 18]},
                         {"id": "birthday", "kind": "birth-date", "title": "When is your birthday?",
                          "why": "The summary is made on the birthday."}]
            result, output = self.starter(directory, platforms=platforms, modules=["active-activity", "first-run", "widgets"],
                                          options={}, sensors=sensors, first_run=questions)
            self.assertEqual(result.returncode, 0, result.stderr)
            for device in ("iphone", "mac"):
                result = limits.xcode(self, ["make", "test", f"DEVICE={device}"], output)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                log = (output / "docs" / "quality" / "evidence" / f"{device}-test.log").read_text()
                # Xcode names a file when it compiles it, so only a line about a test says what ran. XCTest
                # writes "Test Suite 'X' started" and Swift Testing writes "Suite X started."
                ran = re.findall(r"(?i)^\W*(?:test )?(?:suite|case) .*$", log, re.MULTILINE)
                self.assertTrue([line for line in ran if "FirstTaskTests" in line], "the log names the tests that ran")
                self.assertEqual([line for line in ran if "PerformanceTests" in line], [],
                                 "make test leaves the measures to make perf")

    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to build and test with Xcode")
    def test_the_mascot_builds_with_a_character_in_place_of_dew(self):
        """The module needs only a MascotCharacter. A builder deletes Dew's play, its picture, and its tests."""
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, platforms=["macos"], modules=["mascot"], options={}, sensors={})
            self.assertEqual(result.returncode, 0, result.stderr)
            for path in ("Shared/MascotPlay.swift", "Shared/MascotArt.swift", "AppTests/MascotPlayTests.swift"):
                (output / path).unlink()
            (output / "Shared" / "Character.swift").write_text(
                'import SwiftUI\n\nstruct MascotCharacter: View {\n    static let name = "Sunny"\n\n    let mood: MascotMood\n\n    var body: some View {\n'
                '        Image(systemName: mood == .sorry ? "cloud.rain" : "sun.max")\n    }\n}\n')
            result = limits.xcode(self, ["make", "test", "DEVICE=mac"], output)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_update_leaves_out_dews_files_once_the_builder_lists_them_as_unmanaged(self):
        """Update adds a file that is missing, so a deleted Dew would come back beside the builder's character."""
        dew = ["AppTests/MascotPlayTests.swift", "Shared/MascotArt.swift", "Shared/MascotPlay.swift"]
        guide = (ROOT / "modules" / "mascot" / "README.md").read_text()
        self.assertIn('"unmanaged": ' + json.dumps(dew), guide, "the module's guide gives the line that keeps Dew out")
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, platforms=["macos"], modules=["mascot"], options={}, sensors={})
            self.assertEqual(result.returncode, 0, result.stderr)
            for path in dew:
                (output / path).unlink()
            dry = invoke("update", "--project", output)
            self.assertIn("add       Shared/MascotPlay.swift", dry.stdout)
            manifest_path = output / ".apple-scaffold.json"
            manifest_path.write_text(json.dumps({**json.loads(manifest_path.read_text()), "unmanaged": dew}))
            for _ in range(2):
                applied = invoke("update", "--project", output, "--apply")
                self.assertEqual(applied.returncode, 0, applied.stderr)
                self.assertIn("Applied 0 change(s)", applied.stdout)
                self.assertEqual([path for path in dew if (output / path).exists()], [])
            self.assertEqual(json.loads(manifest_path.read_text())["unmanaged"], dew)

    def test_update_replaces_only_unedited_files(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            self.assertEqual(invoke("generate", "--config", EXAMPLE, "--output", output).returncode, 0)
            manifest_path = output / ".apple-scaffold.json"
            manifest = json.loads(manifest_path.read_text())
            # An older factory wrote this file and the builder never touched it.
            stale = output / "docs" / "OPERATING-SYSTEM.md"
            stale.write_text("old factory text\n")
            manifest["files"]["docs/OPERATING-SYSTEM.md"] = hashlib.sha256(stale.read_bytes()).hexdigest()
            manifest["files"]["docs/RETIRED.md"] = "0" * 64
            manifest_path.write_text(json.dumps(manifest))
            edited = output / "docs" / "product" / "BRIEF.md"
            edited.write_text("The builder's real brief\n")
            (output / "docs" / "ux" / "STATES.md").unlink()

            dry = invoke("update", "--project", output)
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertIn("update    docs/OPERATING-SYSTEM.md", dry.stdout)
            self.assertIn("conflict  docs/product/BRIEF.md", dry.stdout)
            self.assertIn("add       docs/ux/STATES.md", dry.stdout)
            self.assertIn("retired   docs/RETIRED.md", dry.stdout)
            self.assertEqual(stale.read_text(), "old factory text\n")

            applied = invoke("update", "--project", output, "--apply")
            self.assertEqual(applied.returncode, 0, applied.stderr)
            self.assertNotEqual(stale.read_text(), "old factory text\n")
            self.assertTrue((output / "docs" / "ux" / "STATES.md").is_file())
            self.assertEqual(edited.read_text(), "The builder's real brief\n")
            again = invoke("update", "--project", output)
            self.assertIn("Would apply 0 change(s); 1 conflict(s)", again.stdout)

    def test_update_names_a_raised_floor_before_it_writes_it(self):
        # An app made when the floor was iOS 18, macOS 15, and watchOS 11, with its project file untouched.
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, platforms=["ios", "macos", "watchos"])
            self.assertEqual(result.returncode, 0, result.stderr)
            pbxproj = output / "App.xcodeproj" / "project.pbxproj"
            older = {"IPHONEOS_DEPLOYMENT_TARGET": "18.0", "MACOSX_DEPLOYMENT_TARGET": "15.0", "WATCHOS_DEPLOYMENT_TARGET": "11.0"}
            text = pbxproj.read_text()
            for setting, value in older.items():
                text = re.sub(setting + r" = [0-9.]+;", f"{setting} = {value};", text)
            pbxproj.write_text(text)
            manifest_path = output / ".apple-scaffold.json"
            manifest = json.loads(manifest_path.read_text())
            manifest["files"]["App.xcodeproj/project.pbxproj"] = hashlib.sha256(pbxproj.read_bytes()).hexdigest()
            manifest_path.write_text(json.dumps(manifest))

            dry = invoke("update", "--project", output)
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertIn("update    App.xcodeproj/project.pbxproj", dry.stdout)
            for setting, value in older.items():
                self.assertIn(f"{setting} from {value} to 26.0", dry.stdout)
            self.assertEqual(pbxproj.read_text(), text, "a dry run writes nothing")

            applied = invoke("update", "--project", output, "--apply")
            self.assertEqual(applied.returncode, 0, applied.stderr)
            self.assertIn("IPHONEOS_DEPLOYMENT_TARGET from 18.0 to 26.0", applied.stdout)
            self.assertIn("This update raised the floor", applied.stdout)
            self.assertNotIn("before you apply", applied.stdout)
            self.assertNotIn("DEPLOYMENT_TARGET from", invoke("update", "--project", output).stdout)

    def test_update_says_when_the_builder_kept_a_lower_floor_than_the_starter_code_needs(self):
        with tempfile.TemporaryDirectory() as directory:
            result, output = self.starter(directory, platforms=["ios"])
            self.assertEqual(result.returncode, 0, result.stderr)
            pbxproj = output / "App.xcodeproj" / "project.pbxproj"
            pbxproj.write_text(re.sub(r"IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;", "IPHONEOS_DEPLOYMENT_TARGET = 18.0;",
                                      pbxproj.read_text()))

            dry = invoke("update", "--project", output)
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertIn("conflict  App.xcodeproj/project.pbxproj", dry.stdout)
            self.assertIn("IPHONEOS_DEPLOYMENT_TARGET from 18.0 to 26.0", dry.stdout)
            self.assertIn("You edited App.xcodeproj/project.pbxproj, so this update leaves your floor as it is", dry.stdout)

    def test_update_keeps_an_app_made_from_a_retired_starter(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            made = invoke("generate", "--config", EXAMPLE, "--output", output, "--starter", "apple")
            self.assertEqual(made.returncode, 0, made.stderr)
            manifest_path = output / ".apple-scaffold.json"
            manifest = json.loads(manifest_path.read_text())
            # An app made before the apple starter existed recorded the starter it came from.
            manifest["starter"] = "ios"
            manifest_path.write_text(json.dumps(manifest))
            app_code = output / "App" / "RootView.swift"
            app_code.write_text("// the builder's own screen\n")

            dry = invoke("update", "--project", output)
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertIn("The ios starter this app was made from is retired", dry.stdout)
            self.assertIn("retired   App/RootView.swift", dry.stdout)
            self.assertNotIn("add       App/", dry.stdout)
            self.assertNotIn("conflict  App/", dry.stdout)

            applied = invoke("update", "--project", output, "--apply")
            self.assertEqual(applied.returncode, 0, applied.stderr)
            self.assertEqual(app_code.read_text(), "// the builder's own screen\n")
            self.assertEqual(json.loads(manifest_path.read_text())["starter"], "ios")

    def test_update_keeps_an_app_that_selects_a_platform_the_starter_does_not_build(self):
        # Rule: GOAL.md, an app can always take an update. At v0.2.0 the starter took visionOS.
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            made = invoke("generate", "--config", EXAMPLE, "--output", output, "--starter", "apple")
            self.assertEqual(made.returncode, 0, made.stderr)
            spec_path, manifest_path = output / "product.json", output / ".apple-scaffold.json"
            spec, manifest = json.loads(spec_path.read_text()), json.loads(manifest_path.read_text())
            spec["platforms"].append("visionos")
            manifest["selection"]["platforms"].append("visionos")
            spec_path.write_text(json.dumps(spec))
            manifest_path.write_text(json.dumps(manifest))
            app_code = output / "App" / "RootView.swift"
            before = app_code.read_text()

            dry = invoke("update", "--project", output)
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertIn("The apple starter is not built for visionOS", dry.stdout)
            self.assertIn("Take visionOS out of platforms in product.json", dry.stdout)
            self.assertNotIn("generate without --starter", dry.stdout + dry.stderr)
            self.assertNotIn("add       App/", dry.stdout)
            self.assertNotIn("update    App", dry.stdout)
            self.assertNotIn("retired   ", dry.stdout, "the starter's files are kept, not retired")
            self.assertNotIn("docs/ux/STATES.md", dry.stdout, "a planning file keeps what it says about the starter's code")

            states = (output / "docs" / "ux" / "STATES.md").read_text()
            applied = invoke("update", "--project", output, "--apply")
            self.assertEqual(applied.returncode, 0, applied.stderr)
            self.assertEqual(app_code.read_text(), before)
            self.assertEqual((output / "docs" / "ux" / "STATES.md").read_text(), states)
            self.assertEqual(json.loads(manifest_path.read_text())["starter"], "apple")
            planned = json.loads((output / "resources" / "plan.json").read_text())["platforms"]
            self.assertIn("visionos", [platform["id"] for platform in planned])

            # With visionOS out of the selection, the starter's own files update again.
            spec["platforms"].remove("visionos")
            spec_path.write_text(json.dumps(spec))
            again = invoke("update", "--project", output, "--apply")
            self.assertEqual(again.returncode, 0, again.stderr)
            self.assertNotIn("is not built for", again.stdout)
            self.assertNotIn("retired   App/RootView.swift", again.stdout)

    def test_update_keeps_an_app_whose_record_names_a_retired_module(self):
        # Rule: GOAL.md, an app can always take an update. The factory will retire modules.
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            made = invoke("generate", "--config", EXAMPLE, "--output", output)
            self.assertEqual(made.returncode, 0, made.stderr)
            manifest_path = output / ".apple-scaffold.json"
            manifest = json.loads(manifest_path.read_text())
            # The last run built a module the factory has since retired. product.json no longer names it.
            manifest["selection"]["modules"].append("pencil-case")
            contract = output / "modules" / "pencil-case" / "CONTRACT.md"
            contract.parent.mkdir()
            contract.write_text("The retired module's contract.\n")
            manifest["files"]["modules/pencil-case/CONTRACT.md"] = hashlib.sha256(contract.read_bytes()).hexdigest()
            manifest_path.write_text(json.dumps(manifest))

            dry = invoke("update", "--project", output)
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertIn("retired   modules/pencil-case/CONTRACT.md", dry.stdout)
            self.assertIn("The record of the last update names something this factory no longer builds", dry.stdout)
            self.assertIn("modules[", dry.stdout.splitlines()[0], "the note says what the record names")
            applied = invoke("update", "--project", output, "--apply")
            self.assertEqual(applied.returncode, 0, applied.stderr)
            self.assertTrue(contract.is_file(), "A retired file is reported, never deleted.")
            self.assertNotIn("pencil-case", json.loads(manifest_path.read_text())["selection"]["modules"])

            # With no product.json to read, the record is all there is, and a record the factory
            # cannot build from is still refused by name.
            manifest_path.write_text(json.dumps(manifest))
            (output / "product.json").unlink()
            lost = invoke("update", "--project", output)
            self.assertEqual(lost.returncode, 1, lost.stdout)
            self.assertIn(".apple-scaffold.json", lost.stderr)
            self.assertNotIn("Traceback", lost.stderr)

    def test_update_does_not_follow_project_symlink_outside_project(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            self.assertEqual(invoke("generate", "--config", EXAMPLE, "--output", output).returncode, 0)

            relative = "docs/product/BRIEF.md"
            project_file = output / relative
            external_file = Path(directory) / "outside-project.md"
            external_file.write_text("older factory content\n")

            manifest_path = output / ".apple-scaffold.json"
            manifest = json.loads(manifest_path.read_text())
            manifest["files"][relative] = hashlib.sha256(external_file.read_bytes()).hexdigest()
            manifest_path.write_text(json.dumps(manifest))
            project_file.unlink()
            project_file.symlink_to(external_file)
            before = external_file.read_bytes()

            applied = invoke("update", "--project", output, "--apply")

            self.assertEqual(applied.returncode, 0, applied.stderr)
            self.assertTrue(external_file.read_bytes() == before, "the outside file changed")
            self.assertIn("conflict  docs/product/BRIEF.md", applied.stdout)
            self.assertTrue(project_file.is_symlink())


    def test_check_fails_on_tracked_signing_assets(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "generated"
            self.assertEqual(invoke("generate", "--config", EXAMPLE, "--output", output).returncode, 0)
            self.assertTrue((output / ".github" / "pull_request_template.md").is_file())
            self.assertTrue((output / ".github" / "workflows" / "ci.yml").is_file())
            self.assertFalse((output / ".github" / "workflows" / "app-tests.yml").exists())
            git = lambda *args: subprocess.run(["git", "-C", str(output), *args], capture_output=True, check=True, timeout=limits.GIT)
            git("init", "-q")
            (output / ".env.example").write_text("TOKEN=\n")
            (output / "AuthKey_TEST.p8").write_text("not a real key\n")
            git("add", "-A")
            git("add", "-f", "AuthKey_TEST.p8")
            checker = [sys.executable, str(output / "tools" / "readiness.py")]
            result = subprocess.run(checker, check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(result.returncode, 2, result.stdout)
            self.assertIn("tracked by Git: AuthKey_TEST.p8", result.stdout)
            self.assertNotIn(".env.example", result.stdout)
            git("rm", "-q", "--cached", "AuthKey_TEST.p8")
            clean = subprocess.run(checker, check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(clean.returncode, 0, clean.stdout)
            pasted = output / "pasted-credentials.txt"
            pasted.write_text("prose mentioning sk_ is harmless\npublic appl_example_key\n")
            git("add", "pasted-credentials.txt")
            self.assertEqual(subprocess.run(checker, check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL).returncode, 0)
            pasted.write_text("-----BEGIN " + "PRIVATE KEY-----\nfake test fixture\n")
            leaked_pem = subprocess.run(checker, check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(leaked_pem.returncode, 2, leaked_pem.stdout)
            self.assertIn("tracked by Git: pasted-credentials.txt", leaked_pem.stdout)
            pasted.write_text("sk_" + "abcdefghijklmnopqrstuvwxyz123456\n")
            leaked_token = subprocess.run(checker, check=False, cwd=output, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(leaked_token.returncode, 2, leaked_token.stdout)
            self.assertIn("tracked by Git: pasted-credentials.txt", leaked_token.stdout)

    def test_adopt_adds_the_layer_without_touching_the_app(self):
        with tempfile.TemporaryDirectory() as directory:
            project = Path(directory) / "existing"
            (project / "Sources").mkdir(parents=True)
            (project / "Sources" / "main.swift").write_text("print(1)\n")
            (project / "README.md").write_text("# Existing app\n")
            (project / "Makefile").write_text("build:\n\ttrue\n")
            (project / "AGENTS.md").write_text("# Existing rules\nKeep this.\n")
            result = invoke("adopt", "--config", EXAMPLE, "--project", project)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((project / "README.md").read_text(), "# Existing app\n")
            self.assertEqual((project / "Sources" / "main.swift").read_text(), "print(1)\n")
            agents = (project / "AGENTS.md").read_text()
            self.assertTrue(agents.startswith("# Existing rules\nKeep this.\n"))
            self.assertIn("## App Workshop operating layer", agents)
            self.assertTrue((project / "docs" / "product" / "BRIEF.md").is_file())
            self.assertEqual(list(project.rglob("*_TASK.md")), [])
            self.assertEqual(list(project.rglob("*PACKET.md")), [])
            self.assertFalse((project / (".engineering" + "-manifest")).exists())
            for path in project.rglob("*"):
                if path.is_file():
                    self.assertNotIn(b"agent-" + b"engineering", path.read_bytes(), path)
            self.assertFalse((project / "App.xcodeproj").exists())
            manifest = json.loads((project / ".apple-scaffold.json").read_text())
            self.assertEqual(manifest["unmanaged"], ["AGENTS.md", "Makefile", "README.md"])
            self.assertNotIn("AGENTS.md", manifest["files"])
            update = invoke("update", "--project", project)
            self.assertIn("Would apply 0 change(s); 0 conflict(s)", update.stdout)
            again = invoke("adopt", "--config", EXAMPLE, "--project", project)
            self.assertNotEqual(again.returncode, 0)
            self.assertIn("use update", again.stderr)

    def test_adopt_writes_nothing_on_conflict(self):
        with tempfile.TemporaryDirectory() as directory:
            project = Path(directory) / "existing"
            (project / "docs" / "product").mkdir(parents=True)
            (project / "docs" / "product" / "BRIEF.md").write_text("mine\n")
            result = invoke("adopt", "--config", EXAMPLE, "--project", project)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("docs/product/BRIEF.md", result.stderr)
            self.assertEqual(sorted(path.relative_to(project).as_posix() for path in project.rglob("*") if path.is_file()),
                             ["docs/product/BRIEF.md"])

    def test_factory_ci_checks_the_models_and_builds_with_xcode_on_a_release_tag(self):
        """The factory's CI runs make specs, and make verify-xcode for a v* tag or a manual run with Xcode on."""
        text = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        on_block = text.split("\non:\n", 1)[1].split("\npermissions:\n", 1)[0]
        self.assertRegex(on_block, r'(?m)^  push:\n    branches: \[main\]\n    tags: \["v\*"\]$')
        parts = re.split(r"(?m)^  ([\w-]+): *$", text.split("\njobs:\n", 1)[1])
        jobs = dict(zip(parts[1::2], parts[2::2]))
        self.assertIn("specs", jobs, "the factory's CI has no specs job")
        self.assertIn("\n    runs-on: ubuntu-latest\n", jobs["specs"])
        self.assertRegex(jobs["specs"], r"(?m)^      - run: make specs$")
        self.assertIn("verify-xcode", jobs, "the factory's CI has no verify-xcode job")
        self.assertIn(
            "\n    if: (github.event_name == 'workflow_dispatch' && inputs.xcode)"
            " || (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v'))\n",
            jobs["verify-xcode"],
        )
        self.assertRegex(jobs["verify-xcode"], r"(?m)^      - run: make verify-xcode$")
        # A checkout fetches no tags, and the changelog test skips without them.
        self.assertRegex(jobs["verify"], r"(?m)^        run: git fetch [^\n]*refs/tags/v\*:refs/tags/v\*'$")
        # A tool that is not installed prints NOT RUN and passes, unless the run requires it.
        self.assertRegex(jobs["verify"], r'(?m)^        env:\n          APP_WORKSHOP_REQUIRE_PYTHON_CHECKS: "1"\n        run: make verify$')

    def test_workflows_enforce_ci_budget_guardrails(self):
        """Every workflow cancels superseded runs, caps runtime, and keeps macOS/Windows off automatic PR/branch/cron triggers."""
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "apple-app"
            self.assertEqual(invoke("generate", "--config", EXAMPLE, "--output", output, "--starter", "apple").returncode, 0)
            workflows = [
                ROOT / ".github" / "workflows" / "ci.yml",
                output / ".github" / "workflows" / "ci.yml",
                output / ".github" / "workflows" / "app-tests.yml",
            ]
            for wf in workflows:
                text = wf.read_text(encoding="utf-8")
                self.assertIn("concurrency:", text, wf)
                self.assertIn("cancel-in-progress: true", text, wf)
                self.assertIn("timeout-minutes:", text, wf)
                self.assertNotIn("schedule:", text, wf)
                # Every job in the workflow must set timeout-minutes.
                jobs_section = text.split("\njobs:\n", 1)[1]
                job_blocks = [b for b in re.split(r"\n(?=  [A-Za-z0-9_-]+:\n)", "\n" + jobs_section) if "runs-on:" in b]
                self.assertTrue(job_blocks, wf)
                on_block = text.split("\non:\n", 1)[1].split("\npermissions:\n", 1)[0]
                events = set(re.findall(r"(?m)^  ([\w-]+):", on_block))
                release_tags_only = (
                    re.search(r"(?m)^    tags: \[['\"]?v\*['\"]?\]$", on_block)
                    and not re.search(r"(?m)^    branches(?:-ignore)?:", on_block)
                )
                needs_gate = bool(events - {"workflow_dispatch", "push"}) or (
                    "push" in events and not release_tags_only
                )
                for block in job_blocks:
                    self.assertIn("timeout-minutes:", block, f"{wf}: missing timeout-minutes")
                    expensive_runner = re.search(r"(?m)^    runs-on: (?:macos|windows|xcode)", block)
                    if expensive_runner and needs_gate:
                        self.assertRegex(
                            block,
                            r"(?m)^    if: (?:github\.event_name == 'workflow_dispatch'(?: && inputs\.\w+)?"
                            r"|\(github\.event_name == 'workflow_dispatch'(?: && inputs\.\w+)?\)"
                            r" \|\| \(github\.event_name == 'push' && startsWith\(github\.ref, 'refs/tags/v'\)\))$",
                            f"{wf}: unguarded macOS or Windows job",
                        )
                    if not expensive_runner and "pull_request" in events:
                        self.assertIn(
                            "\n    if: github.event_name != 'pull_request' || !github.event.pull_request.draft\n", block,
                            f"{wf}: job runs on draft pull requests",
                        )

    def test_scaffold_cli_entrypoint_runs_in_subprocess(self):
        result = subprocess.run(
            [sys.executable, str(TOOL), "contracts"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False, timeout=limits.TOOL
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Contracts hold:", result.stdout)


if __name__ == "__main__":
    unittest.main()
