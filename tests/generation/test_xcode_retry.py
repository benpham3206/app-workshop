"""Only an early crash of xcodebuild earns a second invocation."""

import io
import os
import tempfile
import unittest
from pathlib import Path

import run_limited


class XcodeRetry(unittest.TestCase):
    def test_retries_an_internal_error_once_but_keeps_test_and_compile_failures(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            fake = root / "xcodebuild"
            fake.write_text('#!/bin/sh\nprintf "%s\\n" call >> calls\n'
                            'if [ "$(wc -l < calls)" -eq 1 ]; then printf "%s\\n" "$FIRST"; fi\n'
                            'if [ "$(wc -l < calls)" -eq 1 ] || [ "$CRASH_TWICE" = 1 ]; then\n'
                            '  echo "** INTERNAL ERROR: (null) **"; exit 70\n'
                            'fi\necho "Executed 1 test"\n', encoding="utf-8")
            fake.chmod(0o755)
            for first, twice, attempts, status in (
                ("Uncaught Exception: Invalid parameter not satisfying: devicePair", "0", 2, 0),
                ("", "1", 2, 70),
                ("Test Case '-[Suite test]' passed (0.1 seconds).", "0", 1, 70),
                ("◇ Test checksTheApp() started.", "0", 1, 70),
                ("File.swift:1:4: error: missing expression", "0", 1, 70),
                ("    SwiftCompile normal arm64 Compiling File.swift", "0", 1, 70),
            ):
                with self.subTest(first=first, twice=twice):
                    calls = root / "calls"
                    calls.write_text("", encoding="utf-8")
                    output = io.StringIO()
                    log = root / "test.log"
                    ran = run_limited.run([fake], cwd=root, limit=10, log=log, stream=output,
                                          env={**os.environ, "FIRST": first, "CRASH_TWICE": twice})
                    self.assertEqual(ran.returncode, status)
                    self.assertEqual(len(calls.read_text(encoding="utf-8").splitlines()), attempts)
                    self.assertEqual("XCODE RETRY:" in output.getvalue(), attempts == 2)
                    self.assertIn("** INTERNAL ERROR:", log.read_text(encoding="utf-8"))
