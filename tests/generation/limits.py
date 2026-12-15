"""How long each kind of process a test starts may take, in seconds.

Each limit is far above what the call takes on a busy Mac, so only a hang reaches it.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tooling"))
import run_limited  # noqa: E402

# git on this checkout or a temporary folder.
GIT = 60
# One factory or app tool, or a make target that runs only such tools.
TOOL = 120
# A test run or a mutant run inside a test, or a pool over many states.
SUITE = 300
# A build, a test, or a measure with Xcode. The first build on a new GitHub runner took 18 minutes,
# and the CI job allows 60.
XCODE = 2400


def xcode(test, command, cwd, env=None):
    """Run a make target that uses Xcode. It shows its progress and, at the limit, what was running."""
    return run_limited.run(command, cwd=cwd, env=env, limit=XCODE, test=test.id())
