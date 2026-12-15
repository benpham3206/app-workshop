import subprocess
import sys
import tempfile
import unittest

import test_scaffold
import limits


class SecureLogging(unittest.TestCase):
    def test_generated_check_reports_public_error_descriptions(self):
        with tempfile.TemporaryDirectory() as directory:
            result, app = test_scaffold.ScaffoldContracts().starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            source = app / "App/Logging.swift"
            source.write_text(
                'import os\n'
                'func record(_ error: Error, log: Logger) {\n'
                '    log.error("Save failed. \\(error.localizedDescription, privacy: .public)")\n'
                '}\n'
            )
            command = [sys.executable, app / "tools/readiness.py"]
            bad = subprocess.run(command, check=False, cwd=app, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(bad.returncode, 2, bad.stdout)
            self.assertRegex(bad.stdout, r"App/Logging.swift:3:.*\[private-error-description\]")
            source.write_text(source.read_text().replace("privacy: .public", "privacy: .private"))
            good = subprocess.run(command, check=False, cwd=app, capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(good.returncode, 0, good.stdout)

    def test_starter_logs_fixed_operations_and_private_descriptions(self):
        expected = {"Shared/EntryStore.swift": 2, "Shared/Stores.swift": 1, "Shared/VersionedFile.swift": 1,
                    "App/TaskActivity.swift": 1}
        with tempfile.TemporaryDirectory() as directory:
            result, app = test_scaffold.ScaffoldContracts().starter(directory)
            self.assertEqual(result.returncode, 0, result.stderr)
            for path, count in expected.items():
                with self.subTest(path=path):
                    lines = [line for line in (app / path).read_text().splitlines()
                             if ".error(" in line and "error.localizedDescription" in line]
                    self.assertEqual(len(lines), count)
                    for line in lines:
                        self.assertRegex(line, r'\.error\("[^"\\]+failed\. \\\(error\.localizedDescription, privacy: \.private\)"\)')
