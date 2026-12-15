"""Note which tests read this repository's documents, so each one can be held to a mutant.

A test owes a mutant when its own code reads a Markdown file, a workflow, or dependabot.yml of this
repository while it runs. A file the factory reads to build an app is the factory's input, so it does
not count. `tooling/run_tests.py` starts a trace in each of its processes and joins what they saw.
"""

import json
import os
import sys
from pathlib import Path
from typing import Optional


def is_document(path):
    """Whether a path in the repository is a Markdown file, a workflow, or dependabot.yml."""
    return path.endswith(".md") or path == ".github/dependabot.yml" or (
        path.startswith(".github/workflows/") and path.endswith((".yml", ".yaml")))


class Trace:
    """Which test reads which document, noted by an audit hook on every file this process opens."""

    def __init__(self, tests):
        self.tests, self.root = tests, tests.parents[1]
        self.current: Optional[str] = None
        self.reads = {}  # a test id, or (module, name) for a read outside a test, to the documents

    def audit(self, event, arguments):
        if event != "open" or not isinstance(arguments[0], (str, bytes)):
            return
        path, mode, flags = os.fsdecode(arguments[0]), arguments[1], arguments[2]
        if not path.endswith((".md", ".yml", ".yaml")):
            return
        if mode is None:
            # os.open gives no mode, and its relative path can be relative to a folder it also passed.
            if not os.path.isabs(path) or flags & (os.O_WRONLY | os.O_RDWR):
                return
        elif set(mode) & set("wax+"):
            return
        path, inside = os.path.abspath(path), f"{self.root}{os.sep}"
        if not path.startswith(inside) or not is_document(path[len(inside):].replace(os.sep, "/")):
            return
        # The nearest caller inside the repository did the reading. When that is the factory, it is
        # reading its own input, and no test is reading a document.
        frame = sys._getframe(1)
        while frame and not frame.f_code.co_filename.startswith(f"{self.root}{os.sep}"):
            frame = frame.f_back
        if not frame or not frame.f_code.co_filename.startswith(f"{self.tests}{os.sep}"):
            return
        code = frame.f_code
        owner = self.current or (Path(code.co_filename).stem, getattr(code, "co_qualname", code.co_name).split(".")[0])
        self.reads.setdefault(owner, set()).add(path[len(inside):].replace(os.sep, "/"))


def owed(reads, ids):
    """Each test that owes a mutant, with the documents it read.

    A read at import time or in a class fixture belongs to every test of that class, or of the
    module when it happens outside a test class.
    """
    found = {}
    for owner, documents in reads.items():
        if isinstance(owner, str):
            tests = [owner]
        else:
            module, name = owner
            tests = ([test for test in ids if test.startswith(f"{module}.{name}.")]
                     or [test for test in ids if test.startswith(f"{module}.")]
                     or [f"{module}.{name}"])
        for test in tests:
            found.setdefault(test, set()).update(documents)
    return found


def unpaid(reads, ids, mutants):
    """One line for each test that reads a document and that no mutant in the file `mutants` names."""
    named = {mutant["test"] for mutant in json.loads(Path(mutants).read_text(encoding="utf-8"))["mutants"]}
    return [f"{test} reads {', '.join(sorted(documents)[:3])}"
            for test, documents in sorted(owed(reads, ids).items()) if test not in named]
