"""Histories of one app, run through the real `update` and `adopt`, with every check after each step.

`core/specs/FactoryUpdate.tla` states the rules on a model of two files. This file states them on
a real project folder, under the model's names, and adds the promise in
`.claude/skills/verify-builder-files/SKILL.md`. A history is data with no Python in it: a start
and a list of steps. `core/specs/traces/README.md` gives the saved format.

`test_update_histories.py` runs a fixed set of seeds in `make verify`. Run this file, or
`make histories`, for more seeds and to write the saved histories again.
"""

import argparse
import collections
import contextlib
import hashlib
import io
import json
import os
import random
import shutil
import sys
import tempfile
import types
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import scaffold  # noqa: E402
from validate import product as selection  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
MANIFEST, SPEC, MERGED = scaffold.MANIFEST, scaffold.SPEC, scaffold.MERGED
TRACES = ROOT / "core" / "specs" / "traces"
FAILURES = ROOT / "dist" / "update-histories"  # where a failing history is saved; Git ignores dist/
SEARCH = range(1, 301)  # the seeds that are searched for the history of each planted fault

# The model's checks, under the names FactoryUpdate.cfg runs.
MODEL_CHECKS = {
    "KeepsBuilderFiles": "A run never changes a file the builder owns, and never removes a file.",
    "FactoryFilesAreKnown": "The manifest records or logs every file the factory wrote, even after a cut.",
    "CleanIsCurrent": "After a full run, every file the builder does not own holds the factory's output.",
    "CleanIsRecorded": "After a full run, the manifest records every file that matches the factory.",
    "SecondRunIsEmpty": "A second run straight after a full run has nothing to add or update.",
    "ManifestReadable": "Between runs the manifest can be read.",
    "RunsEnd": "A run that is not cut returns.",
}
# The promises in the skill file that the model does not state.
SKILL_CHECKS = {
    "DryRunChangesNothing": "update without --apply changes no file.",
    "CreatesOnlyGeneratedPaths": "A run creates a file only where the factory produces one, and nothing outside the app.",
    "RefusalWritesNothing": "A run that has to refuse, such as adopt on a conflict, refuses and changes nothing.",
}
CHECKS = {**MODEL_CHECKS, **SKILL_CHECKS}

# One fault in tooling/generate/manifest.py for each check: the check it breaks, what goes wrong,
# the code as it is, and the code with the fault.
FAULTS = {
    "builder-edit-overwritten": (
        "KeepsBuilderFiles", "the record is read from the app's files as they are, so an edit looks like the factory's own",
        'recorded = dict(manifest.get("files") or {})',
        'recorded = {name: _digest(project / name) for name in manifest.get("files") or {} if (project / name).is_file()}'),
    "manifest-written-in-place": (
        "ManifestReadable", "the manifest is written in place, so a cut can leave half of it",
        "    _replace(root / MANIFEST, fill)\n", "    fill(root / MANIFEST)\n"),
    "record-drops-a-file": (
        "FactoryFilesAreKnown", "the record of a full update leaves out one file the factory owns",
        "dict(sorted(files.items())), unmanaged))", "dict(sorted(files.items())[1:]), unmanaged))"),
    "cut-run-log-ignored": (
        "CleanIsCurrent", "the next run ignores the log of a run that was cut short",
        "recorded = _settled(project, manifest)", 'recorded = dict(manifest.get("files") or {})'),
    "matching-file-not-recorded": (
        "CleanIsRecorded", "a file that already matches the factory keeps its old record",
        "                files[relative] = digest\n", "                pass\n"),
    "last-write-skipped": (
        "SecondRunIsEmpty", "a run leaves out the last file it has to write",
        "for relative in writes:", "for relative in writes[:-1]:"),
    "logged-file-assumed-present": (
        "RunsEnd", "a run reads a logged file that the cut run never wrote",
        "current.is_file() and _digest(current) == digest", "_digest(current) == digest"),
    "dry-run-writes": (
        "DryRunChangesNothing", "a dry run writes when a file is missing",
        "        if apply:\n", '        if apply or plan["add"]:\n'),
    "backup-left-behind": (
        "CreatesOnlyGeneratedPaths", "a write keeps a copy of the file it replaces",
        "    destination = project / relative\n\n    def fill(temporary):\n",
        "    destination = project / relative\n    if destination.is_file():\n"
        '        shutil.copy2(destination, destination.with_name(destination.name + ".orig"))\n\n'
        "    def fill(temporary):\n"),
    "adopt-writes-before-refusing": (
        "RefusalWritesNothing", "adopt writes a manifest before it looks for conflicts",
        "        if conflicts:\n",
        "        _write_manifest(project, _manifest(spec, None, {}))\n        if conflicts:\n"),
}


