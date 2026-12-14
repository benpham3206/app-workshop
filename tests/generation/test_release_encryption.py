import re
import subprocess
import sys
import tempfile
import unittest

import test_scaffold


ENCRYPTION = "ITSAppUsesNonExemptEncryption"
REVIEW = "Record a reviewed encryption decision"


class ReleaseEncryption(unittest.TestCase):
    def generate(self, directory, platforms):
        result, app = test_scaffold.ScaffoldContracts().starter(
            directory, platforms=platforms, modules=[], options={}, sensors={})
        self.assertEqual(result.returncode, 0, result.stderr)
        return app

    def release(self, app):
        result = subprocess.run([sys.executable, app / "tools/readiness.py", "--release"], cwd=app,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        return result.stdout

    def record(self, app, answer):
        checklist = app / "docs/release/CHECKLIST.md"
        text = checklist.read_text()
        text = text.replace("| Reviewed for this release | No |", "| Reviewed for this release | Yes |")
        text = text.replace(f"| `{ENCRYPTION}` | Pending |", f"| `{ENCRYPTION}` | {answer} |")
        text = text.replace("| Review notes | |", "| Review notes | Reviewed algorithms, system and bundled code, and destinations. |")
        checklist.write_text(text)

    def test_default_passes_and_crypto_imports_or_packages_need_a_recorded_decision(self):
        with tempfile.TemporaryDirectory() as directory:
            app = self.generate(directory, ["ios", "macos"])
            starter = self.release(app)
            self.assertNotIn(REVIEW, starter)
            self.assertNotIn("has no resolved", starter)
            source = app / "App/Encryption.swift"
            for statement in ("import CryptoKit", "import CommonCrypto", "import CryptoSwift"):
                with self.subTest(statement=statement):
                    source.write_text(statement + "\n")
                    self.assertIn(REVIEW, self.release(app))
            source.write_text("import ArbitraryPackage\n")
            (app / "Package.swift").write_text(
                'import PackageDescription\n'
                'let package = Package(name: "App", dependencies: [.package(path: "../ArbitraryPackage")])\n'
            )
            self.assertIn(REVIEW, self.release(app))
            self.record(app, "NO")
            self.assertNotIn(REVIEW, self.release(app))

    def test_shipping_configuration_value_must_agree_with_the_review(self):
        with tempfile.TemporaryDirectory() as directory:
            app = self.generate(directory, ["ios", "macos"])
            (app / "App/Encryption.swift").write_text("import CryptoKit\n")
            self.record(app, "YES")
            self.assertIn("Release sets " + ENCRYPTION + " to NO", self.release(app))

            project = app / "App.xcodeproj/project.pbxproj"
            text = project.read_text()
            self.assertEqual(text.count(f"INFOPLIST_KEY_{ENCRYPTION} = NO;"), 2)
            text = re.sub(rf"(/\* target \w+ Release \*/ = \{{\n.*?INFOPLIST_KEY_{ENCRYPTION} = )NO;",
                          r"\g<1>YES;", text, flags=re.S, count=1)
            project.write_text(text)
            self.assertNotIn("Release sets " + ENCRYPTION, self.release(app))

            project.write_text(text.replace(f"INFOPLIST_KEY_{ENCRYPTION} = YES;", ""))
            self.assertIn("Release has no resolved " + ENCRYPTION, self.release(app))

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
