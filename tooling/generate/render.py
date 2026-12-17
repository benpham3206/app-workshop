"""Write every generated file for one product spec into an empty directory."""

import json
import re
import shutil
from pathlib import Path

import design
from errors import ScaffoldError
from generate import resolve, starter as starters, statechart
from validate import product

ROOT = Path(__file__).resolve().parents[2]
TEMPLATES = ROOT / "templates" / "generated-app"
STARTERS = starters.STARTERS
SPEC = "product.json"
GATES = "docs/quality/gates.json"


check_starter = starters.check
unbuilt_platforms = starters.unbuilt


TOKEN = re.compile(r"\{\{([A-Z_]+)\}\}")


def _render(text, tokens):
    """Fill each {{TOKEN}} in one pass. A filled value is never read again, so a product name or a
    sensor's reason that happens to contain braces is written as it is."""
    def fill(match):
        if match.group(1) not in tokens:
            raise ScaffoldError(f"A template names a token the factory does not fill: {match.group(0)}")
        return tokens[match.group(1)]
    return TOKEN.sub(fill, text)


def _write(source, destination, tokens):
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(_render(source.read_text(encoding="utf-8"), tokens), encoding="utf-8")
    shutil.copymode(source, destination)


def _json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def _tokens(spec, plan, catalog, starter):
    platforms = [catalog.platforms[item] for item in spec["platforms"]]
    compatibility = [link for platform in platforms for link in platform["compatibility"]]
    return {
        "PROJECT_NAME": plan["product"]["name"],
        "BUNDLE_ID": plan["product"]["bundle_id"],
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
        # The states page draws the chart only for code the app has.
        "STATE_CHART": statechart.page(catalog.statechart, starters.charts(plan, starters.read_definition(starter), catalog))
                       if starter else "",
    }


def build(spec, starter, temporary, catalog):
    """Write every generated file except the manifest into an empty directory."""
    plan = resolve.resolve(spec, catalog)
    tokens = _tokens(spec, plan, catalog, starter)
    for source in TEMPLATES.rglob("*"):
        if source.is_file() and source.name != ".gitkeep":
            _write(source, temporary / source.relative_to(TEMPLATES), tokens)
    for source, destination in (
        ("PRINCIPLES.md", "PRINCIPLES.md"),
        ("core/principles/GLASS-AND-PERFORMANCE.md", "docs/quality/GLASS-AND-PERFORMANCE.md"),
        ("core/principles/SECURE-FAST-DEFAULTS.md", "docs/engineering/SECURE-FAST-DEFAULTS.md"),
        ("docs/compatibility/REVIEW.md", "docs/compatibility/REVIEW.md"),
        ("design/app-icon/README.md", "docs/design/APP-ICON.md"),
        ("design/type/README.md", "docs/design/TYPE.md"),
        ("design/directions/README.md", "docs/design/DESIGN-STEP.md"),
        ("design/NATIVE-REVIEW.md", "docs/design/NATIVE-REVIEW.md"),
        ("docs/process/START-TO-SHIP.md", "docs/START-TO-SHIP.md"),
        ("docs/process/SOLO-AI-OPERATING-SYSTEM.md", "docs/OPERATING-SYSTEM.md"),
    ):
        _write(ROOT / source, temporary / destination, tokens)
    recipe = ROOT / "design" / "identity" / spec["identity"] / "README.md" if spec["identity"] in catalog.identities else None
    destination = temporary / "design" / "identity" / "RECIPE.md"
    if recipe is not None:
        _write(recipe, destination, tokens)
    else:
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text("# Custom identity\n\nSee identity and tokens in product.json for this product's recipe.\n", encoding="utf-8")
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
    for tool in ("canonical_json.py", "design.py", "icon_plan.py", "readiness.py", "run_limited.py"):
        shutil.copyfile(ROOT / "tooling" / tool, temporary / "tools" / tool)
    for folder in ("docs/quality/evidence", "design/assets"):
        (temporary / folder).mkdir(parents=True, exist_ok=True)
        (temporary / folder / ".gitkeep").touch()
    _json(temporary / "design" / "icon-brief.json", design.icon_brief(spec, plan))
    (temporary / "docs" / "design" / "DIRECTION.md").write_text(design.record(spec), encoding="utf-8")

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
        starters.build(spec, plan, starter, temporary, catalog,
                       write=lambda source, destination, extra: _write(source, destination, {**tokens, **extra}),
                       write_json=_json)
