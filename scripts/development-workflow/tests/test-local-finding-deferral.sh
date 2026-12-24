#!/usr/bin/env bash
# duration: 5
# covers: scripts/development-workflow/tests/test-local-finding-deferral.py
# covers: scripts/development-workflow/local-finding-deferral.py
set -euo pipefail
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
python3 "$SCRIPT_DIR/test-local-finding-deferral.py"