def planted(name):
    """A copy of manifest.py with one fault, loaded from memory. The checkout is never written."""
    path = ROOT / "tooling" / "generate" / "manifest.py"
    source = path.read_text(encoding="utf-8")
    _, _, old, new = FAULTS[name]
    if source.count(old) != 1:
        raise AssertionError(f"The planted fault {name} no longer applies: {old!r} occurs {source.count(old)} times "
                             "in manifest.py. Write the fault again for the new code.")
    module = types.ModuleType("planted_manifest")
    module.__file__ = str(path)
    exec(compile(source.replace(old, new), f"<manifest.py with {name}>", "exec"), module.__dict__)
    return module


def digest(data):
    return hashlib.sha256(data).hexdigest()


def factory_text(path, version):
    return f"{path} at factory version {version}\n".encode()


def spec_text(spec):
    return (json.dumps(spec, indent=2, ensure_ascii=False) + "\n").encode()


def snapshot(project):
    """Every file under `project`: {relative path: bytes}."""
    found, start = {}, len(str(project)) + 1
    for folder, _, names in os.walk(project):
        for name in names:
            path = os.path.join(folder, name)
            with open(path, "rb") as handle:
                found[path[start:].replace(os.sep, "/")] = handle.read()
    return found


def products():
    """The selections a builder moves between. Each change adds, changes, or retires factory files."""
    base = json.loads(EXAMPLE.read_text(encoding="utf-8"))
    return [
        base,
        {**base, "modules": [*base["modules"], "badges", "notifications"]},
        {**base, "modules": []},
        {**base, "identity": "calm-precise", "product": {**base["product"], "one_line": "One task at a time."}},
    ]


class Factory:
    """The real factory's output for each selection, built once. A history changes it one file at a time."""

    def __init__(self, folder):
        self.folder = Path(folder).resolve()
        self.catalog = scaffold.catalog()
        self._build = scaffold.render.build
        self._built = {}

    def output(self, spec):
        key = json.dumps(spec, sort_keys=True)
        if key not in self._built:
            where = Path(tempfile.mkdtemp(dir=self.folder))
            self._build(selection.validate(spec, self.catalog), None, where, self.catalog)
            self._built[key] = snapshot(where)
            shutil.rmtree(where)
        return self._built[key]


class Cut(BaseException):
    """Stands for a crash, a full disk, or Control-C."""


@contextlib.contextmanager
def watched_writes(project, cut):
    """Watch each file a run opens for writing in the app, and stop the run at write `cut["write"]`.

    "before" stops as that write starts. "during" leaves the file holding bytes that are neither
    its old content nor its new content, which is what a write in place can leave. A write through
    a temporary file counts once, so these include the cut points `test_recovery.py` uses.
    """
    real, seen = io.open, []

    def opener(file, mode="r", *args, **kwargs):
        if set(mode) & set("wax+") and not isinstance(file, int) and os.fspath(file).startswith(f"{project}{os.sep}"):
            seen.append(Path(file))
            if cut and len(seen) == cut["write"]:
                if cut["moment"] == "during":
                    with real(file, "wb") as handle:
                        handle.write(b"{ half")
                raise Cut
        return real(file, mode, *args, **kwargs)

    with mock.patch("builtins.open", opener), mock.patch("io.open", opener):
        yield seen


