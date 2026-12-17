"""Compare Apple's live category names with the saved coverage lists."""

import json
import sys
from html.parser import HTMLParser
from urllib.request import urlopen

from validate import contracts


class CategoryNames(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.names = []
        self.in_list = False
        self.term = None

    def handle_starttag(self, tag, attrs):
        if tag == "dl":
            classes = (dict(attrs).get("class") or "").split()
            self.in_list = {"links", "icons"}.issubset(classes)
        elif tag == "dt" and self.in_list:
            self.term = []

    def handle_data(self, data):
        if self.term is not None:
            self.term.append(data)

    def handle_endtag(self, tag):
        if tag == "dt" and self.term is not None:
            self.names.append(" ".join("".join(self.term).split()))
            self.term = None
        elif tag == "dl":
            self.in_list = False


def compare(label, saved, current):
    added, removed = set(current) - set(saved), set(saved) - set(current)
    if not current or added or removed:
        print(f"Apple list changed or could not be read ({label}). Added: {sorted(added)}. Removed: {sorted(removed)}.",
              file=sys.stderr)
        return False
    print(f"Apple {label}: {len(saved)} saved names match.")
    return True


def main():
    saved = contracts.read("config/coverage/lists.json")
    try:
        with urlopen(saved["categories"]["url"], timeout=15) as response:
            page = CategoryNames()
            page.feed(response.read().decode())
        with urlopen(saved["games"]["url"], timeout=15) as response:
            genres = json.load(response)["36"]["subgenres"]
        matches = (
            compare("categories", saved["categories"]["values"], page.names),
            compare("Games subcategories", saved["games"]["values"],
                    [entry["name"] for entry in genres["6014"]["subgenres"].values()]),
            compare("Stickers subcategories", saved["sticker_subcategories"]["values"],
                    [entry["name"] for entry in genres["6025"]["subgenres"].values()]),
        )
    except (OSError, ValueError, KeyError) as error:
        print(f"Could not refresh Apple coverage: {error}", file=sys.stderr)
        return 1
    return 0 if all(matches) else 1


if __name__ == "__main__":
    sys.exit(main())
