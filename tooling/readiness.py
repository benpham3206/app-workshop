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
import base64
import fnmatch
import hashlib
import json
import os
import plistlib
import re
import stat
import subprocess
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import unquote
from xml.parsers.expat import ExpatError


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
    "tools/canonical_json.py", "tools/design.py", "tools/icon_plan.py", "tools/readiness.py", "resources/process.json",
    "docs/engineering/RESOLVED-PLAN.md", SPEC, PLAN, RULES, GATES,
)
SECRET_NAMES = (
    ".env", ".env.*", "*.env", "*.p8", "*.p12", "*.pfx", "*.pem", "*.key",
    "*.mobileprovision", "*.provisionprofile", "id_rsa", "id_ed25519", "*secret*.xcconfig",
)
# A file a builder commits to show which settings the real, ignored file needs. Its name is no
# finding. Its contents are read like any other file's.
SECRET_EXAMPLES = (".env.example", "example.env", "*.env.example", "*.example.env",
                   "*.example.xcconfig", "*.template.xcconfig", "*.sample.xcconfig")
# The shapes of keys their vendors say to keep on a server. A public key that ships inside an app, such as
# a Supabase publishable key or a Stripe `pk_` key, matches none of them. Each prefix was read on its
# vendor's page on 2026-12-13:
#   Stripe      docs.stripe.com/keys (`sk_`, `rk_`, `sk_org_`) and docs.stripe.com/webhooks (`whsec_`)
#   Clerk       clerk.com/docs/guides/development/clerk-environment-variables (`sk_test_`, `sk_live_`)
#   RevenueCat  revenuecat.com/docs/projects/authentication (`sk_`)
#   Supabase    supabase.com/docs/guides/getting-started/api-keys (`sb_secret_`, the service_role token)
#   OneSignal   documentation.onesignal.com/docs/en/keys-and-ids (`os_v2_app_`)
#   AWS         docs.aws.amazon.com/IAM/latest/UserGuide/reference_identifiers.html (`AKIA`, `ASIA`) and
#               id_credentials_access-keys.html (the example secret access key)
#   GitHub      docs.github.com/en/authentication/keeping-your-account-and-data-secure/about-authentication-to-github
#               (`ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_`, and `ghs_APPID_JWT` from 2026-04-27)
# No page gives a length. Each length here is this scan's own floor, set so an ordinary name in snake
# case does not match. Firebase's page on authorizing send requests names one server secret, the
# service account file, and the private key shape finds it.
SECRET_SHAPES = tuple((kind, re.compile(pattern)) for kind, pattern in (
    ("a private key", rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----"),
    ("a Stripe or Clerk secret key", rb"(?<![A-Za-z0-9_])sk_(?:org_)?(?:live|test)_[A-Za-z0-9]{16,}"),
    ("a RevenueCat or Stripe secret key", rb"(?<![A-Za-z0-9_])sk_[A-Za-z0-9]{20,}"),
    ("a Stripe restricted key", rb"(?<![A-Za-z0-9_])rk_(?:live|test)_[A-Za-z0-9]{16,}"),
    ("a Stripe webhook signing secret", rb"(?<![A-Za-z0-9_])whsec_[A-Za-z0-9]{24,}"),
    ("a Supabase secret key", rb"(?<![A-Za-z0-9_])sb_secret_[A-Za-z0-9_-]{20,}"),
    ("a OneSignal API key", rb"(?<![A-Za-z0-9_])os_v2_[a-z]+_[A-Za-z0-9]{20,}"),
    ("an AWS access key id", rb"(?<![A-Za-z0-9])A[KS]IA[0-9A-Z]{16}(?![A-Za-z0-9])"),
    ("an AWS secret access key", rb"(?i:aws_?secret_?access_?key)[\"']?[ \t]*[=:][ \t]*[\"']?[A-Za-z0-9/+]{40}(?![A-Za-z0-9/+])"),
    ("a GitHub token", rb"(?<![A-Za-z0-9_])(?:gh[pousr]_[A-Za-z0-9]{36,}|ghs_[0-9]+_eyJ[A-Za-z0-9_-]{8,}\.|github_pat_[A-Za-z0-9_]{22,})"),
))
JWT = re.compile(rb"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{8,}\.(eyJ[A-Za-z0-9_-]{8,})\.[A-Za-z0-9_-]{16,}")
# A build setting with a value written out in the file: its name, then a value of 16 characters or more
# that is not another setting and holds no `//`, which starts a comment.
XCCONFIG_SETTING = re.compile(
    rb"^[ \t]*(\w+)[ \t]*(?:\[[^\]\n]*\][ \t]*)*=[ \t]*[\"']?[ \t]*(?!\$[({])(?:[^\s/]|/(?!/)){16,}", re.MULTILINE)
# The name says the value is a secret when one of these ends a word of it, as in APISECRET or
# MY_SECRETS. A name that ends by saying it holds a file, a name, a path, or a rule does not.
SECRET_SETTING = re.compile(r"(?:SECRETS?|PASSWORDS?|PRIVATE_?KEY|SERVICE_?ROLE)(?:_|$)", re.IGNORECASE)
NAMES_NO_SECRET = re.compile(r"_(?:FILE|NAME|PATH|RULES|IDENTIFIER)$", re.IGNORECASE)
LINK = re.compile(r"(?<!!)\[[^\]]+\]\(([^)]+)\)")
TOKEN = re.compile(r"\{\{[A-Z_]+\}\}")

CONSOLE_OUTPUT = re.compile(r"(?<![\w.])(?:print|debugPrint|NSLog)\(")
LAUNCH_SWITCH = re.compile(r"ProcessInfo\.processInfo\.(?:arguments|environment)")
# Only the Measure configuration, which `make perf` builds, sets MEASURE. Like DEBUG, it may hold a test hook.
MEASURE = re.compile(r"\bMEASURE\b")
PLAIN_HTTP = re.compile(r"URL\(string:\s*\"http://")
ARBITRARY_LOADS = re.compile(r"<key>NSAllowsArbitraryLoads\w*</key>\s*<true\s*/>")


def inspect(root, notes=None, off=None):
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
            chosen, problems = switched_off(root, rules)
            errors.extend(problems)
            rules["apple"] = [rule for rule in rules.get("apple", []) if rule["id"] not in chosen]
            if off is not None:
                off.update(chosen)
            problems, advisory = palette_feedback(plan)
            errors.extend(problems)
            errors.extend(app_settings(root, rules, plan, gates, advisory))
            if notes is not None:
                notes.extend(advisory)
        except OSError as exc:
            errors.append(f"App files: not scanned ({exc})")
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
        from canonical_json import canonical
        spec = json.loads((root / SPEC).read_text(encoding="utf-8"))
        if hashlib.sha256(canonical(spec)).hexdigest() != plan["product_digest"]:
            found.append(f"{SPEC} changed after {PLAN} was resolved: run the factory's update so the plan matches the selection")
        for question in spec.get("first_run", []):
            if question.get("kind") == "birth-date" and len(str(question.get("why", "")).strip()) < 12:
                found.append(f"{SPEC}: the first-run question {question.get('id')} asks for a date of birth and does not say "
                             "why. Add why, or ask with the age kind, which collects no date of birth")
    except ImportError:
        found.append("Run the factory's update to install tools/canonical_json.py and check the plan.")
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
            return f"not run ({self.unavailable})"
        return "findings" if self.findings else "clean"


def secret_kind(content, name):
    """Name the kind of secret these bytes hold, or return None."""
    for kind, shape in SECRET_SHAPES:
        if shape.search(content):
            return kind
    for token in JWT.finditer(content):
        payload = token.group(1)
        try:
            claims = json.loads(base64.urlsafe_b64decode(payload + b"=" * (-len(payload) % 4)))
        except (ValueError, RecursionError):
            continue
        # Supabase's anon key is public. Its service-role key bypasses row level security.
        if isinstance(claims, dict) and claims.get("role") == "service_role":
            return "a Supabase service-role key"
    if name.lower().endswith(".xcconfig"):
        for setting in XCCONFIG_SETTING.finditer(content):
            setting_name = setting.group(1).decode("ascii", "replace")
            if SECRET_SETTING.search(setting_name) and not NAMES_NO_SECRET.search(setting_name):
                return "a secret build setting"
    return None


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
        is_example = any(fnmatch.fnmatchcase(name.lower(), pattern) for pattern in SECRET_EXAMPLES)
        if not is_example and any(fnmatch.fnmatchcase(name.lower(), pattern) for pattern in SECRET_NAMES):
            findings.append(f"Secret or signing file is tracked by Git: {path}")
        mode, oid, _ = metadata.split()
        if mode == b"120000":
            continue
        staged.append((oid, path, name))
        try:
            if tracked.parent.resolve() != tracked.parent or not stat.S_ISREG(tracked.lstat().st_mode):
                unread.append(path)
                continue
            content = tracked.read_bytes()
        except (OSError, RuntimeError):
            unread.append(path)
            continue
        kind = secret_kind(content, name)
        if kind:
            findings.append(f"Private key or secret token is tracked by Git: {path} holds {kind}")
    try:
        with subprocess.Popen(["git", "--no-replace-objects", "-C", str(git_root), "cat-file", "--batch"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as batch:
            for oid, path, name in staged:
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
                kind = secret_kind(content, name)
                if kind:
                    findings.append(f"Private key or secret token is tracked by Git: {path} holds {kind}")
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
    """Yield (number, line) for code a release build compiles: not comments, not #if DEBUG or #if MEASURE."""
    def debug(condition):
        # None for a condition that is not about DEBUG or MEASURE, so its #else stays release code.
        # MEASURE counts only when every side of an `||` needs it: a release build meets `MEASURE || os(iOS)`.
        if "DEBUG" not in condition and not all(MEASURE.search(side) for side in condition.split("||")):
            return None
        return "!" not in condition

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


def apple_source(text, rules, deprecations=(), watch=False, app=""):
    """Yield (line number, rule id, sentence) for each line of Swift that breaks one of Apple's rules.

    `rules` come from Apple's guidance and `deprecations` from the Xcode SDK. `watch` says the
    file is built into a watch app, for the rules that apply to Apple Watch only. `app` is the
    rest of the app's code and settings, for a rule that another file can answer."""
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
        if "without_in_app" in rule and (re.search(rule["without_in_app"], code) or re.search(rule["without_in_app"], app)):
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
    swift = {path: path.read_text(encoding="utf-8", errors="replace") for path in sources}
    texts = {path.relative_to(root).as_posix(): path.read_text(encoding="utf-8", errors="replace")
             for pattern in PROJECT_FILES for path in _app_files(root, pattern)}
    entitlements = [path.read_text(encoding="utf-8", errors="replace") for path in _app_files(root, "*.entitlements")]
    app = "\n".join([line for text in swift.values() for _, line, _ in _code(_release_lines(text))]
                    + list(texts.values()) + entitlements)
    found = []
    for path, text in swift.items():
        relative = path.relative_to(root)
        watch = any(part.startswith("Watch") for part in relative.parts[:-1]) or (has_watch and relative.parts[0] == "Shared")
        for number, rule_id, sentence in apple_source(text, catalog, deprecations, watch, app):
            found.append(f"{relative.as_posix()}:{number}: {sentence} [{rule_id}]")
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
            for label, key in (("Reported", "bad"), ("Passes", "good"), ("Passes when another file of the app holds", "good_in_app")):
                for example in rule.get(key, []):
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


# A builder turns one of Apple's guidance rules off for the whole app in product.json:
# `"checks_off": [{"id": "<rule id>", "why": "<reason>"}]`. Each run prints every rule that is off.
OFF_REASON = 12
# Checks with no switch, each with the reason a builder reads when product.json names it.
KEPT = {
    "secret-scan": "A key that ships in an app or sits in its history is public, and no reason makes it private again.",
    "entitlements": "resources/plan.json and docs/engineering/RESOLVED-PLAN.md list the entitlements product.json needs, "
                    "so code and entitlements that disagree make that record false.",
    "privacy-manifest": "The site's privacy page is built from product.json, so a privacy manifest that disagrees with it "
                        "makes a public page false.",
}


def checks_off(entries, ids):
    """Return ({rule id: reason}, problems) for the `checks_off` entries of a product spec.

    `ids` are the rules a builder may turn off. Any problem turns every rule back on, so a bad
    entry never leaves a rule silently off."""
    off, seen, problems = {}, set(), []
    for entry in entries:
        rule_id, why = entry["id"], entry["why"].strip()
        if rule_id in KEPT:
            problems.append(f"checks_off cannot turn off {rule_id}. {KEPT[rule_id]}")
        elif rule_id not in ids:
            problems.append(f"checks_off names {rule_id}, which is not a rule that can be turned off. These can: "
                            f"{', '.join(sorted(ids))}. One line can answer any rule with `// allow <id>: <why>`.")
        elif rule_id in seen:
            problems.append(f"checks_off names {rule_id} twice. Name each rule once, with one reason.")
        elif len(why) < OFF_REASON:
            problems.append(f"checks_off turns {rule_id} off with a reason of {len(why)} characters. "
                            f"Give at least {OFF_REASON}, the same as a line's `// allow`.")
        else:
            off[rule_id] = why
        seen.add(rule_id)
    return ({}, problems) if problems else (off, [])


def switched_off(root, rules):
    """The rules product.json turns off, and its problems. `plan_matches` reports a spec it cannot read."""
    try:
        entries = json.loads((root / SPEC).read_text(encoding="utf-8")).get("checks_off", [])
    except (OSError, ValueError):
        return {}, []
    return checks_off(entries, {rule["id"] for rule in rules.get("apple", [])})


def print_off(off):
    if off:
        print(f"Off in {SPEC}, so not checked: {len(off)} {'rule' if len(off) == 1 else 'rules'}")
        for rule_id, why in off.items():
            print(f"  [off] {rule_id}: {why}")


def app_settings(root, rules, plan, gates, notes):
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
    # The first run's code stores what its questions ask, so its data is in the manifest before any gate is done.
    stored = {item["manifest_key"] for item in declared.values()
              if any(source.startswith("first-run ") for source in item.get("declared_by", []))}
    for key in sorted(stored - collected):
        found.append(f"PrivacyInfo.xcprivacy does not declare {key}, but the first run stores it: run the factory's update, or add it")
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
                    # A rule fails the check only when it quotes the Apple sentence that states it. The
                    # rest is advice a builder may decline. A rule with no source is from before rules
                    # named one, when every match failed.
                    said = found if rule.get("apple") or "source" not in rule else notes
                    said.append(f"{path.relative_to(root).as_posix()}:{number}: text {rule['problem']}. {rule['instead']} "
                                "If people never see this text, end the line with `// not copy: <why>`.")
    found.extend(apple_rules(root, rules, sources))
    for path, lines in release.items():
        relative = path.relative_to(root).as_posix()
        for number, line in lines:
            if CONSOLE_OUTPUT.search(line):
                found.append(f"{relative}:{number}: use Logger, not print or NSLog, in shipped code")
            if LAUNCH_SWITCH.search(line):
                found.append(f"{relative}:{number}: read launch arguments or environment only inside #if DEBUG or #if MEASURE")
            if PLAIN_HTTP.search(line):
                found.append(f"{relative}:{number}: use https, not http")
    for path in _app_files(root, "*.plist"):
        if ARBITRARY_LOADS.search(path.read_text(encoding="utf-8", errors="replace")):
            found.append(f"{path.relative_to(root).as_posix()}: NSAllowsArbitraryLoads turns off App Transport Security")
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
DEVICE_SDKS = {"iphoneos", "macosx", "watchos", "appletvos", "xros"}
SIMULATOR_SDKS = {"iphonesimulator", "watchsimulator", "appletvsimulator", "xrsimulator"}


def _read_project(path):
    """Use the native property list reader for Xcode's OpenStep format."""
    data = path.read_bytes()
    try:
        return plistlib.loads(data)
    except plistlib.InvalidFileException:
        if sys.platform != "darwin":
            raise ValueError("OpenStep projects require macOS plutil or an XML property list")
        result = subprocess.run(["/usr/bin/plutil", "-convert", "json", "-o", "-", str(path)],
                                capture_output=True, check=True)
        return json.loads(result.stdout)


def _archive_configurations(root, project, targets):
    """Match each shared archive action to the targets its build action archives."""
    archives = {identifier: [] for identifier in targets}
    containers = [project, *project.glob("*.xcworkspace"), *root.glob("*.xcworkspace")]
    for container in containers:
        folder = container / "xcshareddata/xcschemes"
        try:
            schemes = sorted(folder.iterdir())
        except FileNotFoundError:
            continue
        for path in schemes:
            if path.suffix != ".xcscheme":
                continue
            try:
                scheme = ET.parse(path).getroot()
                actions = scheme.findall("ArchiveAction")
                if scheme.tag != "Scheme" or len(actions) != 1 or not actions[0].get("buildConfiguration"):
                    raise ValueError("expected one archive configuration")
                configuration = actions[0].get("buildConfiguration")
                entries = scheme.findall("./BuildAction/BuildActionEntries/BuildActionEntry")
                archived = False
                for entry in entries:
                    if entry.get("buildForArchiving") == "NO":
                        continue
                    if entry.get("buildForArchiving") != "YES":
                        raise ValueError("unresolved buildForArchiving")
                    refs = entry.findall("BuildableReference")
                    if len(refs) != 1:
                        raise ValueError("expected one buildable reference per archive entry")
                    ref = refs[0]
                    identifier = ref.get("BlueprintIdentifier")
                    if identifier not in targets:
                        raise ValueError(f"unknown archive target {identifier}")
                    source = ref.get("ReferencedContainer")
                    if source and source != "container:" + project.name:
                        raise ValueError(f"cannot resolve archive container {source}")
                    archives[identifier].append(configuration)
                    archived = True
                if not archived:
                    raise ValueError("missing archive target")
            except (ET.ParseError, ValueError, LookupError, OSError) as exc:
                raise ValueError(f"{path.relative_to(root)} ({exc})") from exc
    return archives


def _configurations(objects, owner):
    listing = objects[owner["buildConfigurationList"]]
    configs = {}
    if listing["isa"] != "XCConfigurationList" or not isinstance(listing["buildConfigurations"], list):
        raise ValueError("invalid configuration list")
    for identifier in listing["buildConfigurations"]:
        config = objects[identifier]
        name = config["name"]
        if not name or name in configs or config["isa"] != "XCBuildConfiguration":
            raise ValueError(f"invalid or duplicate configuration {name}")
        configs[name] = config
    return configs, listing.get("defaultConfigurationName")


def _setting(layers, key, sdk=None):
    """Read one literal value. Ambiguous or unsupported conditions require a manual check."""
    for settings in layers:
        matches = []
        for name, value in settings.items():
            if not name.startswith(key + "["):
                continue
            condition = name[len(key):]
            if not sdk or not condition.startswith("[sdk=") or not condition.endswith("]") or condition.count("[") != 1:
                raise ValueError(f"cannot resolve {name}")
            pattern = condition[5:-1]
            if pattern != "*" and not pattern.removesuffix("*").isalpha():
                raise ValueError(f"cannot resolve {name}")
            if fnmatch.fnmatchcase(sdk, pattern):
                matches.append(value)
        if len(matches) > 1:
            raise ValueError(f"multiple {key} conditions match {sdk}")
        if matches or key in settings:
            value = matches[0] if matches else settings[key]
            if value != "$(inherited)":
                return value
    return None


def _sdk_answer(root, layers, sdk):
    generated = _setting(layers, "GENERATE_INFOPLIST_FILE", sdk)
    if generated not in ("YES", "NO", None):
        raise ValueError("cannot resolve GENERATE_INFOPLIST_FILE")
    relative = _setting(layers, "INFOPLIST_FILE", sdk)
    answer = None
    if relative:
        relative = relative.removeprefix("$(SRCROOT)/").removeprefix("$(PROJECT_DIR)/")
        path = (root / relative).resolve()
        if "$" in relative or not path.is_relative_to(root):
            raise ValueError("cannot resolve INFOPLIST_FILE")
        info = plistlib.loads(path.read_bytes())
        if not isinstance(info, dict):
            raise ValueError(f"{relative} must contain a dictionary")
        if ENCRYPTION_KEY in info:
            flag = info[ENCRYPTION_KEY]
            if type(flag) is not bool:
                raise ValueError(f"{relative} needs a Boolean")
            answer = "YES" if flag else "NO"
    if generated == "YES":
        setting = _setting(layers, "INFOPLIST_KEY_" + ENCRYPTION_KEY, sdk)
        if setting is not None:
            if answer is not None and setting != answer:
                raise ValueError("the plist and generated setting disagree")
            answer = setting
    if answer not in ("YES", "NO"):
        raise ValueError("missing or unresolved Boolean")
    return answer


def _shipping_encryption(root, path):
    project = _read_project(path)
    objects = project["objects"]
    owner = objects[project["rootObject"]]
    if owner["isa"] != "PBXProject" or not isinstance(owner["targets"], list):
        raise ValueError("invalid project or target list")
    targets = {identifier: objects[identifier] for identifier in owner["targets"]}
    archives = _archive_configurations(root, path.parent, targets)
    project_configs, _ = _configurations(objects, owner)
    for identifier, target in targets.items():
        if target["isa"] != "PBXNativeTarget" or target["productType"] != "com.apple.product-type.application":
            continue
        name = target["name"]
        configs, default = _configurations(objects, target)
        shipping = (["Release"] if "Release" in configs else []) + ([default] if default else []) + archives[identifier]
        if not shipping:
            raise ValueError(f"no archive configuration for {name}")
        for config in dict.fromkeys(shipping):
            try:
                if config not in configs or config not in project_configs:
                    raise ValueError("missing build configuration")
                pair = (configs[config], project_configs[config])
                if any("baseConfigurationReference" in item or "baseConfigurationReferenceAnchor" in item for item in pair):
                    raise ValueError("external build settings require review")
                layers = [item["buildSettings"] for item in pair]
                platforms = _setting(layers, "SUPPORTED_PLATFORMS")
                if platforms is None:
                    platforms = _setting(layers, "SDKROOT")
                sdks = platforms.split() if isinstance(platforms, str) else platforms
                if not isinstance(sdks, list) or set(sdks) - DEVICE_SDKS - SIMULATOR_SDKS:
                    raise ValueError("cannot resolve SUPPORTED_PLATFORMS")
                shipping_sdks = [sdk for sdk in sdks if sdk in DEVICE_SDKS]
                if not shipping_sdks:
                    raise ValueError("no shipping SDK")
            except (ValueError, KeyError, TypeError, AttributeError) as exc:
                yield name, config, None, None, str(exc)
                continue
            for sdk in shipping_sdks:
                try:
                    if sdk == "watchos":
                        companion = _setting(layers, "INFOPLIST_KEY_WKCompanionAppBundleIdentifier", sdk)
                        if companion and (not isinstance(companion, str) or "$" in companion):
                            raise ValueError("cannot resolve the Watch companion")
                        if companion:
                            continue
                    yield name, config, sdk, _sdk_answer(root, layers, sdk), None
                except (OSError, ValueError, TypeError, AttributeError, RuntimeError, plistlib.InvalidFileException, ExpatError) as exc:
                    yield name, config, sdk, None, str(exc)


def _encryption_decisions(root):
    text = (root / ENCRYPTION_CHECKLIST).read_text(encoding="utf-8")
    rows = re.findall(r"(?m)^\|[ \t]*([^|\n]+?)[ \t]*\|[ \t]*([^|\n]*?)[ \t]*\|[ \t]*$", text)
    key = f"`{ENCRYPTION_KEY}`"
    fields = {}
    for label, value in rows:
        if label in ("Reviewed for this release", "Review notes", key) or label.startswith(key + " "):
            if label in fields:
                raise ValueError(f"duplicate encryption review row {label}")
            fields[label] = value
    if fields.get("Reviewed for this release", "").lower() != "yes" or not fields.get("Review notes"):
        return {}
    return {label[len(key):].strip(): value.strip("`").upper()
            for label, value in fields.items() if label.startswith(key)}


def encryption_blockers(root, project_path):
    try:
        configurations = list(_shipping_encryption(root, project_path))
        decisions = _encryption_decisions(root)
    except (OSError, ValueError, LookupError, TypeError, AttributeError, RuntimeError,
            plistlib.InvalidFileException, ExpatError, subprocess.CalledProcessError) as exc:
        return [f"Encryption: not scanned. Check {project_path.relative_to(root)} and the release checklist ({exc})."]
    if not configurations:
        return ["Encryption: not scanned. Could not find a shipping app configuration."]
    found = []
    for target, config, sdk, answer, error in configurations:
        where = f"{target} {config}"
        decision = decisions.get(f"{target} / {config}", decisions.get(""))
        if decision not in ("YES", "NO"):
            found.append(f"Record a reviewed encryption decision for {where} in {ENCRYPTION_CHECKLIST}.")
        if error:
            found.append(f"Encryption: not scanned. {where} has no resolved {ENCRYPTION_KEY} "
                         f"for {sdk or 'the archive'} ({error}).")
        elif decision in ("YES", "NO") and answer != decision:
            found.append(f"{where} sets {ENCRYPTION_KEY} to {answer} for {sdk}. "
                         f"Match the reviewed {decision} in {ENCRYPTION_CHECKLIST}.")
    return list(dict.fromkeys(found))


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
    scan_summary = f"Tracked secret scan: {scan.summary()}"
    if args.scan_secrets or args.release:
        print(scan_summary)
    if args.scan_secrets:
        for finding in scan.findings:
            print(f"  - {finding}")
        # A scan that could not run is not a pass. 3 tells a caller it did not run.
        return 1 if scan.findings else (3 if scan.unavailable else 0)
    notes, off = [], {}
    errors, gates = inspect(root, notes, off)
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
        print_off(off)
        return 1 if blockers else 0
    if errors:
        print("Structure: FAIL")
        for issue in errors:
            print(f"  - {issue}")
    else:
        print(("Structure: checked" if scan.unavailable else "Structure: PASS") + (", with rules off" if off else ""))
    print_off(off)
    open_gates = [gate for gate in gates if gate[2] != "done"]
    print(f"Gates: {len(gates) - len(open_gates)} of {len(gates)} done ({GATES})")
    for gate_id, _, status in gates:
        print(f"  [{'x' if status == 'done' else ' '}] {gate_id}")
    if open_gates:
        print(f"Next: {open_gates[0][0]} - {open_gates[0][1]}")
    print("A done gate is only as true as its evidence files. This check does not run a build or approve a release.")
    print(scan_summary)
    return 2 if errors else (1 if args.strict and open_gates else 0)


if __name__ == "__main__":
    sys.exit(main())
