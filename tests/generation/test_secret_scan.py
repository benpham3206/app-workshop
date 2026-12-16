import base64
import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from test_scaffold import EXAMPLE, ROOT, invoke
import limits
import readiness


class TrackedSecretScan(unittest.TestCase):
    def readiness(self, root, *args, env=None):
        return subprocess.run([sys.executable, root / "tools/readiness.py", *args],
                              check=False, cwd=root, env=env, capture_output=True, text=True, timeout=limits.TOOL)

    def generate(self, root):
        generated = invoke("generate", "--config", EXAMPLE, "--output", root)
        self.assertEqual(generated.returncode, 0, generated.stderr)

    def test_unavailable_scan_is_visible_and_blocks_release(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "export"
            self.generate(app)
            check = self.readiness(app)
            self.assertEqual(check.returncode, 0, check.stdout)
            self.assertEqual(check.stdout.splitlines()[-1],
                             "Tracked secret scan: not run (Git worktree is unavailable for this project)")
            self.assertNotIn("PASS", check.stdout)
            release = self.readiness(app, "--release")
            self.assertEqual(release.returncode, 1, release.stdout)
            self.assertIn("Complete the tracked secret scan before release", release.stdout)

            no_git = self.readiness(app, env={**os.environ, "PATH": ""})
            self.assertEqual(no_git.returncode, 0, no_git.stdout)
            self.assertIn("not run (Git executable is unavailable)", no_git.stdout)
            self.assertNotIn("PASS", no_git.stdout)

def jwt(role):
    part = lambda value: base64.urlsafe_b64encode(json.dumps(value).encode()).rstrip(b"=").decode()
    return ".".join((part({"alg": "HS256", "typ": "JWT"}), part({"iss": "supabase", "role": role}), "s" * 43))


# Every value is joined from parts here, so this file holds no key shape for the factory's own scan to find.
# The catalog's modules offer Supabase, Clerk, RevenueCat, OneSignal, and Firebase. Builders also reach for
# Stripe, AWS, and GitHub. Firebase's server secret is its service account file, which holds a private key.
KNOWN_BAD = {
    "Supabase service-role key": jwt("service_role"),
    "Supabase secret key": "sb_" + "secret_" + "Ab3dEf6hIj9kLm2nOp5qRs" + "8tUv1wXy",
    "Clerk": "sk_" + "live_" + "Zx9" * 14,
    "RevenueCat": "sk_" + "AbCdEfGhIjKlMnOpQrStUvWx",
    "Stripe restricted key": "rk_" + "live_" + "51Hq" * 8,
    "Stripe organization key": "sk_" + "org_" + "test_" + "51Hq" * 8,
    "Stripe webhook signing secret": "whsec" + "_" + "Qw3" * 11,
    "OneSignal API key": "os_v2_" + "app_" + "k7" * 24,
    "Firebase service account": '{"type": "service_account", "private_key": "-----BEGIN ' + 'PRIVATE KEY-----\\nMIIE"}',
    "AWS access key id": "AKIA" + "IOSFODNN7EXAMPLE",
    "AWS secret access key": "aws_secret_" + "access_key = " + "wJalrXUtnFEMI/K7MDENG/" + "bPxRfiCYEXAMPLEKEY",
    "GitHub token": "ghp" + "_" + "a1B2" * 9,
    "GitHub installation token in its 2026 form": "ghs" + "_" + "123456_" + jwt("installation"),
}
# The same vendors' public values ship inside an app and must pass.
KNOWN_SAFE = {
    "Supabase anon key": jwt("anon"),
    "Supabase publishable key": "sb_" + "publishable_" + "Ab3dEf6hIj9kLm2nOp5qRs8tUv1wXy",
    "Clerk publishable key": "pk_" + "live_" + "Zx9" * 14,
    "RevenueCat public key": "appl_" + "AbCdEfGhIjKlMnOpQrStUvWx",
    "Firebase client key": "AIza" + "Sy" + "D4" * 17,
    "a word that holds a key prefix": "task_" + "list_" + "a" * 30 + " MAKIA" + "IOSFODNN7EXAMPLEX",
    "a name in snake case that starts with sk": "sk_" + "onboarding_completed_flag",
    "a webhook name": "whsec" + "_" + "endpoint_name",
}


class SecretShapes(unittest.TestCase):
    def stage(self, directory, files):
        root = Path(directory)
        subprocess.run(["git", "-C", str(root), "init", "--quiet"], check=True, capture_output=True, timeout=limits.GIT)
        for name, text in files.items():
            (root / name).write_text(text)
        subprocess.run(["git", "-C", str(root), "add", "--", "."], check=True, capture_output=True, timeout=limits.GIT)
        return root

    def project(self, directory, files):
        root = self.stage(directory, files)
        return subprocess.run([sys.executable, ROOT / "tooling/readiness.py", "--project", root, "--scan-secrets"],
                              check=False, capture_output=True, text=True, timeout=limits.TOOL)

    def test_a_tracked_file_with_any_vendor_secret_is_reported(self):
        for vendor, value in KNOWN_BAD.items():
            with self.subTest(vendor=vendor), tempfile.TemporaryDirectory() as directory:
                self.stage(directory, {"Keys.swift": f'let key = "{value}"\n'})
                stdout = io.StringIO()
                with contextlib.redirect_stdout(stdout):
                    code = readiness.main(["--project", directory, "--scan-secrets"])
                report = stdout.getvalue()
                self.assertEqual(code, 1, report)
                self.assertIn("Keys.swift", report)
                self.assertTrue(value not in report, f"The scan printed the {vendor} fixture.")

    def test_public_keys_and_ordinary_words_pass(self):
        with tempfile.TemporaryDirectory() as directory:
            files = {f"Public{index}.swift": f'let key = "{value}"\n' for index, value in enumerate(KNOWN_SAFE.values())}
            files["Config.xcconfig"] = ("API_BASE_URL = https:/$()/example.com\nREVENUECAT_API_KEY = appl_" + "AbCdEfGhIjKlMnOp\n"
                                        "CLIENT_SECRET = $(CLIENT_SECRET)\nSECRET_MODE = off\n"
                                        # A setting that names a file or a rule holds no secret.
                                        "GOOGLE_SECRET_FILE_NAME = GoogleService-Info-Prod.plist\n"
                                        "PASSWORD_RULES_IDENTIFIER = com.example.app.rules\n"
                                        "PASSWORDLESS_SIGN_IN_ROUTE = app-links-passwordless\n")
            # The file a builder commits to show which settings the real, ignored file needs.
            files["Secrets.example.xcconfig"] = "STRIPE_SECRET_KEY =\nCLIENT_SECRET = $(CLIENT_SECRET)\n"
            files["Secrets.template.xcconfig"] = "DB_PASSWORD = \n"
            result = self.project(directory, files)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertIn("Tracked secret scan: clean", result.stdout)

if __name__ == "__main__":
    unittest.main()
