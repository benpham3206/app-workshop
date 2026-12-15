#!/usr/bin/env python3
"""Verify required repository files, template token cleanliness, and the tracked secret scan."""

import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

REQUIRED_FILES = (
    "README.md",
    "GOAL.md",
    "STATUS.md",
    "ARCHITECTURE.md",
    "AGENTS.md",
    "SECURITY.md",
    "Makefile",
    "config/catalog.json",
    "config/schema/product.schema.json",
    "tooling/scaffold.py",
    "core/contracts/module.schema.json",
    "config/capabilities/capabilities.json",
    "config/capabilities/data-types.json",
    "scripts/verify-repo.sh",
    "scripts/security-check.sh",
)

EXCLUDED_DIRS = {
    ".git",
    "node_modules",
    ".venv",
    "venv",
    "vendor",
    "target",
    "dist",
    "build",
    ".next",
    ".turbo",
    ".cache",
    "__pycache__",
}

OPEN_BRACES = "{" + "{"
TOKENS = (
    (OPEN_BRACES + "PROJECT_NAME}}").encode("utf-8"),
    (OPEN_BRACES + "YEAR}}").encode("utf-8"),
)


def _project_files(root):
    probe = subprocess.run(
        ["git", "-C", str(root), "rev-parse", "--is-inside-work-tree"],
        capture_output=True,
        check=False,
    )
    if probe.returncode == 0:
        listed = subprocess.run(
            ["git", "-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
            capture_output=True,
            check=True,
        )
        return [entry.decode("utf-8", errors="surrogateescape") for entry in listed.stdout.split(b"\0") if entry]
    found = []
    for folder, dirs, files in os.walk(root):
        dirs[:] = [name for name in dirs if name not in EXCLUDED_DIRS]
        for name in files:
            found.append(Path(folder, name).relative_to(root).as_posix())
    return found


def token_files(root):
    """Every project file outside templates/ that still holds a template token."""
    found = []
    for relative in _project_files(root):
        path = Path(root) / relative
        # Git also lists a tracked file deleted from disk, and a submodule, which is a folder.
        if relative.startswith("templates/") or not path.is_file():
            continue
        data = path.read_bytes()
        if any(token in data for token in TOKENS):
            found.append(relative)
    return found


def verify(root=None):
    root = Path(root).resolve() if root else ROOT
    failed = False
    for relative in REQUIRED_FILES:
        if not (root / relative).is_file():
            print(f"missing required file: {relative}", file=sys.stderr)
            failed = True

    for relative in token_files(root):
        print(f"unreplaced template token found: {relative}", file=sys.stderr)
        failed = True

    scan = subprocess.run(
        [sys.executable, str(root / "tooling" / "readiness.py"), "--project", str(root), "--scan-secrets"],
        cwd=root,
        check=False,
    ).returncode

    if failed or (scan != 0 and scan != 3):
        print("repository contract: FAIL", file=sys.stderr)
        return 1
    if scan == 3:
        print("repository contract: NOT RUN. The secret scan could not run.", file=sys.stderr)
        return 1
    print("repository contract: PASS")
    return 0


def main(argv=None):
    root = Path(argv[0]) if argv else ROOT
    return verify(root)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
