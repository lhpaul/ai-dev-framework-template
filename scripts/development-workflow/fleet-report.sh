#!/usr/bin/env bash
# fleet-report.sh — turn a run's terminal condition into one Fleet report
# (#1744).
#
# Spec: docs/specs/developments/20261211094045_1744-structured-fleet-reports/
# Contract: Protocol 91 Step 6, "Fleet report (sessions started by Fleet)",
# in docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
#
# Usage:
#   fleet-report.sh check --input <report.json> [--form structured|prose]
#                         [--full-report <file>]
#   fleet-report.sh send  --input <report.json> --full-report <file>
#                         --form structured|prose [--project <fleet-project>]
#                         [--repo-root <dir>]
#
# check validates the input, runs the secret check and prints
# FLEET_REPORT_CHECK=ok|invalid, one FLEET_REPORT_PROBLEM=<text> line per
# problem, FLEET_REPORT_CHARS=<n>, FLEET_REPORT_REDUCED=none|reason_removed|
# lines_reduced, a line --- and the payload (only when ok). It writes no file.
# Exit codes: 0 ok, 1 invalid, 2 usage error.
#
# send keeps the full report under <git common dir>/workflow-fleet-reports/,
# sends one report through `fleet notify`, retries once with a shorter report
# when Fleet refuses one as too long, and prints FLEET_REPORT_OUTCOME,
# FLEET_REPORT_LABEL, FLEET_REPORT_KEPT (when a copy was kept),
# FLEET_REPORT_REASON (not_delivered only) and FLEET_REPORT_LINKS_DROPPED.
# Without --project it sends nothing and keeps nothing (not_applicable).
# Exit codes: 0 for every delivery outcome, 2 usage error (nothing written,
# no command run). An unexpected internal error in send is reported as
# not_delivered with a fixed reason (exit 0); check exits 1 for it.
#
# All logic lives in fleet-report.py, run as python3 -I -B. Bash 3.2
# compatible.

set -euo pipefail

case "${BASH_SOURCE[0]}" in
  */*) script_dir="${BASH_SOURCE[0]%/*}" ;;
  *) script_dir="." ;;
esac
if ! script_dir="$(CDPATH='' cd -- "$script_dir" && pwd)"; then
  printf 'fleet-report: cannot resolve the script folder\n' >&2
  exit 2
fi

if ! command -v python3 >/dev/null 2>&1; then
  printf 'fleet-report: python3 (3.9 or later) is required\n' >&2
  exit 2
fi

exec python3 -I -B "$script_dir/fleet-report.py" "$@"
