"""Generate a project, adopt an existing one, and update either without touching builder edits.

`.apple-scaffold.json` records the template version, the selection, and a hash for each file
the factory wrote. A file whose hash still matches is the factory's to replace. Anything else
is the builder's. `product.json` is the builder's from the start: update reads it as the
selection and never writes over it.
"""

import difflib
import hashlib
import json
import os
import re
import shutil
import tempfile
from pathlib import Path

from design import APP_ICON
from errors import ScaffoldError
from generate import render
from validate import product

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ".apple-scaffold.json"
SPEC = render.SPEC
# ADOPT keeps these when the project already has them; the project owns them afterwards.
KEEP_IF_PRESENT = ("README.md", "Makefile", ".gitignore")
MERGED = "AGENTS.md"
MERGE_HEADING = "## App Workshop operating layer"
PROJECT_FILE = "App.xcodeproj/project.pbxproj"


def _digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _hashes(root):
    return {
        path.relative_to(root).as_posix(): _digest(path)
        for path in sorted(root.rglob("*"))
        if path.is_file() and path.name != MANIFEST
    }


def _blocked(project, relative):
    """True when a generated path is not a plain file reached through real folders.

    A link, a folder, or a file where a folder belongs is the builder's. A write there would
    follow the link or stop halfway, so update and adopt report the path and never write it.
    """
    current = project / relative
    try:
        if current.is_symlink() or current.is_dir() or current.resolve(strict=False) != current:
            return True
    except (OSError, RuntimeError):
        return True
    return any((project / parent).is_file() for parent in Path(relative).parents)


def _manifest(spec, starter, files, unmanaged=()):
    manifest = {
        "template_version": (ROOT / "TEMPLATE_VERSION").read_text(encoding="utf-8").strip(),
        "selection": spec,
        "starter": starter,
        "files": {relative: digest for relative, digest in files.items() if relative != SPEC},
    }
    if unmanaged:
        manifest["unmanaged"] = sorted(unmanaged)
    return manifest


def _replace(destination, fill):
    """Write a file through a temporary file beside it.

    A run that is cut short leaves the old file or the new one, never half of one. `fill`
    receives the temporary path and writes the new content there.
    """
    handle, name = tempfile.mkstemp(prefix=".scaffold-", dir=destination.parent)
    os.close(handle)
    temporary = Path(name)
    try:
        fill(temporary)
        temporary.replace(destination)
    except BaseException:
        temporary.unlink(missing_ok=True)
        raise


def _append_rules(project, relative, rules):
    """Put the generated rules after the builder's own, once. A file saved meanwhile is read again and merged afresh."""
    for _ in range(5):
        planned = _seen(project, relative)
        existing = (project / relative).read_text(encoding="utf-8")
        if MERGE_HEADING in existing:
            return

        def fill(temporary, text=existing + "\n\n" + MERGE_HEADING + "\n" + rules, planned=planned):
            _write_text(temporary, text)
            if _seen(project, relative) != planned:
                raise _Changed

        try:
            _replace(project / relative, fill)
            return
        except _Changed:
            continue
    raise ScaffoldError(f"{relative} kept changing while the rules were added to it. Nothing else was written. "
                        "Run adopt again when nothing is saving it.")


class _Changed(Exception):
    """A path no longer holds what the plan read there, so the run leaves it."""


def _seen(project, relative):
    """What a path holds now: the hash of a file, None for nothing, or "blocked"."""
    if _blocked(project, relative):
        return "blocked"
    current = project / relative
    return _digest(current) if current.exists() else None


def _copy(source, project, relative, planned):
    """Write one file, unless the path changed after the plan read `planned` there. False when it did.

    The last look comes right before the move. A save that lands between the two is still lost,
    because the system has no move that compares the old file first.
    """
    destination = project / relative

    def fill(temporary):
        shutil.copy2(source, temporary)
        if _seen(project, relative) != planned:
            raise _Changed

    if _seen(project, relative) != planned:
        return False
    destination.parent.mkdir(parents=True, exist_ok=True)
    try:
        _replace(destination, fill)
    except _Changed:
        return False
    return True


