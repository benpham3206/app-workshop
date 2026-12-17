#!/usr/bin/env bash
set -euo pipefail

root="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
exec "${PYTHON:-python3}" "$root/tooling/readiness.py" --project "$root" --scan-secrets
