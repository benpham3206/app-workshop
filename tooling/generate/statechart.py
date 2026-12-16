"""Write a statechart region as Swift, and the chart as a section of the states page.

`core/statechart/app.json` is the source. A model keeps its phase in the type written here and
changes it only through `next`, so it cannot enter a phase the chart does not name.
"""


def _type(region):
    """A Swift type prefix for a region id: sign-in becomes SignIn."""
    return "".join(part.capitalize() for part in region["id"].split("-"))


def swift(region):
    """One Swift file: the region's phases, its events, and the function that moves between them."""
    phase, event = _type(region) + "Phase", _type(region) + "Event"
    lines = [
        f"/// The phases of the {region['name']}. {region['summary']}",
        "///",
        f"/// The workshop wrote this file from the `{region['id']}` region of its statechart, and",
        "/// `docs/ux/STATES.md` draws the same chart. Each comment says what the person sees in that phase.",
        f"enum {phase} {{",
        *[line for state in region["states"] for line in (f"    /// {state['sees']}", f"    case {state['id']}")],
        "}",
        "",
        f"/// What can happen to the {region['name']}.",
        f"enum {event} {{",
        *[line for item in region["events"] for line in (f"    /// {item['when']}", f"    case {item['id']}")],
        "}",
        "",
        f"extension {phase} {{",
        "    /// The phase that follows `event`, or nil when this phase ignores the event.",
        f"    func next(_ event: {event}) -> {phase}? {{",
        "        switch (self, event) {",
        *[f"        case (.{move['from']}, .{move['on']}): .{move['to']}" for move in region["transitions"]],
        # With every pair written out, the compiler warns about a default that nothing reaches.
        *(["        default: nil"] if len({(move["from"], move["on"]) for move in region["transitions"]}) < len(region["states"]) * len(region["events"]) else []),
        "        }",
        "    }",
        "}",
    ]
    return "\n".join(lines) + "\n"


def page(chart, files):
    """The states page's section for each region a starter has code for. `files` maps a region id to its Swift file."""
    sections = []
    for region in chart["regions"]:
        if region["id"] not in files:
            continue
        sections.append("\n".join([
            f"## The {region['name']}",
            "",
            region["summary"],
            "",
            "```mermaid",
            "stateDiagram-v2",
            f"    [*] --> {region['initial']}",
            *[f"    {move['from']} --> {move['to']}: {move['on']}" for move in region["transitions"]],
            "```",
            "",
            "| Phase | What the person sees | The action that moves them on |",
            "| --- | --- | --- |",
            *[f"| `{state['id']}` | {state['sees']} | {state['action']} |" for state in region["states"]],
            "",
            "| Event | When it happens |",
            "| --- | --- |",
            *[f"| `{item['id']}` | {item['when']} |" for item in region["events"]],
            "",
            f"`{files[region['id']]}` holds these phases and events for the code. A pair the diagram does not draw changes nothing.",
        ]))
    return "\n\n".join(sections)
