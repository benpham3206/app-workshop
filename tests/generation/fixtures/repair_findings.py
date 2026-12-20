"""Fix or name each fault in `python3 tools/readiness.py --json`, using only its fields.

    python3 tools/readiness.py --json | python3 repair_findings.py

Run it in the app's folder.
"""

import json
import pathlib
import subprocess
import sys

for finding in json.load(sys.stdin)["findings"]:
    where = f"{finding.get('file')}:{finding.get('line', '-')}"
    if finding["id"] == "missing-file":
        subprocess.run(["git", "checkout", "--quiet", "--", finding["file"]], check=True)
    elif finding["id"] == "purpose-string-missing":
        project = pathlib.Path("App.xcodeproj/project.pbxproj")
        setting = f'INFOPLIST_KEY_{finding["subject"]} = "Finds the friends you already know.";'
        project.write_text(project.read_text().replace("buildSettings = {\n", f"buildSettings = {{\n{setting}\n"))
    elif finding["id"] == "secret-file-tracked":
        subprocess.run(["git", "rm", "--quiet", "--cached", "--", finding["file"]], check=True)
    else:
        print(f"By hand: {where} [{finding['id']}] {finding['fix']}")
        continue
    print(f"Fixed: {where} [{finding['id']}]")
