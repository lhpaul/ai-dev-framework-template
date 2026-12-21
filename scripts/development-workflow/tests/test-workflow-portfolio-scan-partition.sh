#!/usr/bin/env bash
# test-workflow-portfolio-scan-partition.sh — planted-violation proof for the
# partition check in tests/lib/workflow-portfolio-scan-parts.sh (#2341).
#
# The check must pass for the committed partition of
# test-workflow-portfolio-scan.py, and fail, naming the problem, when a test is
# unassigned (including one in a second TestCase class), when an assigned name
# does not exist, and when a test is assigned to two parts. The plants use a
# small fixture module, so this suite runs in seconds.
# duration: 5
# covers: scripts/development-workflow/tests/lib/workflow-portfolio-scan-parts.sh
# covers: scripts/development-workflow/tests/test-workflow-portfolio-scan.py
# covers: scripts/development-workflow/tests/test-workflow-portfolio-scan.sh
# covers: scripts/development-workflow/tests/test-workflow-portfolio-scan-2.sh
# covers: scripts/development-workflow/tests/test-workflow-portfolio-scan-3.sh
# covers: scripts/development-workflow/tests/test-workflow-portfolio-scan-4.sh
set -euo pipefail
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/tests/lib/workflow-portfolio-scan-parts.sh
. "$SCRIPT_DIR/lib/workflow-portfolio-scan-parts.sh"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/portfolio-scan-partition.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# check_passes <name> <py> — the partition check must exit 0.
check_passes() {
  if portfolio_scan_check_partition "$2" >"$WORK/out" 2>&1; then
    pass "$1"
  else
    fail "$1 (expected pass): $(cat "$WORK/out")"
  fi
}

# check_fails <name> <py> <expected-line> — the check must exit non-zero and
# report <expected-line>.
check_fails() {
  if portfolio_scan_check_partition "$2" >"$WORK/out" 2>&1; then
    fail "$1 (expected failure, check passed)"
  elif grep -Fqx -- "  $3" "$WORK/out"; then
    pass "$1"
  else
    fail "$1 (missing '$3'): $(cat "$WORK/out")"
  fi
}

# 1. The committed partition matches the real suite.
check_passes 'committed partition covers test-workflow-portfolio-scan.py exactly' \
  "$SCRIPT_DIR/test-workflow-portfolio-scan.py"

# 2. Each part's wrapper runs its own part number.
index=1
while [ "$index" -le "$PORTFOLIO_SCAN_PART_COUNT" ]; do
  if [ "$index" -eq 1 ]; then
    wrapper="$SCRIPT_DIR/test-workflow-portfolio-scan.sh"
  else
    wrapper="$SCRIPT_DIR/test-workflow-portfolio-scan-$index.sh"
  fi
  if [ -f "$wrapper" ] && grep -Fqx "run_workflow_portfolio_scan_part $index \"\$SCRIPT_DIR\"" "$wrapper"; then
    pass "part $index wrapper $(basename "$wrapper") runs part $index"
  else
    fail "part $index wrapper $(basename "$wrapper") missing or not running part $index"
  fi
  index=$((index + 1))
done

# 3. Plants against a fixture module with two TestCase classes.
cat >"$WORK/fixture.py" <<'PY'
import unittest


class Fixture(unittest.TestCase):
    def test_a(self): pass
    def test_b(self): pass


class Other(unittest.TestCase):
    def test_c(self): pass
PY

PORTFOLIO_SCAN_PART_COUNT=2
PLANT=none
# Overrides the committed partition. Every plant starts from the complete
# partition below and changes exactly one thing.
portfolio_scan_part_tests() {
  case "$PLANT:$1" in
    missing:1) printf '%s\n' Fixture.test_a ;;
    *:1) printf '%s\n' Fixture.test_a Fixture.test_b ;;
    other:2) : ;;
    extra:2) printf '%s\n' Other.test_c Fixture.test_gone ;;
    duplicate:2) printf '%s\n' Other.test_c Fixture.test_a ;;
    *:2) printf '%s\n' Other.test_c ;;
    *) return 1 ;;
  esac
}

PLANT=none
check_passes 'no plant: complete fixture partition passes' "$WORK/fixture.py"
PLANT=missing
check_fails 'plant: test left unassigned' "$WORK/fixture.py" 'unassigned test: Fixture.test_b'
PLANT=other
check_fails 'plant: second TestCase class left unassigned' "$WORK/fixture.py" 'unassigned test: Other.test_c'
PLANT=extra
check_fails 'plant: assigned name that does not exist' "$WORK/fixture.py" 'assigned but not defined: Fixture.test_gone'
PLANT=duplicate
check_fails 'plant: test assigned to two parts' "$WORK/fixture.py" 'assigned to 2 parts: Fixture.test_a'

printf '\nPassed: %s  Failed: %s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
