#!/usr/bin/env python3
"""Check a generated app against its plan, and report its explicit gates.

The factory writes three data files this check reads: `product.json` (the selection),
`resources/plan.json` (what the selection needs), and `resources/rules.json` (code patterns
and the project setting each one needs, Apple's guidance as patterns, and the APIs the Xcode
SDK deprecates without a warning). This file holds no list of its own. `tools/design.py`
measures the product's colors.

Each check returns findings. `make check` prints them as lines, and `--json` prints them, what
each check did, and the gates as one document.
"""

from __future__ import annotations

import argparse
import base64
import fnmatch
import functools
import hashlib
import json
import os
import plistlib
import re
import stat
import subprocess
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import unquote
from xml.parsers.expat import ExpatError


GATES = "docs/quality/gates.json"
SPEC = "product.json"
PLAN = "resources/plan.json"
RULES = "resources/rules.json"
PLACEHOLDERS = "resources/placeholders.json"
# The file that lists what an app sells. The starter's two sample ids start with this, and a product id from App Store Connect
# never does, so a release stops while one is left in the file, however much else in it was changed.
PRODUCT_CATALOG = "App/ProductCatalog.swift"
SAMPLE_PRODUCT_ID = re.compile(r'"sample\.[^"]*"')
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


# Every id this file gives a finding. A finding from one of Apple's rules takes the rule's id from
# resources/rules.json instead. Scripts and agents act on these ids, so renaming one breaks them;
# tests/generation/test_findings.py in the factory holds the list.
IDS = (
    # The files, the plan, and the gates.
    "scaffold-record", "no-platforms", "platform-path", "module-path", "missing-file", "unreadable-document",
    "unfilled-token", "empty-link", "broken-link", "unreadable-data", "plan-stale", "tool-missing", "missing-gate",
    "checks-off-entry", "factory-data", "app-files-unscanned", "birth-date-reason-missing", "contrast", "contrast-advice", "invalid-gate",
    "gate-without-evidence", "gate-evidence-missing", "gate-open",
    # The app's code and settings.
    "unreadable-privacy-manifest", "privacy-manifest-missing", "purpose-string-missing", "required-reason-api",
    "layout", "info-plist-key-missing", "entitlement-missing", "privacy-data-undeclared",
    "privacy-tracking-undeclared", "privacy-data-missing", "first-run-data-missing", "copy", "copy-advice", "console-output",
    "launch-switch", "plain-http", "arbitrary-loads", "store-unlisted",
    # Tracked secrets.
    "secret-file-tracked", "secret-in-file", "secret-scan-not-run",
    # What an upload needs.
    "bundle-id-example", "store-link-missing", "placeholder-art", "placeholder-icon", "encryption-not-scanned",
    "encryption-decision-missing", "encryption-mismatch", "private-framework",
)
# The checks each kind of run owes an answer for, in the order `--json` lists them.
CHECKS = {"check": ("structure", "gates", "plan", "colors", "app-code", "secret-scan"), "secrets": ("secret-scan",)}
CHECKS["release"] = (*CHECKS["check"], "listing", "placeholders", "encryption")
UNREACHED = "An earlier problem stopped the run before this check."
# The page whose minimum contrast tools/design.py measures, with the day that file records for reading it.
CONTRAST_PAGE = {"title": "Human Interface Guidelines: Accessibility",
                 "url": "https://developer.apple.com/design/human-interface-guidelines/accessibility",
                 "checked": "2026-12-13"}
# The line `make check` prints for a finding from one of Apple's rules. APPLE_FOOTER follows the last one.
RULE_LINE = "{file}:{line}: {problem} {fix} [{id}]"


@dataclass(frozen=True)
class Finding:
    """One thing a check found. `shown` lays its fields out as the line `make check` prints."""

    id: str
    problem: str
    fix: str
    level: str = "fail"  # "fail" fails the check. "note" is advice, and the check still passes.
    file: str | None = None
    line: int | None = None
    subject: str | None = None  # the setting, key, gate, or link target the finding is about
    source: dict | None = field(default=None, compare=False)  # the page a rule quotes
    rule: bool = field(default=False, compare=False)  # a rule from the catalog or a source scanner
    shown: str = "{problem}"

    def __post_init__(self):
        if not self.id or (self.id not in IDS and not self.rule):
            raise ValueError(f"{self.id!r} is not an id this file lists")
        if self.level not in ("fail", "note"):
            raise ValueError(f"{self.level!r} is not a level")

    def prose(self):
        return self.shown.format(**vars(self))

    def record(self):
        """The finding as `--json` prints it: each field that has a value."""
        names = ("id", "level", "file", "line", "subject", "problem", "fix", "source")
        return {name: getattr(self, name) for name in names if getattr(self, name) is not None}


class Report:
    """What one run found, and what each check did. A check is not run until it says it ran."""

    def __init__(self, checks):
        self.findings = []
        self.checks: dict[str, str | None] = dict.fromkeys(checks, UNREACHED)  # the reason a check did not run, or None when it did
        self.off = {}
        self.gates = []

    def ran(self, name):
        self.checks[name] = None

    def not_run(self, name, reason):
        self.checks[name] = reason

    def stopped(self, reason):
        """Give `reason` to each check that nothing has answered."""
        self.checks = {name: reason if said == UNREACHED else said for name, said in self.checks.items()}

    def failures(self):
        return [item for item in self.findings if item.level == "fail"]


def _line(content, index):
    return content.count("\n", 0, index) + 1


def inspect(root, report):
    """Check the files, the plan, and the app's code, adding what is found to `report`."""
    findings = report.findings
    record = ".apple-scaffold.json"
    restore = f"Restore {record} from version control, as the factory wrote it."
    starter = None
    try:
        manifest = json.loads((root / record).read_text(encoding="utf-8"))
        selection = manifest["selection"]
        starter = manifest.get("starter")
        if starter is not None and not isinstance(starter, str):
            raise ValueError("starter is not a name")
        if not isinstance(selection, dict):
            raise ValueError("selection is not an object")
        for name in ("identity", "platforms", "modules"):
            if name not in selection:
                raise ValueError(f"selection is missing {name}")
        if not isinstance(selection["identity"], str) or not isinstance(selection["platforms"], list) or not isinstance(selection["modules"], list):
            raise ValueError("selection has invalid types")
    except (OSError, ValueError, KeyError, TypeError) as exc:
        findings.append(Finding("scaffold-record", str(exc), restore, file=record, shown="{file}: {problem}"))
        selection = None

    paths: list[str] = list(REQUIRED)
    if selection:
        if not selection["platforms"]:
            findings.append(Finding("no-platforms", "selection has no platforms",
                                    "Add a platform to platforms in product.json, then run the factory's update.", file=record))
        if "ios" in selection["platforms"]:
            paths.append("docs/compatibility/IPHONE-DUO.md")
        paths.extend(STARTER_FILES.get(starter, ()) if starter else ())
        for item in selection["platforms"]:
            if isinstance(item, str) and re.fullmatch(r"[a-z0-9-]+", item):
                paths.append(f"platforms/{item}/PROFILE.md")
            else:
                findings.append(Finding("platform-path", "selection has an invalid platform path", restore,
                                        file=record, subject=str(item) or None))
        for item in selection["modules"]:
            if isinstance(item, str) and re.fullmatch(r"[a-z0-9-]+", item):
                paths.append(f"modules/{item}/CONTRACT.md")
            else:
                findings.append(Finding("module-path", "selection has an invalid module path", restore,
                                        file=record, subject=str(item) or None))
    for relative in paths:
        if not (root / relative).is_file():
            findings.append(Finding(
                "missing-file", f"Missing {relative}",
                "Restore it from version control. The factory's update, `make update PROJECT=<app> APPLY=1`, "
                "writes a missing generated file again unless the app keeps that file as its own.", file=relative))

    documents = list(root.glob("*.md"))
    for folder in ("docs", "design", "platforms", "modules"):
        source = root / folder
        if source.is_dir():
            documents.extend(source.rglob("*.md"))
    for path in documents:
        relative = path.relative_to(root)
        at = relative.as_posix()
        try:
            content = path.read_text(encoding="utf-8")
        except (OSError, UnicodeError) as exc:
            findings.append(Finding("unreadable-document", f"Cannot read {relative}: {exc}",
                                    "Save the file as UTF-8 text that can be read.", file=at))
            continue
        token = TOKEN.search(content)
        if token:
            findings.append(Finding("unfilled-token", f"Unresolved template token in {relative}",
                                    f"Replace {token.group()} with the value it stands for.",
                                    file=at, line=_line(content, token.start()), subject=token.group()))
        for link in LINK.finditer(content):
            parts = link.group(1).strip().split()
            line = _line(content, link.start())
            if not parts:
                findings.append(Finding("empty-link", f"Empty link in {relative}",
                                        "Give the link a target, or remove it.", file=at, line=line))
                continue
            target = parts[0]
            if target.startswith(("https://", "http://", "mailto:", "#")):
                continue
            destination = unquote(target.split("#", 1)[0])
            if destination and not (path.parent / destination).resolve().exists():
                findings.append(Finding("broken-link", f"Broken link in {relative}: {target}",
                                        "Point the link at a file that exists, or remove the link.",
                                        file=at, line=line, subject=target))
    report.ran("structure")
    gates = report.gates = read_gates(root, report)
    plan, rules = read_data(root, PLAN, findings), read_data(root, RULES, findings)
    if plan is None or rules is None:
        report.stopped(f"{PLAN} or {RULES} could not be read")
        return
    try:
        findings.extend(plan_matches(root, plan, gates, report))
        chosen, problems = switched_off(root, rules)
        findings.extend(Finding("checks-off-entry", problem,
                                "Correct the checks_off entry in product.json. While any entry is wrong, every rule stays on.",
                                file=SPEC) for problem in problems)
        rules["apple"] = [rule for rule in rules.get("apple", []) if rule["id"] not in chosen]
        report.off.update(chosen)
        findings.extend(palette_feedback(plan, report))
        findings.extend(app_settings(root, rules, plan, gates, report))
    except OSError as exc:
        findings.append(Finding("app-files-unscanned", f"App files: not scanned ({exc})",
                                "Make the app's files readable, then run the check again."))
        report.stopped(f"The app's files could not be read ({exc})")
    except (KeyError, TypeError, AttributeError, re.error) as exc:
        findings.append(Finding("factory-data", f"{PLAN} or {RULES} is not what the factory wrote ({exc!r})",
                                "Run the factory's update.", shown="{problem}; run the factory's update"))
        report.stopped(f"{PLAN} or {RULES} is not what the factory wrote")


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
        errors.append(Finding("unreadable-data", f"{relative}: {exc}",
                              "Fix the file so it holds a JSON object, or restore it from version control.", file=relative))
        return None


