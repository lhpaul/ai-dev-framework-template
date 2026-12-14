#!/usr/bin/env bash
# test-item-completion-followups.sh - follow-up disposition rows of the
# completion self-check (#1331): deferred follow-ups must stay open and must
# not be closed by the PR; fixed ones are enumerated as eligible to close.

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
HELPER="$REPO_ROOT/scripts/development-workflow/item-completion-self-check.sh"
TMP_ROOT="$(mktemp -d)"
MOCK_BIN="$TMP_ROOT/bin"
PASS_COUNT=0
FAIL_COUNT=0
trap 'rm -rf "$TMP_ROOT"' EXIT

mkdir -p "$MOCK_BIN"
cat > "$MOCK_BIN/gh" <<'MOCK_GH'
#!/usr/bin/env bash
# Minimal gh double. Issue states come from MOCK_ISSUE_<N>; the PR body from
# MOCK_PR_BODY; MOCK_FAIL_ISSUES / MOCK_FAIL_PR_BODY simulate read failures.
if [ "$1" = "repo" ] && [ "$2" = "view" ]; then
  if [ "${MOCK_FAIL_HUB:-}" = "1" ]; then echo "repo view failed" >&2; exit 1; fi
  # Distinct checkout identities: the product checkout reports the product
  # repository, every other directory (the hub/tooling checkout) the tracker.
  if [ -n "${MOCK_PRODUCT_CHECKOUT:-}" ] && [ "$(pwd -P)" = "$MOCK_PRODUCT_CHECKOUT" ]; then
    printf 'example/product\n'
  else
    printf 'example/repo\n'
  fi
  exit 0
fi
if [ "$1" = "issue" ] && [ "$2" = "view" ]; then
  n="$3"
  if [ "${MOCK_FAIL_ISSUES:-}" = "1" ]; then echo "issue read failed" >&2; exit 1; fi
  var="MOCK_ISSUE_$n"
  case "$*" in *"--repo example/product"*) var="MOCK_PRODUCT_ISSUE_$n" ;; esac
  printf '%s\n' "${!var:-OPEN}"
  exit 0
fi
if [ "$1" = "pr" ] && [ "$2" = "view" ]; then
  if [ "${MOCK_FAIL_PR_BODY:-}" = "1" ]; then echo "pr read failed" >&2; exit 1; fi
  case "$*" in
    *commits*--jq*)
      if [ "${MOCK_PR_COMMITS_LARGE:-}" = "1" ]; then
        # Generated here, not exported: a ~500 KB environment string would
        # exceed the per-string exec limit on Linux CI.
        seq 20000 60000 | sed 's/^/Closes #/'
        printf 'Closes #1895\n'
      else
        printf '%s\n' "${MOCK_PR_COMMITS:-}"
      fi
      ;;
    *--jq*) printf '%s\n' "${MOCK_PR_BODY:-}" ;;
    *) printf '%s\n' '{"number":7,"baseRefName":"develop","headRefName":"fix/1331-followups","isDraft":false,"labels":[],"files":[],"statusCheckRollup":[],"comments":[]}' ;;
  esac
  exit 0
fi
echo "unexpected gh invocation: gh $*" >&2
exit 64
MOCK_GH
chmod +x "$MOCK_BIN/gh"
# python3 shim so a closing-keyword scan failure can be simulated.
export REAL_PY
REAL_PY="$(command -v python3)"
cat > "$MOCK_BIN/python3" <<'SHIM'
#!/usr/bin/env bash
case "$*" in
  *strip_inline_code_spans*)
    if [ "${MOCK_FAIL_PY:-}" = "1" ]; then echo "python failed" >&2; exit 1; fi
    ;;
esac
exec "$REAL_PY" "$@"
SHIM
chmod +x "$MOCK_BIN/python3"
export PATH="$MOCK_BIN:$PATH"
unset WORKFLOW_TARGET_GITHUB_REPO
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="In Development"

repo="$TMP_ROOT/repo"
mkdir -p "$repo"
git init -q -b develop "$repo"
git -C "$repo" config user.email test@example.com
git -C "$repo" config user.name Test
printf 'base\n' > "$repo/README.md"
git -C "$repo" add README.md
git -C "$repo" commit -q -m init
git -C "$repo" switch -q -c fix/1331-followups
repo="$(CDPATH='' cd -- "$repo" && pwd -P)"

