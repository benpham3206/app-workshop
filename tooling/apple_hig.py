#!/usr/bin/env python3
"""Keep a ledger of every Human Interface Guidelines page and what holds the workshop to it.

A pattern can check a small part of Apple's guidance. The ledger says which part: each page
is checked by a rule, held by the starter or a review, outside what the workshop builds, or
open. Open is the honest status for a page nothing reads yet.

`make hig-coverage` reads every page from developer.apple.com and writes
`core/principles/hig-coverage.json`. Each page keeps a digest of its guidance sentences.
`make hig-coverage-check` reads the pages again and names each one Apple changed since, so
the rules that quote it get read again.
"""

import argparse
import datetime
import hashlib
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LEDGER = ROOT / "core" / "principles" / "hig-coverage.json"
SITE = "https://developer.apple.com/design/human-interface-guidelines"
DATA = "https://developer.apple.com/tutorials/data/design/human-interface-guidelines"
SECTIONS = ("getting-started", "foundations", "patterns", "components", "inputs", "technologies")
# Pages about what the workshop does not build, each with the reason.
OUT = {
    "designing-for-tvos": "The workshop has no Apple TV platform.",
    "top-shelf": "Apple TV only.",
    "remotes": "Apple TV only.",
    "lockups": "Apple TV only.",
    "live-viewing-apps": "Apple TV only.",
    "digit-entry-views": "Apple TV only.",
    "designing-for-games": "The workshop builds apps, not games.",
    "game-controls": "The workshop builds apps, not games.",
}


class HIGError(Exception):
    pass


def _get(slug):
    request = urllib.request.Request(f"{DATA}/{slug}.json" if slug else f"{DATA}.json", headers={"User-Agent": "hig-coverage"})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.loads(response.read().decode("utf-8"))
    except (urllib.error.URLError, ValueError, TimeoutError) as exc:
        raise HIGError(f"Cannot read {slug or 'the index'} from developer.apple.com: {exc}") from exc


def _text(inline):
    out = ""
    for item in inline or []:
        if item.get("type") == "text":
            out += item["text"]
        elif item.get("type") == "codeVoice":
            out += item["code"]
        elif "inlineContent" in item:
            out += _text(item["inlineContent"])
    return out


def sentences(page):
    """The guidance sentences of a page: each paragraph Apple opens in bold."""
    found = []

    def walk(content):
        for block in content or []:
            if not isinstance(block, dict):
                continue
            inline = block.get("inlineContent", [])
            if block.get("type") == "paragraph" and inline and inline[0].get("type") == "strong":
                found.append(_text(inline[0].get("inlineContent")).strip())
            walk(block.get("content"))
            for item in block.get("items", []):
                if isinstance(item, dict):
                    walk(item.get("content"))

    for section in page.get("primaryContentSections", []):
        walk(section.get("content"))
    return found


def fetch():
    """Read every page. Returns [{slug, title, section, sentences, digest}] in Apple's order."""
    pages, seen = [], set()
    for section in SECTIONS:
        waiting = [section]
        while waiting:
            parent = _get(waiting.pop(0))
            for group in parent.get("topicSections", []):
                for identifier in group.get("identifiers", []):
                    slug = identifier.rstrip("/").split("/")[-1]
                    if slug in seen or slug in SECTIONS:
                        continue
                    seen.add(slug)
                    page = _get(slug)
                    said = sentences(page)
                    pages.append({
                        "slug": slug, "title": page.get("metadata", {}).get("title", slug), "section": section,
                        "sentences": len(said),
                        "digest": hashlib.sha256("\n".join(said).encode("utf-8")).hexdigest()[:16],
                    })
                    if page.get("topicSections"):
                        waiting.append(slug)
    return pages


def _slug(url):
    marker = "human-interface-guidelines/"
    return url.split(marker, 1)[1].split("#")[0].strip("/") if marker in url else None


def links(catalog):
    """Map each page's slug to (rule ids that quote it, starter rules that cite it), from the loaded contracts."""
    rules, held = {}, {}
    for rule in catalog.apple_rules["rules"]:
        rules.setdefault(_slug(rule["source"]["url"]), []).append(rule["id"])
    for name, family in (("copy rules", catalog.copy_rules), ("layout rules", catalog.layout_rules)):
        for source in family.get("sources", []):
            rules.setdefault(_slug(source["url"]), []).append(name)
    for foundation in catalog.design["foundations"]:
        if foundation["app"]["applies"]:
            held.setdefault(_slug(foundation["source"]), []).append(f"design: {foundation['id']}")
    for group in catalog.behaviors["groups"]:
        for rule in group["rules"]:
            if "source" in rule:
                held.setdefault(_slug(rule["source"]["url"]), []).append(rule["id"])
    return rules, held


def build(pages, checked):
    return {
        "schema_version": 1,
        "note": "Written by tooling/apple_hig.py from developer.apple.com. One entry for each Human Interface Guidelines "
                "page: how many guidance sentences it has and a digest of them. What holds the workshop to each page "
                "is worked out from the rule files when core/principles/APPLE-COVERAGE.md is rendered.",
        "source": SITE,
        "checked": checked,
        "pages": pages,
    }


def coverage(catalog):
    """Return [(page, status, what holds it)] for every page in the ledger.

    A page is `checked` when a pattern rule quotes it, `held` when the starter or a review row
    cites it, `out` when the workshop does not build what it covers, and `open` otherwise."""
    rules, held = links(catalog)
    found = []
    for page in catalog.hig["pages"]:
        slug = page["slug"]
        if slug in rules:
            found.append((page, "checked", rules[slug] + held.get(slug, [])))
        elif slug in held:
            found.append((page, "held", held[slug]))
        elif slug in OUT:
            found.append((page, "out", [OUT[slug]]))
        else:
            found.append((page, "open", []))
    return found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="name each page Apple changed since the ledger was written")
    args = parser.parse_args(argv)
    sys.path.insert(0, str(ROOT / "tooling"))
    from errors import ScaffoldError
    from validate import contracts
    try:
        pages = fetch()
        held = json.loads(LEDGER.read_text(encoding="utf-8")) if LEDGER.is_file() else None
        quoting = {page["slug"]: names for page, _, names in coverage(contracts.load())} if held and args.check else {}
    except (HIGError, ScaffoldError) as exc:
        print(f"hig-coverage: {exc}", file=sys.stderr)
        return 2
    if args.check:
        before = {page["slug"]: page for page in (held or {}).get("pages", [])}
        after = {page["slug"]: page for page in pages}
        changed = [slug for slug in after if slug in before and after[slug]["digest"] != before[slug]["digest"]]
        for slug in changed:
            print(f"  changed: {SITE}/{slug} (read by: {', '.join(quoting.get(slug, [])) or 'nothing yet'})")
        for slug in sorted(set(after) - set(before)):
            print(f"  new: {SITE}/{slug}")
        for slug in sorted(set(before) - set(after)):
            print(f"  gone: {slug}")
        moved = len(changed) + len(set(after) ^ set(before))
        print(f"hig-coverage: {moved} of {len(after)} pages differ from the ledger of {(held or {}).get('checked', 'no date')}."
              + (" Read each one, update what reads it, then run `make hig-coverage`." if moved else ""))
        return 1 if moved else 0
    LEDGER.write_text(json.dumps(build(pages, datetime.date.today().isoformat()), indent=2, ensure_ascii=False) + "\n",
                      encoding="utf-8")
    print(f"hig-coverage: wrote {len(pages)} pages to {LEDGER.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