def plan_matches(root, plan, gates, report):
    """The plan must come from this product.json, and every gate it owes must be listed."""
    found, uncompared = [], None
    try:
        from canonical_json import canonical
        spec = json.loads((root / SPEC).read_text(encoding="utf-8"))
        if hashlib.sha256(canonical(spec)).hexdigest() != plan["product_digest"]:
            found.append(Finding(
                "plan-stale", f"{SPEC} changed after {PLAN} was resolved",
                "Run the factory's update so the plan matches the selection.", file=SPEC,
                shown="{problem}: run the factory's update so the plan matches the selection"))
        for question in spec.get("first_run", []):
            if question.get("kind") == "birth-date" and len(str(question.get("why", "")).strip()) < 12:
                found.append(Finding(
                    "birth-date-reason-missing",
                    f"The first-run question {question.get('id')} asks for a date of birth and does not say why",
                    "Add why to the question, or ask with the age kind, which collects no date of birth.",
                    file=SPEC, subject=question.get("id"), shown="{file}: {problem}. {fix}"))
    except ImportError:
        uncompared = f"tools/canonical_json.py is not installed, so {PLAN} was not compared with {SPEC}"
        found.append(Finding("tool-missing", "tools/canonical_json.py is not installed",
                             "Run the factory's update to install tools/canonical_json.py and check the plan.",
                             file="tools/canonical_json.py", shown="{fix}"))
    except (OSError, ValueError) as exc:
        uncompared = f"{SPEC} could not be read, so {PLAN} was not compared with it"
        found.append(Finding("unreadable-data", f"{SPEC}: {exc}",
                             "Fix the file so it holds a JSON object, or restore it from version control.", file=SPEC))
    listed = {gate[0] for gate in gates}
    for gate in plan["gates"]:
        if gate["id"] not in listed:
            owner = next(f"the {gate[kind]} {kind}" for kind in ("module", "platform", "sensor") if kind in gate)
            found.append(Finding("missing-gate", f"{GATES} is missing a gate {owner} owes: {gate['id']} ({gate['question']})",
                                 f"Add the gate to {GATES} with this id and question, and the status open.",
                                 file=GATES, subject=gate["id"]))
    if uncompared:
        report.not_run("plan", uncompared)
    else:
        report.ran("plan")
    return found


def palette_feedback(plan, report):
    """Return a finding for each contrast failure, and a note for each piece of advice."""
    if not plan.get("tokens"):
        report.not_run("colors", f"{SPEC} picks no design colors, so there is no pair to measure")
        return []
    try:
        import design
    except ImportError:
        report.not_run("colors", "tools/design.py is not installed")
        return [Finding("tool-missing", "tools/design.py is not installed",
                        "Run the factory's update to install tools/design.py and check the colors.",
                        file="tools/design.py", shown="{fix}")]
    problems, notes = design.contrast_report(plan["tokens"])
    change = f"Change tokens or the design's accent in {SPEC}, then run the factory's update."
    report.ran("colors")
    return ([Finding("contrast", line, change, file=SPEC, source=CONTRAST_PAGE, shown="{problem} {fix}") for line in problems]
            + [Finding("contrast-advice", line, "Nothing has to change. Raise the contrast if the design allows it.",
                       level="note", file=SPEC) for line in notes])


@dataclass
class SecretScan:
    findings: tuple[Finding, ...] = ()
    unavailable: str | None = None

    def summary(self):
        if self.unavailable:
            return f"not run ({self.unavailable})"
        return "findings" if self.findings else "clean"