check() {
  local status output
  set +e
  output="$(cd "${CHECK_CWD:-.}" && "$HELPER" --repo-root "$repo" --issue 1331 --branch fix/1331-followups \
    --stage implementation --worktree-path "$repo" --require-ci-green false "$@" 2>&1)"
  status=$?
  set -e
  printf '%s\n%s\n' "$status" "$output"
}

expect_status() {
  local name="$1" want="$2" out="$3" got
  got="$(head -n 1 <<< "$out")"
  if [ "$got" = "$want" ]; then echo "PASS: $name"; PASS_COUNT=$((PASS_COUNT + 1))
  else echo "FAIL: $name - expected exit $want, got $got"; tail -n +2 <<< "$out"; FAIL_COUNT=$((FAIL_COUNT + 1)); fi
}

expect_row() {
  local name="$1" row="$2" out="$3"
  if grep -Fq -- "$row" <<< "$out"; then echo "PASS: $name"; PASS_COUNT=$((PASS_COUNT + 1))
  else echo "FAIL: $name - missing '$row'"; tail -n +2 <<< "$out"; FAIL_COUNT=$((FAIL_COUNT + 1)); fi
}

echo ""
echo "=== item completion self-check: follow-up disposition ==="

# Happy path: one fixed (closed by PR), one deferred (open, not closed).
export MOCK_PR_BODY=$'Fixes the thing.\n\nCloses #1331\nSee also #1895 (deferred).'
out="$(check --pr 7 --followup 1894=fixed --followup 1895=deferred)"
expect_status "mixed_dispositions_pass" 0 "$out"
expect_row "fixed_enumerated" "| followup.#1894 | verified | fixed in this PR; eligible to close on merge; closing keyword absent |" "$out"
expect_row "deferred_enumerated" "| followup.#1895 | verified | deferred to future PR; open; not closed by PR (closing keyword absent) |" "$out"

# Planted violation: PR body closes a deferred follow-up.
export MOCK_PR_BODY=$'Closes #1331\nCloses #1895'
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "deferred_closed_by_pr_body_blocks" 1 "$out"
expect_row "deferred_closed_by_pr_body_row" "| followup.#1895 | discrepancy | deferred but PR title, body or commit messages close it with a closing keyword |" "$out"

# Closing keyword variants and the qualified same-repo form are all caught.
for body in 'fixes #1895' '(Resolves issue #1895)' 'closed example/repo#1895'; do
  export MOCK_PR_BODY="$body"
  out="$(check --pr 7 --followup 1895=deferred)"
  expect_status "keyword_variant_blocks: $body" 1 "$out"
done

# Commit messages count (post-merge-cleanup reads them too).
export MOCK_PR_BODY='Closes #1331'
export MOCK_PR_COMMITS=$'fix: thing\n\nCloses #1895'
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "deferred_closed_by_commit_blocks" 1 "$out"
unset MOCK_PR_COMMITS

# Not closing references: word-embedded keywords and fenced examples.
for body in 'hotfix #1895' 'disclose #1895' $'```\nCloses #1895\n```'; do
  export MOCK_PR_BODY="$body"
  out="$(check --pr 7 --followup 1895=deferred)"
  expect_status "not_a_closing_reference: ${body%%$'\n'*}" 0 "$out"
done

# Large closing-reference output must not turn a match into "absent" (grep -q
# under pipefail would SIGPIPE its writer).
export MOCK_PR_BODY='Closes #1331'
export MOCK_PR_COMMITS_LARGE=1
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "large_reference_output_still_detects_match" 1 "$out"
expect_row "large_reference_output_row" "| followup.#1895 | discrepancy |" "$out"
unset MOCK_PR_COMMITS_LARGE

# A longer issue number sharing the prefix is not a match.
export MOCK_PR_BODY='Closes #18950'
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "prefix_number_not_matched" 0 "$out"

# Planted violation: deferred issue is already closed.
export MOCK_PR_BODY='Closes #1331'
export MOCK_ISSUE_1895=CLOSED
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "deferred_closed_issue_blocks" 1 "$out"
expect_row "deferred_closed_issue_row" "| followup.#1895 | discrepancy | deferred but state=CLOSED; must remain open |" "$out"
unset MOCK_ISSUE_1895

# Unreadable evidence is not treated as a pass.
export MOCK_FAIL_ISSUES=1
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "unreadable_issue_state_blocks" 1 "$out"
expect_row "unreadable_issue_state_row" "| followup.#1895 | unavailable_required |" "$out"
unset MOCK_FAIL_ISSUES
export MOCK_FAIL_PR_BODY=1
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "unreadable_pr_body_blocks" 1 "$out"
unset MOCK_FAIL_PR_BODY

