"""`make merge-ready`: say whether a pull request may merge, with one line for each check.

Ready means every required check succeeded on the head commit and the pull request is not a draft.
GitHub's own rule is wider: a job skipped by a conditional "reports Success", and "Successful check
statuses are success, skipped, and neutral." Here only success passes. A check that was skipped,
neutral, cancelled, missing, or run on another commit is named for what it is.
https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/collaborating-on-repositories-with-code-quality-features/troubleshooting-required-status-checks
(read on 2026-12-14)

The required checks are the ones the active rulesets name for the base branch, plus each --require.
A rule can name the app that has to report a check, as "integration_id", and then only that app's
check run counts. A commit status does not say which app wrote it, so it never meets such a rule.
--require adds a check and cannot remove one. The endpoint "Returns all active rules that apply to
the specified branch." Its page does not say whether that includes classic branch protection.
https://docs.github.com/en/rest/repos/rules#get-rules-for-a-branch (read on 2026-12-14)

    python3 tooling/merge_ready.py NUMBER [--repo OWNER/NAME] [--require NAME] [--save FILE]
    python3 tooling/merge_ready.py --state FILE [--require NAME]

NUMBER reads the pull request with `gh`. --save keeps what was read, and --state judges such a file
with no network. Exit 0 means ready, 1 not ready, and 2 that the state could not be read.
"""

import argparse
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote

from evidence import FAILED, NOT_RUN, PASSED, outcome

# The last ten commits, so a check that ran before the newest push can be named as such.
QUERY = """query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) { pullRequest(number: $number) {
    number state isDraft headRefOid baseRefName
    commits(last: 10) { nodes { commit { oid statusCheckRollup { contexts(first: 100) {
      pageInfo { hasNextPage }
      nodes {
        __typename
        ... on CheckRun { name databaseId status conclusion checkSuite { app { databaseId } workflowRun { workflow { name } } } }
        ... on StatusContext { context state createdAt }
      }
    } } } } }
  } }
}"""


class Unreadable(Exception):
    """The pull request's state could not be read."""


def latest(nodes):
    """(name, outcome, app) of each check, from its newest run. Two workflows' jobs of one name stay two, and
    so do two apps' checks. `app` is None for a commit status and when the answer does not say."""
    newest = {}
    for node in nodes:
        if node["__typename"] == "CheckRun":
            suite = node.get("checkSuite") or {}
            workflow = ((suite.get("workflowRun") or {}).get("workflow") or {}).get("name", "")
            app = (suite.get("app") or {}).get("databaseId")
            key, order = (app, workflow, node["name"]), node["databaseId"]
            result = outcome(node["status"], node["conclusion"])
        else:
            key, order = (None, None, node["context"]), node["createdAt"]
            status = "pending" if node["state"] in ("PENDING", "EXPECTED") else "completed"
            result = outcome(status, node["state"])
        if key not in newest or order >= newest[key][0]:
            newest[key] = (order, result)
    return [(name, result, app) for (app, _, name), (_, result) in newest.items()]


