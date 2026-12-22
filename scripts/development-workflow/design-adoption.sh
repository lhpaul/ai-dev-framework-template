#!/usr/bin/env bash
# design-adoption.sh — compare an existing repository with the HTML Mockup
# Framework and, once a person approved it, write the opt-in (#2214).
#
# Spec: docs/specs/developments/20261217111849_2214-mockup-framework-adoption/
# Section: "Adopting the framework in an existing repository" in
# docs/workflow/development-workflow/mockup-framework.md
#
# Usage:
#   design-adoption.sh start      --repo-root <dir>
#   design-adoption.sh check-root --repo-root <dir> --root <path>
#   design-adoption.sh compare    --repo-root <dir> [--root <path>] --type <type>
#       [--not-mockup <folder>]... [--home <home> --kind <kind>]
#       [--accept-change] [--product <name>] [--apps <names>]
#       [--template-source <url-or-path>]
#   design-adoption.sh apply      <the same inputs> [--approved <token>]
#
# Only the section's steps run it. Only `apply` writes in the repository, and
# only the files the approved comparison listed. Output is KEY=value lines on
# stdout, then the Markdown report between REPORT_BEGIN and REPORT_END.
# Exit codes:
#   0  an answer the run can continue or end well with
#   1  a run that cannot start, a rejected design root, Pending differences,
#      or Not completed for any cause except the next one
#   2  a caller error (stderr only), or a check that could not run
#
# Bash 3.2 compatible; the module needs Python 3.9 or later.

set -euo pipefail

usage() {
  cat <<'USAGE'
usage: design-adoption.sh start      --repo-root <dir>
       design-adoption.sh check-root --repo-root <dir> --root <path>
       design-adoption.sh compare    --repo-root <dir> [--root <path>] --type <type> [options]
       design-adoption.sh apply      --repo-root <dir> [--root <path>] --type <type> [options] [--approved <token>]
USAGE
}

die_usage() {
  printf 'design-adoption: %s\n' "$1" >&2
  usage >&2
  exit 2
}

case "${BASH_SOURCE[0]}" in
  */*) script_dir="${BASH_SOURCE[0]%/*}" ;;
  *) script_dir="." ;;
esac
if ! script_dir="$(CDPATH='' cd -- "$script_dir" && pwd)"; then
  printf 'design-adoption: cannot resolve the script folder\n' >&2
  exit 2
fi

[ "$#" -ge 1 ] || die_usage "missing subcommand"
sub="$1"
shift
case "$sub" in
  start | check-root | compare | apply) ;;
  -h | --help)
    usage
    exit 0
    ;;
  *) die_usage "unknown subcommand: $sub" ;;
esac

# Without a usable Python nothing can be checked: row 3 of the Outcome
# resolution table, with the environment as the cause.
if ! command -v python3 >/dev/null 2>&1 ||
  ! python3 -I -c 'import sys; sys.exit(sys.version_info < (3, 9))' >/dev/null 2>&1; then
  case "$sub" in
    start) printf 'ADOPTION_START=config_unreadable\n' ;;
    *) printf 'ADOPTION_OUTCOME=config_unreadable\n' ;;
  esac
  printf '%s\n' 'ADOPTION_LABEL=Not run (configuration unreadable)' \
    'CAUSE=the checks could not run: python3 (3.9 or later) is required' \
    'CORRECTION=fix the environment: install Python 3.9 or later, then run again'
  exit 1
fi

# exec keeps the process id, so a stop signal reaches the module, which
# restores what it wrote.
exec python3 -I -B "$script_dir/design-adoption.py" "$sub" "$@"
