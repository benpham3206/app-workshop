"""How long each kind of process a test starts may take, in seconds.

Each limit is far above what the call takes on a busy Mac, so only a hang reaches it.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tooling"))

# git on this checkout or a temporary folder.
GIT = 60
# One factory or app tool, or a make target that runs only such tools.
TOOL = 120
# A test run or a mutant run inside a test, or a pool over many states.
SUITE = 300