def verdict(state, require=()):
    """(lines to print, whether the pull request may merge)."""
    pull = state["pull_request"]
    head = pull["headRefOid"]
    rules = [check for rule in state["rules"] if rule["type"] == "required_status_checks"
             for check in rule["parameters"]["required_status_checks"]]
    required = list(dict.fromkeys([check["context"] for check in rules] + list(require)))
    # The apps a rule ties a check to. A rule that names none takes the check from anyone.
    tied = {}
    for check in rules:
        if check.get("integration_id") is not None:
            tied.setdefault(check["context"], set()).add(check["integration_id"])

    on_head, earlier, cut_off = {}, {}, False
    for node in pull["commits"]["nodes"]:
        commit = node["commit"]["oid"]
        contexts = (node["commit"]["statusCheckRollup"] or {}).get("contexts")
        if not contexts:
            continue
        if commit == head:
            cut_off = contexts["pageInfo"]["hasNextPage"]
        for name, result, app in latest(contexts["nodes"]):
            if commit == head:
                on_head.setdefault(name, []).append((result, app))
            else:
                earlier[name] = (commit, result[0])

    lines = ["{} pull request #{}, head {}, base {}".format(
        state["repository"], pull["number"], head[:7], pull.get("baseRefName"))]
    blocked, others = [], []
    for name in required + sorted(set(on_head) - set(required)):
        seen = on_head.get(name, [])
        results = [result for result, _ in seen]
        if results:
            for app in sorted(tied.get(name, set()) - {app for _, app in seen}):
                results.append((NOT_RUN, "missing: the rule takes it only from app {}, and no check here says it came from there".format(app)))
        else:
            why = "missing: no check of this name ran on the head commit"
            if name in earlier:
                commit, before = earlier[name]
                word = {PASSED: "passed", FAILED: "failed", NOT_RUN: "did not run"}[before]
                why = "missing: it {} on {}, another commit than the head {}".format(word, commit[:7], head[:7])
            results = [(NOT_RUN, why)]
        bad = sorted((result for result in results if result[0] != PASSED), key=lambda result: result[0] != FAILED)
        state_, why = bad[0] if bad else results[0]
        kind = "required" if name in required else "not required"
        lines.append("{:8} {}  {}{}".format(state_, name, kind, "  " + why if why else ""))
        if bad:
            (blocked if name in required else others).append(name)

    problems = []
    if pull["isDraft"]:
        problems.append("The pull request is a draft.")
    if not required:
        problems.append("No required check is known: no ruleset names one for the base branch, and no --require did.")
    if cut_off:
        problems.append("The head commit has more checks than the 100 this tool reads, so some were not seen.")
    if blocked:
        problems.append("Required and not passed: {}.".format(", ".join(blocked)))
    last = "NOT READY on {}. {}".format(head[:7], " ".join(problems)) if problems else \
        "READY on {}. Every required check passed.".format(head[:7])
    if others:
        last += " Not required and not passed: {}.".format(", ".join(others))
    return lines + [last], not problems


def _gh(*arguments):
    try:
        done = subprocess.run(["gh", *arguments], check=False, capture_output=True, text=True)
    except FileNotFoundError as error:
        raise Unreadable("`gh` is not installed. Install it, or judge a saved file with --state.") from error
    if done.returncode != 0:
        raise Unreadable(done.stderr.strip() or "`gh` failed")
    return json.loads(done.stdout)


def read(repository, number):
    """The pull request's state and the base branch's rules, as GitHub answers them."""
    repository = repository or _gh("repo", "view", "--json", "nameWithOwner")["nameWithOwner"]
    owner, name = repository.split("/")
    answer = _gh("api", "graphql", "-f", "query=" + QUERY, "-f", "owner=" + owner, "-f", "name=" + name,
                 "-F", "number={}".format(number))
    pull = answer["data"]["repository"]["pullRequest"]
    rules = _gh("api", "repos/{}/rules/branches/{}?per_page=100".format(repository, quote(pull["baseRefName"], safe="")))
    return {"repository": repository, "read_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "pull_request": pull, "rules": rules}


def main(arguments=None):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    which = parser.add_mutually_exclusive_group(required=True)
    which.add_argument("number", type=int, nargs="?", help="the pull request to read from GitHub")
    which.add_argument("--state", type=Path, help="a file that --save wrote")
    parser.add_argument("--repo", help="OWNER/NAME, instead of this checkout's repository")
    parser.add_argument("--require", action="append", default=[], help="also require the check of this name")
    parser.add_argument("--save", type=Path, help="keep what was read in this file")
    options = parser.parse_args(arguments)
    try:
        state = json.loads(options.state.read_text(encoding="utf-8")) if options.state \
            else read(options.repo, options.number)
        lines, ready = verdict(state, options.require)
        if options.save:
            options.save.write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")
    except (Unreadable, OSError, ValueError, KeyError, TypeError) as error:
        print("merge-ready: could not read the pull request's state: {!r}".format(error), file=sys.stderr)
        return 2
    print("\n".join(lines))
    return 0 if ready else 1


if __name__ == "__main__":
    sys.exit(main())
