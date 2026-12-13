"""Generate a project, adopt an existing one, and update either without touching builder edits.

`.apple-scaffold.json` records the template version, the selection, and a hash for each file
the factory wrote. A file whose hash still matches is the factory's to replace. Anything else
is the builder's. `product.json` is the builder's from the start: update reads it as the
selection and never writes over it.
"""

import difflib
import hashlib
import json
import shutil
import tempfile
from pathlib import Path

from errors import ScaffoldError
from generate import render
from validate import product

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ".apple-scaffold.json"
SPEC = render.SPEC
# ADOPT keeps these when the project already has them; the project owns them afterwards.
KEEP_IF_PRESENT = ("README.md", "Makefile", ".gitignore")
MERGED = "AGENTS.md"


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


def _write_manifest(root, manifest):
    (root / MANIFEST).write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def generate(spec, output, starter, catalog):
    render.check_starter(spec, starter, catalog)
    output = output.resolve()
    if output.exists() and (not output.is_dir() or any(output.iterdir())):
        raise ScaffoldError(f"Refusing to overwrite nonempty target: {output}")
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


def update(project, apply, catalog):
    """Compare a generated project with the current factory output.

    The selection is the project's `product.json`. A project from before that file existed
    uses the selection in its manifest, migrated, and gets the file added.
    A file the builder never edited (its hash still matches the manifest) is safe to replace.
    A file the builder edited is a conflict: it is reported with a diff and never overwritten.
    A generated path that is a link, a folder, or under a link or a file is a conflict.
    It is never read or copied.
    Files the factory no longer produces are reported, never deleted.
    That includes every file of a starter the factory has since replaced.
    """
    project = project.resolve()
    try:
        manifest = json.loads((project / MANIFEST).read_text(encoding="utf-8"))
        recorded_spec = product.validate(manifest["selection"], catalog)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise ScaffoldError(f"Cannot read {MANIFEST}: {exc}") from exc
    spec = _project_spec(project, recorded_spec, catalog)
    starter = manifest.get("starter")
    # A starter seeds an app's code once. When the factory no longer has the starter an app was
    # made from, that code is the builder's: its files are reported as retired and left alone.
    retired_starter = starter if starter is not None and starter not in catalog.starters else None
    current_starter = None if retired_starter else starter
    render.check_starter(spec, current_starter, catalog)
    recorded = manifest.get("files") or {}
    unmanaged = set(manifest.get("unmanaged") or ())
    plan = {"add": [], "update": [], "conflict": [], "retired": [], "diffs": [],
            "reselected": spec != recorded_spec, "retired_starter": retired_starter}
    with tempfile.TemporaryDirectory() as directory:
        fresh = Path(directory)
        render.build(spec, current_starter, fresh, catalog)
        fresh_hashes = _hashes(fresh)
        files = dict(recorded)
        for relative, digest in fresh_hashes.items():
            if relative in unmanaged:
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
                diff = difflib.unified_diff(
                    current.read_text(encoding="utf-8", errors="replace").splitlines(keepends=True),
                    (fresh / relative).read_text(encoding="utf-8", errors="replace").splitlines(keepends=True),
                    f"project/{relative}", f"factory/{relative}",
                )
                plan["diffs"].append("".join(diff))
        plan["retired"] = sorted(set(recorded) - set(fresh_hashes))
        if apply:
            for relative in plan["add"] + plan["update"]:
                destination = project / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(fresh / relative, destination)
                files[relative] = fresh_hashes[relative]
            _write_manifest(project, _manifest(spec, starter, dict(sorted(files.items())), unmanaged))
    return plan


def adopt(spec, project, catalog):
    """Add the planning and operating layer to an existing app without touching its code.

    Existing README.md, Makefile, .gitignore, and .github/ files are kept. An existing AGENTS.md
    gets the generated rules appended. An existing product.json is kept when it holds this same
    selection. Any other existing path is a conflict, and so is a path under a link or a file.
    On a conflict nothing is written.
    """
    project = project.resolve()
    if not project.is_dir():
        raise ScaffoldError(f"Existing project directory not found: {project}")
    if (project / MANIFEST).exists():
        raise ScaffoldError(f"{MANIFEST} already exists; use update instead")
    with tempfile.TemporaryDirectory() as directory:
        fresh = Path(directory)
        render.build(spec, None, fresh, catalog)
        paths = sorted(path.relative_to(fresh).as_posix() for path in fresh.rglob("*") if path.is_file())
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
        for relative in written:
            destination = project / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(fresh / relative, destination)
        for relative in merged:
            rules = (fresh / relative).read_text(encoding="utf-8").split("\n", 1)[1]
            with (project / relative).open("a", encoding="utf-8") as handle:
                handle.write("\n\n## App Workshop operating layer\n" + rules)
        files = {relative: _digest(project / relative) for relative in written}
        _write_manifest(project, _manifest(spec, None, files, kept + merged))
    return written, kept, merged


def _same_spec(path, spec, catalog):
    try:
        return product.load(path, catalog) == spec
    except ScaffoldError:
        return False