# A failed closing-keyword scan is not read as "no closing keyword".
export MOCK_PR_BODY='Closes #1331'
export MOCK_FAIL_PY=1
out="$(check --pr 7 --followup 1895=deferred)"
unset MOCK_FAIL_PY
expect_status "scan_failure_blocks" 1 "$out"
expect_row "scan_failure_row" "| followup.#1895 | unavailable_required |" "$out"

# Without a PR the closing-keyword proof is impossible: fail closed.
out="$(check --followup 1895=deferred)"
expect_status "no_pr_deferred_unproven_blocks" 1 "$out"
expect_row "no_pr_deferred_row" "| followup.#1895 | unavailable_required | deferred; open; closing keywords not checked because --pr was omitted |" "$out"
out="$(check --followup 1894=fixed)"
expect_status "no_pr_fixed_still_lists" 0 "$out"

# workflow_hub: follow-up numbers belong to the tracker (hub) repository,
# example/repo here; the PR lives in the product repository, example/product.
# The product repo's own issue #1895 (a trap) is OPEN throughout: reading it
# instead of the tracker's would hide a closed hub issue.
export WORKFLOW_TARGET_GITHUB_REPO="example/product"
# Run from the product checkout so a tracker lookup keyed on cwd would be wrong.
export MOCK_PRODUCT_CHECKOUT="$repo" CHECK_CWD="$repo"
export MOCK_PRODUCT_ISSUE_1895=OPEN
export MOCK_ISSUE_1895=CLOSED
export MOCK_PR_BODY='Closes #1331'
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "hub_closed_tracker_issue_blocks" 1 "$out"
expect_row "hub_closed_row" "deferred but state=CLOSED" "$out"
unset MOCK_ISSUE_1895
export MOCK_PR_BODY=$'Closes #1331\nCloses example/repo#1895'
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "hub_qualified_reference_blocks" 1 "$out"
export MOCK_PR_BODY='Closes #1895'
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "hub_bare_reference_names_product_issue_passes" 0 "$out"
export MOCK_FAIL_HUB=1
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "hub_unresolvable_blocks" 1 "$out"
expect_row "hub_unresolvable_row" "| followup.#1895 | unavailable_required | cannot resolve tracker repository" "$out"
unset MOCK_FAIL_HUB MOCK_PRODUCT_ISSUE_1895 MOCK_PRODUCT_CHECKOUT CHECK_CWD

# Same repository spelled with different case is still the same repository:
# a bare closing keyword must still count.
export WORKFLOW_TARGET_GITHUB_REPO="Example/Repo"
export MOCK_PR_BODY='Closes #1895'
out="$(check --pr 7 --followup 1895=deferred)"
expect_status "slug_case_difference_still_same_repo_blocks" 1 "$out"
unset WORKFLOW_TARGET_GITHUB_REPO

# Cleanup claim: run from the base checkout, naming the merged item branch.
git -C "$repo" switch -q develop
export MOCK_PR_BODY='Closes #1331'
out="$("$HELPER" --repo-root "$repo" --issue 1331 --branch fix/1331-followups --stage cleanup --worktree-path "$repo" --pr 7 --expected-base develop --require-ci-green false --followup 1895=deferred 2>&1; echo "rc=$?")"
if grep -Fq "| followup.#1895 | verified | deferred to future PR" <<< "$out" && ! grep -Fq "pull_request.head | discrepancy" <<< "$out"; then
  echo "PASS: cleanup_claim_shape_verifies_deferred_without_head_discrepancy"; PASS_COUNT=$((PASS_COUNT + 1))
else
  echo "FAIL: cleanup_claim_shape_verifies_deferred_without_head_discrepancy"; echo "$out"; FAIL_COUNT=$((FAIL_COUNT + 1))
fi
git -C "$repo" switch -q fix/1331-followups

# Linear follow-up identifiers (#2221): <TEAM>-<number> is accepted beside GitHub numbers.
export MOCK_PR_BODY=$'Fixes the thing.\n\nCloses #1331\nSee also LEA-124 (deferred).'
export MOCK_PR_COMMITS=''
out="$(check --pr 7 --followup LEA-123=fixed --followup LEA-124=deferred --followup-observed-state LEA-124=Backlog --followup 1895=deferred)"
expect_status "linear_and_github_dispositions_pass" 0 "$out"
expect_row "linear_fixed_enumerated" "| followup.LEA-123 | verified | fixed in this PR; eligible to close on merge; closing keyword absent |" "$out"
expect_row "linear_deferred_enumerated" "| followup.LEA-124 | verified | deferred to future PR; Linear follow-up, observed status=Backlog; not closed by PR (closing keyword absent) |" "$out"
expect_row "github_row_unchanged_beside_linear" "| followup.#1895 | verified | deferred to future PR; open; not closed by PR (closing keyword absent) |" "$out"

