"""Every project state in WORLD, checked against the builder-file rules.

Guards ARCHITECTURE.md invariants 1 and 5: `update` and `adopt` never change, remove, or
write around a file the builder owns. `test_scaffold.py` tries the cases someone thought of.
This file builds every combination in WORLD and runs the real `update` and `adopt` on each.
`.claude/skills/verify-builder-files/SKILL.md` says how to read a failure and when to rerun.

Scope: one generated path and its folder take every shape in WORLD while the rest of the
project holds one file of each ordinary kind. Left out: two odd shapes on different paths at
once, a change made while the tool runs, permissions, hard links, and case-folded names.
"""

import concurrent.futures
from concurrent.futures import ProcessPoolExecutor
import ctypes
import functools
import hashlib
import itertools
import json
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import scaffold  # noqa: E402
import limits  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
MANIFEST = scaffold.MANIFEST

STALE = b"text an older factory wrote\n"
EDITED = b"text the builder wrote\n"

# WORLD: what a builder can leave at one generated path, at its folder, and in the manifest.
ENTRIES = (
    "absent", "current", "stale", "edited",
    "link to an outside file", "link to an own file",
    "link to an outside stale file", "link to an own stale file",
    "dangling link outside", "dangling link inside", "link to itself",
    "empty folder", "folder with a file",
)
FOLDERS = ("folder", "link to an outside folder", "link to an own folder", "file", "absent")
RECORDS = ("matches", "differs", "missing", "unmanaged")
UPDATE_TARGET = "docs/product/BRIEF.md"
# `update` treats every generated path alike, except product.json: it is the builder's input and is never rewritten.
UPDATE_TARGETS = (UPDATE_TARGET, scaffold.SPEC)
# `adopt` has four classes: written, merged, kept, and product.json, which is kept only when it holds the same selection.
ADOPT_TARGETS = ("docs/product/BRIEF.md", scaffold.MERGED, "README.md", ".github/workflows/ci.yml", scaffold.SPEC)
# Ordinary files beside the target. PENDING_ADD sorts first, so it is written before the target.
PENDING_ADD = "docs/BEGINNER-GUIDE.md"
PENDING_UPDATE = "docs/ux/STATES.md"
EDITED_ELSEWHERE = "docs/START-TO-SHIP.md"
OWN_FOLDER = "own-folder"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def snapshot(root):
    """Every path under root: its kind, and its bytes or link text. Links are never followed."""
    seen = {}

    def walk(folder, prefix):
        with os.scandir(folder) as entries:
            for entry in entries:
                key = f"{prefix}/{entry.name}" if prefix else entry.name
                if entry.is_symlink():
                    seen[key] = ("link", os.readlink(entry.path))
                elif entry.is_dir(follow_symlinks=False):
                    seen[key] = ("folder", None)
                    walk(entry.path, key)
                else:
                    with open(entry.path, "rb") as handle:
                        seen[key] = ("file", handle.read())

    walk(str(root), "")
    return seen


def _write_fresh(path, data):
    """Replace a file without mutating a hardlink target."""
    if path.exists() or path.is_symlink():
        path.unlink()
    path.write_bytes(data)


def differs(before, after):
    return sorted(key for key in set(before) | set(after) if before.get(key) != after.get(key))


def shape(project, outside, target, entry, folder, current):
    """Give `target` one ENTRIES shape under one FOLDERS shape.

    Returns False for a state that cannot exist, else the bytes a reader of the path gets.
    """
    path, parent = project / target, (project / target).parent
    if parent == project:
        if folder != "folder":
            return False
        real = project
    else:
        if parent.is_symlink() or parent.is_file():
            parent.unlink()
        elif parent.is_dir():
            shutil.rmtree(parent)
        parent.parent.mkdir(parents=True, exist_ok=True)
        if folder in ("file", "absent"):
            if entry != "absent":
                return False
            if folder == "file":
                parent.write_bytes(EDITED)
            return None
        real = {"folder": parent, "link to an outside folder": outside / "linked",
                "link to an own folder": project / OWN_FOLDER / "linked"}[folder]
        real.mkdir()
        if real != parent:
            parent.symlink_to(real, target_is_directory=True)
    where = real / path.name
    if where.is_file() or where.is_symlink():
        where.unlink()
    if entry in ("current", "stale", "edited"):
        data = {"current": current, "stale": STALE, "edited": EDITED}[entry]
        where.write_bytes(data)
        return data
    if entry == "link to itself":
        where.symlink_to(where)
    elif entry.startswith("link to"):
        data = STALE if "stale" in entry else EDITED
        aim = (outside if "outside" in entry else project) / "link-target.md"
        aim.write_bytes(data)
        where.symlink_to(aim)
        return data
    elif entry.startswith("dangling"):
        where.symlink_to((outside if "outside" in entry else project) / "nothing-here.md")
    elif "folder" in entry:
        where.mkdir()
        if entry == "folder with a file":
            (where / "inside.md").write_bytes(EDITED)
    return None


