"""Say what becomes of the files of a module that is turned off.

`update` never deletes a file, so a module's files stay in an app after the module is off. Each Swift file the
starter gives a module sits behind that module's condition, so a file left behind builds to nothing. This reads
the files as they are on disk, so an app made before the conditions existed, or a file the builder changed, is
named as one that still builds.
"""

import json
from pathlib import Path

from errors import ScaffoldError
from generate import manifest, resolve, starter as starters
from readiness import builds_to_nothing
from validate import product


def _owners(starter, catalog):
    """{path: (module, option)} for each Swift file a module owns in the starter, or {} when there is none."""
    if starter is None or starter not in catalog.starters:
        return {}
    return {path: (module, option) for module, option, path in starters.owned(starters.read_definition(starter), catalog)}


def classify(project, retired, catalog):
    """Sort a project's retired files into those that build to nothing and those that still build.

    Returns (quiet, loud): `loud` maps a path to the condition a builder would wrap it in, or None when the
    module is still chosen and its condition holds nothing back. Files that are not a module's Swift, and
    files that are gone, are left out.
    """
    project = Path(project)
    try:
        recorded = json.loads((project / manifest.MANIFEST).read_text(encoding="utf-8"))
        starter = recorded.get("starter")
        spec = product.load(project / manifest.SPEC, catalog)
        definition = starters.read_definition(starter) if starter in catalog.starters else None
        owners = _owners(starter, catalog)
        set_now = set(starters.conditions(resolve.resolve(spec, catalog), definition)) if definition else set()
    except (OSError, ValueError, KeyError, TypeError, ScaffoldError):
        return [], {}
    quiet, loud = [], {}
    for relative in retired:
        if relative not in owners:
            continue
        module, option = owners[relative]
        wanted = starters.condition(module, option)
        try:
            text = (project / relative).read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        if wanted not in set_now and builds_to_nothing(text, wanted):
            quiet.append(relative)
        else:
            loud[relative] = None if wanted in set_now else wanted
    return quiet, loud


def words(project, plan, catalog):
    """The lines an update report adds about the retired files that belong to a module."""
    quiet, loud = classify(project, plan["retired"], catalog)
    lines = []
    if quiet:
        lines.append(f"{len(quiet)} retired file(s) belong to a module that is off. Each sits behind its module's "
                     "condition, so it does nothing now, and you may delete it.")
    if loud:
        named = ", ".join(f"{path} (#if {loud[path]})" if loud[path] else path for path in sorted(loud))
        lines.append(f"{len(loud)} retired file(s) still build: {named}. Delete each, or put its #if and #endif "
                     "around it. An app made before the files had a condition holds them as they were.")
    return lines
