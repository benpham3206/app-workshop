"""Write every generated file for one product spec into an empty directory."""

import json
import re
import shutil
from pathlib import Path

from errors import ScaffoldError
from generate import resolve
from validate import product

ROOT = Path(__file__).resolve().parents[2]
TEMPLATES = ROOT / "templates" / "generated-app"
STARTERS = ROOT / "templates" / "starters"
SPEC = "product.json"
GATES = "docs/quality/gates.json"


def check_starter(spec, starter, catalog):
    if starter is None:
        return
    if starter not in catalog.starters:
        raise ScaffoldError(f"Unknown starter: {starter}")
    hosts = catalog.starters[starter]["platforms_any"]
    if not set(hosts).intersection(spec["platforms"]):
        names = " or ".join(catalog.platforms[host]["name"] for host in hosts)
        raise ScaffoldError(f"The {starter} starter needs {names} in platforms")


def _render(text, tokens):
    for key, value in tokens.items():
        text = text.replace("{{" + key + "}}", value)
    if re.search(r"\{\{[A-Z_]+\}\}", text):
        raise ScaffoldError("An unresolved template token remains")
    return text


def _write(source, destination, tokens):
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(_render(source.read_text(encoding="utf-8"), tokens), encoding="utf-8")
    shutil.copymode(source, destination)


def _json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def _tokens(spec, plan, catalog):
    platforms = [catalog.platforms[item] for item in spec["platforms"]]
    compatibility = [link for platform in platforms for link in platform["compatibility"]]
    return {
        "PROJECT_NAME": plan["product"]["name"],
        # JSON string escaping matches Swift and project-file quoting for quotes and backslashes.
        "SWIFT_NAME": json.dumps(plan["product"]["name"], ensure_ascii=False)[1:-1],
        "TARGET_NAME": "".join(part.capitalize() for part in plan["product"]["slug"].split("-")),
        "BUNDLE_ID": plan["product"]["bundle_id"],
        "DEVICE_FAMILY": ",".join(platform["device_family"] for platform in catalog.platforms.values()
                                  if platform["device_family"] and platform["id"] in spec["platforms"]),
        "IDENTITY": spec["identity"],
        "PLATFORMS": "\n".join(f"- {item}" for item in spec["platforms"]),
        "MODULES": "\n".join(f"- {item}" for item in spec["modules"]) or "- None selected",
        "SELECTED_PLATFORM_FILES": "\n".join(
            f"- [{item}](../../platforms/{item}/PROFILE.md): `platforms/{item}/PROFILE.md`" for item in spec["platforms"]),
        "SELECTED_MODULE_FILES": "\n".join(
            f"- [{item}](../../modules/{item}/CONTRACT.md): `modules/{item}/CONTRACT.md`" for item in spec["modules"]
        ) or "- None selected; add a capability only after its user job is clear.",
        "SELECTED_COMPATIBILITY_FILES": "\n".join(
            f"- [{link['label']}](../{link['output'].removeprefix('docs/')}): `{link['output']}`" for link in compatibility
        ) or "- [Compatibility review](../compatibility/REVIEW.md): `docs/compatibility/REVIEW.md`",
        "IPHONE_TEST_MATRIX_ROW": "\n".join(row for platform in platforms for row in platform["test_matrix_rows"]),
        "IPHONE_AGENT_RULE": "\n\n".join(rule for platform in platforms for rule in platform["agent_rules"]),
        "PRIVACY_ROWS": resolve.privacy_rows(plan),
    }


def build(spec, starter, temporary, catalog):
    """Write every generated file except the manifest into an empty directory."""
    plan = resolve.resolve(spec, catalog)
    tokens = _tokens(spec, plan, catalog)
    for source in TEMPLATES.rglob("*"):
        if source.is_file() and source.name != ".gitkeep":
            _write(source, temporary / source.relative_to(TEMPLATES), tokens)
    for source, destination in (
        ("PRINCIPLES.md", "PRINCIPLES.md"),
        ("core/principles/GLASS-AND-PERFORMANCE.md", "docs/quality/GLASS-AND-PERFORMANCE.md"),
        ("core/principles/SECURE-FAST-DEFAULTS.md", "docs/engineering/SECURE-FAST-DEFAULTS.md"),
        ("docs/compatibility/REVIEW.md", "docs/compatibility/REVIEW.md"),
        (f"design/identity/{spec['identity']}/README.md", "design/identity/RECIPE.md"),
        ("design/app-icon/README.md", "docs/design/APP-ICON.md"),
        ("design/NATIVE-REVIEW.md", "docs/design/NATIVE-REVIEW.md"),
        ("docs/process/START-TO-SHIP.md", "docs/START-TO-SHIP.md"),
        ("docs/process/SOLO-AI-OPERATING-SYSTEM.md", "docs/OPERATING-SYSTEM.md"),
    ):
        _write(ROOT / source, temporary / destination, tokens)
    for item in spec["platforms"]:
        _write(ROOT / "platforms" / item / "README.md", temporary / "platforms" / item / "PROFILE.md", tokens)
        for link in catalog.platforms[item]["compatibility"]:
            _write(ROOT / "platforms" / item / link["source"], temporary / link["output"], tokens)
    for item in spec["modules"]:
        destination = temporary / "modules" / item / "CONTRACT.md"
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text((ROOT / "modules" / item / "README.md").read_text(encoding="utf-8"), encoding="utf-8")
    for folder in ("interactions", "patterns"):
        for source in (ROOT / "ux" / folder).glob("*.md"):
            _write(source, temporary / "docs" / "ux" / folder / source.name, tokens)

    (temporary / "tools").mkdir(parents=True, exist_ok=True)
    for tool in ("icon_plan.py", "readiness.py"):
        shutil.copyfile(ROOT / "tooling" / tool, temporary / "tools" / tool)
    for folder in ("docs/quality/evidence", "design/assets"):
        (temporary / folder).mkdir(parents=True, exist_ok=True)
        (temporary / folder / ".gitkeep").touch()
    _json(temporary / "design" / "icon-brief.json", {
        "schema_version": 1, "app_name": plan["product"]["name"], "identity": spec["identity"],
        "platforms": spec["platforms"], "product_promise": "", "visual_motifs": [], "avoid": [],
    })

    # The selection, its resolved plan, and the rules readiness checks code against.
    (temporary / SPEC).write_text(product.dump(spec), encoding="utf-8")
    _json(temporary / "resources" / "plan.json", plan)
    _json(temporary / "resources" / "rules.json", resolve.rules(catalog))
    (temporary / "docs" / "engineering" / "RESOLVED-PLAN.md").write_text(resolve.render(plan), encoding="utf-8")
    if plan["gates"]:
        gates = json.loads((temporary / GATES).read_text(encoding="utf-8"))
        gates["gates"] += [{"id": gate["id"], "question": gate["question"], "status": "open", "evidence": []}
                           for gate in plan["gates"]]
        _json(temporary / GATES, gates)

    from process_guide import load_process, render_guide
    process = load_process()
    (temporary / "docs" / "BEGINNER-GUIDE.md").write_text(render_guide(process), encoding="utf-8")
    _json(temporary / "resources" / "process.json", process)
    from troubleshoot import build_guide
    (temporary / "docs" / "TROUBLESHOOTING.md").write_text(build_guide(spec), encoding="utf-8")

    if starter:
        for source in (STARTERS / starter).rglob("*"):
            if source.is_file():
                _write(source, temporary / source.relative_to(STARTERS / starter), tokens)
