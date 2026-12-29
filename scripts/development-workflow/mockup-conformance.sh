#!/usr/bin/env bash
# mockup-conformance.sh — compare the implementation with the mockup states a
# work item declares (#2216).
#
# Spec: docs/specs/developments/20261223132458_2216-mockup-implementation-conformance/
# Contract: "Implementation conformance" in
# docs/workflow/development-workflow/mockup-framework.md
#
# Usage:
#   mockup-conformance.sh prepare --request <file> --repo-root <dir> --out <dir>
#   mockup-conformance.sh report --out <dir>
#
# `prepare` writes one case per declaration and viewport to a new or empty
# folder. For every case it leaves pending, the actor opens both pages, calls
# readCase from mockup-conformance-read.mjs and records an outcome. `report`
# then applies the result table. When the repository is not opted in to the
# HTML Mockup Framework (#2211), `prepare` answers CONFORMANCE_RUN=not_run and
# reads and writes nothing else.
#
# Output is KEY=value lines on stdout; `report` adds the Markdown between
# REPORT_BEGIN and REPORT_END. Exit codes:
#   0  the check does not run, or every result is Conforms or Not applicable;
#      for prepare, the cases are written
#   1  a result is Finding, Skipped or Stopped; for prepare, the whole run is
#      Stopped
#   2  a caller or environment error: stderr only, empty stdout. Read it as a
#      check that could not complete, never as a pass.
#
# The script writes only under --out and uses no network. Bash 3.2 compatible.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage: mockup-conformance.sh prepare --request <file> --repo-root <dir> --out <dir>
       mockup-conformance.sh report --out <dir>
USAGE
}

die_usage() {
  printf 'mockup-conformance: %s\n' "$1" >&2
  usage >&2
  exit 2
}

die_env() {
  printf 'mockup-conformance: %s\n' "$1" >&2
  exit 2
}

case "${BASH_SOURCE[0]}" in
  */*) script_dir="${BASH_SOURCE[0]%/*}" ;;
  *) script_dir="." ;;
esac
if ! script_dir="$(CDPATH='' cd -- "$script_dir" && pwd)"; then
  die_env "cannot resolve the script folder"
fi
py="$script_dir/mockup-conformance.py"
manifest_module="$script_dir/mockup-manifest-verify.py"
verify="$script_dir/mockup-manifest-verify.sh"

[ "$#" -ge 1 ] || die_usage "missing subcommand"
command_name="$1"
shift
case "$command_name" in
  prepare | report) ;;
  -h | --help)
    usage
    exit 0
    ;;
  *) die_usage "unknown subcommand: $command_name" ;;
esac

request=""
repo_root=""
out=""
while [ "$#" -gt 0 ]; do
  option="$1"
  [ "$#" -ge 2 ] || die_usage "$option needs a value"
  [ -n "$2" ] || die_usage "$option needs a value"
  case "$command_name $option" in
    "prepare --request")
      [ -z "$request" ] || die_usage "$option given twice"
      request="$2"
      ;;
    "prepare --repo-root")
      [ -z "$repo_root" ] || die_usage "$option given twice"
      repo_root="$2"
      ;;
    "prepare --out" | "report --out")
      [ -z "$out" ] || die_usage "$option given twice"
      out="$2"
      ;;
    *) die_usage "unknown argument: $option" ;;
  esac
  shift 2
done
[ -n "$out" ] || die_usage "--out is required"

if ! command -v python3 >/dev/null 2>&1; then
  die_env "python3 (3.9 or later) is required"
fi

status=0
if [ "$command_name" = report ]; then
  python3 -I -B "$py" report --out "$out" --manifest-module "$manifest_module" \
    </dev/null || status=$?
else
  [ -n "$request" ] || die_usage "--request is required"
  [ -n "$repo_root" ] || die_usage "--repo-root is required"
  [ -d "$repo_root" ] || die_usage "--repo-root is not a directory"

  # shellcheck source=scripts/development-workflow/workflow-lib.sh
  source "$script_dir/workflow-lib.sh" || die_env "workflow-lib.sh could not be loaded"
  # Capture the whole opt-in outcome first: a helper that fails stops here.
  optin=""
  optin="$(workflow_design_opt_in "$repo_root")" || die_env "the design opt-in check failed"
  [ -n "$optin" ] || die_env "the design opt-in check failed"
  prefix_line=""
  case "$optin" in
    DESIGN_OPT_IN=opted_in*)
      design_root=""
      while IFS= read -r line; do
        case "$line" in
          DESIGN_ROOT=*)
            design_root="${line#DESIGN_ROOT=}"
            break
            ;;
        esac
      done <<LINES
$optin
LINES
      [ -n "$design_root" ] || die_env "the design opt-in check gave no design root"
      prefix=""
      prefix="$(workflow_design_root_prefix "$design_root")" ||
        die_env "the design root prefix could not be computed"
      prefix_line="DESIGN_ROOT_PREFIX=$prefix"
      ;;
  esac
  {
    printf '%s\n' "$optin"
    if [ -n "$prefix_line" ]; then
      printf '%s\n' "$prefix_line"
    fi
  } | python3 -I -B "$py" prepare --request "$request" --repo-root "$repo_root" --out "$out" \
    --manifest-module "$manifest_module" --verify "$verify" --bash "${BASH:-bash}" || status=$?
fi
# An unexpected failure of the module is an environment error, not a result.
case "$status" in
  0 | 1 | 2) exit "$status" ;;
  *) exit 2 ;;
esac
