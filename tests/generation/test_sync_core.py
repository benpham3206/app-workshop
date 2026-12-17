"""The Swift sync core keeps the rules core/specs/Sync.tla and SyncAccounts.tla state.

core/cases/sync.json holds the cases. The site's core will run the same file. Here the Swift core, a
fake server that follows the model's server, and a runner (tests/sync/) compile with `xcrun swiftc`, and
then three things run:

- every case, one line each,
- thousands of random histories over two and three devices, which check the model's checks by name after
  each step and print the seed and a shortened history when one fails,
- the checks of the store, which need no model.

A machine with no Swift compiler skips the compiled tests with the reason. `make verify ALL=1` runs this file.
"""

import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import limits  # noqa: E402
import xcode_passes  # noqa: E402

CASES = ROOT / "core/cases/sync.json"
SYNC = ROOT / "templates/starters/apple/Shared/Sync"
# The core and its file store. The fake and the runner come after them.
FAKE = ROOT / "templates/starters/apple/AppTests/SyncFakeServer.swift"
HOST_IMPORT = re.compile(r"^@testable import \{\{TEST_HOST_NAME\}\}\n\n", re.MULTILINE)
CORE = [ROOT / "templates/starters/apple/Shared/VersionedFile.swift", *sorted(SYNC.glob("*.swift"))]
RUNNER = sorted((ROOT / "tests/sync").glob("*.swift"))
# The flags the app's Xcode project sets, and the condition the module's files wait for.
FLAGS = ["-Onone", "-D", "MODULE_SYNC_CLOUDKIT", "-swift-version", "6", "-default-isolation", "MainActor",
         "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-enable-upcoming-feature", "InferIsolatedConformances"]
SEEDS = int(os.environ.get("APP_WORKSHOP_SYNC_SEEDS") or 1500)
PROCESSES = min(8, (os.cpu_count() or 1))


def output(command, environment):
    return subprocess.check_output(command, text=True, timeout=limits.TOOL, env=environment, stderr=subprocess.DEVNULL).strip()


def load_cases():
    return json.loads(CASES.read_text(encoding="utf-8"))


