"""Keep what an Xcode check read when it passed, so the same check does not run again on the same inputs.

A check's inputs are the app it builds, file by file, the code of the check, Xcode, macOS, and, for a check that
needs one, the simulator's runtime and device. One digest covers them. A record of a pass is found by that digest alone,
so a change to any input finds no record, and the check runs.

A record is never a run. The line that reports one says "unchanged", names the commit at which the check passed, and is
not counted as passed. A check that failed, was stopped, or left out a test leaves no record.
"""

import contextlib
import hashlib
import json
import os
import re
import tempfile
from pathlib import Path

SCHEMA = 1
FIELDS = {"schema": int, "check": str, "digest": str, "inputs": dict, "commit": str, "uncommitted": bool, "passed_at": str,
          "seconds": (int, float)}
# Records kept for each check. The oldest go first.
KEPT = 40


def folder():
    """Where the records are: XCODE_PASSES, or this user's cache."""
    return Path(os.environ.get("XCODE_PASSES") or Path.home() / ".cache" / "app-workshop" / "xcode-passes")


def digest_of(inputs):
    """One digest for {name: text}. The names count too, so an input that is left out is a change."""
    if not inputs or not all(isinstance(value, str) and value for value in inputs.values()):
        raise ValueError(f"An input has no value, so nothing can be said about it: {inputs}")
    return hashlib.sha256(json.dumps(inputs, sort_keys=True).encode("utf-8")).hexdigest()


def digest_of_tree(root, left_out=()):
    """One digest for every file under `root`: its path, whether it can be run, and its bytes. `left_out` names folders
    at the top that a run writes and no build reads."""
    total = hashlib.sha256()
    count = 0
    for path in sorted(root.rglob("*")):
        relative = path.relative_to(root)
        if relative.parts[0] in left_out or (not path.is_file() and not path.is_symlink()):
            continue
        content = os.readlink(path).encode("utf-8") if path.is_symlink() else path.read_bytes()
        total.update(f"{relative.as_posix()}\0{os.access(path, os.X_OK)}\0{len(content)}\0".encode("utf-8"))
        total.update(content)
        count += 1
    if not count:
        raise ValueError(f"There is no file in {root}, so its digest would stand for nothing.")
    return total.hexdigest()


def digest_of_files(paths, root):
    """One digest for the named files, by their path from `root` and their bytes."""
    total = hashlib.sha256()
    for path in sorted(set(paths)):
        content = path.read_bytes()
        total.update(f"{path.relative_to(root).as_posix()}\0{len(content)}\0".encode("utf-8"))
        total.update(content)
    return total.hexdigest()


def _file(check, digest, directory=None):
    return (directory if directory is not None else folder()) / check / f"{digest}.json"


def _read(path):
    """The record in a file, or None for anything that is not a whole record of a pass."""
    try:
        found = json.loads(path.read_text(encoding="utf-8"))
        if set(found) - {"run"} != set(FIELDS) or not all(isinstance(found[name], kind) for name, kind in FIELDS.items()):
            return None
        if "run" in found and (not isinstance(found["run"], str) or not re.fullmatch(
                r"https://github\.com/[\w.-]+/[\w.-]+/actions/runs/\d+/attempts/\d+", found["run"])):
            return None
        if found["schema"] != SCHEMA or digest_of(found["inputs"]) != found["digest"] or not found["commit"]:
            return None
    except (OSError, ValueError, TypeError):
        return None
    return found


def find(check, inputs, *, directory=None):
    """The record of this check passing on exactly these inputs, or None."""
    digest = digest_of(inputs)
    found = _read(_file(check, digest, directory))
    # The name of the file is not proof. The record says which check and which inputs it is of.
    if found is None or found["check"] != check or found["digest"] != digest or found["inputs"] != inputs:
        return None
    return found


def keep(check, inputs, commit, uncommitted, passed_at, seconds, *, directory=None):
    """Write the record of a pass, whole or not at all."""
    record = {"schema": SCHEMA, "check": check, "digest": digest_of(inputs), "inputs": inputs, "commit": commit,
              "uncommitted": uncommitted, "passed_at": passed_at, "seconds": round(seconds, 1)}
    repo = os.environ.get("GITHUB_REPOSITORY", "")
    run = os.environ.get("GITHUB_RUN_ID", "")
    attempt = os.environ.get("GITHUB_RUN_ATTEMPT", "")
    if re.fullmatch(r"[\w.-]+/[\w.-]+", repo) and run.isdecimal() and attempt.isdecimal():
        record["run"] = f"https://github.com/{repo}/actions/runs/{run}/attempts/{attempt}"
    path = _file(check, record["digest"], directory)
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, name = tempfile.mkstemp(dir=path.parent, suffix=".part")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            file.write(json.dumps(record, indent=2, sort_keys=True) + "\n")
        os.replace(name, path)
    finally:
        Path(name).unlink(missing_ok=True)
    records = []
    for item in path.parent.glob("*.json"):
        with contextlib.suppress(FileNotFoundError):
            records.append((item.stat().st_mtime, item))
    for _, old in sorted(records, reverse=True)[KEPT:]:
        old.unlink(missing_ok=True)
    return record


def drop(check, inputs, *, directory=None):
    """Forget that this check passed on these inputs, because it has now failed on them."""
    _file(check, digest_of(inputs), directory).unlink(missing_ok=True)


def why(check, inputs, *, directory=None):
    """Why a check runs: the names of the inputs that differ from its newest pass."""
    try:
        paths = sorted(((directory if directory is not None else folder()) / check).glob("*.json"), key=lambda item: item.stat().st_mtime, reverse=True)
    except OSError:
        paths = []
    last = next((record for record in map(_read, paths) if record), None)
    if last is None:
        return "it has no earlier pass here"
    changed = sorted(name for name in {*inputs, *last["inputs"]} if inputs.get(name) != last["inputs"].get(name))
    return f"changed since it passed at {last['commit'][:7]}: {', '.join(changed)}" if changed else "its record could not be read"
