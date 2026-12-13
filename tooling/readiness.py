#!/usr/bin/env python3
"""Check a generated app against its plan, and report its explicit gates.

The factory writes three data files this check reads: `product.json` (the selection),
`resources/plan.json` (what the selection needs), and `resources/rules.json` (code patterns
and the project setting each one needs). This file holds no list of its own.
"""

import argparse
import fnmatch
import hashlib
import json
import plistlib
import re
import subprocess
import sys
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
    "tools/icon_plan.py", "tools/readiness.py", "resources/process.json",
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


def inspect(root):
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
    errors.extend(tracked_secrets(root))
    gates = read_gates(root, errors)
    plan, rules = read_data(root, PLAN, errors), read_data(root, RULES, errors)
    if plan is not None and rules is not None:
        try:
            errors.extend(plan_matches(root, plan, gates))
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


def tracked_secrets(root):
    """Reject tracked signing assets and private-key or secret-key content."""
    try:
        top = subprocess.run(["git", "-C", str(root), "rev-parse", "--show-toplevel"],
                             capture_output=True, text=True, check=True).stdout.strip()
        if Path(top).resolve() != root:
            return []
        listed = subprocess.run(["git", "-C", str(root), "ls-files", "-z"],
                                capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return []
    found = []
    for path in filter(None, listed.split("\0")):
        name = path.rsplit("/", 1)[-1]
        if not any(fnmatch.fnmatch(name, pattern) for pattern in SECRET_EXAMPLES) and any(fnmatch.fnmatch(name, pattern) for pattern in SECRET_NAMES):
            found.append(f"Secret or signing file is tracked by Git: {path}")
        tracked = root / path
        if tracked.is_symlink() or not tracked.is_file():
            continue
        try:
            content = tracked.read_bytes()
        except OSError as exc:
            found.append(f"Cannot scan tracked file {path}: {exc}")
            continue
        if PRIVATE_KEY_HEADER.search(content) or REVENUECAT_SECRET.search(content):
            found.append(f"Private key or secret token is tracked by Git: {path}")
    return found


def _app_files(root, pattern):
    """App files only: skip hidden folders, build output, and test targets."""
    for path in sorted(root.rglob(pattern)):
        parts = path.relative_to(root).parts
        if any(part.startswith(".") or part in ("build", "DerivedData") or part.endswith("Tests") for part in parts[:-1]):
            continue
        if path.name == "Package.swift":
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


def _quoted(lines):
    """Yield (number, text) for the text between quotes on each line, across multi-line strings."""
    inside = False
    for number, line in lines:
        fences = line.count('"""')
        if inside or fences:
            text = line.replace('"""', " ")
            inside = inside != bool(fences % 2)
        else:
            text = " ".join(QUOTED.findall(line))
        if text.strip() and not NOT_COPY.search(line):
            yield number, text


def _release_lines(text):
    """Yield (number, line) for code a release build compiles: not comments, not #if DEBUG."""
    stack = []
    for number, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if stripped.startswith("#elseif") and stack:
            stack[-1] = "DEBUG" in stripped and "!" not in stripped
        elif stripped.startswith("#if"):
            stack.append("DEBUG" in stripped and "!" not in stripped)
        elif stripped.startswith("#else") and stack:
            stack[-1] = not stack[-1]
        elif stripped.startswith("#endif") and stack:
            stack.pop()
        elif not any(stack) and not stripped.startswith("//"):
            yield number, line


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
    if project.is_file() and "ITSAppUsesNonExemptEncryption" not in project.read_text(encoding="utf-8"):
        found.append("The app's Info.plist does not say whether it uses encryption. Set ITSAppUsesNonExemptEncryption; "
                     "docs/release/CHECKLIST.md says which value.")
    found += [f"Gate {gate_id} is open: {question}" for gate_id, question, status in gates if status != "done"]
    return found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--strict", action="store_true", help="also fail while any gate in docs/quality/gates.json is open")
    parser.add_argument("--release", action="store_true",
                        help="list everything that stops an App Store upload, and fail while anything does")
    args = parser.parse_args(argv)
    root = args.project.resolve()
    errors, gates = inspect(root)
    if args.release:
        blockers = errors + release_blockers(root, gates)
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
        print("Structure: PASS")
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