class World:
    """One app, the factory's current output, and who last wrote each path.

    `apply` takes one step and returns the checks that no longer hold, as (name, detail) pairs.
    `counts` collects how often each check was evaluated and where each cut landed.
    """

    def __init__(self, factory, start, folder, module=None, counts=None):
        self.factory, self.start, self.module = factory, start, module or scaffold.manifest
        self.counts = counts if counts is not None else collections.Counter()
        self.folder, self.project = folder, folder / "app"
        self.changes = {}   # factory path -> version, or None once the factory stops producing it
        self.owner = {}     # path -> "builder" or "factory": who last wrote it
        self.unmanaged = set()  # the files adopt kept or merged, the project's from then on
        self.clean = False  # a full run ended and nothing has happened since
        self.had_manifest = False
        self.plan = None
        if start["app"] == "generated":
            with self.building():
                self.module.generate(selection.validate(start["product"], factory.catalog), self.project, None, factory.catalog)
            self.owner = {path: "factory" for path in snapshot(self.project) if path != MANIFEST}
            self.owner[SPEC] = "builder"
            self.clean = self.had_manifest = True
        else:
            self.project.mkdir()
            for path, text in start["files"].items():
                self.write(path, text.encode())
        self.disk = snapshot(self.project)  # the folder as the last step left it

    def spec(self):
        path = self.project / SPEC
        return json.loads(path.read_text(encoding="utf-8")) if path.is_file() else self.start["product"]

    def fresh(self, spec=None):
        """What the factory produces now: {path: bytes}."""
        files = dict(self.factory.output(spec or self.spec()))
        for path, version in self.changes.items():
            if version is None:
                files.pop(path, None)
            else:
                files[path] = factory_text(path, version)
        return files

    def building(self):
        def build(spec, starter, temporary, catalog):
            for path, data in self.fresh(spec).items():
                target = temporary / path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)

        return mock.patch.object(scaffold.render, "build", build)

    def write(self, path, data):
        target = self.project / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        self.owner[path], self.clean = "builder", False

    def manifest(self, disk):
        """The manifest as the next run would read it, or None when it cannot."""
        try:
            manifest = json.loads(disk[MANIFEST])
            if isinstance(manifest["selection"], dict) and isinstance(manifest["files"], dict):
                return manifest
        except (KeyError, TypeError, ValueError):
            pass
        return None

    def apply(self, step):
        kind, found = step["step"], []
        if kind in ("builder_edits", "builder_adds"):
            self.write(step["path"], step["text"].encode())
        elif kind == "builder_takes_factory_text":
            data = self.fresh().get(step["path"])
            if data is not None:
                self.write(step["path"], data)
        elif kind == "builder_deletes":
            assert step["path"] != SPEC, "a history keeps product.json; test_builder_files.py covers its removal"
            (self.project / step["path"]).unlink(missing_ok=True)
            self.owner[step["path"]], self.clean = "builder", False
        elif kind == "builder_edits_product":
            self.write(SPEC, spec_text(step["product"]))
        elif kind == "factory_changes":
            self.changes[step["path"]], self.clean = step["version"], False
        elif kind in ("update", "adopt"):
            found = self.run(step)
        else:
            raise ValueError(f"Unknown step: {kind}")
        self.disk = snapshot(self.project)
        self.hand_back(self.disk)
        return found + self.state(step)

    def keeps(self, disk):
        """The files an adopt leaves to the project: the ones it keeps, and the AGENTS.md it appends to."""
        return {path for path in self.fresh(self.start["product"]) if path in disk
                and (path in (*scaffold.manifest.KEEP_IF_PRESENT, MERGED) or path.startswith(".github/"))}

    def conflicts(self, disk):
        """The paths that must stop an adopt: ARCHITECTURE.md invariant 1."""
        spec, keeps = self.start["product"], self.keeps(disk)
        return sorted(path for path in self.fresh(spec) if path in disk and path not in keeps
                      and not (path == SPEC and json.loads(disk[path]) == spec))

    def run(self, step):
        """Run one command and check what it did to the folder. Leaves a returned plan in self.plan."""
        adopting = step["step"] == "adopt"
        apply = adopting or step["apply"]
        before = snapshot(self.project)
        if adopting:
            refusal = "a manifest exists" if MANIFEST in before else (self.conflicts(before) or None)
            produced = set(self.fresh(self.start["product"]))
            if not refusal:
                self.unmanaged = self.keeps(before)
        else:
            refusal = None if MANIFEST in before else "there is no manifest"
            produced = set(self.fresh())
        outcome, destinations, found, self.plan, seen = None, [], [], None, []
        replace = self.module._replace

        def labelled(destination, fill):
            destinations.append(destination)
            replace(destination, fill)

        try:
            with self.building(), mock.patch.object(self.module, "_replace", labelled), \
                    watched_writes(self.project, step.get("cut")) as seen:
                if adopting:
                    spec = selection.validate(self.start["product"], self.factory.catalog)
                    self.module.adopt(spec, self.project, self.factory.catalog)
                else:
                    self.plan = self.module.update(self.project, apply, self.factory.catalog)
        except Cut:
            outcome = "cut"
            self.count_cut(step["cut"], seen, destinations)
        except Exception as error:  # noqa: BLE001  any error is an answer, and RunsEnd below judges it
            outcome = error
        after = snapshot(self.project)

        def check(name, broken, detail):
            self.counts[name] += 1
            if broken:
                found.append((name, detail))

        if refusal:
            check("RefusalWritesNothing", not isinstance(outcome, scaffold.ScaffoldError) or after != before,
                  f"the run had to refuse ({refusal}); it {'refused and wrote' if after != before else 'did not refuse'}: "
                  f"{sorted(p for p in set(before) | set(after) if before.get(p) != after.get(p))[:4] or outcome!r}")
        elif outcome != "cut":
            check("RunsEnd", outcome is not None, f"raised {type(outcome).__name__}: {outcome}")
        if not apply:
            check("DryRunChangesNothing", after != before,
                  f"changed {sorted(p for p in set(before) | set(after) if before.get(p) != after.get(p))[:4]}")
        merged = {MERGED} if adopting and after.get(MERGED, b"").startswith(before.get(MERGED, b"\0")) else set()
        removed = sorted(set(before) - set(after))
        changed = sorted(path for path, data in before.items() if path in after and after[path] != data
                         and self.owner.get(path) == "builder" and path not in merged)
        check("KeepsBuilderFiles", removed or changed, f"removed {removed[:4]}, changed the builder's {changed[:4]}")
        stray = sorted(set(after) - set(before) - produced - {MANIFEST})
        outside = sorted(name for name in os.listdir(self.folder) if name != "app")
        check("CreatesOnlyGeneratedPaths", stray or outside, f"created {stray[:4]} in the app and {outside[:4]} beside it")

        for path, data in after.items():
            if before.get(path) != data and path != MANIFEST and path not in merged:
                self.owner[path] = "factory"
        if outcome == "cut" or (outcome is not None and not refusal):
            self.clean = False
        elif outcome is None and apply:
            self.clean = True
        self.had_manifest = self.had_manifest or MANIFEST in after
        return found

    def hand_back(self, disk):
        """Give a builder's file back to the factory when it holds exactly what the factory produces
        now and the manifest names that hash, which is when the module may replace it. The bytes must
        be the factory's, so a record that wrongly names a builder's text hands nothing back."""
        manifest = self.manifest(disk)
        if not manifest:
            return
        for path, data in self.fresh().items():
            records = (manifest["files"].get(path), (manifest.get("pending") or {}).get(path))
            if (path != SPEC and path not in self.unmanaged and self.owner.get(path) == "builder"
                    and disk.get(path) == data and digest(data) in records):
                self.owner[path] = "factory"

    def count_cut(self, cut, seen, destinations):
        path = seen[-1]
        if path.name.startswith(".scaffold-"):
            path = destinations[-1]
        relative = path.relative_to(self.project).as_posix()
        if relative == MANIFEST:
            earlier = [item for item in destinations[:-1] if item.name not in (MANIFEST, MERGED)]
            place = "the final manifest" if earlier else "the log"
        elif cut["write"] == 1 and relative == MERGED and len(destinations) == 1:
            place = "the merge"
        else:
            place = "a file"
        self.counts[f"cut {cut['moment']} {place}"] += 1

    def state(self, step=None):
        """The checks on the folder as it is now. They run after every step."""
        found = []

        def check(name, broken, detail):
            self.counts[name] += 1
            if broken:
                found.append((name, detail))

        disk = self.disk
        manifest = self.manifest(disk)
        if self.had_manifest:
            check("ManifestReadable", manifest is None,
                  f"{MANIFEST} is {'gone' if MANIFEST not in disk else 'not readable: ' + repr(disk[MANIFEST][:40])}")
            if manifest is None:
                return found
        files = manifest["files"] if manifest else {}
        pending = (manifest.get("pending") or {}) if manifest else {}
        unknown = sorted(path for path, data in disk.items() if self.owner.get(path) == "factory" and path != SPEC
                         and digest(data) not in (files.get(path), pending.get(path)))
        check("FactoryFilesAreKnown", unknown, f"the manifest does not know the factory's {unknown[:4]}")
        if not (self.clean and manifest):
            return found
        fresh = {path: data for path, data in self.fresh().items() if path != SPEC and path not in self.unmanaged}
        stale = sorted(path for path, data in fresh.items() if self.owner.get(path) != "builder" and disk.get(path) != data)
        check("CleanIsCurrent", stale, f"not the factory's output: {stale[:4]}")
        unrecorded = sorted(path for path, data in fresh.items() if disk.get(path) == data and files.get(path) != digest(data))
        check("CleanIsRecorded", unrecorded, f"match the factory but the record does not say so: {unrecorded[:4]}")
        # A dry run that was the step itself is the second run. Otherwise run one now.
        if not (step and step["step"] == "update" and not step["apply"]):
            found += self.run({"step": "update", "apply": False})
        if self.plan is not None:
            left = self.plan["add"] + self.plan["update"]
            check("SecondRunIsEmpty", left, f"the second run would still write {left[:4]}")
        return found


