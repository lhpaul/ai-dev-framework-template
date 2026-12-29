#!/usr/bin/env bash
# covers: scripts/development-workflow/mockup-conformance.sh
# covers: scripts/development-workflow/mockup-conformance.py
# covers: scripts/development-workflow/mockup-conformance-read.mjs
# covers: scripts/development-workflow/mockup-manifest-verify.py
# covers: scripts/development-workflow/mockup-manifest-verify.sh
# covers: scripts/development-workflow/tests/fixtures/mockup-conformance/**
# covers: template/design-scaffold/design/mockups/**
# duration: 60
#
# test-mockup-conformance-browser.sh — the browser reader and the whole flow of
# the implementation conformance check (#2216), in headless Chrome.
#
# Contract: "Implementation conformance" in
# docs/workflow/development-workflow/mockup-framework.md
#
# Outcomes:
#   NOT APPLICABLE  the repository has no design scaffold (exit 0)
#   FAILED          Chrome or Node not found in CI (exit 1), or a failed case
#   SKIPPED         Chrome or Node not found outside CI (exit 0)
#   otherwise       every case passed (exit 0)
#
# Environment:
#   MOCKUP_VIEWER_CHROME  when non-empty, the only Chrome candidate
#   CI, GITHUB_ACTIONS    "true" marks a CI run
#
# Needs Bash 3.2 or later, python3, git, Node 20 or later and Chrome. It
# installs nothing, writes only under a temporary directory and uses no network
# beyond 127.0.0.1.

set -euo pipefail

script_dir="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$script_dir/../../.." && pwd)"
SCAFFOLD="$REPO_ROOT/template/design-scaffold"

if [ ! -d "$SCAFFOLD/design/mockups" ]; then
  echo "NOT APPLICABLE: no design scaffold in this repository"
  exit 0
fi

find_chrome() {
  local name candidate mac="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  if [ -n "${MOCKUP_VIEWER_CHROME:-}" ]; then
    if [ -f "$MOCKUP_VIEWER_CHROME" ] && [ -x "$MOCKUP_VIEWER_CHROME" ]; then
      printf '%s\n' "$MOCKUP_VIEWER_CHROME"
    fi
    return 0
  fi
  for name in google-chrome google-chrome-stable chromium chromium-browser; do
    if candidate="$(command -v "$name" 2>/dev/null)"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  if [ -x "$mac" ]; then
    printf '%s\n' "$mac"
  fi
  return 0
}

missing() {
  if [ "${CI:-}" = "true" ] || [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    echo "FAILED: $1 not found"
    exit 1
  fi
  echo "SKIPPED: $1 not found"
  exit 0
}

CHROME="$(find_chrome)"
[ -n "$CHROME" ] || missing Chrome
command -v node >/dev/null 2>&1 || missing Node

WORK="$(mktemp -d "${TMPDIR:-/tmp}/mockup-conformance.XXXXXX")"
trap 'rm -rf "${WORK:?}" 2>/dev/null || true' EXIT

echo "Chrome: $CHROME"
node "$script_dir/fixtures/mockup-conformance/cases.mjs" \
  "$CHROME" "$script_dir/.." "$SCAFFOLD" "$WORK" "${BASH:-bash}"
