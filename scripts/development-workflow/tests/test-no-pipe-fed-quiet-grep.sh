#!/usr/bin/env bash
# test-no-pipe-fed-quiet-grep.sh - Whole-tree guard against pipe-fed quiet grep.
#
# Issues #2229 and #2341: Step 8a piped a 174 KB reviewer-loop summary into `grep -q`.
# Under `pipefail` (every workflow script runs `set -euo pipefail`), grep -q
# exits on the first match, the producer dies with SIGPIPE and the pipeline
# returns 141, so a match reads as "no match". The fix moved every such check
# to a here-string. This suite keeps the whole tree there: it runs the SH006
# detector from workflow-shell-guard-lint.py over every tracked shell script
# under scripts/, nested helpers such as tests/lib/ included, except the test
# cases themselves (tests/test-*.sh; the lint already checks their added lines),
# and requires zero unsuppressed hits, with a planted-violation proof in both
# directions.
#
# duration: 5
# covers: scripts/development-workflow/*.sh
# covers: scripts/lint/*.sh
# covers: scripts/development-workflow/tests/lib/*.sh
# covers: scripts/*.sh
# covers: scripts/lint/workflow-shell-guard-lint.py

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"

PASS_COUNT=0
FAIL_COUNT=0

run_test() {
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name - expected '$expected', got '$actual'"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

# scan <file>... prints one "path:line: content" per unsuppressed hit, then
# "hits=<n> files=<n>".
scan() {
  python3 - "$REPO_ROOT/scripts/lint/workflow-shell-guard-lint.py" "$@" <<'PY'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("workflow_shell_guard_lint", sys.argv[1])
lint = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = lint
spec.loader.exec_module(lint)

hits = 0
paths = sys.argv[2:]
for path in paths:
    text = open(path, encoding="utf-8").read()
    lines = [lint.AddedLine(path, number, content)
             for number, content in enumerate(text.split("\n"), start=1)]
    for line in lint.logical_lines(lines, join_comment_lines=False):
        stripped = line.content.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if lint.has_suppression(line, "SH006"):
            continue
        if lint.has_pipe_quiet_grep(line.content):
            hits += 1
            print(f"{path}:{line.line}: {stripped[:160]}")
print(f"hits={hits} files={len(paths)}")
PY
}

# --- 1. The shipped tree has no pipe-fed quiet grep --------------------------
TREE=()
while IFS= read -r tracked; do
  case "$tracked" in
    scripts/development-workflow/tests/test-*.sh) continue ;;
  esac
  TREE+=("$REPO_ROOT/$tracked")
done < <(git -C "$REPO_ROOT" ls-files -- 'scripts/*.sh')
tree_report="$(scan ${TREE[@]+"${TREE[@]}"})"
tree_summary="$(tail -n 1 <<<"$tree_report")"
if [ "$tree_summary" != "hits=0 files=${#TREE[@]}" ]; then
  printf '%s\n' "$tree_report"
fi
run_test "workflow_tree_has_no_pipe_fed_quiet_grep" "hits=0 files=${#TREE[@]}" "$tree_summary"
run_test "workflow_tree_scanned_scripts" "yes" "$([ "${#TREE[@]}" -gt 50 ] && echo yes || echo no)"
tree_listing="$(printf '%s\n' ${TREE[@]+"${TREE[@]}"})"
run_test "workflow_tree_includes_nested_helpers" "yes" \
  "$(grep -Fqx "$REPO_ROOT/scripts/development-workflow/tests/lib/workflow-portfolio-scan-parts.sh" <<<"$tree_listing" && echo yes || echo no)"
run_test "workflow_tree_excludes_test_cases" "no" \
  "$(grep -Fqx "$REPO_ROOT/scripts/development-workflow/tests/test-no-pipe-fed-quiet-grep.sh" <<<"$tree_listing" && echo yes || echo no)"

# --- 2. Planted-violation proof ---------------------------------------------
# Plant the exact #2229 defect in a copy of a real script: the guard must report
# it at the planted line, and the unmodified copy must stay clean.
PLANT_TMP="$(mktemp -d)"
trap 'rm -rf "$PLANT_TMP"' EXIT
clean_copy="$PLANT_TMP/changelog-fragments.sh"
cp "$REPO_ROOT/scripts/development-workflow/changelog-fragments.sh" "$clean_copy"
planted_copy="$PLANT_TMP/changelog-fragments-planted.sh"
cp "$clean_copy" "$planted_copy"
planted_line="$(($(wc -l < "$planted_copy") + 1))"
pipe='|'
printf 'if echo "$LOOP_SUMMARY_BODY" %s grep -Eiq "Result: clean"; then :; fi\n' "$pipe" >> "$planted_copy"

planted_report="$(scan "$planted_copy")"
run_test "plant_reported" "hits=1 files=1" "$(tail -n 1 <<<"$planted_report")"
run_test "plant_reported_at_planted_line" "yes" \
  "$(grep -Fq "$planted_copy:$planted_line:" <<<"$planted_report" && echo yes || echo no)"
run_test "plant_removed_clean" "hits=0 files=1" "$(tail -n 1 <<<"$(scan "$clean_copy")")"

# A same-line SH006 suppression is honored, so intentional fixtures stay possible.
suppressed_copy="$PLANT_TMP/changelog-fragments-suppressed.sh"
cp "$clean_copy" "$suppressed_copy"
printf 'if echo "$x" %s grep -q y; then :; fi  # workflow-shell-guard: allow SH006 - fixture\n' "$pipe" >> "$suppressed_copy"
run_test "suppressed_plant_allowed" "hits=0 files=1" "$(tail -n 1 <<<"$(scan "$suppressed_copy")")"

echo "${PASS_COUNT} passed, ${FAIL_COUNT} failed"
[ "$FAIL_COUNT" -eq 0 ]