def _write_text(path, text):
    """Write `text` as UTF-8 with each "\n" left as "\n". Windows would write "\r\n" by default.

    `Path.write_text` takes `newline` only from Python 3.10, and Xcode's Python is 3.9.
    """
    with path.open("w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)


def _write_manifest(root, manifest):
    def fill(temporary):
        _write_text(temporary, json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
        temporary.chmod(0o644)

    _replace(root / MANIFEST, fill)


def _difference(project, fresh, relative):
    """The diff from the app's file to the factory's. Empty when the app has no such file."""
    if _seen(project, relative) in ("blocked", None):
        return ""
    return "".join(difflib.unified_diff(
        (project / relative).read_text(encoding="utf-8", errors="replace").splitlines(keepends=True),
        (fresh / relative).read_text(encoding="utf-8", errors="replace").splitlines(keepends=True),
        f"project/{relative}", f"factory/{relative}",
    ))


def _settled(project, manifest):
    """The recorded hashes, with the log of a run that was cut short folded in.

    Before a run writes any file, it logs the hash of each file it is about to write under
    `pending`. A file that matches the log is the factory's work, so it counts as recorded and
    the next run can replace it. `core/specs/FactoryUpdate.tla` checks this rule.
    """
    recorded = dict(manifest.get("files") or {})
    for relative, digest in (manifest.get("pending") or {}).items():
        current = project / relative
        if not _blocked(project, relative) and current.is_file() and _digest(current) == digest:
            recorded[relative] = digest
    return recorded


def generate(spec, output, starter, catalog):
    render.check_starter(spec, starter, catalog)
    output = output.resolve()
    if output.exists() and (not output.is_dir() or any(output.iterdir())):
        raise ScaffoldError(f"Cannot write to {output}. Set OUTPUT to an empty directory or a new path.")
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = Path(tempfile.mkdtemp(prefix=".apple-scaffold-", dir=output.parent))
    try:
        render.build(spec, starter, temporary, catalog)
        _write_manifest(temporary, _manifest(spec, starter, _hashes(temporary)))
        if output.exists():
            output.rmdir()
        temporary.replace(output)
    except Exception:
        shutil.rmtree(temporary)
        raise


def _project_spec(project, recorded, catalog):
    """The selection to build from: the project's own product.json when it has a readable one."""
    path = project / SPEC
    if _blocked(project, SPEC) or not path.is_file():
        return recorded
    try:
        return product.load(path, catalog)
    except ScaffoldError as exc:
        raise ScaffoldError(f"{SPEC}: {exc}") from exc


def _custom_icon(project, recorded):
    """An existing icon package belongs to the builder once its files differ from the manifest."""
    package = project / APP_ICON
    if not package.is_dir() or package.is_symlink() or package.resolve() != package:
        return False
    files = {path: digest for path, digest in recorded.items() if path.startswith(APP_ICON + "/")}
    for path in package.rglob("*"):
        if path.is_symlink():
            return True
        if path.is_dir():
            continue
        if not path.is_file() or files.pop(path.relative_to(project).as_posix(), None) != _digest(path):
            return True
    return bool(files)


def _floors(text):
    """The oldest system each deployment setting in a project file allows, as {setting: version}."""
    found = {}
    for setting, value in re.findall(r"\b([A-Z]+_DEPLOYMENT_TARGET) = \"?([0-9][0-9.]*)\"?;", text):
        found[setting] = min(found.get(setting, value), value, key=_version)
    return found


def _version(text):
    return tuple(int(part) for part in text.split(".") if part)


def _raised_floors(project, fresh):
    """Each floor the factory's project file sets above the app's own, as [(setting, app's, factory's)].

    An app's floor is the builder's choice. The plan names every raise so an update never makes it quietly.
    """
    current = project / PROJECT_FILE
    if _blocked(project, PROJECT_FILE) or not current.is_file() or not (fresh / PROJECT_FILE).is_file():
        return []
    own = _floors(current.read_text(encoding="utf-8", errors="replace"))
    factory = _floors((fresh / PROJECT_FILE).read_text(encoding="utf-8"))
    return [(setting, own[setting], value) for setting, value in sorted(factory.items())
            if setting in own and _version(value) > _version(own[setting])]


def _build_fresh(spec, starter, directory, catalog):
    fresh = Path(directory) / "fresh"
    render.build(spec, starter, fresh, catalog)
    return fresh, _hashes(fresh)


def update(project, apply, catalog):
    """Compare a generated project with the current factory output.

    The selection is the project's `product.json`. A project from before that file existed
    uses the selection in its manifest, migrated, and gets the file added.
    The manifest's own selection may name a module, identity, or platform the factory has since
    retired. With a valid `product.json` that is no error: the retired files are reported.
    A file the builder never edited (its hash still matches the manifest) is safe to replace.
    A run that is cut short can be run again: every write replaces a whole file, and the
    manifest logs what a run is about to write before it writes.
    A file the builder edited is a conflict: it is reported with a diff and never overwritten.
    That holds for a file that changes while the run is at work, up to the moment `_copy` names.
    A generated path that is a link, a folder, or under a link or a file is a conflict.
    It is never read or copied.
    An edited app icon is owned as a package, including any paths its replacement leaves out.
    A floor the factory raised above the app's own is named in the plan, whether or not the
    project file is the factory's to replace.
    Files the factory no longer produces are reported, never deleted.
    That includes every file of a starter the factory has since replaced, and every starter file
    of an app that selects a platform the starter has never been built for.
    """
    project = project.resolve()
    try:
        manifest = json.loads((project / MANIFEST).read_text(encoding="utf-8"))
        selection = manifest["selection"]
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise ScaffoldError(f"Cannot read {MANIFEST}: {exc}") from exc
    # The record says what the last run built. The factory may since have retired a module, an
    # identity, or a platform it names, so the record is never a reason to refuse an app that has
    # a valid product.json. It only shows whether the selection changed.
    try:
        recorded_spec, unbuildable = product.validate(selection, catalog), None
    except (ScaffoldError, ValueError, KeyError, TypeError) as exc:
        recorded_spec, unbuildable = None, exc
    spec = _project_spec(project, recorded_spec, catalog)
    if spec is None:
        raise ScaffoldError(f"Cannot read {MANIFEST}: {unbuildable}") from unbuildable
    starter = manifest.get("starter")
    # A starter seeds an app's code once. When the factory no longer has the starter an app was
    # made from, that code is the builder's: its files are reported as retired and left alone.
    retired_starter = starter if starter is not None and starter not in catalog.starters else None
    # The starter takes only the platforms a check has built it for. An app that selects another one
    # can still take an update: its code stays as it is, and the planning files update.
    current_starter = None if retired_starter else starter
    unbuilt = [] if current_starter is None else render.unbuilt_platforms(spec, current_starter, catalog)
    if not unbuilt:
        render.check_starter(spec, current_starter, catalog)
    recorded = _settled(project, manifest)
    unmanaged: set[str] = set(manifest.get("unmanaged") or ())
    if APP_ICON in unmanaged or _custom_icon(project, recorded):
        unmanaged.add(APP_ICON)
        recorded = {path: digest for path, digest in recorded.items() if not path.startswith(APP_ICON + "/")}
    plan = {"add": [], "update": [], "conflict": [], "retired": [], "diffs": [],
            "reselected": spec != recorded_spec, "retired_starter": retired_starter,
            "starter": starter, "unbuilt": unbuilt, "unbuildable": None if unbuildable is None else str(unbuildable)}
    with tempfile.TemporaryDirectory() as directory:
        fresh, fresh_hashes = _build_fresh(spec, current_starter, directory, catalog)
        plan["floors"] = _raised_floors(project, fresh)
        kept = set()
        if unbuilt:
            # The planning files are written as for an app with the starter, so they keep what they say
            # about its code. The starter's own files are the ones a build without it leaves out.
            plain = Path(directory) / "plain"
            render.build(spec, None, plain, catalog)
            kept = set(fresh_hashes) - set(_hashes(plain))
            fresh_hashes = {relative: digest for relative, digest in fresh_hashes.items() if relative not in kept}
        files = dict(recorded)
        for relative, digest in fresh_hashes.items():
            if relative in unmanaged or (APP_ICON in unmanaged and relative.startswith(APP_ICON + "/")):
                continue
            current = project / relative
            if _blocked(project, relative):
                plan["conflict"].append(relative)
                continue
            if not current.exists():
                plan["add"].append(relative)
            elif relative == SPEC or _digest(current) == digest:
                files[relative] = digest
            elif recorded.get(relative) == _digest(current):
                plan["update"].append(relative)
            else:
                plan["conflict"].append(relative)
                plan["diffs"].append(_difference(project, fresh, relative))
        plan["retired"] = sorted(set(recorded) - set(fresh_hashes) - kept)
        if apply:
            writes = plan["add"] + plan["update"]
            if writes:
                log = {relative: fresh_hashes[relative] for relative in writes}
                _write_manifest(project, {**manifest, "files": dict(sorted(files.items())), "pending": log, "unmanaged": sorted(unmanaged)})
            for relative in writes:
                kind = "add" if relative in plan["add"] else "update"
                if _copy(fresh / relative, project, relative, None if kind == "add" else recorded[relative]):
                    files[relative] = fresh_hashes[relative]
                else:
                    # The builder saved, made, or removed it while this run was at work. The record stays
                    # as it was, so the next run finds the same conflict.
                    plan[kind].remove(relative)
                    plan["conflict"].append(relative)
                    plan["diffs"].append(_difference(project, fresh, relative))
            _write_manifest(project, _manifest(spec, starter, dict(sorted(files.items())), unmanaged))
    return plan


def adopt(spec, project, catalog):
    """Add the planning and operating layer to an existing app without touching its code.

    Existing README.md, Makefile, .gitignore, and .github/ files are kept. An existing AGENTS.md
    gets the generated rules appended. An existing product.json is kept when it holds this same
    selection. Any other existing path is a conflict, and so is a path under a link or a file.
    On a conflict nothing is written. A run that is cut short leaves a manifest, and `update`
    writes the files that are still missing.
    """
    project = project.resolve()
    if not project.is_dir():
        raise ScaffoldError(f"Existing project directory not found: {project}")
    if (project / MANIFEST).exists():
        raise ScaffoldError(f"{MANIFEST} already exists; use update instead")
    with tempfile.TemporaryDirectory() as directory:
        fresh, fresh_hashes = _build_fresh(spec, None, directory, catalog)
        paths = sorted(fresh_hashes)
        present = [relative for relative in paths
                   if (project / relative).exists() or (project / relative).is_symlink()]
        kept = [relative for relative in present
                if relative in KEEP_IF_PRESENT or relative.startswith(".github/")]
        merged = [relative for relative in present if relative == MERGED and not _blocked(project, relative)]
        same_spec = [relative for relative in present if relative == SPEC and not _blocked(project, relative)
                     and _same_spec(project / relative, spec, catalog)]
        blocked = [relative for relative in paths if relative not in present and _blocked(project, relative)]
        conflicts = sorted((set(present) - set(kept) - set(merged) - set(same_spec)) | set(blocked))
        if conflicts:
            raise ScaffoldError("ADOPT conflict; nothing was written. Already present, or under a link or a file: "
                                + ", ".join(conflicts))
        written = [relative for relative in paths if relative not in present]
        # The order makes a cut-short run safe to repeat. The merge happens once however many
        # times it runs. The manifest then logs every file before any is written, so `update`
        # can finish the job.
        for relative in merged:
            _append_rules(project, relative, (fresh / relative).read_text(encoding="utf-8").split("\n", 1)[1])
        log = {relative: fresh_hashes[relative] for relative in written}
        _write_manifest(project, {**_manifest(spec, None, {}, kept + merged), "pending": log})
        appeared = [relative for relative in written if not _copy(fresh / relative, project, relative, None)]
        ours = {relative: digest for relative, digest in log.items() if relative not in appeared}
        _write_manifest(project, _manifest(spec, None, ours, kept + merged))
    if appeared:
        raise ScaffoldError("The app was adopted, and these appeared while it ran, so they were left as they are: "
                            + ", ".join(appeared) + ". Run update to see how each differs from the factory's.")
    return written, kept, merged


def _same_spec(path, spec, catalog):
    try:
        return product.load(path, catalog) == spec
    except ScaffoldError:
        return False