def plain_parents(key, paths):
    return all(paths.get(parent.as_posix(), ("folder",))[0] == "folder" for parent in list(Path(key).parents)[:-1])


def run(action):
    """Run one scaffold call. Returns (result, error). A refusal is an answer, not a crash."""
    try:
        return action(), None
    except (scaffold.ScaffoldError, OSError) as exc:
        return None, exc


_CLONEFILE = None
if sys.platform == "darwin":
    try:
        _libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
        _libc.clonefile.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint32]
        _libc.clonefile.restype = ctypes.c_int
        _CLONEFILE = _libc.clonefile
    except OSError:
        _CLONEFILE = None


def _copy_tree(source, destination):
    """Clone a directory tree using APFS clonefile on macOS, hardlinks on Windows, or copytree elsewhere."""
    if _CLONEFILE is not None and not destination.exists():
        if _CLONEFILE(os.fsencode(source), os.fsencode(destination), 0) == 0:
            return
    if os.name == "nt":
        shutil.copytree(source, destination, dirs_exist_ok=True, copy_function=os.link)
        return
    shutil.copytree(source, destination, dirs_exist_ok=True)


_WORKER_FRESH = None
_WORKER_FRESH_NO_MANIFEST = None
_WORKER_CONFIG = None
_WORKER_GENERATED = None
_WORKER_SCRATCH = None
_WORKER_FRESH_MANIFEST = None


def _init_worker(fresh_path, scratch_path, generated):
    global _WORKER_FRESH, _WORKER_FRESH_NO_MANIFEST, _WORKER_CONFIG, _WORKER_GENERATED, _WORKER_SCRATCH, _WORKER_FRESH_MANIFEST
    _WORKER_SCRATCH = Path(scratch_path) / f"w-{os.getpid()}"
    _WORKER_SCRATCH.mkdir(parents=True, exist_ok=True)
    _WORKER_FRESH = _WORKER_SCRATCH / "fresh"
    _copy_tree(Path(fresh_path), _WORKER_FRESH)
    _WORKER_FRESH_NO_MANIFEST = _WORKER_SCRATCH / "fresh-no-manifest"
    _copy_tree(_WORKER_FRESH, _WORKER_FRESH_NO_MANIFEST)
    (_WORKER_FRESH_NO_MANIFEST / MANIFEST).unlink()
    _WORKER_GENERATED = generated
    _WORKER_CONFIG = scaffold.load_config(EXAMPLE)
    _WORKER_FRESH_MANIFEST = json.loads((_WORKER_FRESH / MANIFEST).read_text(encoding="utf-8"))
    fresh_hashes = scaffold.manifest._hashes(_WORKER_FRESH_NO_MANIFEST)
    scaffold.manifest._build_fresh = lambda spec, starter, directory, catalog: (_WORKER_FRESH_NO_MANIFEST, fresh_hashes)


def _created_elsewhere(before, after, generated):
    return sorted(key for key in after if key not in before and key != MANIFEST and key not in generated
                  and not any(path.startswith(key + "/") for path in generated))


def _broke(names, state, rule, detail):
    where = " ".join(f"{name}={value!r}" for name, value in zip(names, state, strict=True))
    return f"{rule}\n    state: {where}\n    {detail}"


