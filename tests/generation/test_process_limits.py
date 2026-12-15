"""Every process a test starts has a limit, so a tool that hangs fails a test and never the whole run.

This reads each test file as a syntax tree. `subprocess.run` and its kin need `timeout`, and
`run_limited.run` needs `limit`. A way of starting a process that takes no limit is refused.
"""

import ast
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
# Each call that waits for its process, and the argument that bounds the wait.
BOUNDED = {
    **{f"subprocess.{name}": "timeout" for name in ("run", "call", "check_call", "check_output")},
    "run_limited.run": "limit",
}
# Ways to start a process that cannot be given a limit where they are called.
UNBOUNDED = {
    "subprocess.Popen", "subprocess.getoutput", "subprocess.getstatusoutput",
    "os.system", "os.popen", "os.fork", "os.forkpty", "os.posix_spawn", "os.posix_spawnp",
    *(f"os.spawn{kind}" for kind in ("l", "le", "lp", "lpe", "v", "ve", "vp", "vpe")),
    *(f"os.exec{kind}" for kind in ("l", "le", "lp", "lpe", "v", "ve", "vp", "vpe")),
    "pty.spawn", "asyncio.create_subprocess_exec", "asyncio.create_subprocess_shell", "multiprocessing.Process",
    "multiprocessing.Pool",
}
# In a file that uses a pool of worker processes or threads, each wait for one needs a limit too.
POOLS = ("concurrent.futures",)
POOL_WAITS = ("map", "result", "as_completed")


def names(tree):
    """{the name a file uses: the dotted name it stands for} for what the file imports."""
    found = {}
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                found[alias.asname or alias.name.split(".")[0]] = alias.name if alias.asname else alias.name.split(".")[0]
        elif isinstance(node, ast.ImportFrom) and node.module and not node.level:
            for alias in node.names:
                found[alias.asname or alias.name] = f"{node.module}.{alias.name}"
    return found


def dotted(node, imported):
    """The dotted name an expression reads, through the file's imports, or nothing."""
    parts = []
    while isinstance(node, ast.Attribute):
        parts.append(node.attr)
        node = node.value
    if not isinstance(node, ast.Name) or node.id not in imported:
        return None
    return ".".join([imported[node.id], *reversed(parts)])


def bounded(call, argument):
    """Whether the call passes `argument` by name, and not as None."""
    return any(keyword.arg == argument and not (isinstance(keyword.value, ast.Constant) and keyword.value.value is None)
               for keyword in call.keywords)


def problems(source, file):
    """One line for each process `source` starts, or waits for, without a limit."""
    tree = ast.parse(source, file)
    imported = names(tree)
    pooled = any(name.startswith(POOLS) for name in imported.values())
    found, called = [], set()

    def report(node, text):
        found.append(f"{file}:{node.lineno}: {text}")

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        called.add(id(node.func))
        name = dotted(node.func, imported)
        if name in BOUNDED and not bounded(node, BOUNDED[name]):
            report(node, f"{name} needs {BOUNDED[name]}=")
        elif name in UNBOUNDED:
            report(node, f"{name} takes no limit; use run_limited.run or subprocess.run")
        elif pooled:
            wait = name.rsplit(".", 1)[-1] if name and name.startswith(POOLS) else getattr(node.func, "attr", None)
            if wait in POOL_WAITS and not bounded(node, "timeout"):
                report(node, f"{wait} waits for a worker and needs timeout=")
    for node in ast.walk(tree):
        # A function handed on to be called somewhere else would be called where no one can see its limit.
        if isinstance(node, (ast.Attribute, ast.Name)) and isinstance(node.ctx, ast.Load) and id(node) not in called:
            name = dotted(node, imported)
            if name in BOUNDED or name in UNBOUNDED:
                report(node, f"{name} is passed on without being called; call it with its limit")
    return found


class EveryProcessHasALimit(unittest.TestCase):
    def test_every_process_a_test_starts_has_a_limit(self):
        found = [line for path in sorted(HERE.glob("*.py")) for line in problems(path.read_text(encoding="utf-8"), path.name)]
        self.assertEqual(found, [], "\n" + "\n".join(found))

    def test_the_check_reports_each_way_of_leaving_a_limit_out(self):
        cases = (
            "import subprocess\nsubprocess.run(['true'])\n",
            "import subprocess\nsubprocess.run(['true'], capture_output=True)\n",
            "import subprocess\nsubprocess.run(['true'], timeout=None)\n",
            "import subprocess\nsubprocess.run(['true'], **options)\n",
            "import subprocess as processes\nprocesses.check_output(['true'])\n",
            "from subprocess import check_call as go\ngo(['true'])\n",
            "import subprocess\nrunner = subprocess.run\n",
            "from subprocess import run\nstart(run)\n",
            "import subprocess\nsubprocess.Popen(['true'], timeout=1)\n",
            "import subprocess\nsubprocess.getoutput('true')\n",
            "import os\nos.system('true')\n",
            "import os\nos.popen('true')\n",
            "import os\nos.spawnlp(os.P_WAIT, 'true', 'true')\n",
            "import asyncio\nasyncio.create_subprocess_exec('true')\n",
            "import multiprocessing\nmultiprocessing.Process(target=work)\n",
            "import run_limited\nrun_limited.run(['true'])\n",
            "from concurrent.futures import ProcessPoolExecutor\npool.map(work, items)\n",
            "from concurrent.futures import ProcessPoolExecutor\npool.submit(work).result()\n",
            "from concurrent.futures import ProcessPoolExecutor, as_completed\nfor done in as_completed(jobs): pass\n",
        )
        for source in cases:
            with self.subTest(source):
                self.assertTrue(problems(source, "bad.py"), source)

    def test_the_check_accepts_a_limit(self):
        cases = (
            "import subprocess\nsubprocess.run(['true'], timeout=60)\n",
            "import subprocess\nsubprocess.run(['true'], timeout=limits.GIT)\nsubprocess.CompletedProcess([], 0)\n",
            "import subprocess\ntry:\n    pass\nexcept (subprocess.TimeoutExpired, subprocess.CalledProcessError):\n    pass\n",
            "import run_limited\nrun_limited.run(['true'], limit=60)\n",
            "import os\nos.environ.get('PATH')\nmap(str, [])\n",
            "from concurrent.futures import ProcessPoolExecutor\npool.map(work, items, timeout=60)\nlist(map(str, items))\n",
        )
        for source in cases:
            with self.subTest(source):
                self.assertEqual(problems(source, "good.py"), [])


if __name__ == "__main__":
    unittest.main()
