import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from test_design import NOTEBOOK, directions, generate, spec, tool
from test_scaffold import ROOT
import limits


def commands(text, heading):
    """The shell blocks under a heading, in order. `git clone` needs the network, and this is the clone."""
    section = text.split(f"## {heading}\n", 1)[1].split("\n## ", 1)[0]
    blocks = re.findall(r"^```sh\n(.*?)^```$", section, re.MULTILINE | re.DOTALL)
    return "\n".join(block for block in blocks if not block.startswith("git clone "))


def follow(shell, factory):
    """Run what a page says to type, in a factory checkout with a stand-in for Xcode."""
    for name in ("Makefile", "tooling"):
        (factory / name).symlink_to(ROOT / name)
    return subprocess.run(["sh", "-ex"], check=False, input=shell, cwd=factory, env=fake_xcode(factory), stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True, timeout=limits.TOOL)


class ColdStart(unittest.TestCase):
    @unittest.skipUnless(shutil.which("sh") and shutil.which("make"), "requires POSIX sh and GNU make")
    def test_the_readmes_quick_start_ends_with_the_app_on_a_simulator(self):
        with tempfile.TemporaryDirectory() as directory:
            factory = Path(directory)
            run = follow(commands((ROOT / "README.md").read_text(), "Quick start"), factory)
            self.assertEqual(run.returncode, 0, run.stdout)
            self.assertTrue((factory / "dist/my-app/App.xcodeproj").is_dir())
            self.assertIn("Launched", (factory / "simulator-state").read_text().splitlines())

    @unittest.skipUnless(shutil.which("sh") and shutil.which("make"), "requires POSIX sh and GNU make")
    def test_the_guides_steps_to_a_look_run_in_order(self):
        with tempfile.TemporaryDirectory() as directory:
            factory = Path(directory)
            run = follow(commands((ROOT / "docs/GUIDE.md").read_text(), "Choose a look, step by step"), factory)
            output = run.stdout
            self.assertEqual(run.returncode, 0, output)
            self.assertIn("Design directions for My App", output)
            self.assertIn("Tracked secret scan: clean", output)
            self.assertIn("Structure: PASS", output)

            app = factory / "dist" / "my-app"
            chosen = json.loads((app / "product.json").read_text())["design"]
            self.assertIn(f'id="{chosen["id"]}"', (app / "docs/design/board/index.html").read_text())
            self.assertIn("## Chosen direction", (app / "docs/design/DIRECTION.md").read_text())

    def test_generated_text_uses_clean_line_endings(self):
        with tempfile.TemporaryDirectory() as directory:
            code, app = generate(directory, spec())
            self.assertEqual(code, 0)
            (app / "design/directions.json").write_text(json.dumps(directions(NOTEBOOK)) + "\n")
            drawn = tool(app, "board", "--no-screens")
            self.assertEqual(drawn.returncode, 0, drawn.stdout + drawn.stderr)

            problems = []
            for path in sorted(app.rglob("*")):
                if not path.is_file():
                    continue
                raw = path.read_bytes()
                if b"\0" in raw or (not raw and path.name == ".gitkeep"):
                    continue
                try:
                    content = raw.decode("utf-8").replace("\r\n", "\n")
                except UnicodeDecodeError:
                    continue
                relative = path.relative_to(app)
                for number, line in enumerate(content.splitlines(), start=1):
                    if line != line.rstrip():
                        problems.append(f"{relative}:{number}: Trailing whitespace.")
                if not content.endswith("\n") or content.endswith("\n\n"):
                    problems.append(f"{relative}: Expected exactly one final newline.")
            self.assertFalse(problems, "\n" + "\n".join(problems))

    @unittest.skipUnless(shutil.which("sh"), "scripts/run.sh requires POSIX sh")
    def test_launcher_installs_only_after_boot(self):
        with tempfile.TemporaryDirectory() as directory:
            workspace = Path(directory)
            code, app = generate(directory, spec(platforms=["ios"], modules=[], options={}))
            self.assertEqual(code, 0)
            run = subprocess.run(["sh", "scripts/run.sh", "run", "iphone"], check=False, cwd=app, env=fake_xcode(workspace),
                                 capture_output=True, text=True, timeout=limits.TOOL)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertEqual((workspace / "simulator-state").read_text().splitlines(),
                             ["Shutdown", "Booting", "Booted", "Installed", "Launched", "Screenshot"])


def fake_xcode(workspace):
    tools = workspace / "fake-bin"
    tools.mkdir()
    state = workspace / "simulator-state"
    state.write_text("Shutdown\n")
    (tools / "xcrun").write_text("""#!/bin/sh
set -eu
[ "$1" = simctl ] || exit 1
status() {
    tail -n 1 "$FAKE_SIMULATOR_STATE"
}
record() {
    printf '%s\n' "$1" >> "$FAKE_SIMULATOR_STATE"
}
case "$2" in
    list)
        if [ "$3" = -j ]; then
            printf '{"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [{"name": "iPhone 17", "udid": "%s"}]}}\n' \
                11111111-1111-1111-1111-111111111111
        elif [ "$(status)" = Booted ]; then
            printf '    iPhone 17 (11111111-1111-1111-1111-111111111111) (Booted)\n'
        fi
        ;;
    bootstatus)
        # With -b it boots the simulator, then waits until it is ready.
        [ "$4" = -b ]
        [ "$(status)" = Shutdown ]
        record Booting
        record Booted
        ;;
    install)
        if [ "$(status)" != Booted ]; then
            printf 'Install arrived while the simulator was %s.\n' "$(status)" >&2
            exit 1
        fi
        record Installed
        ;;
    launch)
        [ "$(status)" = Installed ]
        record Launched
        ;;
    io)
        [ "$(status)" = Launched ]
        [ "$4" = screenshot ]
        touch "$5"
        record Screenshot
        ;;
    *)
        exit 1
        ;;
esac
""")
    (tools / "xcodebuild").write_text("""#!/usr/bin/env python3
import json
import os
import sys
from pathlib import Path

if sys.argv[1:] == ["-version"] or sys.argv[-1] == "build":
    sys.exit(0)
assert sys.argv[-1] == "test"
assert os.environ["TEST_RUNNER_DESIGN_SHOTS"] == "1"
config = Path(os.environ["TEST_RUNNER_DESIGN_BOARD"])
shots = config.parent / "shots"
shots.mkdir()
for direction in json.loads(config.read_text()):
    for appearance in ("light", "dark", "contrast", "dark-contrast", "large", "results"):
        (shots / (direction["id"] + "-" + appearance + ".png")).write_bytes(b"Screenshot fixture.")
""")
    for name in ("xcrun", "xcodebuild"):
        (tools / name).chmod(0o755)
    env = {**os.environ, "PATH": f"{tools}{os.pathsep}{os.environ['PATH']}", "FAKE_SIMULATOR_STATE": str(state),
           # A stand-in xcodebuild does not wait for a real Xcode run on this Mac.
           "XCODE_LOCK": str(workspace / "xcode.lock")}
    env.pop("SIMULATOR_ID", None)
    return env
