#!/usr/bin/env bash
# test-workflow-portfolio-scan-2.sh — fixture proofs from
# test-workflow-portfolio-scan.py, part 2 of 4.
# Snapshots, bounded start, dependency contract and producer boundaries.
# Shared split runner: tests/lib/workflow-portfolio-scan-parts.sh (#2341).
# duration: 260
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
run_workflow_portfolio_scan_part 2 "$SCRIPT_DIR"