def _run_update_chunk(states):
    names = ("target", "entry", "folder", "record")
    fresh, generated, scratch, fresh_manifest = _WORKER_FRESH, _WORKER_GENERATED, _WORKER_SCRATCH, _WORKER_FRESH_MANIFEST
    if fresh is None or scratch is None or fresh_manifest is None:
        raise RuntimeError("_init_worker has not run in this process.")
    pending_bytes = {pending: (fresh / pending).read_bytes() for pending in (PENDING_ADD, PENDING_UPDATE)}
    target_bytes = {target: (fresh / target).read_bytes() for target in UPDATE_TARGETS}
    breaks, checked = [], 0
    pid = os.getpid()
    for index, state in enumerate(states):
        target, entry, folder, record = state
        base = scratch / f"u-{pid}-{index}"
        project, outside = base / "project", base / "outside"
        try:
            outside.mkdir(parents=True)
            (outside / "kept.md").write_bytes(EDITED)
            _copy_tree(fresh, project)
            manifest = {
                **fresh_manifest,
                "files": dict(fresh_manifest["files"]),
            }
            (project / PENDING_ADD).unlink()
            _write_fresh(project / PENDING_UPDATE, STALE)
            manifest["files"][PENDING_UPDATE] = digest(STALE)
            _write_fresh(project / EDITED_ELSEWHERE, EDITED)
            _write_fresh(project / "docs" / "RETIRED.md", STALE)
            manifest["files"]["docs/RETIRED.md"] = digest(STALE)
            (project / OWN_FOLDER).mkdir()
            reads = shape(project, outside, target, entry, folder, target_bytes[target])
            if reads is False:
                continue
            checked += 1
            manifest["files"].pop(target, None)
            if record == "matches":
                manifest["files"][target] = digest(reads if reads is not None else STALE)
            elif record == "differs":
                manifest["files"][target] = digest(b"neither\n")
            elif record == "unmanaged":
                manifest["unmanaged"] = [target]
            _write_fresh(project / MANIFEST, (json.dumps(manifest, indent=2) + "\n").encode("utf-8"))

            before, outside_before = snapshot(project), snapshot(outside)
            # The factory owns one thing: a plain file at a generated path, under real folders,
            # whose bytes still match the manifest. Every other path is the builder's.
            owned = {
                key: value for key, value in before.items()
                if key != MANIFEST and not (
                    value[0] == "file" and key in generated and key != scaffold.SPEC and plain_parents(key, before)
                    and manifest["files"].get(key) == digest(value[1])
                    and key not in manifest.get("unmanaged", ()))
            }

            plan, error = run(functools.partial(scaffold.update, project))
            if target == scaffold.SPEC and entry in ("stale", "edited"):
                # A product.json that is a plain file but not a valid selection: building from an older
                # selection would write files the builder did not choose, so update refuses and stops.
                _, applied = run(functools.partial(scaffold.update, project, apply=True))
                if error is None or applied is None or snapshot(project) != before or snapshot(outside) != outside_before:
                    breaks.append(_broke(names, state, "An unreadable product.json stops update and changes nothing",
                                         f"dry: {error!r}; apply: {applied!r}; changed: {differs(before, snapshot(project))}"))
                continue
            if error is not None:
                breaks.append(_broke(names, state, "Update answers every state with a plan", f"error: {error!r}"))
            if snapshot(project) != before or snapshot(outside) != outside_before:
                breaks.append(_broke(names, state, "A dry run changes nothing", f"changed: {differs(before, snapshot(project))}"))
                continue

            plan, error = run(functools.partial(scaffold.update, project, apply=True))
            after = snapshot(project)
            if snapshot(outside) != outside_before:
                breaks.append(_broke(names, state, "Update writes nothing outside the project",
                                     f"changed outside: {differs(outside_before, snapshot(outside))}"))
            changed = sorted(key for key, value in owned.items() if after.get(key) != value)
            if changed:
                breaks.append(_broke(names, state, "Update never changes or removes a file the builder owns", f"changed: {changed}"))
            extra = _created_elsewhere(before, after, generated)
            if extra:
                breaks.append(_broke(names, state, "Update creates files only at generated paths", f"created: {extra}"))
            if error is not None and after != before:
                breaks.append(_broke(names, state, "An update that stops with an error changes nothing",
                                     f"error: {error!r}; changed: {differs(before, after)}"))
            if error is None:
                for pending, expected in pending_bytes.items():
                    if after.get(pending) != ("file", expected):
                        breaks.append(_broke(names, state, "Update still applies the files the factory owns", f"not applied: {pending}"))
                again, error = run(functools.partial(scaffold.update, project))
                if error is not None or again is None or again["add"] or again["update"]:
                    breaks.append(_broke(names, state, "A second update has nothing left to apply",
                                         f"error: {error!r}" if error or again is None else f"add={again['add']} update={again['update']}"))
        finally:
            shutil.rmtree(base, ignore_errors=True)
    return checked, breaks


