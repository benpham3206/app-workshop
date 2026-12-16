"""Run every TLC config and check that each mutant fails its named check."""

import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1]
sys.path.insert(0, str(REPO / "tooling"))
import xcode_passes  # noqa: E402

HEAVY = "Sync.three-edits.cfg"
JAVA_ENV = ("JAVA_TOOL_OPTIONS", "_JAVA_OPTIONS", "JDK_JAVA_OPTIONS", "TLA_LIBRARY", "CLASSPATH",
            "LD_PRELOAD", "LD_LIBRARY_PATH", "DYLD_INSERT_LIBRARIES", "DYLD_LIBRARY_PATH")


class Config(NamedTuple):
    path: Path
    model: str
    expected: str = ""
    temporal: bool = False


def configs():
    """Find every config, with a base config and at least one mutant for each model."""
    models = {path.stem for path in ROOT.glob("*.tla")}
    if not models:
        raise ValueError("No TLA+ models found.")
    paths = [*ROOT.glob("*.cfg"), *ROOT.glob("mutants/*.cfg")]
    if os.environ.get("SLOW") == "1":
        paths.extend(ROOT.glob("slow/*.cfg"))
    cases = []
    for path in sorted(paths):
        model = path.stem.split(".", 1)[0]
        if model not in models:
            raise ValueError(f"{path.name} has no model.")
        if path.parent.name == "mutants":
            checks = re.findall(r"(?m)^(INVARIANT|PROPERTY) ([A-Za-z]+)$", path.read_text(encoding="utf-8"))
            if len(checks) != 1:
                raise ValueError(f"{path.name} must name one check with INVARIANT or PROPERTY.")
            kind, expected = checks[0]
            cases.append(Config(path, model, expected, kind == "PROPERTY"))
        else:
            cases.append(Config(path, model))
    for model in sorted(models):
        if not (ROOT / f"{model}.cfg").is_file():
            raise ValueError(f"{model} has no base config.")
        if not any(case.model == model and case.expected for case in cases):
            raise ValueError(f"{model} has no mutant, so its pass proves nothing.")
    return cases


def check(java, jar, case, workers):
    """Run TLC with its own state directory, then return its verdict and the output."""
    config = case.path.relative_to(ROOT)
    with tempfile.TemporaryDirectory() as work:
        # TLC also extracts standard modules to Java's temporary directory.
        done = subprocess.run(
            [java, f"-Djava.io.tmpdir={work}", "-XX:+UseParallelGC", f"-XX:ActiveProcessorCount={workers}",
             "-cp", jar, "tlc2.TLC",
             "-workers", str(workers), "-metadir", work, "-config", str(config), f"{case.model}.tla"],
            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, encoding="utf-8", errors="replace", check=False,
        )
    found = re.search(r"(?m)^.*(?:is violated|were violated|No error has been found).*$", done.stdout)
    result = found[0] if found else ""
    if case.expected:
        passed = (
            (done.returncode in (12, 13) and f" {case.expected} is violated." in result)
            or (done.returncode == 13 and case.temporal and "Temporal properties were violated." in result)
        )
    else:
        passed = done.returncode == 0 and "No error has been found" in result
    states = re.findall(r"[0-9]+ distinct states found", done.stdout)
    line = f"{config}: exit {done.returncode}. {result}"
    if states:
        line += f" ({states[-1]})"
    return passed, line, done.stdout


def receipt(java, jar, part):
    """The TLC inputs and checkout, or None when Java or the checkout can read local overrides."""
    if not java or any(os.environ.get(name) for name in JAVA_ENV):
        return None
    paths = list(ROOT.rglob("*"))
    if any(path.is_symlink() for path in paths):
        return None
    try:
        def git(*args):
            return subprocess.check_output(["git", *args], cwd=REPO, text=True, timeout=10,
                                           stderr=subprocess.DEVNULL).strip()

        commit = git("rev-parse", "HEAD")
        dirty = bool(git("status", "--porcelain", "--untracked-files=all", "--", "core/specs", "tooling/xcode_passes.py"))
        launcher = Path(java).resolve()
        version = subprocess.check_output([java, "-version"], text=True, stderr=subprocess.STDOUT, timeout=10)
        helper = Path(str(xcode_passes.__file__)).resolve()
        inputs = {
            "models and runner": xcode_passes.digest_of_files(
                [*(path for path in paths if path.is_file() and "__pycache__" not in path.parts),
                 helper], REPO),
            "TLC jar": xcode_passes.digest_of_files([jar], jar.parent),
            "Java": version.strip() + "\n" + str(launcher),
            "Java launcher": xcode_passes.digest_of_files([launcher], launcher.parent),
            # TLC visits every state whatever the kernel and the number of cores. GitHub serves two images at once while it
            # replaces one, so their version is left out too. The Java and the Python that came with each are named here by version.
            "system": repr((platform.system(), platform.machine())),
            "Python": platform.python_version(),
            "locale": repr([os.environ.get(name) for name in ("LANG", "LC_ALL", "LC_CTYPE", "TZ")]),
            "selection": repr((part, os.environ.get("SLOW") == "1")),
        }
        return inputs, commit, dirty
    except (OSError, subprocess.SubprocessError):
        return None


