"""Check the style decisions owned by the factory theme, in factory Swift only."""

import re
from pathlib import Path

STARTER = Path(__file__).resolve().parents[1] / "templates/starters/apple"
RULES = (
    ("loading", re.compile(r"\bProgressView\s*\(\s*\)"), "ThemeLoading"),
    ("button", re.compile(r"\.buttonStyle\s*\("), "Theme's button modifiers"),
    ("type", re.compile(r"\.font\s*\("), "Theme.themeFont"),
    ("shape", re.compile(r"\bcornerRadius:\s*\d|\.cornerRadius\s*\(\s*\d|\bCapsule\s*\("), "Theme.shape"),
    ("spacing", re.compile(r"\bspacing:\s*[1-9]\d*|\.padding\(\s*(?:\.[a-z]+,\s*)?[1-9]\d*"), "Theme.gap"),
    ("motion", re.compile(r"(?:\.animation|withAnimation)\s*\([^,\n]*\.(?:ease|snappy|spring|linear|default)"), "Theme.animation"),
    ("material", re.compile(r"\.(?:ultraThin|thin|regular|thick|ultraThick)Material\b"), "Theme's material entries"),
)


def problems(root):
    """Name the theme entry at each source location that bypasses it."""
    for folder in ("App", "Shared", "Watch", "Widgets"):
        for path in sorted((root / folder).rglob("*.swift")):
            # Mask geometry prevents shader pixels behind text and is independent of product shape.
            if path.relative_to(root).as_posix() in (
                "Shared/Theme.swift", "Shared/Typography.swift", "Shared/Materials/MaterialBackground.swift"
            ):
                continue
            for index, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                code = line.split("//", 1)[0]
                for kind, pattern, entry in RULES:
                    if folder == "Widgets" and kind != "loading":
                        continue
                    if pattern.search(code) and not re.search(rf"// allow theme-{kind}: \S", line):
                        yield f"{path.relative_to(root)}:{index}: use {entry} for this starter style"


if __name__ == "__main__":
    failures = list(problems(STARTER))
    for failure in failures:
        print(failure)
    if not failures:
        print("Starter theme placement passed")
    raise SystemExit(bool(failures))
