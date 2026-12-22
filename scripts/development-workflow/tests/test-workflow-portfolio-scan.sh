#!/usr/bin/env bash
# test-workflow-portfolio-scan.sh — fixture proofs from
# test-workflow-portfolio-scan.py, part 1 of 4.
# Scan budget, configuration, reader and lane gates.
# Shared split runner: tests/lib/workflow-portfolio-scan-parts.sh (#2341).
# duration: 200
# covers: scripts/development-workflow/workflow-portfolio-scan.sh
# covers: scripts/development-workflow/workflow-portfolio-scan.py
# covers: scripts/development-workflow/workflow-project-reader.py
# covers: scripts/development-workflow/workflow-batch-plan.sh
# covers: scripts/development-workflow/workflow-next-action.sh
# covers: scripts/development-workflow/work-item-repository-routing.py
# covers: scripts/development-workflow/tests/test-workflow-portfolio-scan.py
# covers: scripts/development-workflow/tests/lib/workflow-portfolio-scan-parts.sh
set -euo pipefail
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/tests/lib/workflow-portfolio-scan-parts.sh
. "$SCRIPT_DIR/lib/workflow-portfolio-scan-parts.sh"
run_workflow_portfolio_scan_part 1 "$SCRIPT_DIR"
