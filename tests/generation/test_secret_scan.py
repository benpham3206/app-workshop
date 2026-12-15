import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from test_scaffold import EXAMPLE, ROOT, invoke
import limits


def _bash():
    """Return a POSIX bash executable that accepts host paths (Git Bash on Windows, not WSL)."""
    if os.name == "nt":
        for candidate in (r"C:\Program Files\Git\bin\bash.exe", r"C:\Program Files\Git\usr\bin\bash.exe"):
            if Path(candidate).is_file():
                return candidate
    return "bash"


class TrackedSecretScan(unittest.TestCase):
    def git(self, root, *args):
        subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True, timeout=limits.GIT)

    def readiness(self, root, *args, env=None):
        return subprocess.run([sys.executable, root / "tools/readiness.py", *args],
                              check=False, cwd=root, env=env, capture_output=True, text=True, timeout=limits.TOOL)

    def generate(self, root):
        generated = invoke("generate", "--config", EXAMPLE, "--output", root)
        self.assertEqual(generated.returncode, 0, generated.stderr)

    def factory_scan(self, root):
        return subprocess.run([_bash(), "scripts/security-check.sh"],
                              check=False, cwd=root, env={**os.environ, "PYTHON": sys.executable},
                              capture_output=True, text=True, timeout=limits.TOOL)

    def test_nested_app_and_factory_scan_only_their_tracked_subtree(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.git(root, "init", "--quiet")
            app = root / "apps" / "nested app"
            app.parent.mkdir()
            self.generate(app)
            for folder, file in (("scripts", "security-check.sh"), ("tooling", "readiness.py")):
                (app / folder).mkdir()
                shutil.copyfile(ROOT / folder / file, app / folder / file)
            (root / "outside.p12").write_text("A signing fixture outside the app.")
            self.git(root, "add", "--", ".")
            (app / ".env.local").write_text("Untracked local data stays outside the scan.")

            check = self.readiness(app)
            self.assertEqual(check.returncode, 0, check.stdout)
            self.assertIn("Tracked secret scan: clean", check.stdout)
            self.assertIn("Tracked secret scan: clean", self.factory_scan(app).stdout)

            filename = "local-signing.p12"
            marker = "sk_" + "fakeFixture1234567890"
            content = app / "private-data.txt"
            content.write_text(marker)
            (app / filename).write_text("A signing fixture.")
            self.git(root, "add", "--force", "--", app / filename, content)
            for result in (self.readiness(app), self.factory_scan(app)):
                with self.subTest(command=result.args):
                    messages = result.stdout + result.stderr
                    self.assertNotEqual(result.returncode, 0, messages)
                    self.assertIn("Tracked secret scan: findings", messages)
                    self.assertIn(filename, messages)
                    self.assertIn(content.name, messages)
                    self.assertNotIn(marker, messages)
                    self.assertNotIn("outside.p12", messages)
                    self.assertNotIn(".env.local", messages)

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

    def test_mac_system_python_can_start_the_checks(self):
        python = "/usr/bin/python3" if sys.platform == "darwin" else sys.executable
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "app"
            self.generate(app)
            for tool in (ROOT / "tooling/readiness.py", app / "tools/readiness.py"):
                with self.subTest(tool=tool):
                    result = subprocess.run([python, tool, "--help"], check=False, capture_output=True, text=True, timeout=limits.TOOL)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn("--scan-secrets", result.stdout)

    def test_scan_checks_both_versions_and_reports_missing_index_blobs(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "app"
            self.generate(app)
            self.git(app, "init", "--quiet")
            notes = app / "notes.txt"
            marker = "sk_" + "fakeFixture1234567890"
            for staged, working in ((marker, "safe"), ("safe", marker)):
                notes.write_text(staged)
                self.git(app, "add", "notes.txt")
                notes.write_text(working)
                with self.subTest(secret_staged=staged == marker):
                    result = self.readiness(app, "--scan-secrets")
                    self.assertEqual(result.returncode, 1, result.stdout)
                    self.assertIn("findings", result.stdout)
                    self.assertIn("notes.txt", result.stdout)
                    self.assertNotIn(marker, result.stdout)
            notes.write_text("safe")
            self.git(app, "update-index", "--cacheinfo", "100644", "1" * 40, "notes.txt")
            result = self.readiness(app, "--release")
            self.assertIn("not run", result.stdout)
            self.assertIn("notes.txt", result.stdout)
            self.assertIn("Complete the tracked secret scan", result.stdout)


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
    def project(self, directory, files, python=sys.executable):
        root = Path(directory)
        subprocess.run(["git", "-C", str(root), "init", "--quiet"], check=True, capture_output=True, timeout=limits.GIT)
        for name, text in files.items():
            (root / name).write_text(text)
        subprocess.run(["git", "-C", str(root), "add", "--", "."], check=True, capture_output=True, timeout=limits.GIT)
        return subprocess.run([python, ROOT / "tooling/readiness.py", "--project", root, "--scan-secrets"],
                              check=False, capture_output=True, text=True, timeout=limits.TOOL)

    def test_a_tracked_file_with_any_vendor_secret_is_reported(self):
        for vendor, value in KNOWN_BAD.items():
            with self.subTest(vendor=vendor), tempfile.TemporaryDirectory() as directory:
                result = self.project(directory, {"Keys.swift": f'let key = "{value}"\n'})
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("Keys.swift", result.stdout)
                self.assertNotIn(value, result.stdout)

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

    def test_a_tracked_xcconfig_cannot_hold_a_secret(self):
        value = "q7" * 12
        for name, text in (("Secrets.xcconfig", "API_BASE_URL = https:/$()/example.com\n"),
                           ("Config.xcconfig", f"CLIENT_SECRET = {value}\n"),
                           ("Release.xcconfig", f"DB_PASSWORD[sdk=iphoneos*] = {value} // set by hand\n"),
                           ("Lower.xcconfig", f"client_secret = {value}\n"),
                           ("Joined.xcconfig", f"APISECRET = {value}\n"),
                           ("JoinedPassword.xcconfig", f"DBPASSWORD = {value}\n"),
                           ("Plural.xcconfig", f"MY_SECRETS = {value}\n"),
                           ("Slash.xcconfig", f"API_SECRET = abc/{value}\n"),
                           ("Quoted.xcconfig", f'CLIENT_SECRET = " {value}"\n'),
                           # An example file is read like any other. A real value in it is still a secret.
                           ("Secrets.example.xcconfig", f"STRIPE_SECRET_KEY = {value}\n")):
            with self.subTest(file=name), tempfile.TemporaryDirectory() as directory:
                result = self.project(directory, {name: text})
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(name, result.stdout)
                self.assertNotIn(value, result.stdout)


    def test_a_token_too_deep_to_read_does_not_stop_the_scan(self):
        part = lambda text: base64.urlsafe_b64encode(text.encode()).rstrip(b"=").decode()
        deep = ".".join((part('{"alg":"HS256"}'), part('{"a":' + "[" * 100000), "s" * 43))
        # The Mac's own Python is the oldest one a builder runs the scan with, and it stops at this depth.
        python = "/usr/bin/python3" if sys.platform == "darwin" else sys.executable
        with tempfile.TemporaryDirectory() as directory:
            result = self.project(directory, {"Keys.swift": f'let token = "{deep}"\n'}, python)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr[-400:])
            self.assertIn("Tracked secret scan: clean", result.stdout)


class ScanWithoutGit(unittest.TestCase):
    """A scan that could not run is not a pass. Rule: SECURITY.md, tracked secret files fail the check."""

    def copy(self, directory):
        root = Path(directory) / "factory"
        shutil.copytree(ROOT, root, ignore=shutil.ignore_patterns(".git", ".ci-local", "__pycache__", "dist", ".build"))
        (root / "leaked.p8").write_text("-----BEGIN " + "PRIVATE KEY-----\n")
        return root

    def test_the_scan_and_the_repository_check_fail_and_say_not_run(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self.copy(directory)
            env = {**os.environ, "GIT_CEILING_DIRECTORIES": str(Path(directory).resolve()), "PYTHON": sys.executable}
            scan = subprocess.run([_bash(), "scripts/security-check.sh"], check=False, cwd=root, env=env,
                                  capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(scan.returncode, 3, scan.stdout + scan.stderr)
            self.assertIn("Tracked secret scan: not run", scan.stdout)
            contract = subprocess.run([_bash(), "scripts/verify-repo.sh"], check=False, cwd=root, env=env,
                                      capture_output=True, text=True, timeout=limits.TOOL)
            messages = contract.stdout + contract.stderr
            self.assertNotEqual(contract.returncode, 0, messages)
            self.assertIn("repository contract: NOT RUN", messages)
            self.assertNotIn("PASS", messages)


if __name__ == "__main__":
    unittest.main()