def replay(factory, history, module=None, counts=None):
    """Run a saved history. Returns (steps taken, [(check, detail)]) where it first breaks, or None."""
    folder = Path(tempfile.mkdtemp(dir=factory.folder))
    try:
        world = World(factory, history["start"], folder, module, counts)
        found = world.state()
        for number, step in enumerate(history["steps"], 1):
            if found:
                return number - 1, found
            found = world.apply(step)
        return (len(history["steps"]), found) if found else None
    finally:
        shutil.rmtree(folder)


def replay_failure(factory, history, module=None):
    """What `replay` returns for a history that breaks a check. A history that breaks none has no failure to return."""
    result = replay(factory, history, module)
    if result is None:
        raise ValueError("This history breaks no check, so there is no failure to read from it.")
    return result


def pick(rng, items):
    # Only random() is used: Python keeps its sequence for a seed across versions, and does not
    # promise that for choice() or randrange().
    # https://docs.python.org/3/library/random.html#notes-on-reproducibility, read 2026-12-14.
    return items[int(rng.random() * len(items))]


def weighted(rng, weights):
    if not weights:
        raise ValueError("weighted needs at least one name to choose from")
    mark = rng.random() * sum(weights.values())
    for name, weight in weights.items():
        mark -= weight
        if mark < 0:
            return name
    return next(reversed(weights))


