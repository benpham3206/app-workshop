#!/usr/bin/env python3
"""Report differences from the read-only Apple guidance checks."""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
from pathlib import Path
from textwrap import indent


CHECKS = {
    "hig": (
        "Review changes to Apple's Human Interface Guidelines.",
        "Read each one, update what reads it, then run `make hig-coverage`.",
    ),
    "sdk": (
        "Review changes to Apple's SDK deprecations.",
        "Run `make apple-deprecations`, read the diff, and commit it.",
    ),
}


def post_report(check, title, output):
    repo = os.environ["GITHUB_REPOSITORY"]
    gh = shutil.which("gh") or "gh"
    digest = hashlib.sha256(output.encode("utf-8")).hexdigest()
    marker = f"<!-- apple-guidance:{check}:{digest} -->"
    response = subprocess.run(
        [gh, "api", "--paginate", "--slurp", f"repos/{repo}/issues?state=open&per_page=100"],
        stdout=subprocess.PIPE, text=True, check=True,
    )
    number = next(
        (issue["number"] for page in json.loads(response.stdout) for issue in page
         if "pull_request" not in issue
         and (issue["user"] or {}).get("login") == "github-actions[bot]"
         and (issue["body"] or "").startswith(marker + "\n")),
        None,
    )
    body = indent(output, "    ") + "\n"
    if number is None:
        command = [gh, "issue", "create", "--title", title]
        body = f"{marker}\n\n{body}"
    else:
        command = [gh, "issue", "comment", str(number)]
    subprocess.run(command + ["--repo", repo, "--body-file", "-"], input=body, text=True, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("check", choices=CHECKS)
    parser.add_argument("status", type=int)
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    title, difference_footer = CHECKS[args.check]
    output = args.log.read_text(encoding="utf-8").rstrip()
    for line in output.splitlines():
        print(f"{args.check}: {line}", flush=True)
    # An unhandled Python exception also exits 1. The footer confirms a completed comparison.
    if args.status == 1 and output.endswith(difference_footer):
        post_report(args.check, title, output)
        return 0
    return args.status


if __name__ == "__main__":
    raise SystemExit(main())
