#!/usr/bin/env bash
# design-reference-check.sh — check that a spec's design references or a
# plan's design mapping cite mockup screens and states that resolve (#2209).
#
# Spec: docs/specs/developments/20261210090529_2209-design-references-spec-plan/
# Contract: "Citing designs from specs and plans" in
# docs/workflow/development-workflow/mockup-framework.md
#
# Usage:
#   design-reference-check.sh spec <spec-document> [--repo-root <dir>]
#   design-reference-check.sh plan <plan-document> [--repo-root <dir>]
#
# --repo-root defaults to the Git toplevel of the document's folder. The
# script reads the design opt-in with workflow_design_opt_in (#2211); when the
# repository is not opted in it answers Not applicable without reading the
# document. Every declaration is resolved by mockup-manifest-verify.sh
# resolve (#2206).
#
# Output is KEY=value lines on stdout. Exit codes:
#   0  a continuing outcome: Not applicable, No screens affected,
#      All references resolve
#   1  a not-ready or stopped outcome: Section missing, Broken references,
#      Undeclared reference, Mapping incomplete, Invalid configuration
#   2  a caller or environment error: usage, a missing or non-UTF-8 document,
#      a document outside the root, more than one spec beside a plan, a
#      missing python3, a failed opt-in read, or exit 2 or a timeout from the
#      verify script. stderr only, empty stdout.
#
# The script writes no file and uses no network. Bash 3.2 compatible.

set -euo pipefail

usage() {
  cat <<'EOF'
usage: design-reference-check.sh spec <spec-document> [--repo-root <dir>]
       design-reference-check.sh plan <plan-document> [--repo-root <dir>]
EOF
}

die_usage() {
  printf 'design-reference-check: %s\n' "$1" >&2
  usage >&2
  exit 2
}

die_env() {
  printf 'design-reference-check: %s\n' "$1" >&2
  exit 2
}

case "${BASH_SOURCE[0]}" in
  */*) script_dir="${BASH_SOURCE[0]%/*}" ;;
  *) script_dir="." ;;
esac
if ! script_dir="$(CDPATH='' cd -- "$script_dir" && pwd)"; then
  die_env "cannot resolve the script folder"
fi
py="$script_dir/design-reference-check.py"
verify="$script_dir/mockup-manifest-verify.sh"

[ "$#" -ge 1 ] || die_usage "missing subcommand"
stage="$1"
shift
case "$stage" in
  spec | plan) ;;
  -h | --help)
    usage
    exit 0
    ;;
  *) die_usage "unknown subcommand: $stage" ;;
esac

[ "$#" -ge 1 ] || die_usage "missing document"
document="$1"
shift
[ -n "$document" ] || die_usage "empty document path"
case "$document" in
  --*) die_usage "missing document" ;;
esac

repo_root=""
have_root=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo-root)
      [ "$#" -ge 2 ] || die_usage "--repo-root needs a value"
      [ "$have_root" = 0 ] || die_usage "--repo-root given twice"
      repo_root="$2"
      have_root=1
      shift 2
      ;;
    *) die_usage "unknown argument: $1" ;;
  esac
done

if [ ! -f "$document" ]; then
  die_usage "document not found: $document"
fi
if [ "$have_root" = 1 ]; then
  if [ -z "$repo_root" ] || [ ! -d "$repo_root" ]; then
    die_usage "--repo-root is not a directory"
  fi
else
  doc_dir="$(dirname -- "$document")"
  if ! repo_root="$(GIT_OPTIONAL_LOCKS=0 git -C "$doc_dir" rev-parse --show-toplevel 2>/dev/null)" ||
    [ -z "$repo_root" ]; then
    die_usage "the document is not in a Git repository; pass --repo-root"
  fi
fi

if ! command -v python3 >/dev/null 2>&1; then
  die_env "python3 (3.9 or later) is required"
fi

# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$script_dir/workflow-lib.sh"
# Capture the whole opt-in outcome first: a helper that fails stops here and
# the module never starts, as mockup-manifest-verify.sh tree does (fail closed).
optin=""
optin_status=0
optin="$(workflow_design_opt_in "$repo_root")" || optin_status=$?
if [ "$optin_status" -ne 0 ] || [ -z "$optin" ]; then
  die_env "the design opt-in check failed"
fi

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
    done <<EOF
$optin
EOF
    [ -n "$design_root" ] || die_env "the design opt-in check gave no design root"
    prefix=""
    prefix_status=0
    prefix="$(workflow_design_root_prefix "$design_root")" || prefix_status=$?
    if [ "$prefix_status" -ne 0 ]; then
      die_env "the design root prefix could not be computed"
    fi
    prefix_line="DESIGN_ROOT_PREFIX=$prefix"
    ;;
esac

status=0
{
  printf '%s\n' "$optin"
  if [ -n "$prefix_line" ]; then
    printf '%s\n' "$prefix_line"
  fi
} | python3 -I -B "$py" "$stage" "$document" --repo-root "$repo_root" \
  --verify "$verify" --bash "${BASH:-bash}" || status=$?
exit "$status"