def answer(state):
    """Tell the workflow whether this part ran or relied on an earlier pass."""
    if destination := os.environ.get("GITHUB_OUTPUT"):
        with open(destination, "a", encoding="utf-8") as output:
            print(f"specs={state}", file=output)


def main():
    started = time.monotonic()
    cache = Path.home() / ".cache/tla"
    jar = Path(os.environ.get("TLA_JAR") or cache / "jar/tla2tools.jar").resolve()
    preferred_java = os.environ.get("TLA_JAVA") or str(cache / "jre/Contents/Home/bin/java")
    java = str(Path(preferred_java).resolve()) if os.access(preferred_java, os.X_OK) else shutil.which("java")
    if not jar.is_file():
        print(f"No tla2tools.jar at {jar}. Download it from the tlaplus releases page, or set TLA_JAR.", file=sys.stderr)
        return 2
    try:
        part = os.environ.get("SPECS_PART", "all")
        if part not in ("all", "small", "heavy"):
            raise ValueError(f"Unknown SPECS_PART {part!r}. Use all, small, or heavy.")
        cases = configs()
        if part != "all":
            cases = [case for case in cases if (case.path.name == HEAVY) == (part == "heavy")]
        if not cases:
            raise ValueError(f"No TLC configs for {part}.")
        saved = Path(os.environ.get("APP_WORKSHOP_SPECS_CACHE") or Path.home() / ".cache/app-workshop/spec-passes")
        name = f"specs-{part}"
        before = receipt(java, jar, part)
        prior = xcode_passes.find(name, before[0], directory=saved) if before and os.environ.get("AGAIN") != "1" else None
        if prior:
            changed = " with uncommitted changes" if prior["uncommitted"] else ""
            print(f"NOT RUN AGAIN  {name} passed at {prior['commit'][:7]}{changed} on {prior['passed_at']}."
                  + (f" GitHub run: {prior['run']}." if prior.get("run") else ""))
            answer("unchanged")
            return 0
        if before:
            print(f"TO RUN  {name}: {'AGAIN=1' if os.environ.get('AGAIN') == '1' else xcode_passes.why(name, before[0], directory=saved)}.", flush=True)
        if java is None:
            raise ValueError("Java is not installed.")

        # In CI the heavy config has its own runner. Locally it shares the cores with the small configs.
        cores = os.cpu_count() or 1
        small = min(4, cores if part == "small" else max(1, cores // 2))
        heavy = cores if part == "heavy" else max(1, cores - small)
        with ThreadPoolExecutor(max_workers=1) as large_pool, ThreadPoolExecutor(max_workers=small) as small_pool:
            pending = {}
            for case in cases:
                if case.path.name == HEAVY:
                    pool = large_pool if cores > 1 else small_pool
                    pending[case] = pool.submit(check, java, jar, case, heavy)
                else:
                    pending[case] = small_pool.submit(check, java, jar, case, 1)
            failed = False
            for case, future in pending.items():
                passed, line, output = future.result()
                print(line, flush=True)
                if not passed:
                    print(output, file=sys.stderr)
                    expectation = f"fail {case.expected}" if case.expected else "pass"
                    print(f"{case.path.name} must {expectation}.", file=sys.stderr)
                    failed = True
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        return 2
    if failed:
        if before:
            xcode_passes.drop(name, before[0], directory=saved)
        return 1
    seconds = time.monotonic() - started
    after = receipt(java, jar, part)
    if before and after == before:
        inputs, commit, dirty = before
        xcode_passes.keep(name, inputs, commit, dirty, datetime.now(timezone.utc).isoformat(timespec="seconds"), seconds, directory=saved)
    print(f"Specs ({part}): every selected spec passed, and every selected mutant failed its named check, in {seconds:.1f} seconds.")
    answer("ran")
    return 0


if __name__ == "__main__":
    sys.exit(main())
