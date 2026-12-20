import contextlib
import hashlib
import io
import json
import os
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

    def test_starter_preserves_an_unfamiliar_identity_and_tokens(self):
        spec = json.loads(EXAMPLE.read_text())
        spec["identity"] = "../builder-identity"
        spec["tokens"] = {"button": "outline", "spacing": 6, "material": "none", "unread_rule": {"ink": "second"}}
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            config = folder / "product.json"
            config.write_text(json.dumps(spec))
            output = folder / "app"
            result = invoke("generate", "--config", config, "--output", output, "--starter", "apple")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads((output / "product.json").read_text())["tokens"], spec["tokens"])
            swift = (output / "Shared/Product.swift").read_text()
            self.assertIn("Theme.ButtonAppearance = .outline", swift)
            self.assertIn("themeSpacing: CGFloat = 6", swift)
            self.assertIn("material: [MaterialLayer] = []", swift)
            self.assertIn("# Custom identity", (output / "design/identity/RECIPE.md").read_text())

    def test_selected_packages_and_acknowledgements(self):
        spec = json.loads(EXAMPLE.read_text())
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            config = folder / "product.json"
            for style in ("arcs", "system"):
                with self.subTest(style=style):
                    spec["tokens"] = {"loading": style}
                    config.write_text(json.dumps(spec))
                    output = folder / style
                    result = invoke("generate", "--config", config, "--output", output, "--starter", "apple")
                    self.assertEqual(result.returncode, 0, result.stderr)
                    license_file = output / "Packages/ActivityIndicatorView/LICENSE"
                    project = (output / "App.xcodeproj/project.pbxproj").read_text()
                    data = (output / "Shared/Product.swift").read_text()
                    if style == "arcs":
                        self.assertTrue(license_file.is_file())
                        self.assertEqual(license_file.read_bytes(), (
                            ROOT / "templates/starters/apple/Packages/ActivityIndicatorView/LICENSE"
                        ).read_bytes())
                        self.assertIn("XCLocalSwiftPackageReference", project)
                        self.assertIn("relativePath = Packages/ActivityIndicatorView;", project)
                        self.assertIn("XCSwiftPackageProductDependency", project)
                        self.assertIn("productName = ActivityIndicatorView;", project)
                        self.assertIn(json.dumps(license_file.read_text()), data)
                        check = subprocess.run([sys.executable, "tools/readiness.py"], cwd=output, capture_output=True,
                                               text=True, timeout=limits.TOOL, check=False)
                        self.assertEqual(check.returncode, 0, check.stdout + check.stderr)
                    else:
                        self.assertFalse((output / "Packages").exists())
                        self.assertNotIn("ActivityIndicatorView", project)
                        self.assertNotIn("ActivityIndicatorView", data)
            for trackpad in (True, False):
                with self.subTest(trackpad=trackpad):
                    mac_spec = {**spec, "platforms": ["macos"], "modules": ["widgets"], "tokens": {"loading": "system"}}
                    if trackpad:
                        mac_spec["sensors"] = {"trackpad": "Shows fingers on the trackpad in Settings."}
                    config.write_text(json.dumps(mac_spec))
                    output = folder / ("trackpad-on" if trackpad else "trackpad-off")
                    result = invoke("generate", "--config", config, "--output", output, "--starter", "apple")
                    self.assertEqual(result.returncode, 0, result.stderr)
                    license_file = output / "Packages/Multitouch/LICENSE"
                    project = (output / "App.xcodeproj/project.pbxproj").read_text()
                    data = (output / "Shared/Product.swift").read_text()
                    check = subprocess.run([sys.executable, "tools/readiness.py"], cwd=output, capture_output=True,
                                           text=True, timeout=limits.TOOL, check=False)
                    self.assertEqual(check.returncode, 0, check.stdout + check.stderr)
                    release = subprocess.run([sys.executable, "tools/readiness.py", "--release", "--json"], cwd=output,
                                             capture_output=True, text=True, timeout=limits.TOOL, check=False)
                    findings = json.loads(release.stdout)["findings"]
                    private_findings = [item for item in findings if item["id"] == "private-framework"]
                    if trackpad:
                        self.assertTrue(license_file.is_file())
                        self.assertEqual(license_file.read_bytes(), (
                            ROOT / "templates/starters/apple/Packages/Multitouch/LICENSE"
                        ).read_bytes())
                        self.assertIn("relativePath = Packages/Multitouch;", project)
                        self.assertEqual(project.count("productName = Multitouch;"), 1)
                        self.assertIn(json.dumps(license_file.read_text()), data)
                        self.assertEqual(len(private_findings), 1)
                        self.assertIn("Developer ID", private_findings[0]["fix"])
                    else:
                        self.assertFalse((output / "Packages/Multitouch").exists())
                        self.assertNotIn("Multitouch", project)
                        self.assertNotIn("Receptor", data)
                        self.assertEqual(private_findings, [])

            for selected in (True, False):
                with self.subTest(shortcuts=selected):
                    spec["platforms"] = ["ios", "ipados", "macos", "watchos"]
                    spec["modules"] = ["widgets", "shortcuts"] if selected else ["widgets"]
                    config.write_text(json.dumps(spec))
                    output = folder / f"shortcuts-{selected}"
                    result = invoke("generate", "--config", config, "--output", output, "--starter", "apple")
                    self.assertEqual(result.returncode, 0, result.stderr)
                    package = output / "Packages/KeyboardShortcuts"
                    recorder = output / "App/StartShortcut.swift"
                    project = (output / "App.xcodeproj/project.pbxproj").read_text()
                    data = (output / "Shared/Product.swift").read_text()
                    if selected:
                        license_file = package / "LICENSE"
                        self.assertTrue((package / "Package.swift").is_file())
                        self.assertEqual(license_file.read_bytes(), (
                            ROOT / "templates/starters/apple/Packages/KeyboardShortcuts/LICENSE"
                        ).read_bytes())
                        self.assertIn("KeyboardShortcuts.Recorder(\"Start from anywhere\"", recorder.read_text())
                        self.assertIn("relativePath = Packages/KeyboardShortcuts;", project)
                        self.assertEqual(project.count("productName = KeyboardShortcuts;"), 1)
                        self.assertIn("keyboard-shortcuts in NeutralPreview", project)
                        self.assertNotIn("keyboard-shortcuts in NeutralPreviewWatch", project)
                        self.assertNotIn("keyboard-shortcuts in NeutralPreviewWidget", project)
                        self.assertIn("platformFilters = (\n\t\t\t\tmacos,\n\t\t\t);", project)
                        self.assertIn('#if os(macOS)\n        entries.append((name: "KeyboardShortcuts"', data)
                        self.assertIn(json.dumps(license_file.read_text()), data)
                    else:
                        self.assertFalse(package.exists())
                        self.assertFalse(recorder.exists())
                        self.assertNotIn("KeyboardShortcuts", project)
                        self.assertNotIn("KeyboardShortcuts", data)

    def test_rejects_invalid_selections(self):
        base = json.loads(EXAMPLE.read_text())
        cases = (
            {**base, "identity": ""},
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

if __name__ == "__main__":
    unittest.main()
