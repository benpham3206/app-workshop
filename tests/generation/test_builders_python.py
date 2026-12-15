"""The factory runs on the Python a builder has, which is the 3.9 that Xcode installs at /usr/bin/python3.

Pyright at 3.9 names only part of what 3.9 lacks (`pyproject.toml` says which part), so these tests
run the tools on a real 3.9 where there is one. Each says why it is skipped where there is not.
The line-ending tests run on any Python.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import check_python  # noqa: E402
import limits  # noqa: E402
import scaffold  # noqa: E402
import verify_repo  # noqa: E402

SYSTEM = "/usr/bin/python3"
FLOOR = (3, 9)
EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"


def why_not_the_floor():
    """The reason /usr/bin/python3 cannot stand for the floor, or None when it is Python 3.9."""
    try:
        done = subprocess.run([SYSTEM, "-c", "import sys; print(*sys.version_info[:2])"], capture_output=True, text=True,
                              check=False, timeout=limits.TOOL)
    except (OSError, subprocess.SubprocessError) as error:
        return f"{SYSTEM} did not run ({error})."
    if done.returncode != 0:
        return f"{SYSTEM} did not run ({done.stderr.strip()[:120]})."
    found = tuple(int(number) for number in done.stdout.split())
    if found != FLOOR:
        return f"{SYSTEM} is Python {found[0]}.{found[1]}, and this test holds the floor, Python {FLOOR[0]}.{FLOOR[1]}."
    return None


NOT_THE_FLOOR = why_not_the_floor()


def run(command, folder):
    """Run a command as a builder would. `make ci-local` and CI require the Python checks, and a builder does not."""
    environment = {name: value for name, value in os.environ.items() if name != check_python.REQUIRE}
    return subprocess.run(command, cwd=folder, capture_output=True, text=True, check=False, timeout=limits.TOOL, env=environment)


@unittest.skipIf(NOT_THE_FLOOR is not None, NOT_THE_FLOOR or "")
class OnTheSystemPython(unittest.TestCase):
    def test_a_builder_generates_an_app_and_checks_it_with_the_python_xcode_installs(self):
        """On 3.9 the manifest write stopped with a TypeError, so no app was generated and `make check` had no app to read."""
        with tempfile.TemporaryDirectory() as directory:
            config, app = Path(directory, "my-app.json"), Path(directory, "app")
            for command in (["init", "--preset", "minimal", "--name", "My App", "--slug", "my-app", "--output", str(config)],
                            ["generate", "--config", str(config), "--output", str(app), "--starter", "apple"]):
                done = run([SYSTEM, "tooling/scaffold.py", *command], ROOT)
                self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
            checked = run(["make", "check", f"PYTHON={SYSTEM}"], app)
            self.assertEqual(checked.returncode, 0, checked.stdout + checked.stderr)
            self.assertIn("Structure: checked", checked.stdout)

    def test_the_python_checks_say_they_did_not_run_where_tomllib_is_missing(self):
        """The checks need Python 3.11. On 3.9 each is NOT RUN, which fails only a run that requires them."""
        done = run([SYSTEM, "tooling/check_python.py"], ROOT)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn("Python checks: 0 passed, 2 NOT RUN.", done.stdout)
        self.assertEqual(run([SYSTEM, "tooling/check_python.py", "--require"], ROOT).returncode, 1)

    def test_every_tool_imports(self):
        """An annotation such as `str | None` in a signature, or `import tomllib`, fails at import and nowhere before."""
        names = sorted(path.stem for path in (ROOT / "tooling").glob("*.py"))
        done = run([SYSTEM, "-c", "import importlib, sys\nsys.path.insert(0, 'tooling')\n"
                    f"for name in {names!r}:\n    importlib.import_module(name)\n"], ROOT)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)


def on_windows(real):
    """`Path.open` as Windows has it. A text file opened for writing with no `newline` turns "\\n" into "\\r\\n"."""
    def opened(self, mode="r", buffering=-1, encoding=None, errors=None, newline=None):
        return real(self, mode, buffering, encoding, errors, "\r\n" if newline is None and "w" in mode and "b" not in mode else newline)
    return opened


class LineEndingsOnWindows(unittest.TestCase):
    """The manifest and a merged AGENTS.md keep "\\n", which is what their hashes are taken over. The write that forces it
    cannot be `Path.write_text(newline=)`, which Python 3.10 added."""

    def test_the_stand_in_for_windows_changes_a_line_ending(self):
        with tempfile.TemporaryDirectory() as directory, mock.patch.object(Path, "open", on_windows(Path.open)):
            written = Path(directory, "plain.txt")
            written.write_text("a\n", encoding="utf-8")
            self.assertEqual(written.read_bytes(), b"a\r\n", "Without it the tests below prove nothing.")

    def test_the_manifest_is_written_with_the_line_ending_it_was_given(self):
        with tempfile.TemporaryDirectory() as directory, mock.patch.object(Path, "open", on_windows(Path.open)):
            scaffold.manifest._write_manifest(Path(directory), {"files": {"a": "b"}})
            written = Path(directory, scaffold.MANIFEST).read_bytes()
        self.assertTrue(written.endswith(b"}\n"), written)
        self.assertNotIn(b"\r", written)

    def test_a_merged_agents_file_is_written_with_the_line_ending_it_was_given(self):
        config = scaffold.load_config(EXAMPLE)
        with tempfile.TemporaryDirectory() as directory:
            made, project = Path(directory, "made"), Path(directory, "app")
            made.mkdir()
            project.mkdir()
            (made / "AGENTS.md").write_bytes(b"# Generated rules\nRule one.\n")
            (project / "AGENTS.md").write_bytes(b"# Existing rules\nKeep this.\n")

            def build(spec, starter, temporary, catalog):
                shutil.copytree(made, temporary, dirs_exist_ok=True)

            with mock.patch.object(scaffold.render, "build", build), mock.patch.object(Path, "open", on_windows(Path.open)):
                scaffold.adopt(config, project)
            merged = (project / "AGENTS.md").read_bytes()
            manifest = (project / scaffold.MANIFEST).read_bytes()
        self.assertIn(scaffold.manifest.MERGE_HEADING.encode(), merged)
        self.assertNotIn(b"\r", merged)
        self.assertNotIn(b"\r", manifest)


class TheFloorIsNamedWhereABuilderReadsIt(unittest.TestCase):
    def test_the_readme_the_type_check_and_the_lint_name_the_same_floor(self):
        settings = (ROOT / "pyproject.toml").read_text(encoding="utf-8")
        floor = "{}.{}".format(*FLOOR)
        self.assertRegex(settings, rf'(?m)^pythonVersion = "{re.escape(floor)}"$')
        self.assertRegex(settings, rf'(?m)^target-version = "py{FLOOR[0]}{FLOOR[1]}"$')
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn(f"Python {floor} or later, which Xcode includes", readme)

    def test_no_owned_file_asks_for_a_newer_python_than_the_floor(self):
        """Pyright at 3.9 does not name `zip(strict=)` or `Path.write_text(newline=)`, so a plain search does."""
        asks = {"zip(": re.compile(r"\bzip\([^()\n]*(?:\([^()\n]*\)[^()\n]*)*\bstrict="),
                "write_text(newline=": re.compile(r"\.write_text\([^\n]*\bnewline="),
                "import tomllib": re.compile(r"(?m)^\s*(?:import|from)\s+tomllib\b")}
        found = []
        for relative in sorted(verify_repo.project_files(ROOT)):
            if not relative.endswith(".py") or relative == "tests/generation/test_builders_python.py" or not (ROOT / relative).is_file():
                continue
            text = (ROOT / relative).read_text(encoding="utf-8")
            found += [f"{relative}: {name}" for name, pattern in asks.items() if pattern.search(text)]
        self.assertEqual(found, [], "Python 3.9 has none of these. Compare the two lengths in one line, and write bytes or open the file.")


if __name__ == "__main__":
    unittest.main()