# Planted violation: PR body or a commit message closes a deferred Linear follow-up.
for body in 'Closes LEA-124' 'fixes lea-124' '(Resolves issue LEA-124)'; do
  export MOCK_PR_BODY="$body"
  out="$(check --pr 7 --followup LEA-124=deferred)"
  expect_status "linear_keyword_variant_blocks: $body" 1 "$out"
  expect_row "linear_keyword_variant_row: $body" "| followup.LEA-124 | discrepancy | deferred but PR title, body or commit messages close it with a closing keyword |" "$out"
done
export MOCK_PR_BODY='Closes #1331'
export MOCK_PR_COMMITS=$'fix: thing\n\nCloses LEA-124'
out="$(check --pr 7 --followup LEA-124=deferred)"
expect_status "linear_commit_keyword_blocks" 1 "$out"
export MOCK_PR_COMMITS=''

# A longer Linear number sharing the prefix, and a fenced example, are not matches.
export MOCK_PR_BODY=$'Closes LEA-1245\n```\nCloses LEA-124\n```'
out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-124=Todo)"
expect_status "linear_longer_number_and_fence_not_matched" 0 "$out"

# A deferred Linear follow-up
# verifies only with a recognized open status read through the Linear MCP.
export MOCK_PR_BODY='See LEA-124 later.'
out="$(check --pr 7 --followup LEA-124=deferred)"
expect_status "linear_missing_status_fails_closed" 1 "$out"
expect_row "linear_missing_status_row" "| followup.LEA-124 | unavailable_required | deferred; Linear follow-up; status not observed;" "$out"
for terminal in Done Canceled Cancelled Merged released duplicate Completed " Done "; do
  out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state "LEA-124=$terminal")"
  expect_status "linear_terminal_status_blocks: $terminal" 1 "$out"
  expect_row "linear_terminal_status_row: $terminal" "| followup.LEA-124 | discrepancy | deferred but observed status=$terminal; must remain open |" "$out"
done
for unknown in Shipped Archived "Won't Do"; do
  out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state "LEA-124=$unknown")"
  expect_status "linear_unknown_status_fails_closed: $unknown" 1 "$out"
  expect_row "linear_unknown_status_row: $unknown" "| followup.LEA-124 | unavailable_required | deferred; observed status=$unknown is not a recognized" "$out"
done
for open_status in "Plan Ready" "In Development" started unstarted " backlog "; do
  out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state "LEA-124=$open_status")"
  expect_status "linear_open_status_verifies: $open_status" 0 "$out"
  expect_row "linear_open_status_row: $open_status" "| followup.LEA-124 | verified | deferred to future PR; Linear follow-up, observed status=" "$out"
done
# Repeated statuses fail closed: any terminal one wins, whatever the order, and
# differing open statuses are not resolved by order.
for pair in "Backlog Done" "Done Backlog"; do
  first="${pair% *}"; second="${pair#* }"
  out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state "LEA-124=$first" --followup-observed-state "LEA-124=$second")"
  expect_status "linear_repeated_terminal_wins: $pair" 1 "$out"
  expect_row "linear_repeated_terminal_row: $pair" "| followup.LEA-124 | discrepancy | deferred but observed status=Done; must remain open |" "$out"