def _tracked_key(path, kind, at):
    return Finding("secret-in-file", f"Private key or secret token is tracked by Git: {path} holds {kind}",
                   "Take the value out of the file and out of Git's index, keep it where the app never ships it, "
                   "and replace the key at its vendor if it was ever committed or shared.", file=at)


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
            findings.append(Finding(
                "secret-file-tracked", f"Secret or signing file is tracked by Git: {path}",
                "Take it out of Git's index with `git rm --cached`, keep it outside the repository, "
                "and replace the key at its vendor if it was ever committed or shared.", file=relative.as_posix()))
        mode, oid, _ = metadata.split()
        if mode == b"120000":
            continue
        staged.append((oid, path, name, relative.as_posix()))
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
            findings.append(_tracked_key(path, kind, relative.as_posix()))
    try:
        with subprocess.Popen(["git", "--no-replace-objects", "-C", str(git_root), "cat-file", "--batch"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as batch:
            if batch.stdin is None or batch.stdout is None:
                raise ValueError("Git gave no pipe to read staged files through")
            for oid, path, name, at in staged:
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
                    findings.append(_tracked_key(path, kind, at))
        if batch.returncode:
            raise ValueError("Git could not read the index")
    except (OSError, ValueError):
        return SecretScan(tuple(findings), "Git could not read staged files")
    reason = "cannot read tracked files: " + ", ".join(sorted(set(unread))) if unread else None
    return SecretScan(tuple(dict.fromkeys(findings)), reason)


CONDITIONS = re.compile(r'SWIFT_ACTIVE_COMPILATION_CONDITIONS = "([^"]*)"')
MODULE_GUARD = re.compile(r"#if (MODULE_[A-Z0-9_]+)[ \t]*\r?$")


def _conditions(root):
    """The Swift compilation conditions the project sets, or None when it cannot be read."""
    try:
        text = (root / "App.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    found = {name for value in CONDITIONS.findall(text) for name in value.split()}
    return found or None


def builds_to_nothing(text, condition):
    """Whether Swift reads the whole file as nothing unless `condition` is set.

    Line one opens the condition, the last line closes it, and the condition holds nothing back in between: it is not
    closed early, and it has no `#else` of its own that would build something when the condition is off.
    """
    lines = text.splitlines()
    while lines and not lines[-1].strip():
        lines.pop()
    if not lines or lines[0].strip() != f"#if {condition}" or lines[-1].strip() != "#endif":
        return False
    depth = 0
    for number, line in enumerate(lines):
        word = line.strip()
        if word.startswith("#if"):
            depth += 1
        elif word.startswith(("#else", "#elseif")) and depth == 1:
            return False
        elif word.startswith("#endif"):
            depth -= 1
            if depth == 0 and number != len(lines) - 1:
                return False
    return depth == 0


def _quiet(path, conditions):
    """Whether the file is wholly behind a module's condition that the project does not set, so it builds to nothing.

    A module's file stays in the folder after a builder turns the module off. It is no code of the app, so no rule reads it.
    Code after an early `#endif`, or under an `#else`, is built, so a file that has any is read like every other.
    """
    if conditions is None or path.suffix != ".swift":
        return False
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return False
    named = MODULE_GUARD.match(text.partition("\n")[0])
    return bool(named) and named.group(1) not in conditions and builds_to_nothing(text, named.group(1))


def _app_files(root, pattern):
    """App files only: skip hidden folders, build output, test targets, and files that build to nothing."""
    conditions = _conditions(root)
    for path in sorted(root.rglob(pattern)):
        parts = path.relative_to(root).parts
        if any(part.startswith(".") or part in ("build", "DerivedData") or part.endswith("Tests") for part in parts[:-1]):
            continue
        if path.name == "Package.swift" and pattern != "Package.swift":
            continue
        if _quiet(path, conditions):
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


# An app declares what it keeps once, as `enum Store` in Stores.swift, and export and Erase Everything
# read that list. A line elsewhere that keeps something answers with `// not stored: <reason>`.
STORE_LIST = re.compile(r"\benum\s+Store\b")
NOT_STORED = re.compile(r"//\s*not stored:\s*\S.{11,}")
KEEPS = re.compile(
    r"\b(?:applicationSupportDirectory|documentsDirectory|documentDirectory|libraryDirectory|cachesDirectory|temporaryDirectory)\b"
    r"|\b(?:NSTemporaryDirectory|NSHomeDirectory)\(|\bcontainerURL\(forSecurityApplicationGroupIdentifier:"
    r"|\b(?:ModelContainer|NSPersistentContainer|NSPersistentCloudKitContainer)\(|\bSecItemAdd\(|\bNSUbiquitousKeyValueStore\b"
    r"|@AppStorage\(\s*\"|(?i:defaults)\b[^\n]*\bforKey:\s*\"")

# A preference is saved under a key, and the key has to be one that Stores.swift declares.
SAVES_KEY = re.compile(r"\.set\([^\n]*\bforKey:\s*([^\n]*)|@AppStorage\(\s*([^\n]*)")
KEY_NAME = re.compile(r"((?:\w+\.)*)(\w+)\s*[,)]")


def _listed_key(line, lines, release):
    """Whether every key the line saves under is one of `Store.Key`, by that name or by another.

    `key` and `Self.key` are looked up in the same file, and `Other.key` in the files that declare or extend `Other`.
    In the same file, a name that is also given another value could be either, so it does not count.
    """
    for match in SAVES_KEY.finditer(line):
        name = KEY_NAME.match(match.group(1) or match.group(2) or "")
        if not name:
            return False
        owner, key = name.groups()
        if owner == "Store.Key.":
            continue
        here = owner in ("", "Self.")
        kind = re.compile(rf"\b(?:enum|struct|class|actor|extension)\s+{re.escape(owner[:-1].split('.')[-1])}\b")
        places = [lines] if here else [place for place in release.values() if any(kind.search(text) for _, text in place)]
        named = [text for place in places for _, text in place if re.search(rf"\b(?:let|var)\s+{key}\b[^=\n]*=", text)]
        stands = [text for text in named if re.search(r"=\s*Store\.Key\.\w+\s*(?://.*)?$", text)]
        if not stands or (here and len(stands) != len(named)):
            return False
    return True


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
APPLE_FOOTER = ("An [id] names the rule. `python3 tools/readiness.py --explain <id>` explains "
                "the rule. If a line is right as it is, end it with `// allow <id>: <why>`.")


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


SWIFT_TOKEN = re.compile(
    r'(?P<ignored>^[ \t]*#(?:if|elseif|else|endif)\b[^\n]*|//[^\n]*|/\*)'
    r'|(?P<hashes>\#*)(?P<quote>"""|")'
    r'(?:\\(?P=hashes).|(?!(?:\\(?P=hashes)|(?P=quote)(?P=hashes))).)*(?P=quote)(?P=hashes)'
    r'|\w+|[^\s]', re.M | re.S)
SWIFT_COMMENT = re.compile(r'/\*|\*/')
SWIFT_DELIMITERS = {"(": ")", "{": "}", "[": "]"}


def _swift_tokens(text):
    """Yield tokens with file line numbers, skipping comments and compilation directives."""
    end, number = 0, 1
    while match := SWIFT_TOKEN.search(text, end):
        number += text.count("\n", end, match.start())
        token, end = match[0], match.end()
        if token == "/*":
            depth = 1
            for delimiter in SWIFT_COMMENT.finditer(text, end):
                depth += 1 if delimiter[0] == "/*" else -1
                if depth == 0:
                    end = delimiter.end()
                    break
            else:
                return
        elif match["ignored"] is None:
            yield token, number
        number += text.count("\n", match.start(), end)


@functools.lru_cache(maxsize=8)
def _swift_calls(text):
    """Read balanced Swift calls and their modifier chains. Cached, so every rule that reads a file shares one parse."""
    tokens = list(_swift_tokens(text))
    words = [token for token, _ in tokens]
    ends, stack = {}, []
    for index, token in enumerate(words):
        if token in SWIFT_DELIMITERS:
            stack.append(index)
        elif stack and token == SWIFT_DELIMITERS[words[stack[-1]]]:
            ends[stack.pop()] = index

    return tokens, words, ends


def _after_call(words, ends, start):
    if start not in ends or words[start] not in ("(", "{"):
        return start
    end = ends[start] + 1
    if words[start] == "(" and words[end:end + 1] == ["{"] and end in ends:
        end = ends[end] + 1
    while end + 2 in ends and words[end + 1:end + 3] == [":", "{"] and words[end].isidentifier():
        end = ends[end + 2] + 1
    return end


def _modifiers(words, ends, end):
    while end + 2 < len(words) and words[end] == "." and words[end + 1].isidentifier():
        next_end = _after_call(words, ends, end + 2)
        if next_end == end + 2:
            break
        yield end, next_end
        end = next_end


DECLARATIONS = {"func", "struct", "class", "enum", "extension", "protocol", "actor", "init", "case"}


def _joined(words, start, end):
    """The tokens as one string, with a space only between two words, so layout never changes what a rule reads."""
    out, word_before = [], False
    for word in words[start:end]:
        first = word[0]
        if word_before and (first.isalnum() or first == "_"):
            out.append(" ")
        out.append(word)
        word_before = word[-1].isalnum() or word[-1] == "_"
    return "".join(out)


@functools.lru_cache(maxsize=8)
def _call_sites(text):
    """Map each called name to [(first token, token after its closures)], and give every call in order."""
    _, words, ends = _swift_calls(text)
    named, every = {}, []
    for at in range(len(words) - 1):
        word = words[at]
        if (words[at + 1] in ("(", "{") and at + 1 in ends and (word[0].isalpha() or word[0] == "_")
                and (not at or words[at - 1] not in DECLARATIONS)):
            end = _after_call(words, ends, at + 1)
            named.setdefault(word, []).append((at, end))
            every.append((word, at, end))
    return named, every


def _head(words, ends, at):
    """A call's name and parentheses, and the token after them."""
    stop = ends[at + 1] + 1 if words[at + 1] == "(" else at + 1
    return _joined(words, at, stop), stop


def _chain(words, ends, end, closures=False):
    """The modifiers after a call, without their closures unless asked for."""
    return "".join("." + (_joined(words, dot + 1, stop) if closures else _head(words, ends, dot + 1)[0])
                   for dot, stop in _modifiers(words, ends, end))


def _enclosing(words, ends, every, at):
    """The calls whose closures or parentheses hold the token at `at`, nearest first: (name, head, first token, end)."""
    for name, start, end in reversed(every):
        if start < at < end:
            yield name, _head(words, ends, start)[0], start, end


def _whole_calls(text, rule, released, watch):
    """Yield (line, the call as one string, allowed ids) for each call a `where: call` rule reads."""
    named, every = _call_sites(text)
    sites = [site for name in rule["call"].split("|") for site in named.get(name, ())]
    if not sites or (watch and "watchOS" in rule.get("skip", ())):
        return
    tokens, words, ends = _swift_calls(text)
    lines = text.splitlines()
    skipped = [_system_lines(text, system) for system in rule.get("skip", ())]
    across = rule.get("across", "").split("|")
    for at, end in sorted(sites):
        number = tokens[at][1]
        if number not in released or any(systems.get(number) is True for systems in skipped):
            continue
        if "not_inside" in rule and any(re.search(rule["not_inside"], head)
                                        for _, head, _, _ in _enclosing(words, ends, every, at)):
            continue
        if "inside" in rule:
            for name, head, _, _ in _enclosing(words, ends, every, at):
                if name in across:
                    break
                if re.search(rule["inside"], head):
                    break
            else:
                continue
            if name in across:
                continue
        head, stop = _head(words, ends, at)
        whole = rule.get("on") == "all"
        allowed = ALLOW.search(lines[number - 1])
        yield (number, head + (_joined(words, stop, end) if whole else "") + _chain(words, ends, end, closures=whole),
               set(re.split(r"\s*,\s*", allowed[1])) if allowed else set())


# Section dismissed the Haptics Gallery on an iPhone on 2026-12-16. Apple documents Group's modifier behavior at
# https://developer.apple.com/documentation/swiftui/group and explains how ForEach resolves into multiple subviews at
# https://developer.apple.com/videos/play/wwdc2024/10146/. A ForEach in a Form showed the same immediate dismissal at
# https://stackoverflow.com/questions/79782310/swiftui-sheet-closes-immediately-after-being-presented (read 2026-12-16).
# The rule names presentation APIs from https://developer.apple.com/documentation/swiftui/view-presentation
# and related system framework documentation, read 2026-12-16.
def _container_modifiers(text):
    """Read direct modifier chains, jumping over arguments and closures."""
    tokens, words, ends = _swift_calls(text)
    lines = text.splitlines()
    for index, token in enumerate(words):
        if token not in ("Section", "Group", "ForEach"):
            continue
        if index and words[index - 1] == "." and words[max(0, index - 2):index] != ["SwiftUI", "."]:
            continue
        for end, _ in _modifiers(words, ends, _after_call(words, ends, index + 1)):
            number = tokens[end][1]
            allowed = ALLOW.search(lines[number - 1])
            yield number, "." + words[end + 1], set(re.split(r"\s*,\s*", allowed[1])) if allowed else set()


MOTION_RULES = {
    "motion-scroll-overlay": ("A scroll overlay can stay behind when its content moves.",
                              "Use a scroll row or link the overlay and the scroll view to the same pull."),
    "motion-conditional": ("A view can appear or leave in one frame.",
                           "Animate this value on the view that holds both branches."),
    "motion-disabled": ("This transaction turns off animation for a whole view.",
                        "Scope the change to the value that needs an immediate response."),
    "motion-still-spinner": ("A spinner does not turn in a widget or a Live Activity, so it looks stopped.",
                             "Give ProgressView a value or a timerInterval, or show a symbol."),
    "action-unseen": ("This button starts work in a task, and nothing shows that it is running or how it ended.",
                      "Use ActionButton, which shows a spinner while the work runs and a checkmark or the reason when it ends."),
}


GLASS_SOURCES = {
    "glass-in-list": {
        "sentence": "Don’t use Liquid Glass in the content layer.",
        "title": "Human Interface Guidelines: Materials",
        "url": "https://developer.apple.com/design/human-interface-guidelines/materials",
        "checked": "2026-12-20",
    },
    "glass-on-glass": {
        "sentence": "Stacking Liquid Glass elements on top of each other can quickly make the interface feel cluttered and confusing.",
        "title": "Meet Liquid Glass (WWDC25)",
        "url": "https://developer.apple.com/videos/play/wwdc2025/219/",
        "checked": "2026-12-20",
    },
}

# Glass rules need Swift token and closure context that the catalog's regex checks do not provide.
GLASS_RULES = {
    "glass-in-list": ("This puts Liquid Glass on a list or a form, which is content.",
                      "Consider a plain or bordered button. Glass is for controls and bars that float over content."),
    "glass-on-glass": ("This puts Liquid Glass on Liquid Glass.",
                       "Give the glass to one of the two. Controls side by side share one GlassEffectContainer."),
}
# What these show is not part of the view they are written on, so its glass does not lie on that view.
SHOWN_ELSEWHERE = ("alert", "confirmationDialog", "contextMenu", "fullScreenCover", "inspector", "navigationDestination",
                   "popover", "safeAreaBar", "safeAreaInset", "sheet", "swipeActions", "tabViewBottomAccessory", "toolbar")


# A file that declares a widget or a Live Activity, wherever it stands.
WIDGET_CODE = re.compile(r"\b(?:ActivityConfiguration|DynamicIsland|WidgetConfiguration)\b|:\s*Widget\b")


def motion_source(text, widget=False):
    """Find SwiftUI motion faults with a locally visible cause. `widget` says the file is built into a widget."""
    widget = widget or bool(WIDGET_CODE.search(text))
    tokens, words, ends = _swift_calls(text)
    lines = text.splitlines()

    def finding(id, at):
        number = tokens[at][1]
        allowed = ALLOW.search(lines[number - 1])
        if not allowed or id not in re.split(r"\s*,\s*", allowed[1]):
            yield number, id

    def calls(start, end, name):
        for at in range(start, end):
            if words[at:at + 2] == [".", name] and at + 2 in ends:
                yield words[at + 3:ends[at + 2]]

    # Each brace remembers the state declared directly in that scope.
    states = {}
    scopes = []
    for at, word in enumerate(words):
        while scopes and ends[scopes[-1]] <= at:
            scopes.pop()
        if word == "{" and at in ends:
            scopes.append(at)
        if word == "@" and words[at + 1:at + 2] == ["State"] and scopes:
            declaration = at + 2
            while declaration < len(words) and words[declaration] in ("private", "fileprivate", "internal"):
                declaration += 1
            if words[declaration:declaration + 1] == ["var"] and declaration + 1 < len(words):
                states.setdefault(scopes[-1], set()).add(words[declaration + 1])

        # A button whose action is a task: its start, its wait, and its end have nothing on screen of their own.
        if word == "Button" and (not at or words[at - 1] != "."):
            start, action = at + 1, None
            if words[start:start + 1] == ["("] and start in ends:
                action = next((i + 2 for i in range(start + 1, ends[start]) if words[i:i + 3] == ["action", ":", "{"]), None)
                start = ends[start] + 1
            if action is None and words[start:start + 1] == ["{"]:
                action = start
            if action is not None and words[action + 1:action + 3] == ["Task", "{"]:
                yield from finding("action-unseen", at)

        # A spinner: no value, no timer, and not drawn as a bar.
        if widget and word == "ProgressView" and at + 1 in ends and (not at or words[at - 1] != "."):
            spins = words[at + 1] == "{" or ends[at + 1] == at + 2 or words[at + 2].startswith('"')
            if spins and ".progressViewStyle(.linear)" not in _chain(words, ends, _after_call(words, ends, at + 1)):
                yield from finding("motion-still-spinner", at)

        if word in ("List", "ScrollView"):
            chain = list(_modifiers(words, ends, _after_call(words, ends, at + 1)))
            for modifier, end in chain:
                if words[modifier + 1] != "overlay":
                    continue
                start = modifier + 2
                if words[start] == "(" and words[ends[start] + 1:ends[start] + 2] == ["{"]:
                    start = ends[start] + 1
                visible = ("if", "switch", "Text", "Label", "Button", "ContentUnavailableView", "ProgressView")
                if start + 1 >= end or words[start + 1] not in visible:
                    continue
                moves = list(calls(start, end, "moves"))
                reports = [args for begin, stop in chain for args in calls(begin, stop, "reportsPull")]
                if not moves or any(args[:2] != ["with", ":"] or ["to", ":", *args[2:]] not in reports for args in moves):
                    yield from finding("motion-scroll-overlay", modifier)

        if words[at:at + 3] in (["disablesAnimations", "=", "true"], ["animation", "=", "nil"]) and at:
            if words[at - 1] == "." and (word == "disablesAnimations" or any(
                words[start - 2:start] == [".", "transaction"] for start in scopes if start >= 2
            )):
                yield from finding("motion-disabled", at)

        if word not in ("if", "switch") or not scopes:
            continue
        # A branch directly inside a view body or a view builder makes a visible change.
        # Calls such as sheets and button actions have their own rules and are left to review.
        block = scopes[-1]
        owner = next((scope for scope in reversed(scopes) if scope in states), None)
        if owner is None or at + 2 >= len(words):
            continue
        condition = at + 1 + (words[at + 1] == "!")
        if words[condition] not in states[owner] or words[condition + 1] != "{":
            continue
        starts_body = words[max(0, block - 5):block] == ["var", "body", ":", "some", "View"]
        builder = words[block - 1] if block else ""
        if not starts_body and builder not in ("Group", "VStack", "HStack", "ZStack", "List", "ScrollView", "Form", "Section"):
            continue
        chain = list(_modifiers(words, ends, ends[block] + 1))
        name = words[condition]
        if any(name in args for start, end in chain for method in ("phaseMotion", "animation")
               for args in calls(start, end, method)):
            continue
        yield from finding("motion-conditional", at)


def glass_source(text):
    """Find Liquid Glass that the code itself shows is on a list, a form, or other glass. Glass that reaches a view
    through a helper or another type is left to review."""
    tokens, words, ends = _swift_calls(text)
    lines = text.splitlines()

    def glass(at):
        """The glass the modifier at `at` gives: "effect", "button", or None."""
        if words[at + 2:at + 3] != ["("] or at + 2 not in ends:
            return None
        args = words[at + 3:ends[at + 2]]
        if words[at + 1] == "glassEffect" and args != [".", "identity"]:
            return "effect"
        if words[at + 1] == "buttonStyle" and args[:2] in ([".", "glass"], [".", "glassProminent"]):
            return "button"
        return None

    def presented_content(start, end, argument):
        """The NavigationLink destination or Menu content that opens separately."""
        if start == end:
            return end, end
        closure = start
        has_value = False
        if words[start] == "(" and start in ends:
            closure = ends[start] + 1
            at = start + 1
            while at < closure - 1:
                if words[at:at + 2] == [argument, ":"]:
                    stop = at + 2
                    while stop < closure - 1 and words[stop] != ",":
                        stop = ends.get(stop, stop) + 1
                    return at + 2, stop
                if argument == "destination" and words[at:at + 2] == ["value", ":"]:
                    has_value = True
                at = ends.get(at, at) + 1
        if not has_value and closure < end and words[closure] == "{" and closure in ends:
            return closure, ends[closure] + 1
        return end, end

    def inside(start, end):
        """Each glass modifier written inside a call, leaving out what the call only presents."""
        at = start
        while at < end:
            if words[at] == "." and at + 1 < end and words[at + 1] in SHOWN_ELSEWHERE:
                at = max(_after_call(words, ends, at + 2), at + 2)
            elif words[at] in ("Menu", "NavigationLink"):
                call_end = _after_call(words, ends, at + 1)
                argument = "content" if words[at] == "Menu" else "destination"
                content, after_content = presented_content(at + 1, call_end, argument)
                yield from inside(at + 1, content)
                yield from inside(after_content, call_end)
                at = call_end
            else:
                if words[at] == "." and at + 1 < end and glass(at):
                    yield at
                at += 1

    found = set()
    for at, word in enumerate(words):
        if at and words[at - 1] in (".", "extension") and words[max(0, at - 2):at] != ["SwiftUI", "."]:
            continue
        end = _after_call(words, ends, at + 1)
        if end == at + 1 or not word.isidentifier():
            continue
        modifiers = list(_modifiers(words, ends, end))
        chain = [(modifier, glass(modifier)) for modifier, _ in modifiers]
        attached = [place for modifier, stop in modifiers if words[modifier + 1] in ("overlay", "background")
                    for place in inside(modifier + 2, stop)]
        if word in ("List", "Form"):
            found.update((place, "glass-in-list") for place in inside(at + 1, end))
            found.update((place, "glass-in-list") for place, kind in chain if kind)
            found.update((place, "glass-in-list") for place in attached)
        # A glass button style counts on the button itself. On a container it only styles the buttons inside.
        layers = [place for place, kind in chain if kind == "effect" or (kind == "button" and word == "Button")]
        if layers:
            nested = inside(at if word in ("Menu", "NavigationLink") else at + 1, end)
            found.update((place, "glass-on-glass") for place in [*layers[1:], *nested, *attached])

    for at, rule_id in sorted(found):
        number = tokens[at][1]
        allowed = ALLOW.search(lines[number - 1])
        if not allowed or rule_id not in re.split(r"\s*,\s*", allowed[1]):
            yield number, rule_id


CONTROL_RULES = {
    "control-unnamed": ("This control has no name on screen: iOS draws no label for it, and nothing around it says what it is.",
                        "Put its name beside it with Text or LabeledContent."),
    "focus-hidden": ("This hides where typing or the keyboard's focus is.",
                     "Keep the system's focus effect and the caret. Draw your own only where the focus stays visible."),
}
SOURCE_RULES = {**MOTION_RULES, **CONTROL_RULES, **GLASS_RULES}
CONTAINERS = {"VStack", "HStack", "ZStack", "LazyVStack", "LazyHStack", "Grid", "GridRow", "Form", "List", "Section", "Group",
              "GroupBox", "LabeledContent"}
WORDS = ("Text", "Label", "LabeledContent")


def control_source(text):
    """Find a control with no name on screen, and a focus or a caret the code hides."""
    named, every = _call_sites(text)
    tokens, words, ends = _swift_calls(text)
    lines = text.splitlines()

    def finding(id, at):
        number = tokens[at][1]
        allowed = ALLOW.search(lines[number - 1])
        if not allowed or id not in re.split(r"\s*,\s*", allowed[1]):
            yield number, id

    for at, end in named.get("focusEffectDisabled", ()):
        if _head(words, ends, at)[0] != "focusEffectDisabled(false)":
            yield from finding("focus-hidden", at)
    for name in ("TextField", "TextEditor", "SecureField"):
        for at, end in named.get(name, ()):
            if ".tint(.clear)" in _chain(words, ends, end):
                yield from finding("focus-hidden", at)

    for name in ("Slider", "Toggle", "Picker", "Stepper", "DatePicker", "TextField"):
        for at, end in named.get(name, ()):
            # iOS draws no label for a Slider. Another control loses its label to `.labelsHidden()`.
            if name != "Slider" and ".labelsHidden()" not in _chain(words, ends, end):
                continue
            if name == "Slider" and "minimumValueLabel:" in _joined(words, at, end):
                continue
            around = []
            for outer, head, start, stop in _enclosing(words, ends, every, at):
                if outer == "accessibilityRepresentation":
                    around = []
                    break
                if outer in CONTAINERS:
                    around.append((outer, head, start, stop))
            # With no container in this file, the screen that shows the control may name it, so it is left to a person.
            if around and not any(
                outer == "LabeledContent" or (outer == "Section" and re.match(r"Section\((?!isExpanded:|footer:)", head))
                or any(start < other < stop and not at <= other < end for word in WORDS for other, _ in named.get(word, ()))
                for outer, head, start, stop in around
            ):
                yield from finding("control-unnamed", at)


@functools.lru_cache(maxsize=256)
def _in_app(pattern, app):
    """Whether the rest of the app answers a rule. The answer is the same for each file of one app, so it is looked for once."""
    return re.search(pattern, app) is not None


def apple_source(text, rules, deprecations=(), watch=False, app="", test=False):
    """Yield (line number, rule id, problem, fix) for each line of Swift that breaks one of Apple's rules.

    `rules` come from Apple's guidance and `deprecations` from the Xcode SDK. `watch` says the
    file is built into a watch app, for the rules that apply to Apple Watch only. `app` is the
    rest of the app's code and settings, for a rule that another file can answer. `test` says the
    file is a test's, which no person sees."""
    release = list(_release_lines(text))
    lines = list(_code(release))
    literals = dict(_quoted(release, include_noncopy=True))
    raw = "\n".join(line for _, line in release)
    code = "\n".join(line for _, line, _ in lines)
    strings = "\n".join(literals.values())
    released = {number for number, _ in release}
    systems = _system_lines(text, "watchOS")
    for rule in rules:
        if rule["files"] != "swift" or (test and "tests" in rule.get("skip", ())):
            continue
        if ("with" in rule and not re.search(rule["with"], raw)) or ("without" in rule and re.search(rule["without"], raw)):
            continue
        if "without_in_app" in rule and (re.search(rule["without_in_app"], code) or _in_app(rule["without_in_app"], app)):
            continue
        in_strings = rule.get("in_strings")
        if rule.get("where") == "container-modifier":
            candidates = _container_modifiers(text)
        elif rule.get("where") == "call":
            candidates = _whole_calls(text, rule, released, watch)
        # A match within one line is also a match in all of them together, unless the pattern looks around it. So a file
        # that holds no match is read once, not once a line.
        elif "(?" not in rule["pattern"] and not re.search(rule["pattern"], strings if in_strings else code, re.M):
            continue
        else:
            candidates = lines
        for number, line, allowed in candidates:
            subject = literals.get(number, "") if in_strings else line
            if rule["id"] in allowed or not re.search(rule["pattern"], subject):
                continue
            if rule.get("where") == "watchos" and not (systems.get(number) is True or (systems.get(number) is None and watch)):
                continue
            yield number, rule["id"], f"code {rule['problem']}.", rule["instead"]
    imports = set(IMPORT.findall(text))
    for rule in deprecations:
        if (rule["imports"] and not imports & set(rule["imports"])) or imports & set(rule["unless"]) or rule["word"] not in code:
            continue
        for number, line, allowed in lines:
            if rule["id"] not in allowed and rule["word"] in line and re.search(rule["pattern"], line):
                yield number, rule["id"], f"{rule['symbol']} is deprecated, and no build reports it.", rule["instead"]


def apple_project(texts, rules):
    """Yield (path, line number, rule id, problem, fix) for each project setting that breaks one of Apple's rules.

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
                    yield path, number, rule["id"], f"the project {rule['problem']}.", rule["instead"]


def apple_rules(root, rules, sources):
    """Hold the app's Swift files and project settings to Apple's rules."""
    catalog = rules.get("apple", [])
    deprecations = rules.get("deprecations", {}).get("rules", [])
    has_watch = any(path.is_dir() and path.name.startswith("Watch") for path in root.iterdir())
    swift = {path: path.read_text(encoding="utf-8", errors="replace") for path in sources}
    texts = {path.relative_to(root).as_posix(): path.read_text(encoding="utf-8", errors="replace")
             for pattern in PROJECT_FILES for path in _app_files(root, pattern)}
    entitlements = [path.read_text(encoding="utf-8", errors="replace") for path in _app_files(root, "*.entitlements")]
    app = "\n".join([line for text in swift.values() for _, line, _ in _code(_release_lines(text))]
                    + list(texts.values()) + entitlements)
    pages = {rule["id"]: rule["source"] for rule in catalog}

    def finding(rule_id, relative, number, problem, fix):
        level = "note" if rule_id in GLASS_RULES else "fail"
        return Finding(rule_id, problem, fix, level=level, rule=True, file=relative, line=number,
                       source=GLASS_SOURCES.get(rule_id, pages.get(rule_id)), shown=RULE_LINE)

    found = []
    for path, text in swift.items():
        relative = path.relative_to(root)
        watch = any(part.startswith("Watch") for part in relative.parts[:-1]) or (has_watch and relative.parts[0] == "Shared")
        widget = any(part.endswith("Widgets") for part in relative.parts[:-1])
        for number, rule_id in (*motion_source(text, widget), *glass_source(text), *control_source(text)):
            problem, fix = SOURCE_RULES[rule_id]
            found.append(finding(rule_id, relative.as_posix(), number, problem, fix))
        test = any(part.endswith("Tests") for part in relative.parts[:-1])
        for number, rule_id, problem, fix in apple_source(text, catalog, deprecations, watch, app, test):
            # ThemeLoading owns Reduce Motion for the vendored indicators and never shows them when it is on.
            if rule_id == "reduce-motion" and relative.parent == Path(
                "Packages/ActivityIndicatorView/Sources/ActivityIndicatorView/Indicators"
            ):
                continue
            found.append(finding(rule_id, relative.as_posix(), number, problem, fix))
    for relative, number, rule_id, problem, fix in apple_project(texts, catalog):
        found.append(finding(rule_id, relative, number, problem, fix))
    return found


def explain(root, rule_id):
    """Print why a rule exists and how to pass it. Returns the exit code."""
    rules = read_data(root, RULES, []) or {}
    if rule_id in SOURCE_RULES:
        print(" ".join(SOURCE_RULES[rule_id]))
        if rule_id in GLASS_SOURCES:
            source = GLASS_SOURCES[rule_id]
            print(f'Apple says: "{source["sentence"]}"\n  {source["title"]}, read {source["checked"]}\n  {source["url"]}')
        return 0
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


def _first(root, release, pattern):
    """Where the first single line that matches stands, as a finding's file and line, or neither."""
    for path, lines in release.items():
        for number, line in lines:
            if re.search(pattern, line):
                return {"file": path.relative_to(root).as_posix(), "line": number}
    return {}


def app_settings(root, rules, plan, gates, report):
    """Check app code against its purpose strings, entitlements, privacy manifest, logging, and network rules."""
    sources = list(_app_files(root, "*.swift"))
    if not sources:
        report.not_run("app-code", "The project has no Swift files")
        return []
    found = []

    def text_of(*patterns):
        return "\n".join(path.read_text(encoding="utf-8", errors="replace")
                         for pattern in patterns for path in _app_files(root, pattern))

    settings = text_of("*.pbxproj", "Info.plist")
    entitlements = text_of("*.entitlements")
    manifests = list(_app_files(root, "PrivacyInfo.xcprivacy"))
    reasons, collected, tracking = set(), {}, None  # collected and tracking name the manifest that says so
    for path in manifests:
        at = path.relative_to(root).as_posix()
        try:
            data = plistlib.loads(path.read_bytes())
            for item in data.get("NSPrivacyAccessedAPITypes", []):
                if item.get("NSPrivacyAccessedAPITypeReasons"):
                    reasons.add(item.get("NSPrivacyAccessedAPIType"))
            for item in data.get("NSPrivacyCollectedDataTypes", []):
                collected.setdefault(item.get("NSPrivacyCollectedDataType"), at)
            tracking = tracking or (at if data.get("NSPrivacyTracking") is True else None)
        except (OSError, ValueError, AttributeError, plistlib.InvalidFileException, ExpatError) as exc:
            found.append(Finding("unreadable-privacy-manifest", f"Cannot read {path.relative_to(root)}: {exc}",
                                 "Fix the property list so it can be read.", file=at))
    if not manifests:
        found.append(Finding("privacy-manifest-missing", "Missing PrivacyInfo.xcprivacy: every app target needs a privacy manifest",
                             "Add a PrivacyInfo.xcprivacy file to each app target."))

    release = {}
    for path in sources:
        release[path] = list(_release_lines(path.read_text(encoding="utf-8", errors="replace")))
    code = "\n".join(line for lines in release.values() for _, line in lines)

    for rule in rules["purpose_strings"]:
        key = rule["key"]
        if re.search(rule["pattern"], code) and not re.search(
                rf"INFOPLIST_KEY_{key}\s*=\s*\"?[^\";\s]|<key>{key}</key>\s*<string>\s*[^<\s]", settings):
            found.append(Finding(
                "purpose-string-missing", f"Code asks for access that needs {key}, but no Info.plist purpose string sets it",
                f"Set {key} to a sentence that says why the app needs the access, in Info.plist or as the "
                f"INFOPLIST_KEY_{key} build setting.", subject=key, **_first(root, release, rule["pattern"])))
    for rule in rules["required_reason_apis"]:
        if re.search(rule["pattern"], code) and manifests and rule["category"] not in reasons:
            found.append(Finding(
                "required-reason-api", "Code uses a required-reason API",
                f"Declare {rule['category']} with a reason in PrivacyInfo.xcprivacy.", subject=rule["category"],
                shown="{problem}: declare {subject} with a reason in PrivacyInfo.xcprivacy",
                **_first(root, release, rule["pattern"])))
    layout = {path: [(number, line) for number, line in lines if not NOT_LAYOUT.search(line)] for path, lines in release.items()}
    layout_code = "\n".join(line for lines in layout.values() for _, line in lines)
    for rule in rules.get("layout", []):
        if re.search(rule["pattern"], layout_code):
            found.append(Finding(
                "layout", f"Code {rule['problem']}, which breaks when the app resizes.",
                f"{rule['instead']} If the line does not choose a layout, end it with `// not layout: <why>`.",
                shown="{problem} {fix}", **_first(root, layout, rule["pattern"])))
    for rule in rules["info_plist"]:
        key = rule["key"]
        if re.search(rule["detect"], code) and not re.search(rf"INFOPLIST_KEY_{key}\b|<key>{key}</key>", settings):
            found.append(Finding(
                "info-plist-key-missing", f"Code uses the {rule['module']} module's API, but Info.plist does not set {key}",
                f"Set {key} in Info.plist or as the INFOPLIST_KEY_{key} build setting.", subject=key,
                **_first(root, release, rule["detect"])))
    for rule in rules["capabilities"]:
        if re.search(rule["detect"], code):
            for key in rule["entitlements"]:
                if key not in entitlements:
                    found.append(Finding(
                        "entitlement-missing", f"Code uses {rule['name']}, but no .entitlements file sets {key}",
                        f"Set {key} in the app's .entitlements file.", subject=key, **_first(root, release, rule["detect"])))

    # The privacy manifest and product.json must say the same thing, so the site's privacy page is true.
    declared = {item["manifest_key"]: item for item in plan["privacy"]["collected"]}
    for key in sorted(filter(None, set(collected) - set(declared))):
        found.append(Finding(
            "privacy-data-undeclared", f"PrivacyInfo.xcprivacy declares {key}, but {SPEC} does not",
            f"Add the matching data type under data in {SPEC}, or take it out of PrivacyInfo.xcprivacy.",
            subject=key, file=collected[key], shown="{problem}: add it under data in " + SPEC))
    # The first run's code stores what its questions ask, so its data is in the manifest before any gate is done.
    stored = {item["manifest_key"] for item in declared.values()
              if any(source.startswith("first-run ") for source in item.get("declared_by", []))}
    for key in sorted(stored - set(collected)):
        found.append(Finding(
            "first-run-data-missing", f"PrivacyInfo.xcprivacy does not declare {key}, but the first run stores it",
            f"Run the factory's update, or add {key} to NSPrivacyCollectedDataTypes in PrivacyInfo.xcprivacy.",
            subject=key, file=manifests[0].relative_to(root).as_posix() if manifests else None, shown="{problem}. {fix}"))
    if tracking and not plan["privacy"]["tracking"]:
        found.append(Finding(
            "privacy-tracking-undeclared", f"PrivacyInfo.xcprivacy sets NSPrivacyTracking, but {SPEC} declares no tracking",
            f"Mark the data that tracks with tracking: true under data in {SPEC}, or set NSPrivacyTracking to false.",
            subject="NSPrivacyTracking", file=tracking))
    if manifests and any(gate[0] == "privacy" and gate[2] == "done" for gate in gates):
        for key, item in declared.items():
            if item["in_app_manifest"] and key not in collected:
                found.append(Finding(
                    "privacy-data-missing",
                    f"The privacy gate is done, but PrivacyInfo.xcprivacy does not declare {key} ({item['label']})",
                    f"Add {key} to NSPrivacyCollectedDataTypes in PrivacyInfo.xcprivacy, or set the privacy gate back to open.",
                    subject=key, file=manifests[0].relative_to(root).as_posix()))

    for path, lines in release.items():
        for number, text in _quoted(lines):
            for rule in rules.get("copy", []):
                if re.search(rule["pattern"], text):
                    # A rule fails the check only when it quotes the Apple sentence that states it. The
                    # rest is advice a builder may decline. A rule with no source is from before rules
                    # named one, when every match failed.
                    fails = rule.get("apple") or "source" not in rule
                    found.append(Finding(
                        "copy" if fails else "copy-advice", f"text {rule['problem']}.",
                        f"{rule['instead']} If people never see this text, end the line with `// not copy: <why>`.",
                        level="fail" if fails else "note", file=path.relative_to(root).as_posix(), line=number,
                        source={"url": rule["source"]} if rule.get("apple") and "source" in rule else None,
                        shown="{file}:{line}: {problem} {fix}"))
    found.extend(apple_rules(root, rules, sources))
    stores = {path for path, lines in release.items()
              if path.name == "Stores.swift" and any(STORE_LIST.search(line) for _, line in lines)}
    for path, lines in release.items() if stores else ():
        for number, line in lines:
            if path not in stores and (KEEPS.search(line) or not _listed_key(line, lines, release)) and not NOT_STORED.search(line):
                found.append(Finding(
                    "store-unlisted", "Code keeps something outside the list of stores in Stores.swift.",
                    "Declare it there and use that name or folder, or end the line with `// not stored: <why>`.",
                    file=path.relative_to(root).as_posix(), line=number, shown="{file}:{line}: {problem} {fix}"))
    for path, lines in release.items():
        for number, line in lines:
            at = {"file": path.relative_to(root).as_posix(), "line": number}
            if CONSOLE_OUTPUT.search(line):
                found.append(Finding("console-output", "Shipped code calls print or NSLog.",
                                     "Use Logger, not print or NSLog, in shipped code.",
                                     shown="{file}:{line}: use Logger, not print or NSLog, in shipped code", **at))
            if LAUNCH_SWITCH.search(line):
                found.append(Finding("launch-switch", "Shipped code reads launch arguments or the environment.",
                                     "Read them only inside #if DEBUG or #if MEASURE.",
                                     shown="{file}:{line}: read launch arguments or environment only inside #if DEBUG or #if MEASURE",
                                     **at))
            if PLAIN_HTTP.search(line):
                found.append(Finding("plain-http", "Shipped code opens a plain http address.", "Use https.",
                                     shown="{file}:{line}: use https, not http", **at))
    for path in _app_files(root, "*.plist"):
        if ARBITRARY_LOADS.search(path.read_text(encoding="utf-8", errors="replace")):
            found.append(Finding("arbitrary-loads", "NSAllowsArbitraryLoads turns off App Transport Security",
                                 "Remove the key, so App Transport Security stays on.", subject="NSAllowsArbitraryLoads",
                                 file=path.relative_to(root).as_posix(), shown="{file}: {problem}"))
    report.ran("app-code")
    return found


def read_gates(root, report):
    """Return [(id, question, status)]. A done gate without existing evidence is a structure error."""
    try:
        data = json.loads((root / GATES).read_text(encoding="utf-8"))
        items = data["gates"]
        if not isinstance(items, list):
            raise TypeError("gates is not an array")
    except (OSError, ValueError, KeyError, TypeError) as exc:
        report.findings.append(Finding(
            "unreadable-data", f"{GATES}: {exc}",
            "Fix the file so it holds a gates array, or restore it from version control.", file=GATES))
        report.not_run("gates", f"{GATES} could not be read")
        return []

    def wrong(identifier, problem, fix, subject=None):
        report.findings.append(Finding(identifier, problem, fix, file=GATES, subject=subject))

    gates = []
    for index, gate in enumerate(items):
        where = f"{GATES} gate {index + 1}"
        if not isinstance(gate, dict) or not all(isinstance(gate.get(key), str) for key in ("id", "question", "status")):
            wrong("invalid-gate", f"{where}: needs string id, question, and status", "Give the gate a string id, question, and status.")
            continue
        evidence = gate.get("evidence", [])
        named, subject = f"{where} ({gate['id']})", gate["id"] or None
        if gate["status"] not in STATUSES:
            wrong("invalid-gate", f"{named}: status must be one of {', '.join(STATUSES)}",
                  f"Set the status to one of {', '.join(STATUSES)}.", subject)
        elif not isinstance(evidence, list) or not all(isinstance(item, str) for item in evidence):
            wrong("invalid-gate", f"{named}: evidence must be an array of paths", "Make evidence an array of paths.", subject)
        elif gate["status"] == "done":
            if not evidence:
                wrong("gate-without-evidence", f"{named}: done needs at least one evidence path",
                      "Add an evidence path to the gate, or set its status back to open.", subject)
            for item in evidence:
                if not (root / item).exists():
                    wrong("gate-evidence-missing", f"{named}: evidence not found: {item}",
                          "Add the evidence file at that path, correct the path, or set the status back to open.", subject)
        gates.append((gate["id"], gate["question"], gate["status"]))
    report.ran("gates")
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
            raise ValueError("OpenStep projects require macOS plutil or an XML property list") from None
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


def encryption_blockers(root, project_path, report):
    relative = project_path.relative_to(root).as_posix()

    def unread(problem):
        return Finding("encryption-not-scanned", problem, f"Check {relative} and {ENCRYPTION_CHECKLIST}.", file=relative)

    try:
        configurations = list(_shipping_encryption(root, project_path))
        decisions = _encryption_decisions(root)
    except (OSError, ValueError, LookupError, TypeError, AttributeError, RuntimeError,
            plistlib.InvalidFileException, ExpatError, subprocess.CalledProcessError) as exc:
        report.not_run("encryption", f"{relative} or {ENCRYPTION_CHECKLIST} could not be read ({exc})")
        return [unread(f"Encryption: not scanned. Check {project_path.relative_to(root)} and the release checklist ({exc}).")]
    if not configurations:
        report.not_run("encryption", "No shipping app configuration was found")
        return [unread("Encryption: not scanned. Could not find a shipping app configuration.")]
    found, unresolved = [], []
    for target, config, sdk, answer, error in configurations:
        where = f"{target} {config}"
        decision = decisions.get(f"{target} / {config}", decisions.get(""))
        if decision not in ("YES", "NO"):
            found.append(Finding(
                "encryption-decision-missing", f"{where} has no reviewed encryption decision",
                f"Record a reviewed encryption decision for {where} in {ENCRYPTION_CHECKLIST}.",
                subject=where, file=ENCRYPTION_CHECKLIST, shown="{fix}"))
        if error:
            unresolved.append(where)
            found.append(Finding(
                "encryption-not-scanned",
                f"Encryption: not scanned. {where} has no resolved {ENCRYPTION_KEY} for {sdk or 'the archive'} ({error}).",
                f"Give {where} a Boolean {ENCRYPTION_KEY} that resolves, as a build setting or in its Info.plist.",
                subject=where, file=relative))
        elif decision in ("YES", "NO") and answer != decision:
            found.append(Finding(
                "encryption-mismatch", f"{where} sets {ENCRYPTION_KEY} to {answer} for {sdk}.",
                f"Match the reviewed {decision} in {ENCRYPTION_CHECKLIST}.",
                subject=where, file=relative, shown="{problem} {fix}"))
    if unresolved:
        report.not_run("encryption", f"Not resolved for {', '.join(dict.fromkeys(unresolved))}")
    else:
        report.ran("encryption")
    return list(dict.fromkeys(found))


def _open_gate(gate):
    identifier, question, _ = gate
    return Finding("gate-open", f"Gate {identifier} is open: {question}",
                   f"Answer the question, add its evidence paths, and set the gate to done in {GATES}.",
                   subject=identifier or None, file=GATES)


def release_blockers(root, report):
    """What stops an upload to App Store Connect, each with its fix.

    `make check` passes on a new app. This list is long on a new app on purpose: every line is
    a placeholder the starter wrote or a decision only the builder can make."""
    found = []
    plan = read_data(root, PLAN, [])  # `inspect` has reported a plan it cannot read
    if plan is None:
        report.not_run("listing", f"{PLAN} could not be read, so the bundle id and the store links were not checked")
    else:
        bundle_id = plan.get("product", {}).get("bundle_id", "")
        if EXAMPLE_DOMAIN.match(bundle_id):
            found.append(Finding(
                "bundle-id-example", f"The bundle id is {bundle_id}.",
                "Set product.bundle_id in product.json to a reverse domain you own, then run the factory's update. "
                "It can never change after the first upload.", subject="product.bundle_id", file=SPEC, shown="{problem} {fix}"))
        links = plan.get("links", {})
        # App Store Connect requires both URLs for an iPhone, iPad, or Mac app.
        for key, name in (("support", "Support URL"), ("privacy", "Privacy Policy URL")):
            url = links.get(key, "")
            if not url or EXAMPLE_DOMAIN.match(url):
                found.append(Finding(
                    "store-link-missing", f"App Store Connect needs a {name}; links.{key} in product.json is {url or 'empty'}.",
                    "Publish the page from the product's site, then set the link.",
                    subject=f"links.{key}", file=SPEC, shown="{problem} {fix}"))
        if any(sensor.get("id") == "trackpad" for sensor in plan.get("sensors", ())):
            found.append(Finding(
                "private-framework",
                "The trackpad sensor reads Apple's private MultitouchSupport framework. App Review rejects apps that do.",
                "Remove sensors.trackpad from product.json, or ship outside the App Store with Developer ID.",
                subject="sensors.trackpad", file=SPEC, shown="{problem} {fix}"))
        report.ran("listing")
    if not (root / PLACEHOLDERS).is_file():
        report.not_run("placeholders", f"The project has no {PLACEHOLDERS}, so no starter art is recorded")
    elif (record := read_data(root, PLACEHOLDERS, found)) is None:
        report.not_run("placeholders", f"{PLACEHOLDERS} could not be read")
    else:
        layers = []
        for relative, digest in record.items():
            path = root / relative
            if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
                continue
            icon, _, layer = relative.partition(".icon/")
            if layer:
                layers.append((icon + ".icon", layer))
            else:
                found.append(Finding("placeholder-art", f"{relative} is still the starter's placeholder.",
                                     "Replace it with your own artwork.", file=relative, shown="{problem} {fix}"))
        for icon in sorted({icon for icon, _ in layers}):
            files = ", ".join(layer for holder, layer in layers if holder == icon)
            found.append(Finding(
                "placeholder-icon", f"{icon} still holds the starter's placeholder ({files}).",
                "Design the icon in Icon Composer, and run `make icon-preview` to see every appearance.",
                file=icon, shown="{problem} {fix}"))
        report.ran("placeholders")
    catalog = root / PRODUCT_CATALOG
    if catalog.is_file() and (samples := SAMPLE_PRODUCT_ID.findall(catalog.read_text(encoding="utf-8", errors="replace"))):
        found.append(Finding(
            "placeholder-art", f"{PRODUCT_CATALOG} still lists the starter's sample product ids ({', '.join(samples)}).",
            "Replace each one with a product id from App Store Connect, and change AppTests/Products.storekit to match.",
            file=PRODUCT_CATALOG, shown="{problem} {fix}"))
    found.extend(encryption_blockers(root, root / "App.xcodeproj" / "project.pbxproj", report))
    found.extend(_open_gate(gate) for gate in report.gates if gate[2] != "done")
    return found


def run(root, mode, strict):
    """Run one mode, "check", "release", or "secrets". Return the report, the secret scan, and the exit code."""
    report = Report(CHECKS[mode])
    scan = tracked_secrets(root)
    if scan.unavailable:
        report.not_run("secret-scan", scan.unavailable)
    else:
        report.ran("secret-scan")
    if mode == "secrets":
        report.findings.extend(scan.findings)
        # A scan that could not run is not a pass. 3 tells a caller it did not run.
        return report, scan, 1 if scan.findings else (3 if scan.unavailable else 0)
    inspect(root, report)
    report.findings.extend(scan.findings)
    if mode == "release":
        report.findings.extend(release_blockers(root, report))
        if scan.unavailable:
            report.findings.append(Finding(
                "secret-scan-not-run", f"The tracked secret scan did not run ({scan.unavailable})",
                "Complete the tracked secret scan before release.", shown="{fix}"))
        return report, scan, 1 if report.failures() else 0
    failed = bool(report.failures())
    open_gates = [gate for gate in report.gates if gate[2] != "done"]
    if strict:
        report.findings.extend(_open_gate(gate) for gate in open_gates)
    return report, scan, 2 if failed else (1 if strict and open_gates else 0)


def printed(findings):
    """Each finding's line, with the footer after the last one from Apple's rules."""
    lines = [item.prose() for item in findings]
    rules = [index for index, item in enumerate(findings) if item.rule]
    if rules:
        lines.insert(rules[-1] + 1, APPLE_FOOTER)
    return lines


def print_report(report, mode, scan):
    """The lines a person reads."""
    summary = f"Tracked secret scan: {scan.summary()}"
    if mode != "check":
        print(summary)
    if mode == "secrets":
        for finding in report.findings:
            print(f"  - {finding.prose()}")
        return
    for note in report.findings:
        if note.level == "note":
            print(f"  - Note. {note.prose()}")
    if mode == "release":
        blockers = report.failures()
        for line in printed(blockers):
            print(f"  - {line}")
        print(f"Release: {len(blockers)} to do." if blockers else "Release: nothing in the files stops an upload. "
              "docs/release/CHECKLIST.md lists what App Store Connect asks for.")
        print_off(report.off)
        return
    errors = [item for item in report.failures() if item.id != "gate-open"]  # the gates have their own list below
    if errors:
        print("Structure: FAIL")
        for line in printed(errors):
            print(f"  - {line}")
    else:
        print(("Structure: checked" if scan.unavailable else "Structure: PASS") + (", with rules off" if report.off else ""))
    print_off(report.off)
    gates = report.gates
    open_gates = [gate for gate in gates if gate[2] != "done"]
    print(f"Gates: {len(gates) - len(open_gates)} of {len(gates)} done ({GATES})")
    for gate_id, _, status in gates:
        print(f"  [{'x' if status == 'done' else ' '}] {gate_id}")
    if open_gates:
        print(f"Next: {open_gates[0][0]} - {open_gates[0][1]}")
    print("A done gate is only as true as its evidence files. This check does not run a build or approve a release.")
    print(summary)


def document(report, mode, code):
    """What `--json` prints. core/contracts/findings.schema.json in the factory holds its shape."""
    checks = [{"id": name, "state": "ran"} if reason is None else {"id": name, "state": "not_run", "reason": reason}
              for name, reason in report.checks.items()]
    checks += [{"id": rule_id, "state": "off", "reason": why} for rule_id, why in report.off.items()]
    found = {"schema_version": 1, "mode": mode, "exit_code": code,
             "findings": [item.record() for item in report.findings], "checks": checks}
    # Gates that were not read are left out, so an empty list only ever means there are none.
    if "gates" in report.checks and report.checks["gates"] is None:
        found["gates"] = [{"id": gate_id, "question": question, "status": status} for gate_id, question, status in report.gates]
    return found


EXIT_CODES = """\
exit codes:
  0  nothing fails. A note does not fail. A check that did not run can still exit 0, so read what ran.
  1  --release: something stops an upload. --strict: a gate is open. --scan-secrets: a secret is tracked.
  2  the check without --release or --scan-secrets failed. Also: --explain names no rule, or a bad option.
  3  --scan-secrets: the scan did not run.
--json exits with the same codes and repeats the code as exit_code. make reports any failure as its own 2.
"""


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, epilog=EXIT_CODES, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--strict", action="store_true", help="also fail while any gate in docs/quality/gates.json is open")
    parser.add_argument("--release", action="store_true",
                        help="list everything that stops an App Store upload, and fail while anything does")
    parser.add_argument("--scan-secrets", action="store_true", help="run only the tracked secret scan")
    parser.add_argument("--json", action="store_true",
                        help="print the findings, what each check did, and the gates as one JSON document")
    parser.add_argument("--explain", metavar="ID",
                        help="print Apple's sentence, its page, and passing code for a rule `make check` reported")
    args = parser.parse_args(argv)
    root = args.project.resolve()
    if args.explain:
        if args.json:
            parser.error("--json prints findings and --explain prints a rule, so they do not go together")
        return explain(root, args.explain)
    mode = "secrets" if args.scan_secrets else "release" if args.release else "check"
    report, scan, code = run(root, mode, args.strict)
    if args.json:
        print(json.dumps(document(report, mode, code), indent=2))
    else:
        print_report(report, mode, scan)
    return code


if __name__ == "__main__":
    sys.exit(main())