FACTORY_PATHS = ("AGENTS.md", "README.md", "Makefile", ".gitignore", ".github/workflows/ci.yml",
                 "docs/product/BRIEF.md", "docs/quality/gates.json", "resources/plan.json", "modules/widgets/CONTRACT.md")
LATER = "docs/LATER.md"  # a file a later factory adds; a builder may have put their own there first


def start_of(rng):
    spec = products()[0]
    if rng.random() < 0.7:
        return {"app": "generated", "product": spec}
    files = {"Sources/main.swift": "print(1)\n"}
    for path in ("README.md", "AGENTS.md", "Makefile", ".gitignore", ".github/workflows/ci.yml"):
        if rng.random() < (0.6 if path == MERGED else 0.4):
            files[path] = f"the builder's own {path}\n"
    if rng.random() < 0.2:
        files["docs/product/BRIEF.md"] = "the builder's own brief\n"
    return {"app": "existing", "product": spec, "files": files}


def choose(world, rng, focus, number):
    """The next step, chosen from what is in the folder now."""
    disk = world.disk
    adopted = MANIFEST in disk
    present = [path for path in focus if path in disk]
    absent = [path for path in focus if path not in disk]
    text = f"the builder's text {number}\n"
    kind = weighted(rng, {
        "builder_edits": 3 if present else 0, "builder_takes_factory_text": 1, "builder_deletes": 1.5 if present else 0,
        "builder_adds": 1, "builder_edits_product": 1.5, "factory_changes": 5,
        "dry": 1, "apply": 3 if adopted else 0.3, "cut": 4 if adopted else 0.3,
        "adopt": 0.3 if adopted else 5, "adopt_cut": 0 if adopted else 5,
    })
    if kind == "builder_edits":
        return {"step": kind, "path": pick(rng, present), "text": text}
    if kind == "builder_takes_factory_text":
        return {"step": kind, "path": pick(rng, focus)}
    if kind == "builder_deletes":
        return {"step": kind, "path": pick(rng, present)}
    if kind == "builder_adds":
        return {"step": kind, "path": pick(rng, ["notes/mine.md", *absent]), "text": text}
    if kind == "builder_edits_product":
        return {"step": kind, "product": pick(rng, products())}
    if kind == "factory_changes":
        return {"step": kind, "path": pick(rng, focus), "version": None if rng.random() < 0.2 else number + 1}
    if kind in ("dry", "apply"):
        return {"step": "update", "apply": kind == "apply"}
    if kind == "adopt":
        return {"step": "adopt"}
    # Guess how many writes the run would make, to spread the cuts over all of them. A guess past the
    # end is still a legal step: the run is then not cut.
    if kind == "cut":
        writes = sum(1 for path, data in world.fresh().items() if disk.get(path) != data and world.owner.get(path) != "builder")
        total, step = writes + 2 if writes else 1, {"step": "update", "apply": True}
    else:
        merge = 1 if MERGED in disk and b"## App Workshop operating layer" not in disk[MERGED] else 0
        total = merge + 2 + sum(1 for path in world.fresh(world.start["product"]) if path not in disk)
        step = {"step": "adopt"}
    # Weigh the ends, where the log and the last manifest are written. 0 stands for any write.
    write = weighted(rng, {1: 2.5, 2: 2, total: 2.5, 0: 3}) or 1 + int(rng.random() * total)
    return {**step, "cut": {"write": write, "moment": pick(rng, ["before", "during"])}}