@unittest.skipUnless(shutil.which("xcrun"), "xcrun is not here, so there is no Swift compiler")
class TheSwiftCore(unittest.TestCase):
    """The core, compiled, against the file of cases, the random histories, and the store checks."""

    @classmethod
    def setUpClass(cls):
        xcrun = shutil.which("xcrun")
        if xcrun is None:
            raise unittest.SkipTest("xcrun is not here, so there is no Swift compiler")
        # Use the same explicit toolchain and deployment selection for the key and the build.
        env = {name: os.environ[name] for name in ("PATH", "DEVELOPER_DIR", "TOOLCHAINS", "MACOSX_DEPLOYMENT_TARGET")
               if name in os.environ}
        try:
            compiler = output([xcrun, "--find", "swiftc"], env)
        except subprocess.CalledProcessError:
            raise unittest.SkipTest("xcrun finds no swiftc") from None
        sdk = output([xcrun, "--sdk", "macosx", "--show-sdk-path"], env)
        linker = Path(output([xcrun, "--sdk", "macosx", "--find", "ld"], env)).resolve()
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.folder = Path(folder.name)
        # Compile the bytes that were hashed even if a file is edited during the build.
        sources = {}
        for path in (*CORE, FAKE, *RUNNER):
            held = cls.folder / path.relative_to(ROOT)
            held.parent.mkdir(parents=True, exist_ok=True)
            held.write_bytes(path.read_bytes())
            sources[path] = held
        flags = [*FLAGS, "-sdk", sdk]
        inputs = {
            "sources": xcode_passes.digest_of_files(sources.values(), cls.folder),
            "build recipe": xcode_passes.digest_of_files([Path(__file__).resolve()], ROOT),
            "compiler": compiler + "\n" + output([compiler, "--version"], env),
            "linker": str(linker) + "\n" + xcode_passes.digest_of_files([linker], linker.parent),
            "sdk": sdk + "\n" + output([xcrun, "--sdk", "macosx", "--show-sdk-build-version"], env),
            "system": str((platform.mac_ver(), platform.release(), platform.machine())),
            "command": json.dumps([flags, env], sort_keys=True),
        }
        cache = Path(os.environ.get("APP_WORKSHOP_SWIFT_CACHE") or Path.home() / ".cache/app-workshop/swift-core")
        cache.mkdir(parents=True, exist_ok=True)
        cls.runner = cache / xcode_passes.digest_of(inputs)
        if os.environ.get("AGAIN") == "1" or not cls.runner.is_file() or not os.access(cls.runner, os.X_OK):
            # The fake and the core are in one module, so there is no app test host to import.
            fake = sources[FAKE]
            fake.write_text(HOST_IMPORT.sub("", fake.read_text(encoding="utf-8"), count=1), encoding="utf-8")
            # Readers see either a whole binary or no binary. Each concurrent compiler uses its own output.
            with tempfile.TemporaryDirectory(dir=cache) as build:
                binary = Path(build) / "runner"
                built = subprocess.run([compiler, *flags, *map(str, sources.values()), "-o", str(binary)],
                                       cwd=cls.folder, env=env, capture_output=True, text=True, check=False, timeout=limits.SUITE)
                if built.returncode != 0:
                    raise AssertionError("The sync core and its runner do not compile.\n" + built.stderr[-3000:])
                os.replace(binary, cls.runner)
            # Each edit of the core leaves a program behind. The newest three are enough to switch between branches.
            kept = sorted((path for path in cache.iterdir() if path.is_file()), key=lambda path: path.stat().st_mtime, reverse=True)
            for old in kept[3:]:
                old.unlink(missing_ok=True)
        # The program, its cases, and its seeds decide every result, so the same three have nothing new to say.
        cls.inputs = {"program": cls.runner.name, "cases": xcode_passes.digest_of_files([CASES], ROOT), "seeds": str(SEEDS)}
        cls.passes, cls.finished, cls.started = cache / "passes", set(), time.monotonic()
        prior = xcode_passes.find("sync-rules", cls.inputs, directory=cls.passes) if os.environ.get("AGAIN") != "1" else None
        if prior:
            changed = " with uncommitted changes" if prior["uncommitted"] else ""
            raise unittest.SkipTest(f"NOT RUN AGAIN. The same program passed the same cases at {prior['commit'][:7]}{changed}")

    @classmethod
    def tearDownClass(cls):
        """Keep the pass only when every test here reached its last line, and only where Git can name the commit."""
        if cls.finished != set(unittest.defaultTestLoader.getTestCaseNames(cls)):
            return
        try:
            commit, changed = (subprocess.check_output(["git", *words], cwd=ROOT, text=True, stderr=subprocess.DEVNULL, timeout=limits.GIT).strip()
                               for words in (["rev-parse", "HEAD"], ["status", "--porcelain"]))
        except (OSError, subprocess.SubprocessError):
            return
        xcode_passes.keep("sync-rules", cls.inputs, commit, bool(changed), datetime.now(timezone.utc).isoformat(timespec="seconds"),
                          time.monotonic() - cls.started, directory=cls.passes)

    def run_runner(self, *arguments):
        return subprocess.run([str(self.runner), *arguments], capture_output=True, text=True, check=False, timeout=limits.SUITE)

    def test_every_case_passes(self):
        result = self.run_runner("cases", str(CASES), str(self.folder / "cases"))
        wanted = {case["id"] for case in load_cases()["cases"]}
        passed = {line[3:] for line in result.stdout.splitlines() if line.startswith("ok ")}
        failed = [line for line in result.stdout.splitlines() if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertEqual(wanted - passed, set(), "A case did not run.")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.finished.add(self._testMethodName)

    def test_the_store_keeps_its_rules(self):
        result = self.run_runner("units", str(self.folder / "units"))
        failed = [line for line in result.stdout.splitlines() if line.startswith("FAIL ")]
        self.assertEqual(failed, [], "\n".join(failed))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.finished.add(self._testMethodName)

    def test_random_histories_keep_the_model_s_checks_after_each_step(self):
        each = -(-SEEDS // PROCESSES)
        ranges = [(1 + index * each, min(each, SEEDS - index * each)) for index in range(PROCESSES) if index * each < SEEDS]

        def one(first_count):
            first, count = first_count
            return self.run_runner("random", str(self.folder / f"random-{first}"), str(first), str(count))

        with ThreadPoolExecutor(max_workers=PROCESSES) as pool:
            results = list(pool.map(one, ranges, timeout=limits.SUITE))
        failed = [line for result in results for line in result.stdout.splitlines() if not line.startswith("random:")]
        print(f"random: {SEEDS} seeds in {len(ranges)} processes, {2 * SEEDS} histories", file=sys.stderr)
        self.assertEqual(failed, [], "A history broke a check. The seed and the shortened history follow.\n" + "\n".join(failed))
        for result in results:
            self.assertEqual(result.returncode, 0, result.stderr)
        self.finished.add(self._testMethodName)


if __name__ == "__main__":
    unittest.main()
