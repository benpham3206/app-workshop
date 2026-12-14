#!/usr/bin/env python3
"""Check a generated app against its plan, and report its explicit gates.

The factory writes three data files this check reads: `product.json` (the selection),
`resources/plan.json` (what the selection needs), and `resources/rules.json` (code patterns
and the project setting each one needs, Apple's guidance as patterns, and the APIs the Xcode
SDK deprecates without a warning). This file holds no list of its own. `tools/design.py`
measures the product's colors.
"""

from __future__ import annotations

import argparse
import fnmatch
import hashlib
import json
import os
import plistlib
import re
import stat
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import unquote


GATES = "docs/quality/gates.json"
SPEC = "product.json"
PLAN = "resources/plan.json"
RULES = "resources/rules.json"
PLACEHOLDERS = "resources/placeholders.json"
EXAMPLE_DOMAIN = re.compile(r"^(?:https?://(?:www\.)?example\.(?:com|org|net)(?:/|$)|com\.example\.)")
STATUSES = ("open", "done")
REQUIRED = (
    "AGENTS.md", "PRINCIPLES.md", "README.md", "Makefile",
    "docs/BEGINNER-GUIDE.md", "docs/product/BRIEF.md", "docs/ux/FLOWS.md",
    "docs/design/IDENTITY.md", "docs/design/NATIVE-REVIEW.md",
    "docs/design/APP-ICON.md", "docs/compatibility/REVIEW.md", "docs/quality/TEST-MATRIX.md",
    "docs/ux/patterns/ONBOARDING.md", "docs/ux/patterns/PERMISSIONS.md",
    "docs/ux/patterns/SETTINGS-AND-HELP.md",
    "docs/quality/GLASS-AND-PERFORMANCE.md", "docs/release/CHECKLIST.md",
    "docs/engineering/SECURE-FAST-DEFAULTS.md",
    "design/identity/RECIPE.md", "design/icon-brief.json",
    "docs/design/DESIGN-STEP.md", "docs/design/DIRECTION.md",
    "tools/design.py", "tools/icon_plan.py", "tools/readiness.py", "resources/process.json",
    "docs/engineering/RESOLVED-PLAN.md", SPEC, PLAN, RULES, GATES,
)
SECRET_NAMES = (
    ".env", ".env.*", "*.env", "*.p8", "*.p12", "*.pfx", "*.pem", "*.key",
    "*.mobileprovision", "*.provisionprofile", "id_rsa", "id_ed25519",
)
SECRET_EXAMPLES = (".env.example", "example.env", "*.env.example", "*.example.env")
PRIVATE_KEY_HEADER = re.compile(rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----")
REVENUECAT_SECRET = re.compile(rb"(?<![A-Za-z0-9_])sk_[A-Za-z0-9_]{16,}")
LINK = re.compile(r"(?<!!)\[[^\]]+\]\(([^)]+)\)")
TOKEN = re.compile(r"\{\{[A-Z_]+\}\}")

CONSOLE_OUTPUT = re.compile(r"(?<![\w.])(?:print|debugPrint|NSLog)\(")
LAUNCH_SWITCH = re.compile(r"ProcessInfo\.processInfo\.(?:arguments|environment)")
PLAIN_HTTP = re.compile(r"URL\(string:\s*\"http://")
ARBITRARY_LOADS = re.compile(r"<key>NSAllowsArbitraryLoads\w*</key>\s*<true\s*/>")


def inspect(root, notes=None):
    errors = []
    manifest_path = root / ".apple-scaffold.json"
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        selection = manifest["selection"]
        if not isinstance(selection, dict):
            raise ValueError("selection is not an object")
        for field in ("identity", "platforms", "modules"):
            if field not in selection:
                raise ValueError(f"selection is missing {field}")
        if not isinstance(selection["identity"], str) or not isinstance(selection["platforms"], list) or not isinstance(selection["modules"], list):
            raise ValueError("selection has invalid types")
    except (OSError, ValueError, KeyError, TypeError) as exc:
        errors.append(f".apple-scaffold.json: {exc}")
        selection = None

    paths = list(REQUIRED)
    if selection:
        if not selection["platforms"]:
            errors.append("selection has no platforms")
        if "ios" in selection["platforms"]:
            paths.append("docs/compatibility/IPHONE-DUO.md")
        paths.extend(STARTER_FILES.get(manifest.get("starter"), ()))
        for item in selection["platforms"]:
            if isinstance(item, str) and re.fullmatch(r"[a-z0-9-]+", item):
                paths.append(f"platforms/{item}/PROFILE.md")
            else:
                errors.append("selection has an invalid platform path")
        for item in selection["modules"]:
            if isinstance(item, str) and re.fullmatch(r"[a-z0-9-]+", item):
                paths.append(f"modules/{item}/CONTRACT.md")
            else:
                errors.append("selection has an invalid module path")
    for relative in paths:
        if not (root / relative).is_file():
            errors.append(f"Missing {relative}")

    documents = list(root.glob("*.md"))
    for folder in ("docs", "design", "platforms", "modules"):
        source = root / folder
        if source.is_dir():
            documents.extend(source.rglob("*.md"))
    for path in documents:
        relative = path.relative_to(root)
        try:
            content = path.read_text(encoding="utf-8")
        except (OSError, UnicodeError) as exc:
            errors.append(f"Cannot read {relative}: {exc}")
            continue
        if TOKEN.search(content):
            errors.append(f"Unresolved template token in {relative}")
        for target in LINK.findall(content):
            parts = target.strip().split()
            if not parts:
                errors.append(f"Empty link in {relative}")
                continue
            target = parts[0]
            if target.startswith(("https://", "http://", "mailto:", "#")):
                continue
            destination = unquote(target.split("#", 1)[0])
            if destination and not (path.parent / destination).resolve().exists():
                errors.append(f"Broken link in {relative}: {target}")
    gates = read_gates(root, errors)
    plan, rules = read_data(root, PLAN, errors), read_data(root, RULES, errors)
    if plan is not None and rules is not None:
        try:
            errors.extend(plan_matches(root, plan, gates))
            problems, advisory = palette_feedback(plan)
            errors.extend(problems)
            if notes is not None:
                notes.extend(advisory)
            errors.extend(app_settings(root, rules, plan, gates))
        except (KeyError, TypeError, AttributeError, re.error) as exc:
            errors.append(f"{PLAN} or {RULES} is not what the factory wrote ({exc!r}); run the factory's update")
    return errors, gates


def read_data(root, relative, errors):
    path = root / relative
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            raise ValueError("not an object")
        return data
    except (OSError, ValueError) as exc:
        errors.append(f"{relative}: {exc}")
        return None


def plan_matches(root, plan, gates):
    """The plan must come from this product.json, and every gate it owes must be listed."""
    found = []
    try:
        spec = json.loads((root / SPEC).read_text(encoding="utf-8"))
        canonical = json.dumps(spec, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
        if hashlib.sha256(canonical).hexdigest() != plan["product_digest"]:
            found.append(f"{SPEC} changed after {PLAN} was resolved: run the factory's update so the plan matches the selection")
    except (OSError, ValueError) as exc:
        found.append(f"{SPEC}: {exc}")
    listed = {gate[0] for gate in gates}
    for gate in plan["gates"]:
        if gate["id"] not in listed:
            owner = next(f"the {gate[kind]} {kind}" for kind in ("module", "platform", "sensor") if kind in gate)
            found.append(f"{GATES} is missing a gate {owner} owes: {gate['id']} ({gate['question']})")
    return found


def palette_feedback(plan):
    """Return contrast failures and advisory notes for the palette."""
    if not plan.get("tokens"):
        return [], []
    try:
        import design
    except ImportError:
        return ["Run the factory's update to install tools/design.py and check the colors."], []
    problems, notes = design.contrast_report(plan["tokens"])
    return ([f"{line} Change tokens or the design's accent in {SPEC}, then run the factory's update."
             for line in problems], notes)


@dataclass
class SecretScan:
    findings: tuple[str, ...] = ()
    unavailable: str | None = None

    def summary(self):
        if self.unavailable:
            return f"not scanned ({self.unavailable})"
        return "findings" if self.findings else "clean"


def tracked_secrets(root):
    """Check the index and working files in this project without following links."""
    try:
        top = subprocess.run(["git", "-C", str(root), "rev-parse", "--show-toplevel"],
                             capture_output=True, check=True).stdout.removesuffix(b"\n")
        git_root = Path(os.fsdecode(top)).resolve()
        prefix = root.relative_to(git_root)
    except FileNotFoundError:
        return SecretScan(unavailable="Git executable is unavailable")
    except (OSError, ValueError, subprocess.CalledProcessError):
        return SecretScan(unavailable="Git worktree is unavailable for this project")

    try:
        listed = subprocess.run(["git", "--literal-pathspecs", "-C", str(git_root),
                                 "ls-files", "--cached", "--stage", "-z", "--", str(prefix)],
                                capture_output=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return SecretScan(unavailable="Git could not list tracked files")
    if not listed:
        return SecretScan(unavailable="Git lists no tracked files in this project")

    findings, unread, staged = [], [], []
    for entry in dict.fromkeys(listed.split(b"\0")[:-1]):
        metadata, git_path = entry.split(b"\t", 1)
        tracked = git_root / os.fsdecode(git_path)
        relative = tracked.relative_to(root)
        path = str(relative) if str(relative).isprintable() else repr(str(relative))
        name = relative.name
        is_example = any(fnmatch.fnmatch(name, pattern) for pattern in SECRET_EXAMPLES)
        if not is_example and any(fnmatch.fnmatch(name, pattern) for pattern in SECRET_NAMES):
            findings.append(f"Secret or signing file is tracked by Git: {path}")
        mode, oid, _ = metadata.split()
        if mode == b"120000":
            continue
        staged.append((oid, path))
        try:
            if tracked.parent.resolve() != tracked.parent or not stat.S_ISREG(tracked.lstat().st_mode):
                unread.append(path)
                continue
            content = tracked.read_bytes()
        except (OSError, RuntimeError):
            unread.append(path)
            continue
        if PRIVATE_KEY_HEADER.search(content) or REVENUECAT_SECRET.search(content):
            findings.append(f"Private key or secret token is tracked by Git: {path}")
    try:
        with subprocess.Popen(["git", "--no-replace-objects", "-C", str(git_root), "cat-file", "--batch"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as batch:
            for oid, path in staged:
                batch.stdin.write(oid + b"\n")
                batch.stdin.flush()
                header = batch.stdout.readline().split()
                if header == [oid, b"missing"]:
                    unread.append(path)
                    continue
                if len(header) != 3 or header[:2] != [oid, b"blob"]:
                    raise ValueError("Expected a staged blob")
                content = batch.stdout.read(int(header[2]))
                if batch.stdout.read(1) != b"\n":
                    raise ValueError("Incomplete staged blob")
                if PRIVATE_KEY_HEADER.search(content) or REVENUECAT_SECRET.search(content):
                    findings.append(f"Private key or secret token is tracked by Git: {path}")
        if batch.returncode:
            raise ValueError("Git could not read the index")
    except (OSError, ValueError):
        return SecretScan(tuple(findings), "Git could not read staged files")
    reason = "cannot read tracked files: " + ", ".join(sorted(set(unread))) if unread else None
    return SecretScan(tuple(dict.fromkeys(findings)), reason)


def _app_files(root, pattern):
    """App files only: skip hidden folders, build output, and test targets."""
    for path in sorted(root.rglob(pattern)):
        parts = path.relative_to(root).parts
        if any(part.startswith(".") or part in ("build", "DerivedData") or part.endswith("Tests") for part in parts[:-1]):
            continue
        if path.name == "Package.swift" and pattern != "Package.swift":
            continue
        yield path


# The files each starter owes its app. `ios` is the starter before `apple`; apps made from it keep its script.
STARTER_FILES = {
    "apple": ("App.xcodeproj/project.pbxproj", "scripts/run.sh", "starter.mk"),
    "ios": ("App.xcodeproj/project.pbxproj", "scripts/simulator.sh", "starter.mk"),
}

# A line answers a layout rule by saying why it is not layout: `// not layout: <reason>`.
# A camera reads the device's orientation to turn the picture, not to choose a layout.
NOT_LAYOUT = re.compile(r"//\s*not layout:\s*\S.{11,}")


# A line answers a copy rule by saying why people never see its text: `// not copy: <reason>`.
NOT_COPY = re.compile(r"//\s*not copy:\s*\S.{11,}")
QUOTED = re.compile(r'"((?:[^"\\]|\\.)*)"')


def _quoted(lines, *, include_noncopy=False):
    """Yield (number, text) for the text between quotes on each line, across multi-line strings."""
    inside = False
    for number, line in lines:
        fences = line.count('"""')
        if inside or fences:
            text = line.replace('"""', " ")
            inside = inside != bool(fences % 2)
        else:
            text = " ".join(QUOTED.findall(line))
        if text.strip() and (include_noncopy or not NOT_COPY.search(line)):
            yield number, text


def _release_lines(text):
    """Yield (number, line) for code a release build compiles: not comments, not #if DEBUG."""
    def debug(condition):
        # None for a condition that is not about DEBUG, so its #else stays release code.
        return ("!" not in condition) if "DEBUG" in condition else None

    stack = []
    for number, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if stripped.startswith("#elseif") and stack:
            stack[-1] = debug(stripped)
        elif stripped.startswith("#if"):
            stack.append(debug(stripped))
        elif stripped.startswith("#else") and stack:
            stack[-1] = None if stack[-1] is None else not stack[-1]
        elif stripped.startswith("#endif") and stack:
            stack.pop()
        elif not any(stack) and not stripped.startswith("//"):
            yield number, line


# A line answers one of Apple's rules by naming the rule and saying why: `// allow <id>: <reason>`.
ALLOW = re.compile(r"//\s*allow\s+([\w-]+(?:\s*,\s*[\w-]+)*):\s*\S.{11,}")
IMPORT = re.compile(r"^\s*(?:@\w+(?:\([^)\n]*\))?\s+)*import\s+(?:(?:struct|class|enum|protocol|typealias|func|var|let)\s+)?(\w+)", re.M)
SYSTEM = re.compile(r"(!?)\s*os\((\w+)\)")
PROJECT_FILES = ("*.pbxproj", "*.plist", "*.xcconfig")
APPLE_FOOTER = ("Each [id] above is one of Apple's rules. `python3 tools/readiness.py --explain <id>` prints Apple's "
                "sentence, its page, and code that passes. If a line is right as it is, end it with `// allow <id>: <why>`.")


def _code(lines):
    """Yield (number, code, allowed rule ids) for each line: the text of string literals and comments is removed."""
    inside = False
    for number, line in lines:
        allowed = ALLOW.search(line)
        ids = set(re.split(r"\s*,\s*", allowed.group(1))) if allowed else set()
        parts = line.split('"""')
        code = " ".join(parts[1::2] if inside else parts[0::2])
        inside = inside != bool((len(parts) - 1) % 2)
        code = re.sub(r"/\*.*?\*/", " ", QUOTED.sub('""', code))
        yield number, code.split("//", 1)[0], ids


def _system_lines(text, system):
    """Map each line number to True inside `#if os(system)`, False where a condition rules the system out, else None."""
    stack, found = [], {}
    for number, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if stripped.startswith(("#if", "#elseif")):
            named = SYSTEM.findall(stripped)
            mine = [negated for negated, name in named if name == system]
            state = (not mine[0]) if mine else (False if named and not any(negated for negated, _ in named) else None)
            if stripped.startswith("#elseif") and stack:
                stack[-1] = state
            else:
                stack.append(state)
        elif stripped.startswith("#else") and stack:
            stack[-1] = None if stack[-1] is None else not stack[-1]
        elif stripped.startswith("#endif") and stack:
            stack.pop()
        else:
            found[number] = next((state for state in reversed(stack) if state is not None), None)
    return found


def apple_source(text, rules, deprecations=(), watch=False):
    """Yield (line number, rule id, sentence) for each line of Swift that breaks one of Apple's rules.

    `rules` come from Apple's guidance and `deprecations` from the Xcode SDK. `watch` says the
    file is built into a watch app, for the rules that apply to Apple Watch only."""
    release = list(_release_lines(text))
    lines = list(_code(release))
    literals = dict(_quoted(release, include_noncopy=True))
    raw = "\n".join(line for _, line in release)
    code = "\n".join(line for _, line, _ in lines)
    systems = _system_lines(text, "watchOS")
    for rule in rules:
        if rule["files"] != "swift":
            continue
        if ("with" in rule and not re.search(rule["with"], raw)) or ("without" in rule and re.search(rule["without"], raw)):
            continue
        for number, line, allowed in lines:
            subject = literals.get(number, "") if rule.get("in_strings") else line
            if rule["id"] in allowed or not re.search(rule["pattern"], subject):
                continue
            if rule.get("where") == "watchos" and not (systems.get(number) is True or (systems.get(number) is None and watch)):
                continue
            yield number, rule["id"], f"code {rule['problem']}. {rule['instead']}"
    imports = set(IMPORT.findall(text))
    for rule in deprecations:
        if (rule["imports"] and not imports & set(rule["imports"])) or imports & set(rule["unless"]) or rule["word"] not in code:
            continue
        for number, line, allowed in lines:
            if rule["id"] not in allowed and rule["word"] in line and re.search(rule["pattern"], line):
                yield number, rule["id"], f"{rule['symbol']} is deprecated, and no build reports it. {rule['instead']}"


def apple_project(texts, rules):
    """Yield (path, line number, rule id, sentence) for each project setting that breaks one of Apple's rules.

    `texts` maps each project file's path to its text: the Xcode project, property lists, and build configuration files."""
    whole = "\n".join(texts.values())
    for rule in rules:
        if rule["files"] != "project":
            continue
        if ("with" in rule and not re.search(rule["with"], whole)) or ("without" in rule and re.search(rule["without"], whole)):
            continue
        for path, text in texts.items():
            for number, line in enumerate(text.splitlines(), 1):
                if re.search(rule["pattern"], line):
                    yield path, number, rule["id"], f"the project {rule['problem']}. {rule['instead']}"


def apple_rules(root, rules, sources):
    """Hold the app's Swift files and project settings to Apple's rules. Returns the lines `make check` prints."""
    catalog = rules.get("apple", [])
    deprecations = rules.get("deprecations", {}).get("rules", [])
    has_watch = any(path.is_dir() and path.name.startswith("Watch") for path in root.iterdir())
    found = []
    for path in sources:
        relative = path.relative_to(root)
        watch = any(part.startswith("Watch") for part in relative.parts[:-1]) or (has_watch and relative.parts[0] == "Shared")
        text = path.read_text(encoding="utf-8", errors="replace")
        for number, rule_id, sentence in apple_source(text, catalog, deprecations, watch):
            found.append(f"{relative}:{number}: {sentence} [{rule_id}]")
    texts = {str(path.relative_to(root)): path.read_text(encoding="utf-8", errors="replace")
             for pattern in PROJECT_FILES for path in _app_files(root, pattern)}
    for relative, number, rule_id, sentence in apple_project(texts, catalog):
        found.append(f"{relative}:{number}: {sentence} [{rule_id}]")
    return found + [APPLE_FOOTER] if found else found


def explain(root, rule_id):
    """Print why a rule exists and how to pass it. Returns the exit code."""
    rules = read_data(root, RULES, []) or {}
    for rule in rules.get("apple", []):
        if rule["id"] == rule_id:
            print(f"{rule_id}: code {rule['problem']}.")
            print(f"Apple says: \"{rule['apple']}\"")
            print(f"  {rule['source']['title']}, read {rule['source']['checked']}\n  {rule['source']['url']}")
            print(f"Do this: {rule['instead']}")
            for label, key in (("Reported", "bad"), ("Passes", "good")):
                for example in rule[key]:
                    print(f"{label}:\n" + "\n".join("    " + line for line in example.splitlines()))
            print(f"If a line is right as it is, end it with `// allow {rule_id}: <why>`."
                  if rule["files"] == "swift" else "This rule reads the Xcode project and its property lists.")
            return 0
    held = rules.get("deprecations", {})
    for rule in held.get("rules", []):
        if rule["id"] == rule_id:
            print(f"{rule_id}: {rule['symbol']} is deprecated.")
            print(f"Apple says: \"{rule['instead']}\"")
            print(f"  The SDK in {held.get('xcode', 'Xcode')} dates this deprecation 100000.0, so no build reports it.")
            print(f"Reported:\n    {rule['example']}")
            print(f"Applies to a file that imports {' or '.join(rule['imports']) or 'anything'}"
                  + (f", and not {' or '.join(rule['unless'])}, which still declares a current {rule['word']}." if rule["unless"] else "."))
            print(f"If a line is right as it is, end it with `// allow {rule_id}: <why>`.")
            return 0
    print(f"No rule is named {rule_id}. `make check` prints a rule's id in brackets at the end of its line.")
    return 2


def app_settings(root, rules, plan, gates):
    """Check app code against its purpose strings, entitlements, privacy manifest, logging, and network rules."""
    sources = list(_app_files(root, "*.swift"))
    if not sources:
        return []
    found = []

    def text_of(*patterns):
        return "\n".join(path.read_text(encoding="utf-8", errors="replace")
                         for pattern in patterns for path in _app_files(root, pattern))

    settings = text_of("*.pbxproj", "Info.plist")
    entitlements = text_of("*.entitlements")
    manifests = list(_app_files(root, "PrivacyInfo.xcprivacy"))
    reasons, collected, tracking = set(), set(), False
    for path in manifests:
        try:
            data = plistlib.loads(path.read_bytes())
            for item in data.get("NSPrivacyAccessedAPITypes", []):
                if item.get("NSPrivacyAccessedAPITypeReasons"):
                    reasons.add(item.get("NSPrivacyAccessedAPIType"))
            collected.update(item.get("NSPrivacyCollectedDataType") for item in data.get("NSPrivacyCollectedDataTypes", []))
            tracking = tracking or data.get("NSPrivacyTracking") is True
        except (OSError, ValueError, AttributeError, plistlib.InvalidFileException) as exc:
            found.append(f"Cannot read {path.relative_to(root)}: {exc}")
    if not manifests:
        found.append("Missing PrivacyInfo.xcprivacy: every app target needs a privacy manifest")

    release = {}
    for path in sources:
        release[path] = list(_release_lines(path.read_text(encoding="utf-8", errors="replace")))
    code = "\n".join(line for lines in release.values() for _, line in lines)

    for rule in rules["purpose_strings"]:
        key = rule["key"]
        if re.search(rule["pattern"], code) and not re.search(
                rf"INFOPLIST_KEY_{key}\s*=\s*\"?[^\";\s]|<key>{key}</key>\s*<string>\s*[^<\s]", settings):
            found.append(f"Code asks for access that needs {key}, but no Info.plist purpose string sets it")
    for rule in rules["required_reason_apis"]:
        if re.search(rule["pattern"], code) and manifests and rule["category"] not in reasons:
            found.append(f"Code uses a required-reason API: declare {rule['category']} with a reason in PrivacyInfo.xcprivacy")
    layout_code = "\n".join(line for lines in release.values() for _, line in lines if not NOT_LAYOUT.search(line))
    for rule in rules.get("layout", []):
        if re.search(rule["pattern"], layout_code):
            found.append(f"Code {rule['problem']}, which breaks when the app resizes. {rule['instead']} "
                         "If the line does not choose a layout, end it with `// not layout: <why>`.")
    for rule in rules["info_plist"]:
        if re.search(rule["detect"], code) and not re.search(rf"INFOPLIST_KEY_{rule['key']}\b|<key>{rule['key']}</key>", settings):
            found.append(f"Code uses the {rule['module']} module's API, but Info.plist does not set {rule['key']}")
    for rule in rules["capabilities"]:
        if re.search(rule["detect"], code):
            for key in rule["entitlements"]:
                if key not in entitlements:
                    found.append(f"Code uses {rule['name']}, but no .entitlements file sets {key}")

    # The privacy manifest and product.json must say the same thing, so the site's privacy page is true.
    declared = {item["manifest_key"]: item for item in plan["privacy"]["collected"]}
    for key in sorted(filter(None, collected - set(declared))):
        found.append(f"PrivacyInfo.xcprivacy declares {key}, but {SPEC} does not: add it under data in {SPEC}")
    if tracking and not plan["privacy"]["tracking"]:
        found.append(f"PrivacyInfo.xcprivacy sets NSPrivacyTracking, but {SPEC} declares no tracking")
    if manifests and any(gate[0] == "privacy" and gate[2] == "done" for gate in gates):
        for key, item in declared.items():
            if item["in_app_manifest"] and key not in collected:
                found.append(f"The privacy gate is done, but PrivacyInfo.xcprivacy does not declare {key} ({item['label']})")

    for path, lines in release.items():
        for number, text in _quoted(lines):
            for rule in rules.get("copy", []):
                if re.search(rule["pattern"], text):
                    found.append(f"{path.relative_to(root)}:{number}: text {rule['problem']}. {rule['instead']} "
                                 "If people never see this text, end the line with `// not copy: <why>`.")
    found.extend(apple_rules(root, rules, sources))
    for path, lines in release.items():
        relative = path.relative_to(root)
        for number, line in lines:
            if CONSOLE_OUTPUT.search(line):
                found.append(f"{relative}:{number}: use Logger, not print or NSLog, in shipped code")
            if LAUNCH_SWITCH.search(line):
                found.append(f"{relative}:{number}: read launch arguments or environment only inside #if DEBUG")
            if PLAIN_HTTP.search(line):
                found.append(f"{relative}:{number}: use https, not http")
    for path in _app_files(root, "*.plist"):
        if ARBITRARY_LOADS.search(path.read_text(encoding="utf-8", errors="replace")):
            found.append(f"{path.relative_to(root)}: NSAllowsArbitraryLoads turns off App Transport Security")
    return found


def read_gates(root, errors):
    """Return [(id, question, status)]. A done gate without existing evidence is a structure error."""
    try:
        data = json.loads((root / GATES).read_text(encoding="utf-8"))
        items = data["gates"]
        if not isinstance(items, list):
            raise TypeError("gates is not an array")
    except (OSError, ValueError, KeyError, TypeError) as exc:
        errors.append(f"{GATES}: {exc}")
        return []
    gates = []
    for index, gate in enumerate(items):
        where = f"{GATES} gate {index + 1}"
        if not isinstance(gate, dict) or not all(isinstance(gate.get(key), str) for key in ("id", "question", "status")):
            errors.append(f"{where}: needs string id, question, and status")
            continue
        evidence = gate.get("evidence", [])
        if gate["status"] not in STATUSES:
            errors.append(f"{where} ({gate['id']}): status must be one of {', '.join(STATUSES)}")
        elif not isinstance(evidence, list) or not all(isinstance(item, str) for item in evidence):
            errors.append(f"{where} ({gate['id']}): evidence must be an array of paths")
        elif gate["status"] == "done":
            if not evidence:
                errors.append(f"{where} ({gate['id']}): done needs at least one evidence path")
            for item in evidence:
                if not (root / item).exists():
                    errors.append(f"{where} ({gate['id']}): evidence not found: {item}")
        gates.append((gate["id"], gate["question"], gate["status"]))
    return gates


ENCRYPTION_KEY = "ITSAppUsesNonExemptEncryption"
ENCRYPTION_CHECKLIST = "docs/release/CHECKLIST.md"
CRYPTO_IMPORT = re.compile(r"crypto|openssl|boringssl|sodium|secp256k1", re.I)
PBX_OBJECT = re.compile(r"(?ms)^(?P<indent>[ \t]+)([0-9A-Fa-f]{24})(?: /\*[^\n]*?\*/)?[ \t]*= \{\n"
                        r"(.*?)^(?P=indent)\};")


def _build_settings(text, key):
    """Read plain and SDK-qualified settings on separate lines in an Xcode project."""
    pattern = rf'(?m)^[ \t]*"?{re.escape(key)}((?:\[[^\]\n]+\])*)"?[ \t]*=[ \t]*([^;\n]+);'
    return [(qualifier, re.sub(r"/\*.*?\*/", "", value).strip().strip('"'))
            for qualifier, value in re.findall(pattern, text)]


def _setting(text, key):
    return next((value for qualifier, value in _build_settings(text, key) if not qualifier), "")


def _plist_encryption(root, settings):
    relative = _setting(settings, "INFOPLIST_FILE").removeprefix("$(SRCROOT)/").removeprefix("$(PROJECT_DIR)/")
    if not relative:
        return ""
    path = (root / relative).resolve()
    if not path.is_relative_to(root):
        return ""
    try:
        value = plistlib.loads(path.read_bytes()).get(ENCRYPTION_KEY)
    except (OSError, ValueError, AttributeError):
        return ""
    return {True: "YES", False: "NO"}[value] if type(value) is bool else ""


def _shipping_encryption(root, project_path, project):
    objects = {match[2]: match[3] for match in PBX_OBJECT.finditer(project)}
    archive_names = {"Release"}
    schemes = project_path.parent / "xcshareddata" / "xcschemes"
    for scheme in schemes.glob("*.xcscheme"):
        archive_names.update(re.findall(r'<ArchiveAction\s+[^>]*?\bbuildConfiguration\s*=\s*"([^"]+)"',
                                        scheme.read_text(encoding="utf-8")))
    for target in objects.values():
        if _setting(target, "isa") != "PBXNativeTarget" or _setting(target, "productType") != "com.apple.product-type.application":
            continue
        name = _setting(target, "name")
        config_list = objects.get(_setting(target, "buildConfigurationList"), "")
        config_refs = re.search(r"\bbuildConfigurations\s*=\s*\(([^)]*)\)", config_list)
        configs = [objects.get(ref, "") for ref in re.findall(r"(?m)^\s*([0-9A-Fa-f]{24})\b", config_refs[1] if config_refs else "")]
        shipping = archive_names | {_setting(config_list, "defaultConfigurationName")}
        selected = [config for config in configs if config and _setting(config, "name") in shipping]
        if not selected:
            yield name, "Archive configuration", {""}
        for config in selected:
            if _setting(config, "INFOPLIST_KEY_WKCompanionAppBundleIdentifier"):
                continue
            settings = _build_settings(config, "INFOPLIST_KEY_" + ENCRYPTION_KEY)
            fallback = _plist_encryption(root, config) if not any(not qualifier for qualifier, _ in settings) else None
            values = {value for _, value in settings}
            if fallback is not None:
                values.add(fallback)
            yield name, _setting(config, "name"), values


def _crypto_review_needed(root, project):
    for path in _app_files(root, "*.swift"):
        source = path.read_text(encoding="utf-8", errors="replace")
        code = "\n".join(line for _, line, _ in _code(enumerate(source.splitlines(), 1)))
        if any(CRYPTO_IMPORT.search(module) for module in IMPORT.findall(code)):
            return True
    for pattern in ("*.m", "*.mm", "*.h", "*.c"):
        for path in _app_files(root, pattern):
            source = path.read_text(encoding="utf-8", errors="replace")
            if re.search(r'(?m)^\s*(?:#\s*(?:import|include)\s*[<"]CommonCrypto[/">]|@import\s+CommonCrypto\b)', source):
                return True
    # An arbitrary package name does not reveal what that package and its dependencies link.
    if re.search(r"\bisa\s*=\s*XC(?:Local|Remote)SwiftPackageReference\s*;", project):
        return True
    return any(re.search(r"\.package\s*\(", path.read_text(encoding="utf-8", errors="replace"))
               for path in _app_files(root, "Package.swift"))


def _encryption_decisions(root):
    path = root / ENCRYPTION_CHECKLIST
    if not path.is_file():
        return {}
    rows = re.findall(r"(?m)^\|[ \t]*([^|\n]+?)[ \t]*\|[ \t]*([^|\n]*?)[ \t]*\|[ \t]*$", path.read_text(encoding="utf-8"))
    fields = dict(rows)
    if fields.get("Reviewed for this release", "").lower() != "yes" or not fields.get("Review notes"):
        return {}
    key = f"`{ENCRYPTION_KEY}`"
    return {label.removeprefix(key).strip(): value.strip("`").upper()
            for label, value in rows if (label == key or label.startswith(key + " "))
            and value.strip("`").upper() in ("NO", "YES")}


def encryption_blockers(root, project_path):
    project = project_path.read_text(encoding="utf-8")
    configurations = list(_shipping_encryption(root, project_path, project))
    if not configurations:
        return [f"Could not find a shipping app configuration. Verify {ENCRYPTION_KEY} in {ENCRYPTION_CHECKLIST}."]
    decisions = _encryption_decisions(root)
    needs_review = _crypto_review_needed(root, project)
    found = []
    for target, config, values in configurations:
        decision = decisions.get(f"{target} / {config}", decisions.get(""))
        where = f"{target} {config}"
        if (needs_review or "YES" in values) and not decision:
            found.append(f"Record a reviewed encryption decision for {where} in {ENCRYPTION_CHECKLIST}.")
        if not values or values - {"NO", "YES"}:
            found.append(f"{where} has no resolved {ENCRYPTION_KEY} for every build. "
                         f"Record the answer in {ENCRYPTION_CHECKLIST} and set the Info.plist value.")
        elif decision and values != {decision}:
            found.append(f"{where} sets {ENCRYPTION_KEY} to {' and '.join(sorted(values))}. "
                         f"Match the reviewed {decision} in {ENCRYPTION_CHECKLIST}.")
    return found


def release_blockers(root, gates):
    """What stops an upload to App Store Connect, each with its fix.

    `make check` passes on a new app. This list is long on a new app on purpose: every line is
    a placeholder the starter wrote or a decision only the builder can make."""
    found = []
    plan = read_data(root, PLAN, []) or {}
    product = plan.get("product", {})
    bundle_id = product.get("bundle_id", "")
    if EXAMPLE_DOMAIN.match(bundle_id):
        found.append(f"The bundle id is {bundle_id}. Set product.bundle_id in product.json to a reverse domain you own, "
                     "then run the factory's update. It can never change after the first upload.")
    links = plan.get("links", {})
    # App Store Connect requires both URLs for an iPhone, iPad, or Mac app.
    for key, field in (("support", "Support URL"), ("privacy", "Privacy Policy URL")):
        url = links.get(key, "")
        if not url or EXAMPLE_DOMAIN.match(url):
            found.append(f"App Store Connect needs a {field}; links.{key} in product.json is "
                         f"{url or 'empty'}. Publish the page from the product's site, then set the link.")
    record = root / PLACEHOLDERS
    if record.is_file():
        layers = []
        for relative, digest in json.loads(record.read_text(encoding="utf-8")).items():
            path = root / relative
            if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
                continue
            icon, _, layer = relative.partition(".icon/")
            if layer:
                layers.append((icon + ".icon", layer))
            else:
                found.append(f"{relative} is still the starter's placeholder. Replace it with your own artwork.")
        for icon in sorted({icon for icon, _ in layers}):
            files = ", ".join(layer for holder, layer in layers if holder == icon)
            found.append(f"{icon} still holds the starter's placeholder ({files}). Design the icon in "
                         "Icon Composer, and run `make icon-preview` to see every appearance.")
    project = root / "App.xcodeproj" / "project.pbxproj"
    if project.is_file():
        found.extend(encryption_blockers(root, project))
    found += [f"Gate {gate_id} is open: {question}" for gate_id, question, status in gates if status != "done"]
    return found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--strict", action="store_true", help="also fail while any gate in docs/quality/gates.json is open")
    parser.add_argument("--release", action="store_true",
                        help="list everything that stops an App Store upload, and fail while anything does")
    parser.add_argument("--scan-secrets", action="store_true", help="run only the tracked secret scan")
    parser.add_argument("--explain", metavar="ID",
                        help="print Apple's sentence, its page, and passing code for a rule `make check` reported")
    args = parser.parse_args(argv)
    root = args.project.resolve()
    if args.explain:
        return explain(root, args.explain)
    scan = tracked_secrets(root)
    print(f"Tracked secret scan: {scan.summary()}")
    if args.scan_secrets:
        for finding in scan.findings:
            print(f"  - {finding}")
        return int(bool(scan.findings))
    notes = []
    errors, gates = inspect(root, notes)
    errors.extend(scan.findings)
    for note in notes:
        print(f"  - Note. {note}")
    if args.release:
        blockers = errors + release_blockers(root, gates)
        if scan.unavailable:
            blockers.append("Complete the tracked secret scan before release.")
        for line in blockers:
            print(f"  - {line}")
        print(f"Release: {len(blockers)} to do." if blockers else "Release: nothing in the files stops an upload. "
              "docs/release/CHECKLIST.md lists what App Store Connect asks for.")
        return 1 if blockers else 0
    if errors:
        print("Structure: FAIL")
        for issue in errors:
            print(f"  - {issue}")
    else:
        print("Structure: checked" if scan.unavailable else "Structure: PASS")
    open_gates = [gate for gate in gates if gate[2] != "done"]
    print(f"Gates: {len(gates) - len(open_gates)} of {len(gates)} done ({GATES})")
    for gate_id, _, status in gates:
        print(f"  [{'x' if status == 'done' else ' '}] {gate_id}")
    if open_gates:
        print(f"Next: {open_gates[0][0]} - {open_gates[0][1]}")
    print("A done gate is only as true as its evidence files. This check does not run a build or approve a release.")
    return 2 if errors else (1 if args.strict and open_gates else 0)


if __name__ == "__main__":
    sys.exit(main())