def generate_history(factory, seed, module=None, counts=None):
    """One history from a seed, run as it is chosen. Returns (history, None or (steps taken, broken))."""
    rng = random.Random(seed)
    folder = Path(tempfile.mkdtemp(dir=factory.folder))
    try:
        history = {"format": "factory-update-history", "version": 1, "seed": seed, "start": start_of(rng), "steps": []}
        world = World(factory, history["start"], folder, module, counts)
        base = sorted(path for path in factory.output(history["start"]["product"]) if path != SPEC)
        focus = sorted({pick(rng, FACTORY_PATHS), pick(rng, FACTORY_PATHS), pick(rng, base), LATER})
        found = world.state()
        for number in range(1, 5 + int(rng.random() * 11)):
            if found:
                break
            step = choose(world, rng, focus, number)
            history["steps"].append(step)
            found = world.apply(step)
        return history, (len(history["steps"]), found) if found else None
    finally:
        shutil.rmtree(folder)


def simpler(history):
    """Smaller histories than this one, the biggest saving first."""
    steps = history["steps"]
    size = len(steps) // 2
    while size:
        for index in range(0, len(steps) - size + 1):
            yield {**history, "steps": steps[:index] + steps[index + size:]}
        size //= 2
    if history["start"]["app"] == "existing":
        yield {**history, "start": {"app": "generated", "product": history["start"]["product"]}}
        for path in history["start"]["files"]:
            files = {name: text for name, text in history["start"]["files"].items() if name != path}
            yield {**history, "start": {**history["start"], "files": files}}
    for index, step in enumerate(steps):
        if "cut" not in step:
            continue
        write = step["cut"]["write"]
        uncut = {key: value for key, value in step.items() if key != "cut"}
        earlier = [{**step, "cut": {**step["cut"], "write": number}} for number in sorted({1, 2, 3, write // 2, write - 1})
                   if 0 < number < write]
        for other in [uncut, *earlier]:
            yield {**history, "steps": steps[:index] + [other] + steps[index + 1:]}


def shrink(factory, history, check, module=None):
    """The shortest history found that still breaks `check`: take out steps, then simplify what is left,
    until no single change in `simpler` keeps it failing."""
    def breaks(candidate):
        result = replay(factory, candidate, module)
        return result is not None and check in [name for name, _ in result[1]]

    best = dict(history)
    taken, _ = replay_failure(factory, best, module)
    best["steps"] = best["steps"][:taken]
    while True:
        smaller = next((candidate for candidate in simpler(best) if breaks(candidate)), None)
        if smaller is None:
            return best
        best = smaller


def describe(step):
    kind = step["step"]
    if kind in ("update", "adopt"):
        command = "adopt" if kind == "adopt" else "update --apply" if step["apply"] else "update (dry run)"
        cut = step.get("cut")
        return f"{command}, cut {cut['moment']} write {cut['write']}" if cut else command
    if kind == "factory_changes":
        now = "stops producing" if step["version"] is None else f"produces version {step['version']} of"
        return f"the factory {now} {step['path']}"
    if kind == "builder_edits_product":
        product = step["product"]
        return f"the builder edits product.json: identity {product['identity']}, modules {product['modules']}"
    verb = {"builder_edits": "edits", "builder_adds": "adds", "builder_deletes": "deletes",
            "builder_takes_factory_text": "takes the factory's text for"}[kind]
    return f"the builder {verb} {step['path']}"


def printed(history, broken):
    start = history["start"]
    source = f"seed {history['seed']}" if "seed" in history else "a fixed history"
    lines = [f"{source}: a generated app" if start["app"] == "generated"
             else f"{source}: an existing app holding {sorted(start['files'])}"]
    lines += [f"  {number}. {describe(step)}" for number, step in enumerate(history["steps"], 1)]
    lines += [f"  broke {name}: {detail}" for name, detail in broken]
    return "\n".join(lines)


def shortest(factory, failures, module=None):
    """Reduce each (history, check) and return the smallest as (history, check, steps it had before)."""
    def size(item):
        history = item[0]
        return (len(history["steps"]), len(history["start"].get("files", ())),
                sum("cut" in step for step in history["steps"]))

    return min(((shrink(factory, history, check, module), check, len(history["steps"]))
                for history, check in failures), key=size)


def search(factory, name, seeds, tries=3):
    """Reduce the first `tries` histories that break the fault's check and keep the shortest.
    Returns (history, the steps it had before, what it breaks), or None when no seed breaks it."""
    check, module, failures = FAULTS[name][0], planted(name), []
    for seed in seeds:
        history, result = generate_history(factory, seed, module)
        if result and check in dict(result[1]):
            failures.append((history, check))
            if len(failures) == tries:
                break
    if not failures:
        return None
    short, _, before = shortest(factory, failures, module)
    return short, before, replay_failure(factory, short, module)[1]


def save(path, history):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(history, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def report(factory, failures, module=None):
    """The shortest history found among the first three failures: saved, and printed step by step."""
    short, check, before = shortest(factory, failures[:3], module)
    saved = FAILURES / f"{check}-seed-{short.get('seed', 'fixed')}.json"
    save(saved, {**short, "check": check})
    return (f"Histories that broke a check: {len(failures)}. The shortest found has {len(short['steps'])} steps, "
            f"reduced from {before}.\n{printed(short, replay_failure(factory, short, module)[1])}\nSaved to {saved}")


def summary(seeds, steps, counts):
    return (f"update histories: seeds {seeds[0]} to {seeds[-1]}, {len(seeds)} histories, {steps} steps\n"
            "  times each check was evaluated: " + ", ".join(f"{name} {counts[name]}" for name in CHECKS) + "\n"
            "  runs cut short: " + ", ".join(f"{key[4:]} {counts[key]}" for key in sorted(counts) if key.startswith("cut ")))


def main(argv=None):
    parser = argparse.ArgumentParser(description="Run more update histories than make verify does, "
                                                 "then write the saved history of each planted fault again.")
    parser.add_argument("--seeds", type=int, default=500, help="run seeds 1 to this number (default 500)")
    seeds = range(1, parser.parse_args(argv).seeds + 1)
    if not seeds:
        parser.error("--seeds needs a number above 0")
    with tempfile.TemporaryDirectory() as folder:
        factory = Factory(folder)
        counts, failures, steps = collections.Counter(), [], 0
        for seed in seeds:
            history, result = generate_history(factory, seed, counts=counts)
            steps += len(history["steps"])
            if result:
                failures.append((history, result[1][0][0]))
        print(summary(seeds, steps, counts), flush=True)
        if failures:
            print(report(factory, failures))
            return 1
        missed = []
        for name, (check, what, _, _) in FAULTS.items():
            found = search(factory, name, SEARCH)
            if not found:
                missed.append(name)
                continue
            history, before, broken = found
            save(TRACES / f"{name}.json", {
                "format": history["format"], "version": history["version"], "seed": history["seed"],
                "fault": name, "check": check, "start": history["start"], "steps": history["steps"]})
            print(f"\n{name}: {what}. Reduced from {before} steps to {len(history['steps'])}.\n"
                  f"{printed(history, broken)}", flush=True)
    if missed:
        print(f"\nNo seed from {SEARCH[0]} to {SEARCH[-1]} breaks the check of: {', '.join(missed)}")
    return 1 if missed else 0


if __name__ == "__main__":
    raise SystemExit(main())
