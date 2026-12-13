#!/usr/bin/env python3
"""Check a generated app's structure and links, and report its explicit gates."""

import argparse
import fnmatch
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote


GATES = "docs/quality/gates.json"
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
    GATES,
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

# App code that calls one of these needs the Info.plist purpose string, or the app
# crashes when it asks and fails App Review. Patterns name the request, not the type alone.
PURPOSE_STRINGS = (
    (r"AVCaptureDevice\.(?:requestAccess|authorizationStatus)\(for:\s*\.video", "NSCameraUsageDescription"),
    (r"AVCaptureDevice\.(?:requestAccess|authorizationStatus)\(for:\s*\.audio|requestRecordPermission", "NSMicrophoneUsageDescription"),
    (r"PHPhotoLibrary\.requestAuthorization\(for:\s*\.addOnly", "NSPhotoLibraryAddUsageDescription"),
    (r"PHPhotoLibrary\.requestAuthorization\(for:\s*\.readWrite|PHAsset\.fetch|PHAssetCollection\.fetch", "NSPhotoLibraryUsageDescription"),
    (r"requestWhenInUseAuthorization", "NSLocationWhenInUseUsageDescription"),
    (r"requestAlwaysAuthorization", "NSLocationAlwaysAndWhenInUseUsageDescription"),
    (r"CNContactStore\(", "NSContactsUsageDescription"),
    (r"requestFullAccessToEvents", "NSCalendarsFullAccessUsageDescription"),
    (r"requestWriteOnlyAccessToEvents", "NSCalendarsWriteOnlyAccessUsageDescription"),
    (r"requestFullAccessToReminders", "NSRemindersFullAccessUsageDescription"),
    (r"HKHealthStore\(", "NSHealthShareUsageDescription"),
    (r"deviceOwnerAuthenticationWithBiometrics", "NSFaceIDUsageDescription"),
    (r"SFSpeechRecognizer\.requestAuthorization", "NSSpeechRecognitionUsageDescription"),
    (r"CMMotionActivityManager\(|CMPedometer\(", "NSMotionUsageDescription"),
    (r"CBCentralManager\(|CBPeripheralManager\(", "NSBluetoothAlwaysUsageDescription"),
    (r"requestTrackingAuthorization", "NSUserTrackingUsageDescription"),
    (r"NFCNDEFReaderSession\(|NFCTagReaderSession\(", "NFCReaderUsageDescription"),
)
# Required-reason API families. Code that uses one must declare its category, with a
# reason, in PrivacyInfo.xcprivacy, or App Store Connect rejects the upload.
REQUIRED_REASON = (
    (r"\bUserDefaults\b|@AppStorage", "NSPrivacyAccessedAPICategoryUserDefaults"),
    (r"\b(?:creationDateKey|contentModificationDateKey|fileModificationDate|attributesOfItem|getattrlist\w*|fgetattrlist)\b"
     r"|\b(?:stat|fstat|fstatat|lstat)\(", "NSPrivacyAccessedAPICategoryFileTimestamp"),
    (r"\b(?:systemUptime|mach_absolute_time)\b", "NSPrivacyAccessedAPICategorySystemBootTime"),
    (r"\b(?:volumeAvailableCapacity\w*|volumeTotalCapacityKey|systemFreeSize|systemSize)\b"
     r"|\b(?:statfs|statvfs|fstatfs|fstatvfs)\(", "NSPrivacyAccessedAPICategoryDiskSpace"),
    (r"\bactiveInputModes\b", "NSPrivacyAccessedAPICategoryActiveKeyboards"),
)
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
        if manifest.get("starter") == "ios":
            paths.extend(("App.xcodeproj/project.pbxproj", "scripts/simulator.sh", "starter.mk"))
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
    errors.extend(app_privacy(root))
    gates = read_gates(root, errors)
    return errors, gates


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


def app_privacy(root):
    """Check app code against its purpose strings, privacy manifest, logging, and network rules."""
    sources = list(_app_files(root, "*.swift"))
    if not sources:
        return []
    found = []
    settings = "\n".join(path.read_text(encoding="utf-8", errors="replace")
                         for pattern in ("*.pbxproj", "Info.plist") for path in _app_files(root, pattern))
    manifests = list(_app_files(root, "PrivacyInfo.xcprivacy"))
    declared = set()
    for path in manifests:
        try:
            data = plistlib.loads(path.read_bytes())
            for item in data.get("NSPrivacyAccessedAPITypes", []):
                if item.get("NSPrivacyAccessedAPITypeReasons"):
                    declared.add(item.get("NSPrivacyAccessedAPIType"))
        except (OSError, ValueError, AttributeError, plistlib.InvalidFileException) as exc:
            found.append(f"Cannot read {path.relative_to(root)}: {exc}")
    if not manifests:
        found.append("Missing PrivacyInfo.xcprivacy: every app target needs a privacy manifest")

    release = {}
    for path in sources:
        release[path] = list(_release_lines(path.read_text(encoding="utf-8", errors="replace")))
    code = "\n".join(line for lines in release.values() for _, line in lines)

    for pattern, key in PURPOSE_STRINGS:
        if re.search(pattern, code) and not re.search(
                rf"INFOPLIST_KEY_{key}\s*=\s*\"?[^\";\s]|<key>{key}</key>\s*<string>\s*[^<\s]", settings):
            found.append(f"Code asks for access that needs {key}, but no Info.plist purpose string sets it")
    for pattern, category in REQUIRED_REASON:
        if re.search(pattern, code) and manifests and category not in declared:
            found.append(f"Code uses a required-reason API: declare {category} with a reason in PrivacyInfo.xcprivacy")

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


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--strict", action="store_true", help="also fail while any gate in docs/quality/gates.json is open")
    args = parser.parse_args(argv)
    root = args.project.resolve()
    errors, gates = inspect(root)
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