def _run_adopt_chunk(states):
    names = ("target", "entry", "folder")
    generated = _WORKER_GENERATED
    config = _WORKER_CONFIG
    scratch = _WORKER_SCRATCH
    if scratch is None:
        raise RuntimeError("_init_worker has not run in this process.")
    breaks, checked = [], 0
    pid = os.getpid()
    for index, state in enumerate(states):
        target, entry, folder = state
        if entry in ("current", "stale"):      # an app that was never generated has neither
            continue
        base = scratch / f"a-{pid}-{index}"
        project, outside = base / "project", base / "outside"
        try:
            outside.mkdir(parents=True)
            (outside / "kept.md").write_bytes(EDITED)
            (project / "Sources").mkdir(parents=True)
            (project / "Sources" / "main.swift").write_bytes(EDITED)
            (project / OWN_FOLDER).mkdir()
            if shape(project, outside, target, entry, folder, None) is False:
                continue
            checked += 1
            before, outside_before = snapshot(project), snapshot(outside)

            _, error = run(functools.partial(scaffold.adopt, config, project))
            after = snapshot(project)
            if snapshot(outside) != outside_before:
                breaks.append(_broke(names, state, "Adopt writes nothing outside the project",
                                     f"changed outside: {differs(outside_before, snapshot(outside))}"))
            if error is not None and after != before:
                breaks.append(_broke(names, state, "An adopt that refuses writes nothing",
                                     f"error: {error}; first changes: {differs(before, after)[:4]}"))
            # Adopt may add text to the end of a plain AGENTS.md. It changes nothing else.
            changed = sorted(
                key for key, value in before.items() if after.get(key) != value and not (
                    key == scaffold.MERGED and value[0] == "file" and after.get(key, ("",))[0] == "file"
                    and after[key][1].startswith(value[1])))
            if changed:
                breaks.append(_broke(names, state, "Adopt never changes or removes a file the builder owns", f"changed: {changed}"))
            extra = _created_elsewhere(before, after, generated)
            if extra:
                breaks.append(_broke(names, state, "Adopt creates files only at generated paths", f"created: {extra}"))
            if error is None:
                plan, error = run(functools.partial(scaffold.update, project))
                if error is not None or plan is None or plan["add"] or plan["update"] or plan["conflict"]:
                    breaks.append(_broke(names, state, "An adopted project has nothing left to update", f"plan: {error or plan}"))
        finally:
            shutil.rmtree(base, ignore_errors=True)
    return checked, breaks


def _chunks(items, count):
    return [items[i::count] for i in range(count) if items[i::count]]


class BuilderFiles(unittest.TestCase):
    """Rule: ARCHITECTURE.md invariants 1 and 5 hold in every WORLD state."""

    @classmethod
    def setUpClass(cls):
        cls.scratch = Path(tempfile.mkdtemp(prefix="builder-files-")).resolve()
        cls.config = scaffold.load_config(EXAMPLE)
        cls.fresh = cls.scratch / "fresh"
        scaffold.generate(cls.config, cls.fresh)
        cls.fresh_before = snapshot(cls.fresh)
        # product.json is generated too, but it is the builder's from the start, so the manifest leaves it out.
        cls.generated = set(json.loads((cls.fresh / MANIFEST).read_text(encoding="utf-8"))["files"]) | {scaffold.SPEC}
        workers = int(os.environ.get("APP_WORKSHOP_TEST_WORKERS") or os.cpu_count() or 4)
        cls.workers = max(1, workers)
        cls.pool = ProcessPoolExecutor(
            max_workers=cls.workers,
            initializer=_init_worker,
            initargs=(str(cls.fresh), str(cls.scratch), cls.generated),
        ) if cls.workers > 1 else None
        if cls.pool is None:
            cls.real_build_fresh = scaffold.manifest._build_fresh
            _init_worker(str(cls.fresh), str(cls.scratch), cls.generated)

    @classmethod
    def tearDownClass(cls):
        try:
            if cls.pool is not None:
                cls.pool.shutdown(wait=True)
            else:
                scaffold.manifest._build_fresh = cls.real_build_fresh
            assert snapshot(cls.fresh) == cls.fresh_before, "Fresh fixture was mutated during tests."
        finally:
            shutil.rmtree(cls.scratch, ignore_errors=True)

    def _run_all(self, worker, states, least):
        if self.pool is None:
            checked, breaks = worker(states)
        else:
            checked, breaks = 0, []
            try:
                for count, found in self.pool.map(worker, _chunks(states, self.workers * 2), timeout=limits.SUITE):
                    checked += count
                    breaks.extend(found)
            except concurrent.futures.TimeoutError:
                # A stuck worker would also hold up the pool's shutdown.
                for process in list(self.pool._processes.values()):
                    process.kill()
                self.fail(f"The builder-file states did not finish in {limits.SUITE} seconds.")
        self.assertGreaterEqual(checked, least, "WORLD shrank; a state that is not built is not checked")
        if breaks:
            self.fail(f"{len(breaks)} break(s) in {checked} states:\n\n" + "\n\n".join(breaks))

    def test_update_keeps_every_builder_file(self):
        states = list(itertools.product(UPDATE_TARGETS, ENTRIES, FOLDERS, RECORDS))
        self._run_all(_run_update_chunk, states, least=200)

    def test_adopt_keeps_every_builder_file(self):
        states = list(itertools.product(ADOPT_TARGETS, ENTRIES, FOLDERS))
        self._run_all(_run_adopt_chunk, states, least=100)


if __name__ == "__main__":
    unittest.main()
