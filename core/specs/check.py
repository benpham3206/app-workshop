"""Run every TLC config and check that each mutant fails its named check."""

import os
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parent
HEAVY = "Sync.three-edits.cfg"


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


def main():
    started = time.monotonic()
    cache = Path.home() / ".cache/tla"
    jar = Path(os.environ.get("TLA_JAR") or cache / "jar/tla2tools.jar").resolve()
    java = os.environ.get("TLA_JAVA") or str(cache / "jre/Contents/Home/bin/java")
    java = str(Path(java).resolve()) if os.access(java, os.X_OK) else "java"
    if not jar.is_file():
        print(f"No tla2tools.jar at {jar}. Download it from the tlaplus releases page, or set TLA_JAR.", file=sys.stderr)
        return 2
    try:
        cases = configs()
        # On the four-core runner, two small JVMs can start while the state-heavy model uses the other two cores.
        cores = os.cpu_count() or 1
        small = min(4, max(1, cores // 2))
        heavy = max(1, cores - small)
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
        return 1
    print(f"Specs: every spec passed, and every mutant failed its named check, in {time.monotonic() - started:.1f} seconds.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