done
out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-124=Backlog --followup-observed-state LEA-124=Started)"
expect_status "linear_conflicting_open_statuses_fail_closed" 1 "$out"
expect_row "linear_conflicting_open_statuses_row" "| followup.LEA-124 | unavailable_required | deferred; observed status=Backlog / Started (conflicting) is not a recognized" "$out"
out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-124=Todo --followup-observed-state LEA-124=Todo)"
expect_status "linear_repeated_same_status_verifies" 0 "$out"
out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-124=Backlog --followup-observed-state "LEA-124= backlog ")"
expect_status "linear_repeated_status_case_and_padding_verifies" 0 "$out"
out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-124=Todo --followup-observed-state LEA-124=Started --followup-observed-state LEA-124=Backlog)"
expect_row "linear_three_conflicting_statuses_row" "| followup.LEA-124 | unavailable_required | deferred; observed status=Todo / Started (conflicting) is not a recognized" "$out"
# A pipe in a status cannot break the table row.
out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state "LEA-124=Won't|Do")"
expect_status "linear_pipe_status_fails_closed" 1 "$out"
expect_row "linear_pipe_status_row" "| followup.LEA-124 | unavailable_required | deferred; observed status=Won't\\|Do is not a recognized" "$out"
# The status of another follow-up does not stand in for this one.
out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-125=Todo)"
expect_status "linear_other_id_status_not_used" 1 "$out"
# Every Linear magic word closes it, even with an open status.
for body in 'Completes LEA-124' 'completed LEA-124' 'Completing LEA-124' 'Fixes: LEA-124' 'fixing LEA-124' 'Closing LEA-124' 'resolving LEA-124' 'Resolves:LEA-124' \
  'Implements LEA-124' 'implement LEA-124' 'implemented LEA-124' 'Implementing LEA-124' 'Linear issue LEA-124' \
  'Closes LEA-123, LEA-124' 'Fixes LEA-123, LEA-9, and LEA-124' 'Resolves LEA-123 and LEA-124' 'Closes LEA-123 & LEA-124' \
  'Fixes https://linear.app/acme/issue/LEA-124/some-title' 'Closes LEA-123, https://linear.app/acme/issue/LEA-124' \
  'Fixes <https://linear.app/acme/issue/LEA-124/fix-utf-8>'; do
  export MOCK_PR_BODY="$body"
  out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-124=Todo)"
  expect_status "linear_magic_word_blocks: $body" 1 "$out"
  expect_row "linear_magic_word_row: $body" "| followup.LEA-124 | discrepancy | deferred but PR title, body or commit messages close it with a closing keyword |" "$out"
done
for body in 'Completes LEA-1245' 'Incomplete LEA-124' 'See LEA-124 for completing work' \
  'Closes LEA-123. LEA-124 stays open' 'Fixes LEA-123, then revisit LEA-124' 'See https://linear.app/acme/issue/LEA-124' \
  'Closes https://linear.app/acme/issue/LEA-123/follow-LEA-124'; do
  export MOCK_PR_BODY="$body"
  out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-124=Todo)"
  expect_status "linear_magic_word_not_matched: $body" 0 "$out"
done
# A closing keyword still wins over an open status.
export MOCK_PR_BODY='Closes LEA-124'
out="$(check --pr 7 --followup LEA-124=deferred --followup-observed-state LEA-124=Todo)"
expect_status "linear_keyword_beats_open_status" 1 "$out"
for bad in LEA-124 LEA-124= "LEA-124=  " lea-124=Todo 124=Todo =Todo; do
  out="$(check --pr 7 --followup-observed-state "$bad")"
  expect_status "malformed_observed_state_rejected: $bad" 64 "$out"
done
export MOCK_PR_BODY=$'Closes LEA-1245\n```\nCloses LEA-124\n```'

# A Linear deferred follow-up cannot be proven without the PR text.
out="$(check --followup LEA-124=deferred)"
expect_status "linear_deferred_without_pr_fails_closed" 1 "$out"
expect_row "linear_deferred_without_pr_row" "| followup.LEA-124 | unavailable_required | deferred; Linear follow-up; closing keywords not checked because --pr was omitted |" "$out"
export MOCK_FAIL_PR_BODY=1
out="$(check --pr 7 --followup LEA-124=deferred)"
expect_status "linear_deferred_unreadable_pr_fails_closed" 1 "$out"
unset MOCK_FAIL_PR_BODY
export MOCK_PR_BODY='Closes #1331'

# Without --followup nothing is added.
out="$(check --pr 7)"
expect_status "no_followup_flag_passes" 0 "$out"
if grep -Fq "followup." <<< "$out"; then echo "FAIL: no_followup_rows_absent"; FAIL_COUNT=$((FAIL_COUNT + 1))
else echo "PASS: no_followup_rows_absent"; PASS_COUNT=$((PASS_COUNT + 1)); fi

# Malformed values are rejected up front.
for bad in 1895 abc=deferred 1895=maybe 1895= =deferred "1a=fixed" LEA-123 LEA-123=maybe lea-123=fixed LEA123=fixed LEA-=fixed LEA-0=fixed LEA-12a=deferred -123=fixed 1LEA-12=fixed; do
  out="$(check --followup "$bad")"
  expect_status "malformed_rejected: $bad" 64 "$out"
done

echo ""
echo "=== Results ==="
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
