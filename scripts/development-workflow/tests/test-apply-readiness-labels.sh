#!/usr/bin/env bash
# shellcheck shell=bash
# test-apply-readiness-labels.sh - readiness-label gate tests (#1408).
# covers: scripts/development-workflow/workflow-config-resolver.py
# covers: scripts/development-workflow/apply-readiness-labels.sh
# covers: scripts/development-workflow/workflow-lib.sh
# covers: docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
# covers: docs/workflow/development-workflow/protocols/95-run-epic-protocol.md
# covers: docs/workflow/development-workflow/protocols/03-implement-development-protocol.md
# covers: docs/workflow/development-workflow/protocols/05-prepare-release-protocol.md
# covers: docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md
# covers: .claude/commands/sync-template.md
# covers: .claude/skills/sync-template.md
# covers: .cursor/commands/sync-template.md
#
# Readiness labels are input to the merge gates, so the gate must refuse on
# every state that does not prove a finished, clean reviewer verdict. The
# planted failing case is the absent reviewer check run: Cursor "Restrict
# Access" can make Bugbot refuse to run, and treating "no check run" as
# "reviewer clean" is the exact defect this helper exists to prevent.

# covers: scripts/development-workflow/tests/lib/readiness-label-fixture.sh
# duration: 120

# shellcheck source=scripts/development-workflow/tests/lib/readiness-label-fixture.sh
source "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/readiness-label-fixture.sh"

echo "=== Area 1: refuse on incomplete reviewer verdict ==="

# Planted failing case: reviewer never published a check run for this head.
# shellcheck disable=SC2154 # Provided by the shared readiness fixture or its caller.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS='{"check_runs":[]}'
result="$(run_helper)"
run_test "absent_reviewer_check_exit" "1" "${result%%|*}"
run_test "absent_reviewer_check_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "absent_reviewer_check_result" "refused" "$(field "$result" RESULT)"
run_test "absent_reviewer_check_no_label_applied" "0" "$(edit_count)"

# Reviewer started but has not finished.
# shellcheck disable=SC2154 # Provided by the shared readiness fixture or its caller.
MOCK_CHECK_RUNS="$_bugbot_running"
result="$(run_helper)"
run_test "reviewer_not_completed_exit" "1" "${result%%|*}"
run_test "reviewer_not_completed_reason" "reviewer-check-not-completed" "$(field "$result" REASON)"
run_test "reviewer_not_completed_no_label_applied" "0" "$(edit_count)"

# Reviewer completed with blocking findings.
# shellcheck disable=SC2154 # Provided by the shared readiness fixture or its caller.
MOCK_CHECK_RUNS="$_bugbot_failed"
MOCK_COMMENTS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"body":"**High Severity** leak in the reject path"}]'
result="$(run_helper)"
run_test "blocking_findings_exit" "1" "${result%%|*}"
run_test "blocking_findings_reason" "blocking-findings" "$(field "$result" REASON)"
run_test "blocking_findings_count" "1" "$(field "$result" BLOCKING_FINDING_COUNT)"
run_test "blocking_findings_marked_needs_fixes" "1" "$(grep -c 'add-label needs-fixes' "$_LABEL_LOG" || true)"
run_test "blocking_findings_no_readiness_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"

# A CHANGES_REQUESTED review is blocking regardless of body text.
# shellcheck disable=SC2154 # Provided by the shared readiness fixture or its caller.
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper)"
run_test "changes_requested_exit" "1" "${result%%|*}"
run_test "changes_requested_reason" "blocking-findings" "$(field "$result" REASON)"

# PR #1818 F2 round 11 (thread PRRT_kwDORWAxaM6mzC5k): a check run that
# concludes `success` while the reviewer posted blocking inline comments
# (comment-only findings) must still mark the PR `needs-fixes`. The
# per-platform verdict block (~line 647) runs BEFORE
# count_reviewer_blocking_findings accumulates, so the aggregate
# blocking-findings refusal fired with no needs-fixes annotation.
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"body":"**High Severity** leak in the reject path","created_at":"2026-01-02T00:00:00Z"}]'
MOCK_REVIEWS='[]'
result="$(run_helper)"
run_test "comment_only_findings_exit" "1" "${result%%|*}"
run_test "comment_only_findings_reason" "blocking-findings" "$(field "$result" REASON)"
run_test "comment_only_findings_count" "1" "$(field "$result" BLOCKING_FINDING_COUNT)"
run_test "comment_only_findings_marked_needs_fixes" "1" "$(grep -c 'add-label needs-fixes' "$_LABEL_LOG" || true)"
run_test "comment_only_findings_no_readiness_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
MOCK_COMMENTS='[]'

echo ""
echo "=== Area 2: refuse on unresolved CI ==="

MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_PR_JSON="$(_with_ci SUCCESS)"
result="$(run_helper)"
run_test "clean_state_exit" "0" "${result%%|*}"
run_test "clean_state_result" "labeled" "$(field "$result" RESULT)"
run_test "clean_state_reason" "gate-passed" "$(field "$result" REASON)"
run_test "clean_state_applies_label" "1" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Bare `statusCheckRollup: []` is not evidence CI ran; the gate allows it (the
# reviewer check run is read separately) but must never crash on it.
MOCK_PR_JSON="$_empty_rollup"
result="$(run_helper)"
run_test "empty_rollup_exit" "0" "${result%%|*}"

MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"'"$_BRANCH"'","labels":[],"statusCheckRollup":[{"__typename":"CheckRun","name":"ShellCheck","workflowName":"ShellCheck","status":"IN_PROGRESS","conclusion":null}]}'
result="$(run_helper)"
run_test "ci_pending_exit" "1" "${result%%|*}"
run_test "ci_pending_reason" "ci-pending" "$(field "$result" REASON)"
run_test "ci_pending_no_label_applied" "0" "$(edit_count)"

MOCK_PR_JSON="$(_with_ci FAILURE)"
result="$(run_helper)"
run_test "ci_failing_exit" "1" "${result%%|*}"
run_test "ci_failing_reason" "ci-failing" "$(field "$result" REASON)"

# The reviewer's own check run is excluded from the CI classification, so a
# `success` (or a `failure`) Bugbot run never counts as a failing CI check.
MOCK_CHECK_RUNS="$_bugbot_failed"
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"'"$_BRANCH"'","labels":[],"statusCheckRollup":[{"__typename":"CheckRun","name":"Cursor Bugbot","workflowName":"Cursor","status":"COMPLETED","conclusion":"FAILURE"}]}'
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
result="$(run_helper)"
run_test "reviewer_check_not_counted_as_ci" "refused" "$(field "$result" RESULT)"
run_test "reviewer_check_excluded_from_ci_counts" "0" "$(field "$result" FAILING_CHECK_COUNT)"

# Latest check-run wins when duplicates exist for the same name.
# shellcheck disable=SC2154 # Provided by the shared readiness fixture or its caller.
MOCK_CHECK_RUNS="$_bugbot_dup"
MOCK_PR_JSON="$(_with_ci SUCCESS)"
result="$(run_helper)"
run_test "duplicate_check_run_keeps_latest_exit" "0" "${result%%|*}"
# Round 21 (PRRT_kwDORWAxaM6m6dJ3): a newly queued rerun has no started_at /
# completed_at; it is the NEWEST run and must beat the older completed success.
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"success","started_at":"2026-02-01T00:00:00Z"},{"name":"Cursor Bugbot","status":"queued","conclusion":null,"started_at":null,"completed_at":null}]}'
result="$(run_helper)"
run_test "queued_rerun_beats_older_success_reason" "reviewer-check-not-completed" "$(field "$result" REASON)"

# A `neutral` Bugbot check is clean ONLY when no unavailable notice exists for
# the head. These two assertions are the planted failing case for PR #1818,
# where a bare `neutral` was read as a clean reviewer verdict.
# shellcheck disable=SC2154 # Provided by the shared readiness fixture or its caller.
MOCK_CHECK_RUNS="$_bugbot_neutral"
# shellcheck disable=SC2154 # Provided by the shared readiness fixture or its caller.
MOCK_ISSUE_COMMENTS="$_usage_limit_comment"
MOCK_PR_JSON="$(_with_ci SUCCESS)"
result="$(run_helper)"
run_test "neutral_with_usage_limit_exit" "1" "${result%%|*}"
run_test "neutral_with_usage_limit_reason" "reviewer-unavailable" "$(field "$result" REASON)"
run_test "neutral_with_usage_limit_no_label" "0" "$(edit_count)"
MOCK_ISSUE_COMMENTS='[]'
result="$(run_helper)"
run_test "neutral_without_notice_exit" "0" "${result%%|*}"
run_test "neutral_without_notice_result" "labeled" "$(field "$result" RESULT)"
# A notice older than the check run must not refuse a genuine neutral verdict.
MOCK_ISSUE_COMMENTS='[{"user":{"login":"cursor[bot]"},"created_at":"2020-01-01T00:00:00Z","body":"Bugbot couldn'\''t run - usage limit reached"}]'
result="$(run_helper)"
run_test "stale_notice_does_not_refuse" "labeled" "$(field "$result" RESULT)"
MOCK_ISSUE_COMMENTS='[]'

echo ""
echo "=== Area 3: argument validation ==="

set +e
PATH="$_BIN:$PATH" AI_DEV_WORKFLOW_CONFIG_FILE="$TMP_ROOT/workflow.yaml" \
  "$HELPER" --pr 42 --repo acme/widgets --label ready-for-merge >/dev/null 2>&1
code=$?
set -e
run_test "unknown_label_exit" "2" "$code"

set +e
PATH="$_BIN:$PATH" AI_DEV_WORKFLOW_CONFIG_FILE="$TMP_ROOT/workflow.yaml" \
  "$HELPER" --pr abc --repo acme/widgets --label ready-for-human-review >/dev/null 2>&1
code=$?
set -e
run_test "non_numeric_pr_exit" "2" "$code"

set +e
PATH="$_BIN:$PATH" AI_DEV_WORKFLOW_CONFIG_FILE="$TMP_ROOT/workflow.yaml" \
  "$HELPER" --bogus >/dev/null 2>&1
code=$?
set -e
run_test "unknown_arg_exit" "2" "$code"

# A failed state read escalates rather than labelling.
set +e
out="$(PATH="$_BIN:$PATH" AI_DEV_WORKFLOW_CONFIG_FILE="$TMP_ROOT/workflow.yaml" MOCK_GH_LOG="$_LABEL_LOG" MOCK_CHECK_RUNS_EXIT=1 \
  MOCK_PR_JSON="$_empty_rollup" "$HELPER" --pr 42 --repo acme/widgets --branch "$_BRANCH" --label ready-for-human-review 2>/dev/null)"
code=$?
set -e
run_test "check_run_fetch_failure_exit" "2" "$code"
run_test "check_run_fetch_failure_reason" "check-run-fetch-failed" "$(printf '%s\n' "$out" | sed -n 's/^REASON=//p' | tail -1)"

# A label the API silently drops must not be reported as applied.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_DROP_LABEL=1
result="$(run_helper)"
MOCK_DROP_LABEL=0
run_test "label_not_applied_exit" "2" "${result%%|*}"
run_test "label_not_applied_reason" "label-not-applied" "$(field "$result" REASON)"

echo ""
echo "=== Area 4: protocols forbid hand-applying readiness labels ==="

for protocol in \
  docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md \
  docs/workflow/development-workflow/protocols/95-run-epic-protocol.md
do
  base="$(basename "$protocol")"
  count="$(grep -c -- 'apply-readiness-labels.sh' "$REPO_ROOT/$protocol" || true)"
  run_test "$base references the helper" "1" "$([ "$count" -ge 1 ] && echo 1 || echo 0)"
  hand="$(grep -c 'must not call `gh pr edit --add-label' "$REPO_ROOT/$protocol" || true)"  # workflow-shell-guard: allow SH001 - grep -c exits 1 on zero matches; the assertion on the next line decides pass/fail.
  run_test "$base forbids direct label application" "1" "$([ "$hand" -ge 1 ] && echo 1 || echo 0)"
done

# Residual check: no normative surface still instructs a bare
# `gh pr edit ... --add-label "ready-for-*"`. The release protocol was the one
# documented exemption (release PRs have no reviewer check run), but PR #1818
# round 10 removed it: the helper classifies release/* heads as
# non-implementation and skips the reviewer leg on its own, so §7.3 routes
# through the helper like every other surface.
for surface in \
  docs/workflow/development-workflow/protocols/03-implement-development-protocol.md \
  docs/workflow/development-workflow/protocols/05-prepare-release-protocol.md \
  docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md \
  .claude/commands/sync-template.md \
  .claude/skills/sync-template.md \
  .cursor/commands/sync-template.md
do
  bare="$(grep -c 'add-label "ready-for-' "$REPO_ROOT/$surface" || true)"
  run_test "$surface has no bare ready-* apply" "0" "$bare"
done

release_surface="docs/workflow/development-workflow/protocols/05-prepare-release-protocol.md"
readiness92_surface="docs/workflow/development-workflow/protocols/92-pr-readiness-signal-protocol.md"
run_test "05 routes the regression label through the helper" "1" \
  "$([ "$(grep -c 'apply-readiness-labels.sh' "$REPO_ROOT/$release_surface" || true)" -ge 1 ] && echo 1 || echo 0)"
run_test "05 release exemption removed" "0" \
  "$(grep -c 'documented exemption from helper-gated readiness labels' "$REPO_ROOT/$release_surface" || true)"

# PR #1818 F1 round 11 (thread PRRT_kwDORWAxaM6mzC5e): §7.4's CI-loop `green`
# row must route the release `ready-for-human-review` through the helper, not
# point at protocol 92's direct apply — a direct apply bypasses the helper's
# live CI/head revalidation exactly the way the §7.3 direct apply did before
# round 10.
_p05_green="$(awk '/^### 7.4 CI loop/{f=1} f && /^### 7.5 /{exit} f{print}' "$REPO_ROOT/$release_surface")"
run_test "05_ci_green_row_uses_readiness_helper" "1" "$(printf '%s\n' "$_p05_green" | grep -c 'apply-readiness-labels.sh --pr <pr_number> --label ready-for-human-review' || true)"  # workflow-shell-guard: allow SH001 - grep -c exits 1 on zero matches; the assertion on this line decides pass/fail.
run_test "05_ci_green_row_no_direct_apply_instruction" "0" \
  "$(printf '%s\n' "$_p05_green" | grep -c 'Apply `ready-for-human-review` per' || true)"
run_test "05_ci_green_row_no_direct_gh_edit" "0" "$(printf '%s\n' "$_p05_green" | grep -c 'gh pr edit --add-label ready-for-human-review' || true)"  # workflow-shell-guard: allow SH001 - grep -c exits 1 on zero matches; the assertion on this line decides pass/fail.
# The red row's `needs-fixes` apply is a plain annotation (not a readiness
# label the merge gates consume), so it keeps its direct form — the
# consistency assertion locks that it stays an annotation, never a
# ready-* label.
run_test "05_ci_red_row_never_applies_ready_label" "0" \
  "$(printf '%s\n' "$_p05_green" | grep -c 'Apply `ready-for' || true)"
unset _p05_green

# PR #1818 codex-github round 12 (thread PRRT_kwDORWAxaM6mzsYm): the two
# remaining readiness producers must route through the helper too.
# (a) pr-policy.yml's apply_regression_policy_after_clean_summary applied
#     ready-for-regression via a direct `gh pr edit --add-label "$LABEL_NAME"`,
#     bypassing the live reviewer/CI/head validation the helper enforces —
#     the comment-echoed summary evidence is exactly the spoofable surface
#     the gate exists for.
# (b) Protocol 92's "Work Item Runner advances a draft PR" steps 6/8 and the
#     "Human requests changes" re-add step instructed standalone loop
#     agents/skills to hand-apply both readiness labels.
readiness_policy_surface=".github/workflows/pr-policy.yml"
if [ ! -f "$REPO_ROOT/$readiness_policy_surface" ] &&
    [ "$(workflow_template_is_template "$REPO_ROOT/.ai-dev-workflow.yaml")" != "true" ]; then
  echo "SKIP: readiness producer checks - consumer has no consolidated PR policy workflow"
else
  _p_policy="$(awk '/apply_regression_policy_after_clean_summary\(\) \{/{f=1} f{print} f && /^[[:space:]]*}$/{exit}' "$REPO_ROOT/$readiness_policy_surface")"
  run_test "pr_policy_applies_regression_label_via_helper" "1" \
    "$([ "$(printf '%s\n' "$_p_policy" | grep -c 'apply-readiness-labels.sh' || true)" -ge 1 ] && echo 1 || echo 0)"
  run_test "pr_policy_no_direct_regression_label_add" "0" \
    "$(printf '%s\n' "$_p_policy" | grep -- '--add-label "\$LABEL_NAME"' | grep -cv '^[[:space:]]*#' || true)"
  run_test "pr_policy_apply_block_only_label_remove_is_direct" "0" \
    "$(printf '%s\n' "$_p_policy" | grep -- '--remove-label "\$LABEL_NAME"' | grep -cv '^[[:space:]]*#' || true)"
  run_test "pr_policy_helper_present_repo_route" "1" \
    "$([ "$(grep -c 'apply-readiness-labels.sh' "$REPO_ROOT/$readiness_policy_surface" || true)" -ge 2 ] && echo 1 || echo 0)"
  unset _p_policy
fi

# Protocol 92 standard-workflow steps 6 and 8: both readiness labels go
# through the helper; a direct apply instruction is forbidden. The
# `needs-fixes` annotation stays a plain label edit (not a readiness label),
# so those steps keep their direct form.
_p92_std="$(awk '/^### Work Item Runner advances a draft PR/{f=1} f{print} f && /^### Human requests changes/{exit}' "$REPO_ROOT/$readiness92_surface")"
run_test "protocol92_step6_uses_readiness_helper" "1" \
  "$([ "$(printf '%s\n' "$_p92_std" | grep -c 'apply-readiness-labels.sh --pr <pr-number> --label ready-for-regression' || true)" -ge 1 ] && echo 1 || echo 0)"
run_test "protocol92_step8_uses_readiness_helper" "1" \
  "$([ "$(printf '%s\n' "$_p92_std" | grep -c 'apply-readiness-labels.sh --pr <pr-number> --label ready-for-human-review' || true)" -ge 1 ] && echo 1 || echo 0)"
run_test "protocol92_standard_workflow_no_direct_apply_instruction" "0" \
  "$(printf '%s\n' "$_p92_std" | grep -c 'apply `ready-for-\(regression\|human-review\)` label' || true)"
# Protocol 92 human-changes re-add step (step 6 of that list).
_p92_human="$(awk '/^### Human requests changes/{f=1} f{print} f && /^## Recommended Automation/{exit}' "$REPO_ROOT/$readiness92_surface")"
run_test "protocol92_human_changes_readd_uses_helper" "1" \
  "$([ "$(printf '%s\n' "$_p92_human" | grep -c 'apply-readiness-labels.sh --pr <pr-number> --label ready-for-human-review' || true)" -ge 1 ] && echo 1 || echo 0)"
run_test "protocol92_human_changes_no_direct_readd" "0" \
  "$(printf '%s\n' "$_p92_human" | grep -c '[^e-]add `ready-for-human-review`' || true)"
unset _p92_std _p92_human

echo ""
echo "=== Area 5: branch-type scope for the reviewer leg ==="

# Ready-phase reviewers are not dispatched on doc-stage branches, so no check run
# can exist for them. Gating on one would refuse every spec/plan PR — the exact
# behaviour this assertion locks out.
MOCK_LABEL='ready-for-human-review'
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"spec/1408-demo","labels":[],"statusCheckRollup":[]}'
result="$(run_helper)"
run_test "spec_branch_not_reviewer_gated_exit" "0" "${result%%|*}"
run_test "spec_branch_not_reviewer_gated_result" "labeled" "$(field "$result" RESULT)"

MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"implementation-plan/1408-demo","labels":[],"statusCheckRollup":[]}'
result="$(run_helper)"
run_test "plan_branch_not_reviewer_gated_exit" "0" "${result%%|*}"
run_test "plan_branch_reviewer_report" "none" "$(field "$result" REVIEWER_REPORT)"

# An implementation branch with the same empty check-run set still refuses: the
# exemption must be scoped to branch type, not to "check run missing".
MOCK_PR_JSON="$_empty_rollup"
result="$(run_helper)"
run_test "impl_branch_still_reviewer_gated_exit" "1" "${result%%|*}"
run_test "impl_branch_still_reviewer_gated_reason" "reviewer-check-absent" "$(field "$result" REASON)"

# `ready-for-regression` is applied at Step 7b, before the Step 8 CI loop, so a
# pending check is normal there. Refusing on it would deadlock Step 7b against
# the very checks the label starts.
MOCK_LABEL='ready-for-regression'
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"'"$_BRANCH"'","labels":[],"statusCheckRollup":[{"__typename":"CheckRun","name":"ShellCheck","workflowName":"ShellCheck","status":"IN_PROGRESS","conclusion":null}]}'
result="$(run_helper)"
run_test "regression_label_allows_pending_ci_exit" "0" "${result%%|*}"
run_test "regression_label_allows_pending_ci_result" "labeled" "$(field "$result" RESULT)"
# A failing check still refuses under either label.
MOCK_PR_JSON="$(_with_ci FAILURE)"
result="$(run_helper)"
run_test "regression_label_still_refuses_failing_ci" "ci-failing" "$(field "$result" REASON)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_LABEL=''

echo ""
echo "=== Area 6: PR #1818 Codex findings ==="

# Finding 1 (P1), superseded semantics (round 14, thread
# PRRT_kwDORWAxaM6m1Dec): codex-github is a DOCUMENTED comment-only
# ready-phase platform, so the round-era reviewer-check-name-unresolved
# refusal became a permanent deadlock. It now gates on the bot's PR review
# for the head: with no review posted the helper still refuses fail-closed —
# reviewer-check-absent, never a silent pass.
mkdir -p "$TMP_ROOT/codex-config"
cat > "$TMP_ROOT/codex-config/workflow.yaml" <<'YAML'
review:
  on_ready:
    github:
      - codex-github
YAML
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
set +e
out="$(
  PATH="$_BIN:$PATH" \
  AI_DEV_WORKFLOW_CONFIG_FILE="$TMP_ROOT/codex-config/workflow.yaml" \
  MOCK_GH_LOG="$_LABEL_LOG" MOCK_LABEL_STATE="$_LABEL_STATE" \
  MOCK_CHECK_RUNS='{"check_runs":[]}' MOCK_COMMENTS='[]' MOCK_REVIEWS='[]' \
  "$HELPER" --pr 42 --repo acme/widgets --branch "$_BRANCH" --label ready-for-human-review 2>/dev/null
)"
code=$?
set -e
run_test "unresolved_platform_exit" "1" "$code"
run_test "unresolved_platform_reason" "reviewer-check-absent" "$(printf '%s\n' "$out" | sed -n 's/^REASON=//p' | tail -1)"
run_test "unresolved_platform_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "unresolved_platform_names_platform" "codex-github:review" "$(printf '%s\n' "$out" | sed -n 's/^REVIEWER_REPORT=//p' | tail -1)"

# Finding 2 (P1): the head must be revalidated immediately before the label
# mutation; a push landing between the state read and the apply must refuse.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_REVALIDATE_HEAD='bbbb222000000000000'
result="$(run_helper)"
MOCK_REVALIDATE_HEAD=''
run_test "head_changed_before_apply_exit" "1" "${result%%|*}"
run_test "head_changed_before_apply_reason" "head-changed-before-apply" "$(field "$result" REASON)"
run_test "head_changed_before_apply_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"

# Same guard after the apply: the label must not certify an undrifting head.
MOCK_REVALIDATE_HEAD=''
MOCK_POST_APPLY_HEAD='cccc333000000000000'
result="$(run_helper)"
MOCK_POST_APPLY_HEAD=''
run_test "head_changed_after_apply_exit" "2" "${result%%|*}"
run_test "head_changed_after_apply_reason" "head-changed-after-apply" "$(field "$result" REASON)"

# Finding 3 (P2): `gh api --paginate` emits one JSON object per page; the
# check-run read must flatten all pages. First page carries a `failure` run for
# the reviewer; a per-page jq pipeline would corrupt the conclusion (e.g.
# "failure\n ") and miss the blocking case. (The stub emits MOCK_CHECK_RUNS as
# pages of a `--slurp` array.)
MOCK_PR_JSON="$(_with_ci SUCCESS)"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"failure","started_at":"2026-01-01T00:00:00Z"}]},{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"success","started_at":"2026-02-01T00:00:00Z"}]}'
result="$(run_helper)"
run_test "paginated_check_runs_keep_latest_exit" "0" "${result%%|*}"
run_test "paginated_check_runs_keep_latest_result" "labeled" "$(field "$result" RESULT)"
# Same defect class on the finding surfaces: a blocking review found on a later
# page must still refuse.
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_REVIEWS='[],[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper)"
run_test "paginated_reviews_later_page_still_blocks_exit" "1" "${result%%|*}"
run_test "paginated_reviews_later_page_still_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
# and a later-page inline finding likewise.
MOCK_REVIEWS='[]'
MOCK_COMMENTS='[],[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"body":"**High Severity** leak","created_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper)"
run_test "paginated_comments_later_page_still_blocks_exit" "1" "${result%%|*}"
run_test "paginated_comments_later_page_still_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
MOCK_COMMENTS='[]'

echo ""
echo "=== Area 7: PR #1818 Codex findings, round 2 ==="

# Finding 1 (P1): the ready-phase platform list must be read from the PR head's
# own .ai-dev-workflow.yaml, not this checkout. The test's local config file
# declares bugbot; the PR head config declares ronda. A local-config read gates
# on "Cursor Bugbot" (absent → refuse); a head-config read gates on "Ronda
# review" (present and clean → labeled). run_helper keeps
# AI_DEV_WORKFLOW_CONFIG_FILE set for the other areas; here it is unset so the
# head-config path runs.


MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Ronda review","status":"completed","conclusion":"success","started_at":"2026-01-01T00:00:00Z"}]}'
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - ronda'
result="$(run_helper_no_local_config)"
run_test "pr_head_config_platforms_exit" "0" "${result%%|*}"
run_test "pr_head_config_platforms_result" "labeled" "$(field "$result" RESULT)"
# ...and a head-config fetch failure must not silently fall back to the local
# checkout's platform list (the local file here still declares bugbot and its
# check run is present-and-clean, so a fallback would label): it escalates
# fail-closed. This is the planted failing case for finding 1.
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_HEAD_CONFIG_EXIT=1
result="$(run_helper_no_local_config)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_HEAD_CONFIG_EXIT=0
run_test "head_config_unreadable_escalates_exit" "2" "${result%%|*}"
run_test "head_config_unreadable_reason" "ready-config-unreadable" "$(field "$result" REASON)"
run_test "head_config_unreadable_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"

# Finding 2 (P1): post-apply head drift must remove the label it can no longer
# certify, not just escalate and leave it on the unreviewed head.
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_POST_APPLY_HEAD='cccc333000000000000'
result="$(run_helper)"
MOCK_POST_APPLY_HEAD=''
run_test "head_drift_removes_label" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "head_drift_still_escalates_exit" "2" "${result%%|*}"
run_test "head_drift_still_escalates_reason" "head-changed-after-apply" "$(field "$result" REASON)"

# Finding 5 (P2): findings are time-bounded to the selected check run's
# started_at. A stale same-SHA comment from BEFORE the reviewer run must not
# block forever; a fresh one still does.
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"success","started_at":"2026-03-01T00:00:00Z"}]}'
MOCK_COMMENTS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"created_at":"2026-02-01T00:00:00Z","body":"**High Severity** stale finding from an earlier run"}]'
result="$(run_helper)"
run_test "stale_same_sha_comment_ignored_exit" "0" "${result%%|*}"
run_test "stale_same_sha_comment_ignored_result" "labeled" "$(field "$result" RESULT)"
# Round 27 (PRRT_kwDORWAxaM6m7SZu): the same stale comment's review THREAD,
# still unresolved, keeps blocking (canonical loop audits all bot threads);
# once resolved it no longer does; an unreadable thread surface escalates.
MOCK_REVIEW_THREADS='[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"cursor"}}]}}]'
result="$(run_helper)"
run_test "stale_comment_unresolved_thread_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
MOCK_REVIEW_THREADS='[{"isResolved":true,"comments":{"nodes":[{"author":{"login":"cursor"}}]}}]'
result="$(run_helper)"
run_test "stale_comment_resolved_thread_labels_result" "labeled" "$(field "$result" RESULT)"
MOCK_REVIEW_THREADS='[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"some-human"}}]}}]'
result="$(run_helper)"
run_test "unresolved_non_bot_thread_ignored_result" "labeled" "$(field "$result" RESULT)"
MOCK_REVIEW_THREADS='[{"isResolved":false,"isOutdated":true,"comments":{"nodes":[{"author":{"login":"cursor"},"body":"old"}]}},{"isResolved":false,"isOutdated":false,"comments":{"nodes":[{"author":{"login":"cursor"},"body":"✅ Addressed in abc"}]}}]'
result="$(run_helper)"
run_test "outdated_and_addressed_threads_do_not_block_result" "labeled" "$(field "$result" RESULT)"
MOCK_REVIEW_THREADS_EXIT=1
result="$(run_helper)"
run_test "thread_fetch_failure_escalates_reason" "review-thread-fetch-failed" "$(field "$result" REASON)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REVIEW_THREADS_EXIT=0
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REVIEW_THREADS=''
MOCK_COMMENTS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"created_at":"2026-03-02T00:00:00Z","body":"**High Severity** fresh finding"}]'
result="$(run_helper)"
run_test "fresh_same_sha_comment_blocks_exit" "1" "${result%%|*}"
run_test "fresh_same_sha_comment_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
MOCK_COMMENTS='[]'
# Same boundary on the review surface: a CHANGES_REQUESTED review submitted
# before the check run started is stale; one submitted after still blocks.
MOCK_REVIEWS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-02-01T00:00:00Z"}]'
result="$(run_helper)"
run_test "stale_same_sha_review_ignored_result" "labeled" "$(field "$result" RESULT)"
MOCK_REVIEWS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-03-02T00:00:00Z"}]'
result="$(run_helper)"
run_test "fresh_same_sha_review_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
MOCK_REVIEWS='[]'

# Finding 4 (P2): the helper must be declared as a product-repo injection
# entry in both sync manifests, or product repos routed implementation work
# will not receive it and their readiness labels fall back to hand-applies.
_sync_entry="$(grep -c 'apply-readiness-labels.sh' "$REPO_ROOT/sync-manifest.yaml" || true)"
run_test "sync_manifest_declares_helper" "1" "$([ "$_sync_entry" -ge 1 ] && echo 1 || echo 0)"
_skeleton_entry="$(grep -c 'apply-readiness-labels.sh' "$REPO_ROOT/template/product-repo-injection/skeleton-manifest.yaml" || true)"
run_test "skeleton_manifest_declares_helper" "1" "$([ "$_skeleton_entry" -ge 1 ] && echo 1 || echo 0)"
unset _sync_entry _skeleton_entry

echo ""
echo "=== Area 8: PR #1818 Codex findings, round 3 ==="

# Finding 1 (P1): only Bugbot reports reviewer unavailability through an issue
# comment. For any other configured platform (ronda, haystack), a completed
# check run concluding neutral/cancelled/skipped means the reviewer never
# finished a successful review, and must be refused fail-closed — previously
# the code only probed issue comments when platform=bugbot and fell through
# clean otherwise. Planted failing case for the round-3 fix. (Round-6
# semantics: the required set is the BASE policy, so these cases declare
# ronda on the base branch as well — a head-only ronda addition would not be
# gated at all.)
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Ronda review","status":"completed","conclusion":"neutral","started_at":"2026-01-01T00:00:00Z"}]}'
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - ronda'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - ronda'
result="$(run_helper_no_local_config)"
run_test "ronda_neutral_refused_exit" "1" "${result%%|*}"
run_test "ronda_neutral_refused_reason" "reviewer-unavailable" "$(field "$result" REASON)"
run_test "ronda_neutral_refused_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Same rule for cancelled and skipped conclusions.
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Ronda review","status":"completed","conclusion":"cancelled","started_at":"2026-01-01T00:00:00Z"}]}'
result="$(run_helper_no_local_config)"
run_test "ronda_cancelled_refused_reason" "reviewer-unavailable" "$(field "$result" REASON)"
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Ronda review","status":"completed","conclusion":"skipped","started_at":"2026-01-01T00:00:00Z"}]}'
result="$(run_helper_no_local_config)"
run_test "ronda_skipped_refused_reason" "reviewer-unavailable" "$(field "$result" REASON)"
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''
# Bugbot keeps its notice-probe semantics: a bare neutral with no notice is
# still clean (covered in Area 1); the fail-closed branch is non-bugbot only.
MOCK_CHECK_RUNS="$_bugbot_neutral"
MOCK_ISSUE_COMMENTS='[]'
result="$(run_helper)"
run_test "bugbot_neutral_no_notice_still_clean" "labeled" "$(field "$result" RESULT)"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_ISSUE_COMMENTS='[]'

echo ""
echo "=== Area 9: PR #1818 Codex findings, round 4 ==="

# Finding 1 (P1): an implementation PR whose head resolves an EMPTY ready
# platform list (e.g. the PR removes `review.on_ready.github`) previously
# ran the reviewer while-loop zero times and applied the label with
# REVIEWER_REPORT=none — zero reviewer gates. The head-config fetch (local
# config unset) is followed by a base-branch fetch: when the base still
# declares a ready reviewer, the label must refuse as
# reviewer-policy-empty. Planted failing case.
MOCK_PR_JSON="$_empty_rollup"
MOCK_HEAD_CONFIG='review:
  on_ready:
    github: []'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - ronda'
result="$(run_helper_no_local_config)"
run_test "empty_head_platform_list_exit" "1" "${result%%|*}"
run_test "empty_head_platform_list_reason" "reviewer-policy-empty" "$(field "$result" REASON)"
run_test "empty_head_platform_list_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "empty_head_platform_list_names_base" "base-declares:ronda" "$(field "$result" REVIEWER_REPORT)"
# Both head and base empty: base branch has no ready-phase reviewers, so no
# reviewer gate is being waived — CI-only gate applies and the label is clean.
MOCK_BASE_CONFIG='review:
  on_ready:
    github: []'
result="$(run_helper_no_local_config)"
run_test "both_policies_empty_exit" "0" "${result%%|*}"
run_test "both_policies_empty_result" "labeled" "$(field "$result" RESULT)"
# Base-config fetch failure must escalate fail-closed, not waive the gate.
MOCK_BASE_CONFIG_EXIT=1
result="$(run_helper_no_local_config)"
MOCK_BASE_CONFIG_EXIT=0
run_test "base_config_unreadable_escalates_exit" "2" "${result%%|*}"
run_test "base_config_unreadable_reason" "base-config-unreadable" "$(field "$result" REASON)"
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''

# Finding 2 (P1): only `success` is a clean reviewer conclusion. `stale` and
# any other unrecognized non-empty conclusion previously matched neither the
# blocking case arm nor the neutral/cancelled/skipped arm and fell through as
# clean. Planted failing case: conclusion `stale`.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"stale","started_at":"2026-01-01T00:00:00Z"}]}'
result="$(run_helper)"
run_test "stale_conclusion_exit" "1" "${result%%|*}"
run_test "stale_conclusion_reason" "reviewer-check-unknown-conclusion" "$(field "$result" REASON)"
run_test "stale_conclusion_no_label" "0" "$(edit_count)"
run_test "stale_conclusion_reported" "Cursor Bugbot conclusion:stale" "$(field "$result" REVIEWER_REPORT)"
# Any other unrecognized conclusion refuses the same way.
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"robotaborted","started_at":"2026-01-01T00:00:00Z"}]}'
result="$(run_helper)"
run_test "unexpected_conclusion_reason" "reviewer-check-unknown-conclusion" "$(field "$result" REASON)"
MOCK_CHECK_RUNS="$_bugbot_ok"

echo ""
echo "=== Area 10: PR #1818 Codex findings, round 5 ==="

# Reset to the clean default before the planted cases.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'

# Finding 1 (P1): the base-and-head reviewer policy. The round-4 fix only
# fetched the base policy when the head list was empty, so a PR that
# *replaced* a base-configured reviewer (base `ronda` -> head `bugbot`)
# never fetched the base config and silently waived the base-configured
# reviewer. The required set is the BASE policy: the "Ronda review" check run
# is absent here, so the label must refuse as reviewer-check-absent, not
# apply after a clean Bugbot verdict alone. Planted failing case for the
# round-5 fix.
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - bugbot'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - ronda'
MOCK_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper_no_local_config)"
run_test "base_head_union_missing_base_reviewer_exit" "1" "${result%%|*}"
run_test "base_head_union_missing_base_reviewer_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "base_head_union_missing_base_reviewer_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Base-policy gating: the base reviewer's check run is present and clean, so
# the label applies even though the head-only addition (bugbot) carries no
# check run — the loop dispatches ready-phase platforms from the BASE
# configuration, so a head-only added reviewer never runs and must not be
# required (round-6 semantics).
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Ronda review","status":"completed","conclusion":"success","started_at":"2026-01-01T00:00:00Z"}]}'
result="$(run_helper_no_local_config)"
run_test "base_clean_head_addition_absent_exit" "0" "${result%%|*}"
run_test "base_clean_head_addition_absent_result" "labeled" "$(field "$result" RESULT)"
run_test "base_policy_names_base_only" "Ronda review" "$(field "$result" REVIEWER_REPORT)"
# The base-config fetch now runs on EVERY implementation-PR invocation (not
# only when the head list is empty), so a failed base fetch must escalate
# even though the head policy is nonempty.
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_BASE_CONFIG_EXIT=1
result="$(run_helper_no_local_config)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_BASE_CONFIG_EXIT=0
run_test "nonempty_head_base_fetch_failure_escalates_exit" "2" "${result%%|*}"
run_test "nonempty_head_base_fetch_failure_reason" "base-config-unreadable" "$(field "$result" REASON)"
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''
MOCK_CHECK_RUNS="$_bugbot_ok"

# Finding 2 (P1): stale check state at apply time. A reviewer check run
# re-triggered on the SAME head after the verdicts were read (success ->
# in_progress) must refuse: re-checking only `headRefOid` applied the label
# from stale success data. The stub serves MOCK_CHECK_RUNS for the verdict
# fetch and MOCK_REVALIDATE_CHECK_RUNS for the pre-apply revalidation fetch.
MOCK_REVALIDATE_CHECK_RUNS="$_bugbot_running"
result="$(run_helper)"
run_test "reviewer_rerun_stale_success_exit" "1" "${result%%|*}"
run_test "reviewer_rerun_stale_success_reason" "reviewer-state-changed" "$(field "$result" REASON)"
run_test "reviewer_rerun_stale_success_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
MOCK_REVALIDATE_CHECK_RUNS="$_bugbot_failed"
result="$(run_helper)"
run_test "reviewer_rerun_failure_reason" "reviewer-state-changed" "$(field "$result" REASON)"
MOCK_REVALIDATE_CHECK_RUNS=''
# A clean revalidation payload must keep labelling (regression guard: the
# re-fetch must not refuse a still-clean state).
MOCK_REVALIDATE_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper)"
run_test "clean_revalidation_still_labels" "labeled" "$(field "$result" RESULT)"
MOCK_REVALIDATE_CHECK_RUNS=''
# CI rerun mid-run: the pre-apply statusCheckRollup re-read must still
# satisfy the same pending/failing rule the main gate applied.
MOCK_REVALIDATE_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"'"$_BRANCH"'","labels":[],"statusCheckRollup":[{"__typename":"CheckRun","name":"ShellCheck","workflowName":"ShellCheck","status":"IN_PROGRESS","conclusion":null}]}'
result="$(run_helper)"
run_test "ci_rerun_pending_refuses_exit" "1" "${result%%|*}"
run_test "ci_rerun_pending_refuses_reason" "reviewer-state-changed" "$(field "$result" REASON)"
run_test "ci_rerun_pending_refuses_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# A reviewer check run that has DISAPPEARED by revalidation time (re-run
# deleted, or the re-fetch returns no runs) is no longer a completed clean
# run, so the label must refuse rather than trust the earlier verdict.
MOCK_REVALIDATE_PR_JSON=''
MOCK_REVALIDATE_CHECK_RUNS='{"check_runs":[]}'
result="$(run_helper)"
run_test "unreadable_revalidation_refuses_exit" "1" "${result%%|*}"
run_test "unreadable_revalidation_refuses_reason" "reviewer-state-changed" "$(field "$result" REASON)"
MOCK_REVALIDATE_CHECK_RUNS=""
MOCK_CHECK_RUNS="$_bugbot_ok"

echo ""
echo "=== Area 11: PR #1818 Codex findings, round 6 ==="

# Reset to the clean default before the planted cases.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_REVALIDATE_PR_JSON=''
MOCK_REVALIDATE_COMMENTS=''

# Finding 1 (P1): a failed revalidation check-run fetch must escalate
# fail-closed (revalidation-unreadable), never read as success. Previously
# the function returned 0 on a failed or empty re-fetch, so the label applied
# from a potentially stale verdict. Planted failing case.
MOCK_REVALIDATE_CHECK_RUNS_EXIT=1
result="$(run_helper)"
MOCK_REVALIDATE_CHECK_RUNS_EXIT=0
run_test "revalidation_fetch_failure_escalates_exit" "2" "${result%%|*}"
run_test "revalidation_fetch_failure_reason" "revalidation-unreadable" "$(field "$result" REASON)"
run_test "revalidation_fetch_failure_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# A readable clean revalidation still labels (regression guard, round 5).
MOCK_REVALIDATE_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper)"
run_test "round6_clean_revalidation_still_labels" "labeled" "$(field "$result" RESULT)"
MOCK_REVALIDATE_CHECK_RUNS=''

# Finding 2 (P1): a same-SHA rerun that completes between the initial finding
# scan and the revalidation can conclude `success` while posting blocking
# findings the first scan never saw. The revalidation must rescan the finding
# surfaces against the newly selected run's timestamp. Planted failing case:
# the rerun's check run is NEWER (started 2026-04-01) than the first scan's
# (2026-01-01), the rerun posts a fresh blocking comment (2026-04-02), and
# the label must refuse instead of applying from the superseded run's clean
# scan.
MOCK_REVALIDATE_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"success","started_at":"2026-04-01T00:00:00Z"}]}'
MOCK_REVALIDATE_COMMENTS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"created_at":"2026-04-02T00:00:00Z","body":"**High Severity** fresh finding from the rerun"}]'
result="$(run_helper)"
run_test "rerun_newer_run_fresh_findings_refuse_exit" "1" "${result%%|*}"
run_test "rerun_newer_run_fresh_findings_reason" "reviewer-state-changed" "$(field "$result" REASON)"
run_test "rerun_newer_run_fresh_findings_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Same selected run (same started_at), but a blocking comment appeared after
# the first scan: comment bodies are mutable, so the rescan must catch it.
MOCK_REVALIDATE_CHECK_RUNS="$_bugbot_ok"
MOCK_REVALIDATE_COMMENTS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"created_at":"2026-01-02T00:00:00Z","body":"**High Severity** posted after the first scan"}]'
result="$(run_helper)"
run_test "same_run_late_comment_still_refuses_reason" "reviewer-state-changed" "$(field "$result" REASON)"
MOCK_REVALIDATE_COMMENTS=''
# A rerun that concludes neutral with a fresh Bugbot usage-limit notice must
# also refuse: the notice probe is repeated at revalidation.
MOCK_REVALIDATE_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"neutral","started_at":"2026-04-01T00:00:00Z"}]}'
MOCK_ISSUE_COMMENTS='[{"user":{"login":"cursor[bot]"},"created_at":"2026-04-02T00:00:00Z","body":"<h3>Bugbot couldn'\''t run - usage limit reached</h3>"}]'
result="$(run_helper)"
run_test "rerun_neutral_with_notice_refuses_reason" "reviewer-state-changed" "$(field "$result" REASON)"
MOCK_ISSUE_COMMENTS='[]'
MOCK_REVALIDATE_CHECK_RUNS=''

# Finding 3 (P2): the round-5 union required head-only ADDITIONS. A config PR
# that adds a ready-phase reviewer (base bugbot, head bugbot+haystack) is
# permanently refused reviewer-check-absent because the loop only dispatches
# base-configured platforms. Required set = base policy; the head cannot
# waive a base reviewer, but head-only additions are not required. Planted
# failing case: head adds haystack, no "Haystack / Review" check run exists,
# base bugbot is clean — the label must apply.
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - bugbot
      - haystack'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - bugbot'
MOCK_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper_no_local_config)"
run_test "head_addition_not_required_exit" "0" "${result%%|*}"
run_test "head_addition_not_required_result" "labeled" "$(field "$result" RESULT)"
run_test "head_addition_names_base_only" "Cursor Bugbot" "$(field "$result" REVIEWER_REPORT)"
# A head that REMOVES a base reviewer cannot waive it: the base platform is
# still gated, its check run is absent, and the label refuses.
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - bugbot'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - bugbot
      - ronda'
MOCK_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper_no_local_config)"
run_test "head_removal_cannot_waive_base_reviewer_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "head_removal_cannot_waive_base_reviewer_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''
MOCK_CHECK_RUNS="$_bugbot_ok"

# Finding 3 (P2): no label removal on post-apply escalation. Only the
# head-mismatch path removed the label after applying; every other
# post-mutation escalation path left an unverified readiness label attached.
# Case 1: the post-apply `pr view` itself fails after `--add-label`
# succeeded.
MOCK_POST_VIEW_EXIT=1
result="$(run_helper)"
MOCK_POST_VIEW_EXIT=0
run_test "post_view_failure_removes_label" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "post_view_failure_still_escalates_exit" "2" "${result%%|*}"
run_test "post_view_failure_reason" "label-verify-failed" "$(field "$result" REASON)"
# Case 2: a label the API silently discards (`label-not-applied`) must also
# attempt removal, not escalate leaving whatever partial state exists.
MOCK_DROP_LABEL=1
result="$(run_helper)"
MOCK_DROP_LABEL=0
run_test "label_not_applied_attempts_removal" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "label_not_applied_still_escalates_exit" "2" "${result%%|*}"
run_test "label_not_applied_reason" "label-not-applied" "$(field "$result" REASON)"

echo ""
echo "=== Area 12: PR #1818 Codex findings, round 7 ==="

# Reset to the clean default before the planted cases.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''
MOCK_LOCAL_OVERRIDE_ROOT=''

# #2077: new hotfix code requires reviewer evidence before either readiness
# label. Missing reviewer evidence is a planted violation, not an exemption.
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"hotfix/v9.9.9","baseRefOid":"'"$BASE_SHA"'","labels":[],"statusCheckRollup":[]}'
MOCK_CHECK_RUNS='{"check_runs":[]}'
result="$(run_helper)"
run_test "hotfix_branch_reviewer_gated_exit" "1" "${result%%|*}"
run_test "hotfix_branch_reviewer_gated_result" "refused" "$(field "$result" RESULT)"
run_test "hotfix_branch_reviewer_gated_report" "Cursor Bugbot" "$(field "$result" REVIEWER_REPORT)"
MOCK_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper)"
run_test "hotfix_clean_reviewer_allows_label" "labeled" "$(field "$result" RESULT)"
# The CI leg still applies on hotfix branches (the same handling release
# branches get): a failing non-reviewer check refuses.
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"hotfix/v9.9.9","baseRefOid":"'"$BASE_SHA"'","labels":[],"statusCheckRollup":[{"__typename":"CheckRun","name":"ShellCheck","workflowName":"ShellCheck","status":"COMPLETED","conclusion":"FAILURE"}]}'
result="$(run_helper)"
run_test "hotfix_branch_ci_leg_still_applies_reason" "ci-failing" "$(field "$result" REASON)"
# backport/hotfix/* is an implementation branch and stays reviewer-gated.
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"backport/hotfix/v9.9.9","baseRefOid":"'"$BASE_SHA"'","labels":[],"statusCheckRollup":[]}'
result="$(run_helper)"
run_test "backport_hotfix_still_reviewer_gated_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# #2183: implementation-ness comes from branch_prefix(), so the feat/* alias
# and release backports (backport/<version>) are reviewer-gated too. Planted
# violation: before the fix both heads matched no implementation glob and were
# labeled with no reviewer check run at all.
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"feat/2183-x","baseRefOid":"'"$BASE_SHA"'","labels":[],"statusCheckRollup":[]}'
result="$(run_helper)"
run_test "2183_feat_alias_reviewer_gated_exit" "1" "${result%%|*}"
run_test "2183_feat_alias_reviewer_gated_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"backport/v1.2.3","baseRefOid":"'"$BASE_SHA"'","labels":[],"statusCheckRollup":[]}'
result="$(run_helper)"
run_test "2183_backport_version_reviewer_gated_exit" "1" "${result%%|*}"
run_test "2183_backport_version_reviewer_gated_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# With a clean reviewer run, the same heads are labeled: the gate is the
# reviewer evidence, not the branch name.
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"feat/2183-x","baseRefOid":"'"$BASE_SHA"'","labels":[],"statusCheckRollup":[]}'
result="$(run_helper)"
run_test "2183_feat_alias_clean_reviewer_labels" "labeled" "$(field "$result" RESULT)"
# A bare `backport/` is not an implementation branch (branch_prefix: unknown):
# no reviewer leg, so an empty check-run set does not refuse it.
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"backport/","baseRefOid":"'"$BASE_SHA"'","labels":[],"statusCheckRollup":[]}'
result="$(run_helper)"
run_test "2183_bare_backport_not_reviewer_gated_result" "labeled" "$(field "$result" RESULT)"
run_test "2183_bare_backport_reviewer_report" "none" "$(field "$result" REVIEWER_REPORT)"
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"

# Finding 2 (P1): the loop resolves the base snapshot's review policy with
# WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 (pr-review-loop.sh ~12423-12449), so
# a local .ai-dev-workflow.local.yaml declaring review.on_ready.github
# REPLACES the shared list. This helper previously parsed the base snapshot
# without overrides, so a local ronda-over-bugbot override made it wait for a
# Bugbot check the loop never dispatched. Planted failing case: the override
# root declares ronda; the shared base config declares bugbot; the check-run
# payload has a clean Ronda run and NO Bugbot run. Pre-fix, the helper
# resolved bugbot and refused reviewer-check-absent; the fixed helper must
# resolve the overridden ronda policy and label.
mkdir -p "$TMP_ROOT/override-root"
cat > "$TMP_ROOT/override-root/.ai-dev-workflow.local.yaml" <<'YAML'
review:
  on_ready:
    github:
      - ronda
YAML
MOCK_LOCAL_OVERRIDE_ROOT="$TMP_ROOT/override-root"
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - ronda'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - bugbot'
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Ronda review","status":"completed","conclusion":"success","started_at":"2026-01-01T00:00:00Z"}]}'
result="$(run_helper_no_local_config)"
run_test "local_override_replaces_base_policy_exit" "0" "${result%%|*}"
run_test "local_override_replaces_base_policy_result" "labeled" "$(field "$result" RESULT)"
run_test "local_override_replaces_base_policy_names" "Ronda review" "$(field "$result" REVIEWER_REPORT)"
# #2006: both shared snapshots may intentionally leave ready reviewers empty
# while the explicitly selected synthetic local source supplies them. Resolving
# only the base with that source falsely rejects the head as policy-empty.
MOCK_HEAD_CONFIG='review:
  on_ready:
    github: []'
MOCK_BASE_CONFIG="$MOCK_HEAD_CONFIG"
for MOCK_LABEL in ready-for-human-review ready-for-regression; do
  result="$(run_helper_no_local_config)"
  run_test "local_override_empty_shared_${MOCK_LABEL}_exit" "0" "${result%%|*}"
  run_test "local_override_empty_shared_${MOCK_LABEL}_result" "labeled" "$(field "$result" RESULT)"
  run_test "local_override_empty_shared_${MOCK_LABEL}_names" "Ronda review" "$(field "$result" REVIEWER_REPORT)"
done
unset MOCK_LABEL
# Applying the same source must still require its reviewer's clean evidence.
MOCK_CHECK_RUNS='{"check_runs":[]}'
result="$(run_helper_no_local_config)"
run_test "local_override_empty_shared_absent_check_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "local_override_empty_shared_absent_check_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# An explicit local empty list replaces both nonempty shared lists, too.
printf 'review:\n  on_ready:\n    github: []\n' > "$TMP_ROOT/override-root/.ai-dev-workflow.local.yaml"
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - ronda'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - bugbot'
result="$(run_helper_no_local_config)"
run_test "local_empty_override_replaces_both_exit" "0" "${result%%|*}"
run_test "local_empty_override_replaces_both_names" "none" "$(field "$result" REVIEWER_REPORT)"
# A local source without this key inherits each shared snapshot. It cannot
# hide the head's removal of a reviewer required by the base.
printf 'review: {}\n' > "$TMP_ROOT/override-root/.ai-dev-workflow.local.yaml"
MOCK_HEAD_CONFIG='review:
  on_ready:
    github: []'
result="$(run_helper_no_local_config)"
run_test "local_undeclared_key_preserves_empty_head_refusal" "reviewer-policy-empty" "$(field "$result" REASON)"
run_test "local_undeclared_key_preserves_empty_head_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - ronda'
# Override ABSENT (the worktree case, #1817): fall back to the shared base
# policy, never fail — the loop's own behavior in a worktree.
MOCK_LOCAL_OVERRIDE_ROOT=""
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"success","started_at":"2026-01-01T00:00:00Z"}]}'
result="$(run_helper_no_local_config)"
run_test "absent_override_falls_back_to_shared_base_exit" "0" "${result%%|*}"
run_test "absent_override_falls_back_to_shared_base_names" "Cursor Bugbot" "$(field "$result" REVIEWER_REPORT)"
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''
MOCK_CHECK_RUNS="$_bugbot_ok"
rm -rf "$TMP_ROOT/override-root"

# Finding 3 (P1): GNU coreutils base64 wraps at 76 columns by default; the
# fixture encoders embed the result in a JSON `content` string, so wrapping
# yields invalid JSON and fails 4 cases on Linux with
# ready-config-unreadable / base-config-unreadable. Cannot reproduce GNU
# locally (BSD base64 does not wrap); verify by reasoning + the one-line
# invariant the encoders now guarantee: base64 | tr -d '\n' emits exactly one
# line (wc -l == 1), and the longer MOCK_HEAD_CONFIG default survives a
# round-trip decode.
_enc="$(printf '%s\n' "review:
  on_ready:
    github:
      - bugbot" | base64 | tr -d '\n')"
run_test "base64_encoder_single_line" "1" "$(printf '%s\n' "$_enc" | wc -l | tr -d ' ')"
_dec="$(printf '%s\n' "$_enc" | base64 -d 2>/dev/null || true)"
run_test "base64_encoder_round_trips" "1" "$(printf '%s\n' "$_dec" | grep -c 'bugbot' || true)"
unset _enc _dec

echo ""
echo "=== Area 13: PR #1818 Codex findings, round 8 ==="

# Reset to the clean default before the planted cases.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''
MOCK_LOCAL_OVERRIDE_ROOT=''
MOCK_FINAL_REVALIDATE_HEAD=''
MOCK_RERUN_COMMENTS=''
MOCK_REVALIDATE_CHECK_RUNS=''
MOCK_REVALIDATE_PR_JSON=''
MOCK_REVALIDATE_COMMENTS=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_POST_VIEW_EXIT=0
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_POST_APPLY_HEAD=''
MOCK_REVALIDATE_HEAD=''
MOCK_DROP_LABEL=0

# Finding 1 (P1): the helper rerun on a PR that ALREADY carries the requested
# label must remove that label on any pre-apply refusal — a refusal verdict
# while a stale readiness label stays attached is exactly what the delegated
# and batch merge gates consume as an all-clear. Planted failing case: the PR
# already has the label and the reviewer check run is absent.
_label_present_pr='{"headRefOid":"'"$HEAD"'","headRefName":"'"$_BRANCH"'","baseRefOid":"'"$BASE_SHA"'","labels":[{"name":"ready-for-human-review"}],"statusCheckRollup":[]}'
MOCK_PR_JSON="$_label_present_pr"
MOCK_CHECK_RUNS='{"check_runs":[]}'
result="$(run_helper)"
run_test "preapply_refusal_removes_stale_label" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "preapply_refusal_still_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "preapply_refusal_exit" "1" "${result%%|*}"
run_test "preapply_refusal_no_add" "0" "$(grep -c -- '--add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Removal applies to every pre-apply refusal path, not only the reviewer leg:
# a pre-existing label plus a failing CI check removes it as well.
MOCK_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"'"$_BRANCH"'","baseRefOid":"'"$BASE_SHA"'","labels":[{"name":"ready-for-human-review"}],"statusCheckRollup":[{"__typename":"CheckRun","name":"ShellCheck","workflowName":"ShellCheck","status":"COMPLETED","conclusion":"FAILURE"}]}'
MOCK_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper)"
MOCK_CHECK_RUNS='{"check_runs":[]}'
run_test "ci_refusal_removes_stale_label" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "ci_refusal_reason" "ci-failing" "$(field "$result" REASON)"
# The head-drift refusal (label already present, head moved) removes too.
MOCK_PR_JSON="$_label_present_pr"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_REVALIDATE_HEAD='bbbb222000000000000'
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REVALIDATE_HEAD=''
run_test "head_drift_refusal_removes_stale_label" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "head_drift_refusal_reason" "head-changed-before-apply" "$(field "$result" REASON)"
# And the revalidation-state refusal.
MOCK_REVALIDATE_CHECK_RUNS="$_bugbot_running"
result="$(run_helper)"
MOCK_REVALIDATE_CHECK_RUNS=''
run_test "revalidation_refusal_removes_stale_label" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "revalidation_refusal_reason" "reviewer-state-changed" "$(field "$result" REASON)"
# NO removal when the label was NOT already present (the pre-fix contract, and
# the negative guard for the fix: refusal on a label-less PR stays label-less).
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS='{"check_runs":[]}'
result="$(run_helper)"
run_test "refusal_without_existing_label_no_removal" "0" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "refusal_without_existing_label_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# Clean run on a PR that already carries the label: labels, does NOT remove.
MOCK_PR_JSON="$_label_present_pr"
MOCK_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper)"
run_test "clean_run_existing_label_no_removal" "0" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "clean_run_existing_label_labeled" "labeled" "$(field "$result" RESULT)"
# Removal failure (API rejects --remove-label) still refuses, and still adds
# nothing: WARN-and-refuse, the best-effort contract.
_pre_remove_fail_pr='{"headRefOid":"'"$HEAD"'","headRefName":"'"$_BRANCH"'","baseRefOid":"'"$BASE_SHA"'","labels":[{"name":"ready-for-human-review"}],"statusCheckRollup":[]}'
MOCK_PR_JSON="$_pre_remove_fail_pr"
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_REMOVE_LABEL_EXIT=1
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REMOVE_LABEL_EXIT=0
run_test "removal_failure_still_refuses" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "removal_failure_no_add" "0" "$(grep -c -- '--add-label ready-for-human-review' "$_LABEL_LOG" || true)"
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"

# Finding 2 (P1): the head must be re-checked immediately BEFORE the label
# mutation — AFTER the revalidation rescan/CI revalidation, whose API calls
# are exactly the window a push can land in. Planted failing case: the first
# revalidate call (before revalidation) reports the same head, the second
# (post-revalidation, pre-mutation) reports a NEW head. Pre-fix code had only
# the first check and applied the label on the new unreviewed head.
MOCK_FINAL_REVALIDATE_HEAD='eeee555000000000000'
result="$(run_helper)"
MOCK_FINAL_REVALIDATE_HEAD=''
run_test "head_drift_after_revalidation_refuses_reason" "head-changed-before-apply" "$(field "$result" REASON)"
run_test "head_drift_after_revalidation_exit" "1" "${result%%|*}"
run_test "head_drift_after_revalidation_no_add" "0" "$(grep -c -- '--add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Same head on both revalidate calls: labels (regression guard).
result="$(run_helper)"
run_test "stable_head_still_labels" "labeled" "$(field "$result" RESULT)"

# Finding 3 (P2): notice and finding time-boundary filters must be INCLUSIVE
# (>=). A notice or finding created in the SAME second as the check run's
# started_at is part of that run's output; a strict > drops it and reads the
# non-review as clean. Planted failing case: the usage-limit issue comment's
# created_at EQUALS the neutral check run's started_at.
MOCK_CHECK_RUNS="$_bugbot_neutral"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"cursor[bot]"},"created_at":"2026-01-01T00:00:00Z","body":"<h3>Bugbot couldn'\''t run - usage limit reached</h3>"}]'
result="$(run_helper)"
run_test "same_second_notice_refuses_reason" "reviewer-unavailable" "$(field "$result" REASON)"
run_test "same_second_notice_exit" "1" "${result%%|*}"
MOCK_ISSUE_COMMENTS='[]'
MOCK_CHECK_RUNS="$_bugbot_ok"
# Same boundary on the inline-comment finding surface: a blocking comment
# created exactly at started_at blocks.
MOCK_CHECK_RUNS='{"check_runs":[{"name":"Cursor Bugbot","status":"completed","conclusion":"success","started_at":"2026-03-01T00:00:00Z"}]}'
MOCK_COMMENTS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"created_at":"2026-03-01T00:00:00Z","body":"**High Severity** same-second finding"}]'
result="$(run_helper)"
run_test "same_second_comment_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
MOCK_COMMENTS='[]'
# Same boundary on the review surface: a CHANGES_REQUESTED review submitted
# exactly at started_at blocks.
MOCK_REVIEWS='[{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-03-01T00:00:00Z"}]'
result="$(run_helper)"
run_test "same_second_review_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
MOCK_REVIEWS='[]'
MOCK_CHECK_RUNS="$_bugbot_ok"

# The rescan-before-head-check is the last reviewer read before `gh pr
# edit`: a same-SHA rerun that posts a blocking comment after the FIRST scan
# (round 9 keeps exactly one rescan, then the head check, then the mutation)
# must still refuse.
MOCK_RERUN_COMMENTS='{"user":{"login":"cursor[bot]"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"created_at":"2026-01-03T00:00:00Z","body":"**High Severity** posted after the first scan"}'
result="$(run_helper)"
MOCK_RERUN_COMMENTS=''
run_test "late_comment_before_mutation_refuses_reason" "reviewer-state-changed" "$(field "$result" REASON)"
run_test "late_comment_before_mutation_no_add" "0" "$(grep -c -- '--add-label ready-for-human-review' "$_LABEL_LOG" || true)"

echo ""
echo "=== Area 14: PR #1818 Codex findings, round 9 ==="

# Reset to the clean default before the planted cases.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_REVALIDATE_PR_JSON=''
MOCK_REVALIDATE_COMMENTS=''
MOCK_REVALIDATE_CHECK_RUNS=''
MOCK_FINAL_REVALIDATE_HEAD=''
MOCK_RERUN_COMMENTS=''
MOCK_DROP_LABEL=0

# Finding 1 (P1): escalate() paths left the stale label. A rerun on a PR that
# already carries the requested label and then hits an API/parse failure
# (check-run fetch fails, revalidation-unreadable, config-unreadable, ...)
# exits 2 while the label stays attached — exactly the stale-label
# the merge gates consume. Planted failing case: the label is already present
# and the revalidation check-run fetch fails (revalidation-unreadable).
MOCK_PR_JSON="$_label_present_pr"
MOCK_REVALIDATE_CHECK_RUNS_EXIT=1
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REVALIDATE_CHECK_RUNS_EXIT=0
run_test "escalate_unreadable_removes_stale_label" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "escalate_unreadable_reason" "revalidation-unreadable" "$(field "$result" REASON)"
run_test "escalate_unreadable_exit" "2" "${result%%|*}"
# Escalate AFTER the initial state read (check-run fetch failure at round 9's
# final block would be too late to plant; a main-gate fetch failure is the
# same exit path) also removes: the label is present, the first check-runs
# fetch fails.
MOCK_CHECK_RUNS_EXIT=1
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_CHECK_RUNS_EXIT=0
run_test "escalate_main_gate_fetch_removes_stale_label" "1" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "escalate_main_gate_fetch_reason" "check-run-fetch-failed" "$(field "$result" REASON)"
# Escalate BEFORE the initial presence is captured must NOT attempt removal:
# pr-state-unavailable fires before label_initially_present is computed.
# Planted failing case for the over-removal direction: an unavailable PR read
# with a label-bearing MOCK_LABELS must never remove the label (it was never
# read as present).
MOCK_PR_JSON=''
MOCK_PR_JSON_EXIT=1
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_PR_JSON_EXIT=0
MOCK_PR_JSON="$_empty_rollup"
run_test "escalate_before_presence_no_removal" "0" "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "escalate_before_presence_reason" "pr-state-unavailable" "$(field "$result" REASON)"

# Finding 3 (P1): CI must be re-read AFTER the reviewer rescan, immediately
# before the mutation — a CI rerun to pending/failure during the rescan
# window is missed otherwise, and unlike head drift, post-apply verification
# cannot catch it. The order_log assertions prove the shape: at least two
# rollup reads (main gate + final block), every rescan/comment/review/read
# class's LAST call before the FINAL head call, and the final head call
# immediately before the edit (PR #1818 finding 2, round 9 invariant).
result="$(run_helper)"
run_test "clean_run_ci_revalidation_count" "2" "$(call_count 'json headRefOid,headRefName,baseRefOid,labels,statusCheckRollup')"
run_test "order_final_head_is_last_call_before_edit" "1" "$(
  order_log | awk '
    { lines[NR] = $0 }
    END {
      edit_line = 0; head_line = 0; rollup_last = 0; comments_last = 0; reviews_last = 0
      for (i = NR; i >= 1; i--) {
        if (lines[i] == "edit" && edit_line == 0) edit_line = i
        if (lines[i] == "head" && head_line == 0) head_line = i
        if (lines[i] == "rollup-pr" && rollup_last == 0) rollup_last = i
        if (lines[i] == "comments" && comments_last == 0) comments_last = i
        if (lines[i] == "reviews" && reviews_last == 0) reviews_last = i
      }
      ok = (edit_line == NR) && (head_line == NR - 1) \
           && (rollup_last < head_line) && (comments_last < head_line) \
           && (reviews_last < head_line)
      print ok ? 1 : 0
    }')"
# A CI rerun to pending DURING the rescan window must refuse: the reviewer
# rescan (comments/reviews fetches) runs first, the CI re-read after it sees
# the pending check. MOCK_LATE_CI_PR_JSON surfaces the pending rollup only
# once the final-block rescan has run (third comments fetch), so pre-fix code
# — which read CI before the rescan and never again — labels from the clean
# first read. Planted failing case for PR #1818 finding 3, round 9.
MOCK_LATE_CI_PR_JSON='{"headRefOid":"'"$HEAD"'","headRefName":"'"$_BRANCH"'","labels":[],"statusCheckRollup":[{"__typename":"CheckRun","name":"ShellCheck","workflowName":"ShellCheck","status":"IN_PROGRESS","conclusion":null}]}'
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_LATE_CI_PR_JSON=''
run_test "ci_rerun_during_rescan_window_refuses_reason" "reviewer-state-changed" "$(field "$result" REASON)"
run_test "ci_rerun_during_rescan_window_no_add" "0" "$(grep -c -- '--add-label ready-for-human-review' "$_LABEL_LOG" || true)"
MOCK_PR_JSON="$_empty_rollup"

echo ""
echo "=== Area 15: PR #1818 codex-github finding, round 14 ==="

# Thread PRRT_kwDORWAxaM6m1Dec: the helper mapped only haystack/bugbot/ronda
# to check-run names and refused every other documented ready-phase platform
# as reviewer-check-name-unresolved. Since rounds 11-13 routed EVERY
# readiness-label producer through this helper, a repository configured with
# e.g. codex-github (this PR's own live case) or coderabbit could never reach
# either readiness label even though pr-review-loop.sh fully supports those
# platforms — the round-era fail-closed default became a permanent deadlock.
# Comment-only platforms (codex-github, coderabbit, ...) publish no check run:
# their "reviewer ran and was clean" verdict is the latest PR review by the
# platform bot for the head SHA. An unknown platform string must still refuse
# reviewer-check-name-unresolved (typo guard).

# Reset to the clean default before the planted cases.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REVALIDATE_PR_JSON=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REVALIDATE_COMMENTS=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REVALIDATE_CHECK_RUNS=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_FINAL_REVALIDATE_HEAD=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_RERUN_COMMENTS=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_DROP_LABEL=0
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_LOCAL_OVERRIDE_ROOT=''

_codex_config="$TMP_ROOT/codex-github-config"
mkdir -p "$_codex_config"
cat > "$_codex_config/workflow.yaml" <<'YAML'
review:
  on_ready:
    github:
      - codex-github
YAML
# A head/base pair both declaring codex-github. Planted failing case 1: a
# clean COMMENTED review by chatgpt-codex-connector[bot] on the head SHA —
# pre-fix the helper refused reviewer-check-name-unresolved before ever
# reading the review surface.


_codex_platform_yaml='review:
  on_ready:
    github:
      - codex-github'
# A Greptile +1 reaction payload by the bot on the trigger comment —
# run_greptile_review's completion signal.
_greptile_reaction_json='[{"user":{"login":"greptile-apps[bot]"},"content":"+1"}]'
MOCK_HEAD_CONFIG="$_codex_platform_yaml"
MOCK_BASE_CONFIG="$_codex_platform_yaml"
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_PR_JSON="$_empty_rollup"

# Planted failing case 1: clean bot review on the head → label applies.
MOCK_REVIEWS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"REVIEWED_COMMIT: '"$HEAD"'","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_clean_review_labels_exit" "0" "${result%%|*}"
run_test "codex_clean_review_labels_result" "labeled" "$(field "$result" RESULT)"
run_test "codex_clean_review_labels_reason" "gate-passed" "$(field "$result" REASON)"
run_test "codex_clean_review_applies_label" "1" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Planted failing case 2: zero reviews by the bot on the head → fail closed
# (reviewer-check-absent), never a silent pass.
MOCK_REVIEWS='[]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_no_review_refuses_exit" "1" "${result%%|*}"
run_test "codex_no_review_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "codex_no_review_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# A CHANGES_REQUESTED review on the head is a blocking verdict.
MOCK_REVIEWS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$HEAD"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_changes_requested_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
# A bot review for a DIFFERENT SHA is not evidence the current head was
# reviewed → refuse.
MOCK_REVIEWS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"bbbb222000000000000","state":"COMMENTED","body":"REVIEWED_COMMIT: bbbb222000000000000","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_other_sha_review_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_REVIEWS='[]'

# coderabbit: same comment-only shape, plus its body classifier — a body with
# a blocking severity marker (🟠 Major) blocks; "No Issues Found" is clean;
# "✅ Addressed" findings do not block.
_rabbit_platform_yaml='review:
  on_ready:
    github:
      - coderabbit'
MOCK_HEAD_CONFIG="$_rabbit_platform_yaml"
MOCK_BASE_CONFIG="$_rabbit_platform_yaml"
MOCK_REVIEWS='[{"user":{"login":"coderabbitai"},"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"Ready for review","submitted_at":"2026-01-02T00:00:00Z"}]'
MOCK_COMMENTS='[]'
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_clean_review_labels_result" "labeled" "$(field "$result" RESULT)"
# Blocking severity marker in an inline comment on the head.
MOCK_COMMENTS='[{"user":{"login":"coderabbitai"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"created_at":"2026-01-02T00:00:00Z","body":"🟠 Major: off-by-one in the guard"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_major_finding_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
run_test "coderabbit_major_finding_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# An Addressed finding is not blocking.
MOCK_COMMENTS='[{"user":{"login":"coderabbitai"},"commit_id":"'"$HEAD"'","in_reply_to_id":null,"created_at":"2026-01-02T00:00:00Z","body":"🟠 Major: off-by-one\n\n✅ Addressed in commit abc123"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_addressed_finding_not_blocking_result" "labeled" "$(field "$result" RESULT)"
# A codex-github waiver recorded for this head survives a later comment-only
# platform (coderabbit) in the same run: the verdict keeps the
# waiver author, reason and comment instead of losing them to coderabbit's call.
_waiver_head40='aaaa111000000000000000000000000000000000'
_codex_rabbit_yaml='review:
  on_ready:
    github:
      - codex-github
      - coderabbit'
MOCK_HEAD_CONFIG="$_codex_rabbit_yaml"
MOCK_BASE_CONFIG="$_codex_rabbit_yaml"
MOCK_PR_JSON="$(printf '{"headRefOid":"%s","headRefName":"%s","baseRefOid":"%s","labels":[],"statusCheckRollup":[]}' "$_waiver_head40" "$_BRANCH" "$BASE_SHA")"
MOCK_PERMS='maintainer=admin'
MOCK_REVIEWS='[{"id":77,"user":{"login":"coderabbitai"},"commit_id":"'"$_waiver_head40"'","state":"COMMENTED","body":"Ready for review","submitted_at":"2026-01-02T00:00:00Z"}]'
MOCK_COMMENTS='[]'
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$_waiver_head40"'"}},{"__typename":"PullRequestReview","databaseId":77},{"__typename":"IssueComment","databaseId":9101}]'
MOCK_ISSUE_COMMENTS='[{"id":9101,"html_url":"https://github.com/acme/widgets/pull/42#issuecomment-9101","created_at":"2026-01-03T00:00:00Z","user":{"login":"maintainer","type":"User"},"body":"<!-- reviewer-waiver:v1 {\"platform\":\"codex-github\",\"head\":\"'"$_waiver_head40"'\",\"reason\":\"Local override excludes codex; claude approved\"} -->\nFree text."}]'
result="$(run_helper_platform "$_codex_config")"
run_test "waiver_survives_later_platform_exit" "0" "${result%%|*}"
run_test "waiver_survives_later_platform_report" "codex-github:waived,coderabbit:review" "$(field "$result" REVIEWER_REPORT)"
run_test "waiver_survives_later_platform_waiver_platform" "codex-github" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
run_test "waiver_survives_later_platform_by" "maintainer" "$(field "$result" REVIEWER_WAIVER_JSON | jq -r '.by')"
run_test "waiver_survives_later_platform_comment" "https://github.com/acme/widgets/pull/42#issuecomment-9101" "$(field "$result" REVIEWER_WAIVER_JSON | jq -r '.comment_url')"
# The same codex waiver survives a later comment-only platform that refuses
# (no coderabbit review on the head): the refusal stands, no label is applied,
# and the waiver fields are still reported.
MOCK_REVIEWS='[]'
MOCK_COMMENTS='[]'
result="$(run_helper_platform "$_codex_config")"
run_test "waiver_survives_later_refusal_exit" "1" "${result%%|*}"
run_test "waiver_survives_later_refusal_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "waiver_survives_later_refusal_waiver_platform" "codex-github" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
run_test "waiver_survives_later_refusal_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
MOCK_REVIEWS='[{"id":77,"user":{"login":"coderabbitai"},"commit_id":"'"$_waiver_head40"'","state":"COMMENTED","body":"Ready for review","submitted_at":"2026-01-02T00:00:00Z"}]'
MOCK_OCC_TIMELINE=""
MOCK_PR_JSON="$_empty_rollup"
MOCK_PERMS=""
MOCK_ISSUE_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_COMMENTS='[]'
MOCK_HEAD_CONFIG="$_rabbit_platform_yaml"
MOCK_BASE_CONFIG="$_rabbit_platform_yaml"
# No coderabbit review at all → refuse.
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_no_review_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"

# A platform that is NOT documented (typo / unsupported) must still refuse
# reviewer-check-name-unresolved — the fail-closed typo guard survives.
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - totally-unknown-platform'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - totally-unknown-platform'
result="$(run_helper_platform "$_codex_config")"
run_test "unknown_platform_refuses_exit" "1" "${result%%|*}"
run_test "unknown_platform_refuses_reason" "reviewer-check-name-unresolved" "$(field "$result" REASON)"
run_test "unknown_platform_refuses_report" "totally-unknown-platform" "$(field "$result" REVIEWER_REPORT)"
run_test "unknown_platform_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"

# Check-run platforms keep resolving names: ronda (already covered) and the
# extended mapping — a codex-github run is NOT one, but claude-code-action
# (also comment-only) resolves to empty check name too. The named-platform
# regression guard: haystack/bugbot/ronda names are unchanged.
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''
MOCK_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper)"
run_test "check_name_platforms_unchanged_result" "labeled" "$(field "$result" RESULT)"
MOCK_CHECK_RUNS="$_bugbot_ok"

MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'
MOCK_HEAD_CONFIG=''
MOCK_BASE_CONFIG=''

echo ""
echo "=== Area 16: PR #1818 codex-github findings, round 15 ==="

# The canonical Codex approved root-comment body, shared by the Area 16 and
# Area 17 fixtures: verdict sentence + the complete "About Codex in GitHub"
# details footer, exactly the shape CODEX_APPROVED_TEMPLATES whole-body
# matches (round 17, PRRT_kwDORWAxaM6m2604).
_codex_canonical_clean_body='Codex Review: Didn'"'"'t find any major issues. Swish! **Reviewed commit:** `'"$HEAD"'` <details> <summary>ℹ️ About Codex in GitHub</summary> <br/> [Your team has set up Codex to review pull requests in this repo](https://chatgpt.com/codex/cloud/settings/general). Reviews are triggered when you - Open a pull request for review - Mark a draft as ready - Comment "@codex review". If Codex has suggestions, it will comment; otherwise it will react with 👍. Codex can also answer questions or update the PR. Try commenting "@codex address that feedback". </details>'

# Thread PRRT_kwDORWAxaM6m1pF4: the round-14 COMMENTED umbrella exemption
# only recognised Bugbot markers, so other comment-only reviewers' BLOCKING
# bodies skipped classification: run_devin_review() treats a COMMENTED body
# starting "**Devin Review**" as Devin's findings summary (blocking), and
# codex-github-reviewer.sh safe-fails every terminal "Codex Review:" body
# that is not the approved clean template. Planted failing case 1: a
# devin-style **Devin Review** COMMENTED body must block.
_devin_platform_yaml='review:
  on_ready:
    github:
      - devin'
MOCK_HEAD_CONFIG="$_devin_platform_yaml"
MOCK_BASE_CONFIG="$_devin_platform_yaml"
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[{"user":{"login":"devin-ai-integration"},"id":500,"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"**Devin Review**\n\nFound blocking issues: secrets committed.","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "devin_commented_body_blocks_exit" "1" "${result%%|*}"
run_test "devin_commented_body_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
run_test "devin_commented_body_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Clean completion body (Devin's "No Issues Found") does not block.
MOCK_REVIEWS='[{"user":{"login":"devin-ai-integration"},"id":500,"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"No Issues Found","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "devin_clean_body_labels_result" "labeled" "$(field "$result" RESULT)"
# Codex terminal body that is NOT the approved clean template blocks (the
# companion safe-fails unrecognized terminal bodies).
MOCK_HEAD_CONFIG="$_codex_platform_yaml"
MOCK_BASE_CONFIG="$_codex_platform_yaml"
MOCK_REVIEWS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"id":501,"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"Codex Review: Needs fixes","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_unrecognized_terminal_body_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
# The approved clean sentence in a terminal body stays non-blocking.
_codex_review_json() {
  # _codex_review_json <state> <body> [id] [submitted_at] — one Codex review
  # object on the head (comma-join several into MOCK_REVIEWS).
  printf '%s' "$2" | jq -Rsc --arg st "$1" --arg sha "$HEAD" --argjson id "${3:-501}" --arg ts "${4:-2026-01-02T00:00:00Z}" \
    '{user:{login:"chatgpt-codex-connector[bot]"},id:$id,commit_id:$sha,state:$st,body:.,submitted_at:$ts}'
}
MOCK_REVIEWS="[$(_codex_review_json COMMENTED "$_codex_canonical_clean_body")]"
result="$(run_helper_platform "$_codex_config")"
run_test "codex_approved_terminal_body_labels_result" "labeled" "$(field "$result" RESULT)"
# Round 19 (PRRT_kwDORWAxaM6m5sk3): the PR-review path runs the canonical
# whole-body classifier — the clean sentence followed by later blocking text
# is NOT the approved template and must block (old: substring grep passed it).
MOCK_REVIEWS="[$(_codex_review_json COMMENTED "${_codex_canonical_clean_body} Must fix the guard before merge.")]"
result="$(run_helper_platform "$_codex_config")"
run_test "codex_clean_sentence_plus_must_fix_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
# Round 19 (PRRT_kwDORWAxaM6m5skr): a structured CHANGES_REQUESTED on the
# head survives a LATER informational COMMENTED review from the same bot.
MOCK_REVIEWS="[$(_codex_review_json CHANGES_REQUESTED "" 501 2026-01-02T00:00:00Z),$(_codex_review_json COMMENTED "$_codex_canonical_clean_body" 502 2026-01-03T00:00:00Z)]"
result="$(run_helper_platform "$_codex_config")"
run_test "changes_requested_survives_later_comment_reason" "blocking-findings" "$(field "$result" REASON)"
# ...but a later APPROVED review by the same bot supersedes it.
MOCK_REVIEWS="[$(_codex_review_json CHANGES_REQUESTED "" 501 2026-01-02T00:00:00Z),$(_codex_review_json APPROVED "" 503 2026-01-03T00:00:00Z)]"
result="$(run_helper_platform "$_codex_config")"
run_test "changes_requested_superseded_by_approved_result" "labeled" "$(field "$result" RESULT)"
# Round 24 (PRRT_kwDORWAxaM6m63Su): a nonempty Copilot APPROVED body is clean.
_copilot_yaml='review:
  on_ready:
    github:
      - copilot'
_saved_head_cfg="$MOCK_HEAD_CONFIG"; _saved_base_cfg="$MOCK_BASE_CONFIG"
MOCK_HEAD_CONFIG="$_copilot_yaml"; MOCK_BASE_CONFIG="$_copilot_yaml"
MOCK_REVIEWS='[{"user":{"login":"copilot-pull-request-reviewer[bot]"},"id":520,"commit_id":"'"$HEAD"'","state":"APPROVED","body":"Copilot reviewed 3 files and generated no comments.","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "copilot_approved_body_labels_result" "labeled" "$(field "$result" RESULT)"
MOCK_HEAD_CONFIG="$_saved_head_cfg"; MOCK_BASE_CONFIG="$_saved_base_cfg"
MOCK_REVIEWS='[]'

# Thread PRRT_kwDORWAxaM6m1pF_: non-review completion evidence for hosted
# comment-only reviewers. codex-github publishes its clean result as a
# SHA-pinned root PR comment (issue comment) — run_codex_github_review reads
# exactly that surface — so with no PR review the verdict must come from
# there, not refuse reviewer-check-absent forever. Planted failing case 2.
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS="$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs --arg login 'chatgpt-codex-connector[bot]' '[{user:{login:$login},created_at:"2026-01-03T00:00:00Z",id:900,body:.}]')"
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_comment_completion_labels_exit" "0" "${result%%|*}"
run_test "codex_root_comment_completion_result" "labeled" "$(field "$result" RESULT)"
# The adapter still counts blocking findings the platform posted.
MOCK_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$HEAD"'","pull_request_review_id":501,"in_reply_to_id":null,"created_at":"2026-01-04T00:00:00Z","body":"Rename the unsafe function."}]'
MOCK_REVIEWS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"id":501,"commit_id":"'"$HEAD"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-01-04T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_comment_with_findings_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
# A root comment pinned to a DIFFERENT SHA is not completion evidence for
# this head → fail closed.
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":900,"body":"Codex Review: Didn'\''t find any major issues. Swish! **Reviewed commit:** `bbbb222000000000000` <details> ... </details>"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_comment_other_sha_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# Greptile completes by reacting to its trigger comment — run_greptile_review
# treats a bot +1 on the latest "@greptile review" comment as done. Planted
# failing case 3.
_greptile_platform_yaml='review:
  on_ready:
    github:
      - greptile'
MOCK_HEAD_CONFIG="$_greptile_platform_yaml"
MOCK_BASE_CONFIG="$_greptile_platform_yaml"
# Round 18 (thread PRRT_kwDORWAxaM6m36Wu): the trigger's cycle binding is the
# GraphQL PR timeline's SERVER-RECORDED order — the head commit's
# PullRequestCommit node must precede the trigger's IssueComment node. The
# fixture below is the normal shape: head commit first, trigger after.
_greptile_timeline_after_push='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$HEAD"'"}},{"__typename":"IssueComment","databaseId":901,"createdAt":"2026-01-05T00:00:00Z","author":{"login":"agent"},"body":"@greptile review"}]'
MOCK_ISSUE_COMMENTS='[{"user":{"login":"agent"},"created_at":"2026-01-05T00:00:00Z","id":901,"body":"@greptile review"}]'
MOCK_OCC_TIMELINE="$_greptile_timeline_after_push"
result="$(MOCK_GREPTILE_REACTION="$_greptile_reaction_json" run_helper_platform "$_codex_config")"
run_test "greptile_reaction_completion_labels_exit" "0" "${result%%|*}"
run_test "greptile_reaction_completion_result" "labeled" "$(field "$result" RESULT)"
# No reaction on the trigger comment → fail closed.
MOCK_GREPTILE_REACTION=''
result="$(run_helper_platform "$_codex_config")"
run_test "greptile_no_reaction_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# Round 18 (PRRT_kwDORWAxaM6m36Wu): a trigger IssueComment node that the
# server ordered BEFORE the current head's PullRequestCommit node is a
# trigger from a prior cycle — GitHub only appends a commit node when it
# OBSERVES the push, so the ordering cannot be forged by backdating commit
# metadata (GIT_COMMITTER_DATE). Planted failing case: the backdated commit
# (committer date 2026-01-04, BEFORE the 2026-01-05 trigger) whose timeline
# node still comes after the trigger — the round-17 committer-date binding
# would accept this; the timeline binding must refuse.
MOCK_GREPTILE_REACTION="$_greptile_reaction_json"
MOCK_HEAD_COMMIT_JSON='{"commit":{"committer":{"date":"2026-01-04T00:00:00Z"}}}'
MOCK_OCC_TIMELINE='[{"__typename":"IssueComment","databaseId":901,"createdAt":"2026-01-05T00:00:00Z","author":{"login":"agent"},"body":"@greptile review"},{"__typename":"PullRequestCommit","commit":{"oid":"'"$HEAD"'"}}]'
result="$(run_helper_platform "$_codex_config")"
run_test "greptile_backdated_commit_pre_push_trigger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "greptile_backdated_commit_pre_push_trigger_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# The normal post-push trigger (timeline above) still labels with the same
# backdated committer date — proving the binding is the server timeline,
# not commit metadata.
MOCK_OCC_TIMELINE="$_greptile_timeline_after_push"
result="$(run_helper_platform "$_codex_config")"
run_test "greptile_post_push_trigger_labels_result" "labeled" "$(field "$result" RESULT)"
# Round 19 (PRRT_kwDORWAxaM6m5slK): the timeline is paginated — the head
# commit on page 1 and the trigger only on page 2 must still label (old:
# last:100 omitted the anchor once >100 later events accumulated).
MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$HEAD"'"}}]'
MOCK_OCC_TIMELINE_PAGE2='[{"__typename":"IssueComment","databaseId":901,"createdAt":"2026-01-05T00:00:00Z","body":"@greptile review"}]'
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_GREPTILE_REACTION="$_greptile_reaction_json"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"agent"},"created_at":"2026-01-05T00:00:00Z","id":901,"body":"@greptile review"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "greptile_trigger_on_timeline_page2_labels_result" "labeled" "$(field "$result" RESULT)"
# Round 32 (PRRT_kwDORWAxaM6nCoxN): after a force-push A -> B -> A the
# first-occupancy trigger (before the LAST head transition) must not certify
# the second occupancy; a trigger after the last transition still does.
MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$HEAD"'"}},{"__typename":"IssueComment","databaseId":901},{"__typename":"HeadRefForcePushedEvent","afterCommit":{"oid":"bbbb222000000000000"}},{"__typename":"HeadRefForcePushedEvent","afterCommit":{"oid":"'"$HEAD"'"}}]'
MOCK_OCC_TIMELINE_PAGE2=''
result="$(run_helper_platform "$_codex_config")"
run_test "greptile_first_occupancy_trigger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_OCC_TIMELINE=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_OCC_TIMELINE_PAGE2=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_HEAD_COMMIT_JSON=''
MOCK_OCC_TIMELINE=""
MOCK_ISSUE_COMMENTS='[]'

# Thread PRRT_kwDORWAxaM6m1pGF: the inline-comment scan must be bounded by
# the selected review's START, not its submission — inline comments created
# while the review was pending have created_at < submitted_at, so the old
# `>= submitted_at` bound excluded the review's own inline findings. Planted
# failing case 4: an inline comment created BEFORE submitted_at still counts.
MOCK_HEAD_CONFIG="$_codex_platform_yaml"
MOCK_BASE_CONFIG="$_codex_platform_yaml"
MOCK_ISSUE_COMMENTS='[]'
MOCK_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$HEAD"'","pull_request_review_id":502,"in_reply_to_id":null,"created_at":"2026-01-02T00:00:00Z","body":"Rename the unsafe function."}]'
MOCK_REVIEWS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"id":502,"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"REVIEWED_COMMIT: '"$HEAD"'","submitted_at":"2026-01-03T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "inline_comment_before_submitted_at_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
run_test "inline_comment_before_submitted_at_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Time-bounding still required: an inline comment from a PREVIOUS run on the
# same SHA (created before the selected review AND its own review's window)
# must not block forever.
MOCK_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$HEAD"'","pull_request_review_id":402,"in_reply_to_id":null,"created_at":"2026-01-01T00:00:00Z","body":"Rename the unsafe function."}]'
MOCK_REVIEWS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"id":402,"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"REVIEWED_COMMIT: '"$HEAD"'","submitted_at":"2026-01-01T00:30:00Z"},{"user":{"login":"chatgpt-codex-connector[bot]"},"id":502,"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"REVIEWED_COMMIT: '"$HEAD"'","submitted_at":"2026-01-03T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "previous_run_inline_comment_excluded_result" "labeled" "$(field "$result" RESULT)"
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'

echo ""
echo "=== Area 17: PR #1818 codex-github round-16 completion adapters ==="

# Thread PRRT_kwDORWAxaM6m2Os_: the round-15 codex root-comment marker match
# was an OR — a blocking verdict body ("Codex Review: Needs fixes ...
# Reviewed commit: <HEAD>") satisfied the "Reviewed commit" marker alone and
# passed clean. Planted failing case: a SHA-pinned BLOCKING root comment must
# refuse, never label, with the needs-fixes annotation applied.
MOCK_HEAD_CONFIG="$_codex_platform_yaml"
MOCK_BASE_CONFIG="$_codex_platform_yaml"
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS='{"check_runs":[]}'
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":910,"body":"Codex Review: Needs fixes. Must fix the guard before merge. **Reviewed commit:** `'"$HEAD"'`"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_comment_blocking_verdict_refuses_exit" "1" "${result%%|*}"
run_test "codex_root_comment_blocking_verdict_reason" "blocking-findings" "$(field "$result" REASON)"
run_test "codex_root_comment_blocking_verdict_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "codex_root_comment_blocking_verdict_annotated" "1" "$(grep -c 'add-label needs-fixes' "$_LABEL_LOG" || true)"
# Round 21 (PRRT_kwDORWAxaM6m6dJ1): an earlier clean REVIEW must not exempt
# the root-comment surface — a same-head rerun's newer blocking root verdict
# refuses; an OLDER blocking root verdict is superseded by the newer review.
MOCK_REVIEWS="[$(_codex_review_json COMMENTED "$_codex_canonical_clean_body" 501 2026-01-02T00:00:00Z)]"
result="$(run_helper_platform "$_codex_config")"
run_test "codex_review_plus_newer_blocking_root_refuses_reason" "blocking-findings" "$(field "$result" REASON)"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-01T00:00:00Z","id":911,"body":"Codex Review: Needs fixes. Must fix the guard before merge. **Reviewed commit:** `'"$HEAD"'`"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_review_supersedes_older_blocking_root_result" "labeled" "$(field "$result" RESULT)"
# Round 22 (PRRT_kwDORWAxaM6m6led): a same-head rerun's newer unavailability
# notice (no "Reviewed commit" marker) must not be masked by the older clean
# review; an older notice is superseded by the newer review.
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":912,"body":"You have reached your Codex usage limits for code reviews."}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_review_plus_newer_usage_limit_refuses_reason" "reviewer-unavailable" "$(field "$result" REASON)"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":913,"body":"To use Codex here, create an environment for this repo."}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_review_plus_newer_env_error_refuses_reason" "reviewer-unavailable" "$(field "$result" REASON)"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-01T00:00:00Z","id":914,"body":"You have reached your Codex usage limits for code reviews."}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_review_supersedes_older_usage_limit_result" "labeled" "$(field "$result" RESULT)"
# A clean SHA-pinned root re-run AFTER the notice clears it (no deadlock).
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":915,"body":"You have reached your Codex usage limits for code reviews."},{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-04T00:00:00Z","id":916,"body":'"$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs .)"'}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_clean_root_rerun_clears_older_notice_result" "labeled" "$(field "$result" RESULT)"
# Round 23 (PRRT_kwDORWAxaM6m6vDx): the root-only completion path (no review
# object) also honors a NEWER unavailability notice after the clean root.
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":917,"body":'"$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs .)"'},{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-04T00:00:00Z","id":918,"body":"You have reached your Codex usage limits for code reviews."}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_only_newer_usage_limit_refuses_reason" "reviewer-unavailable" "$(field "$result" REASON)"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-02T00:00:00Z","id":919,"body":"You have reached your Codex usage limits for code reviews."},{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":920,"body":'"$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs .)"'}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_only_older_usage_limit_superseded_result" "labeled" "$(field "$result" RESULT)"
# Round 26 (PRRT_kwDORWAxaM6m7JN-): a strictly NEWER clean SHA-pinned root
# verdict supersedes an older CHANGES_REQUESTED review; an OLDER clean root
# does not (the newer change request still governs).
MOCK_REVIEWS="[$(_codex_review_json CHANGES_REQUESTED "" 501 2026-01-02T00:00:00Z)]"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":921,"body":'"$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs .)"'}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_newer_clean_root_supersedes_change_request_result" "labeled" "$(field "$result" RESULT)"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-01T00:00:00Z","id":922,"body":'"$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs .)"'}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_older_clean_root_keeps_change_request_reason" "blocking-findings" "$(field "$result" REASON)"
# Round 31 (PRRT_kwDORWAxaM6nCTeE): clean and blocking SHA-pinned roots in the
# SAME second — the blocker must win regardless of array order.
_c_clean="$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs .)"
_c_block='"Codex Review: Needs fixes. Must fix the guard. **Reviewed commit:** `'"$HEAD"'`"'
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":930,"body":'"$_c_block"'},{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":931,"body":'"$_c_clean"'}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_tied_roots_blocker_wins_clean_last_reason" "blocking-findings" "$(field "$result" REASON)"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":931,"body":'"$_c_clean"'},{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":930,"body":'"$_c_block"'}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_tied_roots_blocker_wins_clean_first_reason" "blocking-findings" "$(field "$result" REASON)"
# Round 31 (PRRT_kwDORWAxaM6nCTd8): a clean root from the head's FIRST
# occupancy (force-push A -> B -> A) is not evidence for the second.
MOCK_ISSUE_COMMENTS='[{"user":{"login":"chatgpt-codex-connector[bot]"},"created_at":"2026-01-03T00:00:00Z","id":940,"body":'"$_c_clean"'}]'
MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$HEAD"'"}},{"__typename":"IssueComment","databaseId":940},{"__typename":"HeadRefForcePushedEvent","afterCommit":{"oid":"bbbb222000000000000"}},{"__typename":"HeadRefForcePushedEvent","afterCommit":{"oid":"'"$HEAD"'"}}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_first_occupancy_root_not_evidence_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_OCC_TIMELINE='[{"__typename":"HeadRefForcePushedEvent","afterCommit":{"oid":"'"$HEAD"'"}},{"__typename":"IssueComment","databaseId":940}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_current_occupancy_root_is_evidence_result" "labeled" "$(field "$result" RESULT)"
MOCK_OCC_TIMELINE_EXIT=1
result="$(run_helper_platform "$_codex_config")"
run_test "codex_occupancy_fetch_failure_escalates_reason" "codex-occupancy-timeline-fetch-failed" "$(field "$result" REASON)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_OCC_TIMELINE_EXIT=0
MOCK_OCC_TIMELINE=''
# Round 32 (PRRT_kwDORWAxaM6nCoxI): a formal review from the head's FIRST
# occupancy is not a verdict on the second — only reviews after the last head
# transition qualify.
MOCK_ISSUE_COMMENTS='[]'
MOCK_REVIEWS="[$(_codex_review_json COMMENTED "$_codex_canonical_clean_body" 950 2026-01-02T00:00:00Z)]"
MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$HEAD"'"}},{"__typename":"PullRequestReview","databaseId":950},{"__typename":"HeadRefForcePushedEvent","afterCommit":{"oid":"'"$HEAD"'"}}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_first_occupancy_review_not_verdict_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_OCC_TIMELINE='[{"__typename":"HeadRefForcePushedEvent","afterCommit":{"oid":"'"$HEAD"'"}},{"__typename":"PullRequestReview","databaseId":950}]'
result="$(run_helper_platform "$_codex_config")"
run_test "codex_current_occupancy_review_is_verdict_result" "labeled" "$(field "$result" RESULT)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_OCC_TIMELINE=''
MOCK_REVIEWS='[]'
MOCK_REVIEWS='[]'
MOCK_REVIEWS='[]'
# The clean sentence AND the head pin together still pass (unchanged
# behavior) — but round 17 (PRRT_kwDORWAxaM6m2604) requires the body to
# match the canonical CODEX_APPROVED_TEMPLATES whole-body exact template,
# not the clean sentence alone. The fixture is the full canonical approved
# body (verdict sentence + complete "About Codex in GitHub" details
# footer), defined once in Area 16 (_codex_canonical_clean_body).'Codex Review: Didn'"'"'t find any major issues. Swish! **Reviewed commit:** `'"$HEAD"'` <details> <summary>ℹ️ About Codex in GitHub</summary> <br/> [Your team has set up Codex to review pull requests in this repo](https://chatgpt.com/codex/cloud/settings/general). Reviews are triggered when you - Open a pull request for review - Mark a draft as ready - Comment "@codex review". If Codex has suggestions, it will comment; otherwise it will react with 👍. Codex can also answer questions or update the PR. Try commenting "@codex address that feedback". </details>'
MOCK_ISSUE_COMMENTS="$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs --arg login 'chatgpt-codex-connector[bot]' '[{user:{login:$login},created_at:"2026-01-03T00:00:00Z",id:911,body:.}]')"
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_comment_clean_verdict_labels_result" "labeled" "$(field "$result" RESULT)"
# Issue #2354: the same clean verdict without the closing footer paragraph,
# which Codex stopped sending on 2026-12-22, must label too; the short footer
# with extra text must still block.
_codex_short_footer_body="${_codex_canonical_clean_body/ Codex can also answer questions or update the PR. Try commenting \"@codex address that feedback\"./}"
run_test "codex_short_footer_fixture_drops_paragraph" "0" "$(grep -c 'address that feedback' <<< "$_codex_short_footer_body" || true)"
MOCK_ISSUE_COMMENTS="$(printf '%s' "$_codex_short_footer_body" | jq -Rs --arg login 'chatgpt-codex-connector[bot]' '[{user:{login:$login},created_at:"2026-01-03T00:00:00Z",id:913,body:.}]')"
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_comment_short_footer_labels_result" "labeled" "$(field "$result" RESULT)"
MOCK_ISSUE_COMMENTS="$(printf '%s' "${_codex_short_footer_body% </details>} Rename the unsafe function. </details>" | jq -Rs --arg login 'chatgpt-codex-connector[bot]' '[{user:{login:$login},created_at:"2026-01-03T00:00:00Z",id:914,body:.}]')"
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_comment_short_footer_extra_text_reason" "blocking-findings" "$(field "$result" REASON)"
# Planted failing case (PRRT_kwDORWAxaM6m2604): the clean sentence PLUS
# injected blocking text ("Must fix ...") satisfies the round-16 substring
# match but never the canonical whole-body template — must refuse/block,
# never label.
MOCK_ISSUE_COMMENTS="$(printf '%s' "$_codex_canonical_clean_body" | jq -Rs --arg login 'chatgpt-codex-connector[bot]' '[{user:{login:$login},created_at:"2026-01-03T00:00:00Z",id:912,body:(. + " Must fix the guard before merge.")}]')"
result="$(run_helper_platform "$_codex_config")"
run_test "codex_root_comment_clean_plus_injected_must_fix_reason" "blocking-findings" "$(field "$result" REASON)"
run_test "codex_root_comment_clean_plus_injected_must_fix_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"

# Thread PRRT_kwDORWAxaM6m2OtD: claude-code-action passes the allow-list but
# had no completion adapter, so a successful run read as a permanent
# reviewer-check-absent. Planted failing case 1: a successful
# workflow_dispatch run for the PR labels.
_claude_action_platform_yaml='review:
  on_ready:
    github:
      - claude-code-action'
MOCK_HEAD_CONFIG="$_claude_action_platform_yaml"
MOCK_BASE_CONFIG="$_claude_action_platform_yaml"
MOCK_ISSUE_COMMENTS='[]'
_claude_run_success='{"id":700,"name":"Claude Code Review — PR #42","path":".github/workflows/claude-code-review.yml","event":"workflow_dispatch","status":"completed","conclusion":"success","created_at":"2026-01-06T00:00:00Z","head_sha":"'"$HEAD"'"}'
# Round 20 (PRRT_kwDORWAxaM6m6Vnb): real Runs API shape — name is the
# workflow name, display_title carries the run-name. A NEWER run for another
# PR must not be selected in place of this PR's current-head success.
_claude_run_dt_mine='{"id":710,"name":"Claude Code Review","display_title":"Claude Code Review — PR #42","path":".github/workflows/claude-code-review.yml","event":"workflow_dispatch","status":"completed","conclusion":"success","created_at":"2026-01-06T00:00:00Z","head_sha":"'"$HEAD"'"}'
_claude_run_dt_other='{"id":711,"name":"Claude Code Review","display_title":"Claude Code Review — PR #43","path":".github/workflows/claude-code-review.yml","event":"workflow_dispatch","status":"completed","conclusion":"success","created_at":"2026-01-07T00:00:00Z","head_sha":"ffff000000000000000"}'
result="$(MOCK_WORKFLOW_RUNS="${_claude_run_dt_other},${_claude_run_dt_mine}" MOCK_RUN_LOG='Trigger result: true' run_helper_platform "$_codex_config")"
run_test "claude_display_title_scopes_pr_result" "labeled" "$(field "$result" RESULT)"
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_success" MOCK_RUN_LOG='Trigger result: true' run_helper_platform "$_codex_config")"
run_test "claude_action_run_success_labels_exit" "0" "${result%%|*}"
run_test "claude_action_run_success_result" "labeled" "$(field "$result" RESULT)"
# Planted failing case (PRRT_kwDORWAxaM6m260w): a successful run bound to a
# DIFFERENT head certifies that prior head, never the current one — must
# refuse.
_claude_run_stale_head='{"id":703,"name":"Claude Code Review — PR #42","path":".github/workflows/claude-code-review.yml","event":"workflow_dispatch","status":"completed","conclusion":"success","created_at":"2026-01-06T00:00:00Z","head_sha":"bbbb222000000000000"}'
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_stale_head" MOCK_RUN_LOG='Trigger result: true' run_helper_platform "$_codex_config")"
run_test "claude_action_run_stale_head_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "claude_action_run_stale_head_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Planted failing case (PRRT_kwDORWAxaM6m260z): conclusion=success alone is
# not execution proof — a run whose log shows the no-op marker must refuse.
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_success" MOCK_RUN_LOG='Context prompt: NO PROMPT' run_helper_platform "$_codex_config")"
run_test "claude_action_run_noop_success_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# And a run whose log cannot be fetched fails closed too.
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_success" MOCK_RUN_LOG_EXIT=1 run_helper_platform "$_codex_config")"
run_test "claude_action_run_unreadable_log_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# Planted failing case 2: a FAILED run must refuse (fail closed).
_claude_run_failure='{"id":701,"name":"Claude Code Review — PR #42","path":".github/workflows/claude-code-review.yml","event":"workflow_dispatch","status":"completed","conclusion":"failure","created_at":"2026-01-06T00:00:00Z","head_sha":"'"$HEAD"'"}'
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_failure" run_helper_platform "$_codex_config")"
run_test "claude_action_run_failure_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# Planted failing case 3: no run at all must refuse.
result="$(MOCK_WORKFLOW_RUNS="" run_helper_platform "$_codex_config")"
run_test "claude_action_no_run_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# An in-progress run is not completion evidence either.
_claude_run_inprogress='{"id":702,"name":"Claude Code Review — PR #42","path":".github/workflows/claude-code-review.yml","event":"workflow_dispatch","status":"in_progress","conclusion":null,"created_at":"2026-01-06T00:00:00Z","head_sha":"'"$HEAD"'"}'
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_inprogress" run_helper_platform "$_codex_config")"
run_test "claude_action_run_inprogress_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# Blocking review state posted by the bot still blocks a successful run.
MOCK_REVIEWS='[{"user":{"login":"claude[bot]"},"id":600,"commit_id":"'"$HEAD"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-01-07T00:00:00Z"}]'
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_success" MOCK_RUN_LOG='Trigger result: true' run_helper_platform "$_codex_config")"
run_test "claude_action_run_with_changes_requested_blocks_reason" "blocking-findings" "$(field "$result" REASON)"
# Round 28 (PRRT_kwDORWAxaM6nBlmk): an existing review must not bypass the
# Actions-run adapter — a newer queued/no-op rerun refuses; a verified
# successful run with the review present still labels.
MOCK_REVIEWS='[{"user":{"login":"claude[bot]"},"id":601,"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"","submitted_at":"2026-01-07T00:00:00Z"}]'
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_inprogress" run_helper_platform "$_codex_config")"
run_test "claude_review_plus_inprogress_rerun_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_success" MOCK_RUN_LOG='Context prompt: NO PROMPT' run_helper_platform "$_codex_config")"
run_test "claude_review_plus_noop_rerun_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_success" MOCK_RUN_LOG='Trigger result: true' run_helper_platform "$_codex_config")"
run_test "claude_review_plus_verified_run_labels_result" "labeled" "$(field "$result" RESULT)"
# Round 30 (PRRT_kwDORWAxaM6nCAK_): a nonempty Claude APPROVED body with a
# verified run is clean.
MOCK_REVIEWS='[{"user":{"login":"claude[bot]"},"id":602,"commit_id":"'"$HEAD"'","state":"APPROVED","body":"LGTM - reviewed the change, no issues.","submitted_at":"2026-01-07T00:00:00Z"}]'
result="$(MOCK_WORKFLOW_RUNS="$_claude_run_success" MOCK_RUN_LOG='Trigger result: true' run_helper_platform "$_codex_config")"
run_test "claude_approved_body_labels_result" "labeled" "$(field "$result" RESULT)"
# Round 30 (PRRT_kwDORWAxaM6nCAK8): a DISMISSED bodyless review is no verdict —
# a review-only platform (copilot) with only that review refuses absent.
_saved_head_cfg2="$MOCK_HEAD_CONFIG"; _saved_base_cfg2="$MOCK_BASE_CONFIG"
MOCK_HEAD_CONFIG="$_copilot_yaml"; MOCK_BASE_CONFIG="$_copilot_yaml"
MOCK_REVIEWS='[{"user":{"login":"copilot-pull-request-reviewer[bot]"},"id":603,"commit_id":"'"$HEAD"'","state":"DISMISSED","body":"","submitted_at":"2026-01-07T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "dismissed_bodyless_review_is_not_verdict_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_HEAD_CONFIG="$_saved_head_cfg2"; MOCK_BASE_CONFIG="$_saved_base_cfg2"
MOCK_REVIEWS='[]'
MOCK_REVIEWS='[]'
MOCK_REVIEWS='[]'

# Thread PRRT_kwDORWAxaM6m2OtK: pr-agent / coderabbit-cli / local-ai-reviewer.
# pr-agent's adapter reads the bot's SHA-pinned "PR Reviewer Guide" comment
# and applies run_pr_agent_review's label classification. Planted failing
# case 1: a clean summary comment ("No major issues detected") labels.
_pr_agent_platform_yaml='review:
  on_ready:
    github:
      - pr-agent'
MOCK_HEAD_CONFIG="$_pr_agent_platform_yaml"
MOCK_BASE_CONFIG="$_pr_agent_platform_yaml"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"github-actions[bot]"},"created_at":"2026-01-08T00:00:00Z","id":920,"body":"## PR Reviewer Guide\n\ncommit: '"$HEAD"'\n### No major issues detected"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "pr_agent_clean_comment_labels_exit" "0" "${result%%|*}"
# Round 25 (PRRT_kwDORWAxaM6m6_DC): an unrelated COMMENTED review by the
# shared github-actions[bot] login must NOT count as PR-Agent completion when
# no PR Reviewer Guide comment exists.
MOCK_REVIEWS='[{"user":{"login":"github-actions[bot]"},"id":530,"commit_id":"'"$HEAD"'","state":"COMMENTED","body":"unrelated automation summary","submitted_at":"2026-01-02T00:00:00Z"}]'
MOCK_ISSUE_COMMENTS='[]'
result="$(run_helper_platform "$_codex_config")"
run_test "pr_agent_unrelated_shared_login_review_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[{"user":{"login":"github-actions[bot]"},"created_at":"2026-01-08T00:00:00Z","id":920,"body":"## PR Reviewer Guide\n\ncommit: '"$HEAD"'\n### No major issues detected"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "pr_agent_clean_comment_labels_result" "labeled" "$(field "$result" RESULT)"
# #2239 planted violation: the same phrase as a bare prose line, in a review
# with no findings section, is not a clean verdict and must not label.
: > "$_LABEL_LOG"
MOCK_ISSUE_COMMENTS='[{"user":{"login":"github-actions[bot]"},"created_at":"2026-01-08T00:00:00Z","id":920,"body":"## PR Reviewer Guide\n\ncommit: '"$HEAD"'\n\nThe finding contains an unmatched delimiter.\nNo major issues detected"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "2239_pr_agent_prose_line_refuses_result" "refused" "$(field "$result" RESULT)"
run_test "2239_pr_agent_prose_line_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Planted failing case 2: a hard-blocker focus label refuses.
MOCK_ISSUE_COMMENTS='[{"user":{"login":"github-actions[bot]"},"created_at":"2026-01-08T00:00:00Z","id":921,"body":"## PR Reviewer Guide\n\ncommit: '"$HEAD"'\n### Recommended focus areas for review\n<tr><td><strong>Security Concern</strong></td></tr>"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "pr_agent_hard_blocker_comment_refuses_reason" "blocking-findings" "$(field "$result" REASON)"
run_test "pr_agent_hard_blocker_comment_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Advisory-only labels stay clean (the loop's advisory rule).
MOCK_ISSUE_COMMENTS='[{"user":{"login":"github-actions[bot]"},"created_at":"2026-01-08T00:00:00Z","id":922,"body":"## PR Reviewer Guide\n\ncommit: '"$HEAD"'\n### Recommended focus areas for review\n<tr><td><strong>Possible Issue</strong></td></tr>"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "pr_agent_advisory_comment_labels_result" "labeled" "$(field "$result" RESULT)"
# No matching comment → fail closed.
MOCK_ISSUE_COMMENTS='[]'
result="$(run_helper_platform "$_codex_config")"
run_test "pr_agent_no_comment_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"

# #1946: the readiness adapter must agree with the loop for complete current
# ticket reviews, and refuse truncated, ambiguous or historically clean ones.
# The complete #1946 matrix runs in four independent suites.


# coderabbit-cli / local-ai-reviewer (PRRT_kwDORWAxaM6m260s): these
# reviewers are pure CLI (no check run, no review, no issue comment), so
# the loop's DURABLE current-head evidence is the reviewer_loop_history.v1
# ledger posted inside the "Automated Reviewer Loop Summary" issue
# comment. A current-head clean verdict there labels; anything else —
# absent summary, stale head, needs_fixes — refuses. The summary comment
# fixture below carries the marker + json fence the shared extract
# helpers read.
_ledger_platform='coderabbit-cli'
_ledger_entry() {
  # _ledger_entry <result> <reviewed_head> <iteration>
  printf '### Automated Reviewer Loop Summary\n\n*Posted automatically by `pr-review-loop.sh`.*\n\nIteration %s\n\n<!-- reviewer-loop-history:v1 -->\n```json\n{"schema":"reviewer_loop_history.v1","entries":[{"iteration":%s,"updated_at":"2026-01-09T00:00:00Z","platform_results":[{"platform":"%s","result":"%s","evidence_snapshot_sha256":"%s"}],"reviewed_heads":[{"platform":"%s","reviewed_head":"%s","state":"complete"}]}]}\n```\n' "$3" "$3" "$_ledger_platform" "$1" "${_ledger_evidence_hash:-}" "$_ledger_platform" "$2"
}
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - coderabbit-cli'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - coderabbit-cli'
# Round 18 (thread PRRT_kwDORWAxaM6m36Wn): the ledger summary comment must
# be authenticated — the marker strings are public, so ANY participant can
# forge a body. The trusted-actor definition: the comment's author is the
# login the loop itself posts under (the invoker's own `gh api user` login
# — gh pr comment / gh api PATCH carry that token) OR GitHub reports
# author_association OWNER / MEMBER / COLLABORATOR. _ledger_comment wraps a
# ledger body with a chosen author login + association.
_ledger_comment() {
  # _ledger_comment <login> <association> <id> <body>
  printf '%s' "$4" | jq -Rs --arg login "$1" --arg assoc "$2" --argjson cid "$3" \
    '[{user:{login:$login},author_association:$assoc,created_at:"2026-01-09T00:00:00Z",updated_at:"2026-01-09T00:00:00Z",id:$cid,body:.}]'
}
# The loop's trusted poster: the invoker login the gh stub reports
# (MOCK_GH_USER default loop-runner), OWNER association as GitHub reports it.
MOCK_GH_USER='loop-runner'
# Planted failing case 1 (old code: blanket refusal — clean current-head
# evidence must label): a clean ledger verdict pinned to the current head,
# posted by the loop's trusted actor (invoker login, OWNER).
MOCK_ISSUE_COMMENTS="$(_ledger_comment loop-runner OWNER 930 "$(_ledger_entry clean "$HEAD" 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_current_head_ledger_labels_exit" "0" "${result%%|*}"
run_test "coderabbit_cli_current_head_ledger_labels_result" "labeled" "$(field "$result" RESULT)"
# Round 18 (PRRT_kwDORWAxaM6m36Wn) planted failing case: a FORGED ledger —
# the exact same marker strings + current-head clean payload, but posted by
# a regular participant (CONTRIBUTOR association, not the invoker's login).
# Old code (body-markers-only selection) labelled this; the authenticated
# selection must refuse.
MOCK_ISSUE_COMMENTS="$(_ledger_comment mallory CONTRIBUTOR 934 "$(_ledger_entry clean "$HEAD" 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_forged_untrusted_author_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "coderabbit_cli_forged_untrusted_author_ledger_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# A NON-COLLABORATOR participant (NONE association, not the invoker login)
# is equally untrusted — refused even with a perfect body.
MOCK_ISSUE_COMMENTS="$(_ledger_comment random-drive-by NONE 935 "$(_ledger_entry clean "$HEAD" 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_none_association_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# A trusted association the invoker does NOT own (a repo COLLABORATOR) is
# still the loop's trust domain — the loop can be run by any collaborator.
MOCK_PERMS='trusted-collaborator=write'
MOCK_ISSUE_COMMENTS="$(_ledger_comment trusted-collaborator COLLABORATOR 936 "$(_ledger_entry clean "$HEAD" 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_collaborator_ledger_labels_result" "labeled" "$(field "$result" RESULT)"
# Round 19 (PRRT_kwDORWAxaM6m5slC): a COLLABORATOR/MEMBER ASSOCIATION alone
# is not write capability — a read-permission collaborator (and one whose
# permission lookup fails) is untrusted and its ledger is refused.
MOCK_PERMS='trusted-collaborator=read'
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_read_permission_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_PERMS=''
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_lookup_failed_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_ISSUE_COMMENTS="$(_ledger_comment member-user MEMBER 938 "$(_ledger_entry clean "$HEAD" 3)")"
MOCK_PERMS='member-user=read'
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_member_read_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
MOCK_PERMS='trusted-collaborator=write'
MOCK_ISSUE_COMMENTS="$(_ledger_comment trusted-collaborator COLLABORATOR 936 "$(_ledger_entry clean "$HEAD" 3)")"
# A forged NEWER comment by an untrusted author must not shadow a trusted
# one: the newest TRUSTED record is selected, and the forged entry is
# ignored — labels (the forged entry claims needs_fixes, older trusted one
# is clean; clean labels, proving the forged newer comment was skipped).
MOCK_ISSUE_COMMENTS="$(
  {
    _ledger_comment loop-runner OWNER 930 "$(_ledger_entry clean "$HEAD" 2)"
    _ledger_comment mallory CONTRIBUTOR 937 "$(_ledger_entry needs_fixes "$HEAD" 4)"
  } | jq -s 'add'
)"
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_forged_newer_comment_shadowed_result" "labeled" "$(field "$result" RESULT)"
# Planted failing case 2: a clean verdict pinned to a DIFFERENT head is
# stale — must refuse, never label (posted by the trusted actor).
MOCK_ISSUE_COMMENTS="$(_ledger_comment loop-runner OWNER 931 "$(_ledger_entry clean bbbb222000000000000 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_stale_head_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "coderabbit_cli_stale_head_ledger_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# Planted failing case 3: a needs_fixes verdict on the current head blocks
# / refuses.
MOCK_ISSUE_COMMENTS="$(_ledger_comment loop-runner OWNER 932 "$(_ledger_entry needs_fixes "$HEAD" 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_needs_fixes_ledger_refuses_reason" "reviewer-evidence-unreadable" "$(field "$result" REASON)"
# No summary comment at all → absent evidence, fail closed.
MOCK_ISSUE_COMMENTS='[]'
result="$(run_helper_platform "$_codex_config")"
run_test "coderabbit_cli_no_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# local-ai-reviewer: the same ledger mechanism (one representative case:
# current-head clean labels; the round-16 blanket refusal is gone), posted
# by the trusted actor.
_ledger_platform='local-ai-reviewer'
_2061_saved_head="$HEAD"
_2061_saved_pr="$MOCK_PR_JSON"
HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
MOCK_PR_JSON="$(printf '%s' "$MOCK_PR_JSON" | jq --arg head "$HEAD" '.headRefOid=$head')"
_ledger_evidence_hash="$(jq -cn --arg head "$HEAD" '{repository:"acme/widgets",pr_number:42,head_sha:$head,body:"",comments:[],available:true}' |
  python3 "$REPO_ROOT/scripts/development-workflow/review-evidence-context.py" snapshot --input - | jq -r .snapshot_sha256)"
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - local-ai-reviewer'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - local-ai-reviewer'
MOCK_ISSUE_COMMENTS="$(_ledger_comment loop-runner OWNER 933 "$(_ledger_entry clean "$HEAD" 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "local_ai_reviewer_current_head_ledger_labels_result" "labeled" "$(field "$result" RESULT)"
# #2103: preserve a reviewed baseline and plant post-review changes. The real
# snapshot helper and readiness adapter run together; no GitHub API is called.
_2103_baseline="$(jq -cn --arg head "$HEAD" '{repository:"acme/widgets",pr_number:42,
  head_sha:$head,body:"",available:true,comments:[{id:20,body:"Synthetic report",updated_at:"2026-01-09"}]}' |
  python3 "$REPO_ROOT/scripts/development-workflow/review-evidence-context.py" snapshot --input -)"
_2103_payload="$(jq -cn --arg head "$HEAD" --argjson baseline "$_2103_baseline" '
  {schema:"reviewer_loop_history.v1",entries:[{iteration:3,
   reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$head}],
   platform_results:[{platform:"local-ai-reviewer",result:"clean",
     evidence_snapshot_sha256:$baseline.snapshot_sha256,evidence_manifest:$baseline.manifest}]}]}')"
for _2103_case in unchanged edited revision added removed missing malformed shell_branch temp_failure; do
  _2103_current_payload="$_2103_payload"
  [ "$_2103_case" != missing ] || _2103_current_payload="$(printf '%s' "$_2103_payload" | jq 'del(.entries[0].platform_results[0].evidence_manifest)')"
  [ "$_2103_case" != malformed ] || _2103_current_payload="$(printf '%s' "$_2103_payload" | jq '.entries[0].platform_results[0].evidence_manifest.comments="bad"')"
  _2103_summary="$(printf '### Automated Reviewer Loop Summary\n*Posted automatically by `pr-review-loop.sh`.*\n<!-- reviewer-loop-history:v1 -->\n```json\n%s\n```\n' "$_2103_current_payload")"
  MOCK_ISSUE_COMMENTS="$(jq -cn --argjson baseline "$_2103_baseline" \
    --argjson summary "$(_ledger_comment loop-runner OWNER 933 "$_2103_summary")" '$baseline.comments + $summary')"
  case "$_2103_case" in
    edited|missing|malformed|shell_branch|temp_failure) MOCK_ISSUE_COMMENTS="$(printf '%s' "$MOCK_ISSUE_COMMENTS" | jq '.[0].body += " amended"')" ;;
    revision) MOCK_ISSUE_COMMENTS="$(printf '%s' "$MOCK_ISSUE_COMMENTS" | jq '.[0].updated_at="2026-01-10"')" ;;
    added) MOCK_ISSUE_COMMENTS="$(printf '%s' "$MOCK_ISSUE_COMMENTS" | jq '. + [{id:21,body:"New reviewer finding",updated_at:"2026-01-10"}]')" ;;
    removed) MOCK_ISSUE_COMMENTS="$(printf '%s' "$MOCK_ISSUE_COMMENTS" | jq 'del(.[0])')" ;;
  esac
  _2103_saved_pr="$MOCK_PR_JSON"
  if [ "$_2103_case" = shell_branch ]; then
    MOCK_PR_JSON="$(printf '%s' "$MOCK_PR_JSON" | jq '.headRefName="fix/2103;id"')"
  fi
  if [ "$_2103_case" = temp_failure ]; then
    # The collector's directory allocation succeeds; only the following
    # manifest-file allocation fails. Existing evidence must still be refused.
    [ ! -e "$_BIN/mktemp" ]
    _2103_real_mktemp="$(command -v mktemp)"
    printf '#!/usr/bin/env bash\nreal_mktemp=%q\n' "$_2103_real_mktemp" >"$_BIN/mktemp"
    cat >>"$_BIN/mktemp" <<'SYNTHETIC_MKTEMP'
if [ "$#" -eq 1 ] && [ "$1" = -d ]; then
  : >"$MOCK_TMP_ROOT/2103-collector-seen"
fi
if [ "$#" -eq 0 ] && [ -f "$MOCK_TMP_ROOT/2103-collector-seen" ]; then
  exit 1
fi
exec "$real_mktemp" "$@"
SYNTHETIC_MKTEMP
    chmod +x "$_BIN/mktemp"
  fi
  result="$(run_helper_platform "$_codex_config")"
  if [ "$_2103_case" = temp_failure ]; then
    rm -f "$_BIN/mktemp" "$TMP_ROOT/2103-collector-seen"
  fi
  MOCK_PR_JSON="$_2103_saved_pr"
  if [ "$_2103_case" = unchanged ]; then
    run_test "2103_removed_plant_labels" labeled "$(field "$result" RESULT)"
    run_test "2103_unchanged_no_drift_message" '' "$(field "$result" EVIDENCE_DIFF_JSON)"
  else
    run_test "2103_${_2103_case}_refuses" reviewer-evidence-unreadable "$(field "$result" REASON)"
    run_test "2103_${_2103_case}_no_label" 0 "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
    _2103_diff="$(field "$result" EVIDENCE_DIFF_JSON)"
    case "$_2103_case" in
      missing|malformed) run_test "2103_${_2103_case}_explicit" manifest_unavailable "$(printf '%s' "$_2103_diff" | jq -r .status)" ;;
      temp_failure) run_test "2103_temp_failure_explicit" diagnostic_unavailable "$(printf '%s' "$_2103_diff" | jq -r .status)" ;;
      *)
        _2103_source=comment:20; _2103_kind=body_edited
        [ "$_2103_case" != revision ] || _2103_kind=revision_changed
        [ "$_2103_case" != added ] || { _2103_source=comment:21; _2103_kind=added; }
        [ "$_2103_case" != removed ] || _2103_kind=removed
        run_test "2103_${_2103_case}_names_comment" "$_2103_source|$_2103_kind" \
          "$(printf '%s' "$_2103_diff" | jq -r '.changes[0] | .source + "|" + .kind')"
        ;;
    esac
    run_test "2103_${_2103_case}_recovery" present \
      "$(if grep -Fq 'standard ready review' <<<"$(field "$result" EVIDENCE_RECOVERY)"; then printf present; else printf absent; fi)"
    if [ "$_2103_case" = shell_branch ]; then
      run_test "2103_recovery_escapes_remote_branch" escaped \
        "$(if grep -Fq 'fix/2103\;id' <<<"$(field "$result" EVIDENCE_RECOVERY)"; then printf escaped; else printf unsafe; fi)"
    fi
  fi
done
unset _2103_baseline _2103_payload _2103_current_payload _2103_case _2103_summary _2103_diff _2103_source _2103_kind _2103_saved_pr _2103_real_mktemp
# #1789 (T2.10): a current-head no_verdict_yet record (the reviewer's wait ran
# out with no verdict) is an absent verdict — refuses reviewer-check-absent,
# never a label and never reviewer-evidence-unreadable.
MOCK_ISSUE_COMMENTS="$(_ledger_comment loop-runner OWNER 939 "$(_ledger_entry no_verdict_yet "$HEAD" 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "1789_local_ai_reviewer_no_verdict_yet_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "1789_local_ai_reviewer_no_verdict_yet_ledger_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
# #2116: a local-ai-reviewer skip recorded as a human override labels only
# while a live marker for THIS head from a write-access User still exists.
# Planted violations: an old-head marker, a read-only author, no marker at
# all, and a non-override skip reason must each refuse.
_2116_ledger() {
  # _2116_ledger <raw_reason>
  jq -cn --arg head "$HEAD" --arg reason "$1" '{schema:"reviewer_loop_history.v1",entries:[{iteration:4,updated_at:"2026-01-09T00:00:00Z",
    platform_results:[{platform:"local-ai-reviewer",result:"skipped",raw_result:"skipped",raw_reason:$reason,
      human_override:{platform:"local-ai-reviewer",head:$head,by:"maintainer",reason:"doctrine gap"}}],
    reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$head,state:"current"}]}]}' |
    { printf '### Automated Reviewer Loop Summary\n\n*Posted automatically by `pr-review-loop.sh`.*\n\n<!-- reviewer-loop-history:v1 -->\n```json\n'; cat; printf '\n```\n'; }
}
_2116_marker() {
  # _2116_marker <head>
  jq -cn --arg head "$1" '[{id:950,user:{login:"maintainer",type:"User"},author_association:"MEMBER",
    created_at:"2026-01-09T00:00:01Z",updated_at:"2026-01-09T00:00:01Z",
    body:("<!-- reviewer-loop-human-override:v1 " + ({platform:"local-ai-reviewer",head:$head,reason:"doctrine gap"} | tojson) + " -->\nOverriding the local finding.")}]'
}
for _2116_case in valid old_head no_write absent other_skip; do
  _2116_reason=human_override
  _2116_marker_head="$HEAD"
  MOCK_PERMS='maintainer=write'
  case "$_2116_case" in
    old_head) _2116_marker_head=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb ;;
    no_write) MOCK_PERMS='maintainer=read' ;;
    other_skip) _2116_reason=disabled_by_config ;;
  esac
  MOCK_ISSUE_COMMENTS="$(_ledger_comment loop-runner OWNER 951 "$(_2116_ledger "$_2116_reason")")"
  if [ "$_2116_case" != absent ]; then
    MOCK_ISSUE_COMMENTS="$(jq -cn --argjson a "$MOCK_ISSUE_COMMENTS" --argjson b "$(_2116_marker "$_2116_marker_head")" '$b + $a')"
  fi
  result="$(run_helper_platform "$_codex_config")"
  if [ "$_2116_case" = valid ]; then
    run_test "2116_readiness_override_valid_labels" "labeled" "$(field "$result" RESULT)"
  else
    run_test "2116_readiness_override_${_2116_case}_refuses" "reviewer-evidence-unreadable" "$(field "$result" REASON)"
    run_test "2116_readiness_override_${_2116_case}_no_label" "0" "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
  fi
done
MOCK_PERMS=''
unset -f _2116_ledger _2116_marker
unset _2116_case _2116_reason _2116_marker_head
# #2344: a clean verdict that rests on a human deferral labels only while that
# deferral is still valid. MOCK_ISSUE_COMMENTS is read again on every call.
_2344_ledger() { # <result> <findings>
  jq -cn --arg head "$HEAD" --arg result "$1" --argjson n "$2" --arg hash "$_ledger_evidence_hash" '
    {schema:"reviewer_loop_history.v1",entries:[{iteration:4,updated_at:"2026-01-09T00:00:00Z",
      reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$head,state:"current"}],
      platform_results:[{platform:"local-ai-reviewer",result:$result,raw_reason:"finding_deferral",evidence_snapshot_sha256:$hash,
        blocking_findings:{reported:$n,listed:$n,items:[range(1; $n + 1) | {id:("lf-" + ("\(.)" * 16)),deferrable:true,why:""}]},
        finding_deferrals:[{finding:"lf-1111111111111111",by:"maintainer",reason:"Tracked",follow_up:"#7",comment_id:950,
          comment_url:"https://example.test/",created_at:"2026-01-09T00:00:01Z"}]}]}]}' |
    { printf '### Automated Reviewer Loop Summary\n\n*Posted automatically by `pr-review-loop.sh`.*\n\n<!-- reviewer-loop-history:v1 -->\n```json\n'; cat; printf '\n```\n'; }
}
_2344_marker="$(jq -cn --arg head "$HEAD" '[{id:950,user:{login:"maintainer",type:"User"},author_association:"MEMBER",
  created_at:"2026-01-09T00:00:01Z",updated_at:"2026-01-09T00:00:01Z",
  body:("<!-- reviewer-finding-deferral:v1 " + ({platform:"local-ai-reviewer",head:$head,finding:"lf-1111111111111111",
    follow_up:"#7",reason:"Tracked"} | tojson) + " -->")}]')"
_2344_saved_pr="$MOCK_PR_JSON"
for _2344_case in covered removed no_write unreadable one_of_two description_edited; do
  MOCK_PERMS='maintainer=write'
  MOCK_OCC_TIMELINE="$(jq -cn --arg head "$HEAD" '[{__typename:"PullRequestCommit",commit:{oid:$head}},{__typename:"IssueComment",databaseId:950}]')"
  MOCK_OCC_TIMELINE_EXIT=0
  MOCK_PR_JSON="$_2344_saved_pr"
  _2344_result=clean _2344_count=1 _2344_live="$_2344_marker"
  case "$_2344_case" in
    removed) _2344_live='[]' ;;
    no_write) MOCK_PERMS='maintainer=read' ;;
    unreadable) MOCK_OCC_TIMELINE_EXIT=1 ;;
    one_of_two) _2344_result=needs_fixes _2344_count=2 ;;
    description_edited) MOCK_PR_JSON="$(jq '.body = "Edited after the verdict"' <<< "$_2344_saved_pr")" ;;
  esac
  MOCK_ISSUE_COMMENTS="$(jq -cn --argjson a "$(_ledger_comment loop-runner OWNER 951 "$(_2344_ledger "$_2344_result" "$_2344_count")")" \
    --argjson b "$_2344_live" '$b + $a')"
  export MOCK_OCC_TIMELINE MOCK_OCC_TIMELINE_EXIT
  result="$(run_helper_platform "$_codex_config")"
  if [ "$_2344_case" = covered ]; then
    run_test "2344_readiness_covered_labels" labeled "$(field "$result" RESULT)"
  else
    run_test "2344_readiness_${_2344_case}_refuses" reviewer-evidence-unreadable "$(field "$result" REASON)"
    run_test "2344_readiness_${_2344_case}_no_label" 0 "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
  fi
done
MOCK_PR_JSON="$_2344_saved_pr"
MOCK_PERMS=''
unset MOCK_OCC_TIMELINE MOCK_OCC_TIMELINE_EXIT
unset -f _2344_ledger
unset _2344_marker _2344_saved_pr _2344_case _2344_result _2344_count _2344_live
# #2064: ticket-only commentary needs no matched proof. Independent security
# and outside verification still refuse actual readiness labels.
MOCK_HEAD_CONFIG="$_pr_agent_platform_yaml"
MOCK_BASE_CONFIG="$_pr_agent_platform_yaml"
_2061_request=$'## PR Reviewer Guide\ncommit: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n**Ticket compliance analysis**\n**[42](url) - PR Code Verified**\nCompliant requirements:\n- Code checked.\nRequires further human verification:\n- Verify the synthetic regression proof.\n### Recommended focus areas for review\n**No major issues detected**\n'
for _2061_case in verified unverified edited forged security outside missing \
    deleted writer wrong_head wrong_request bookkeeping inherited_claim malformed; do
  _2061_body="$_2061_request"
  [ "$_2061_case" != security ] || _2061_body="${_2061_body/No major issues detected/Security Concern}"
  [ "$_2061_case" != outside ] || _2061_body="${_2061_body}"$'### Verification: pending\n'
  [ "$_2061_case" != malformed ] || _2061_body="${_2061_body/PR Code Verified/Unknown status}"
  _2061_comments="$(jq -cn --arg body "$_2061_body" '[{id:10,user:{login:"github-actions[bot]"},created_at:"2026-01-09T00:00:00Z",updated_at:"2026-01-09T00:00:00Z",body:$body},{id:20,user:{login:"synthetic-author"},created_at:"2026-01-09T00:00:00Z",updated_at:"2026-01-09T00:00:00Z",body:"Synthetic planted violation fails, removal passes"}]')"
  _2061_hash="$(jq -cn --arg head "$HEAD" --argjson comments "$_2061_comments" '{repository:"acme/widgets",pr_number:42,head_sha:$head,body:"",comments:$comments,available:true}' |
    python3 "$REPO_ROOT/scripts/development-workflow/review-evidence-context.py" snapshot --input - | jq -r .snapshot_sha256)"
  _2061_status=verified
  [ "$_2061_case" != unverified ] || _2061_status=unverified
  _2061_payload="$(jq -cn --arg head "$HEAD" --arg hash "$_2061_hash" --arg status "$_2061_status" '{schema:"reviewer_loop_history.v1",entries:[{reviewed_heads:[{platform:"pr-agent",reviewed_head:$head}],platform_results:[{platform:"pr-agent",result:"clean",evidence_verifier:"local-ai-reviewer",evidence_verification:{schema:"review_evidence_verification.v1",status:$status,request_id:10,snapshot_sha256:$hash,sources:["comment:20"]}}]}]}')"
  case "$_2061_case" in
    wrong_head) _2061_payload="$(jq -c '.entries[0].reviewed_heads[0].reviewed_head = ("b" * 40)' <<<"$_2061_payload")" ;;
    wrong_request) _2061_payload="$(jq -c '.entries[0].platform_results[0].evidence_verification.request_id = 11' <<<"$_2061_payload")" ;;
    bookkeeping) _2061_payload="$(jq -c '.entries[0].platform_results[0].evidence_verification.sources = ["comment:30"]' <<<"$_2061_payload")" ;;
    inherited_claim) _2061_payload="$(jq -c '.entries += [{platform_results:[],result:"clean"}]' <<<"$_2061_payload")" ;;
  esac
  _2061_summary="$(printf '### Automated Reviewer Loop Summary\n*Posted automatically by `pr-review-loop.sh`.*\n<!-- reviewer-loop-history:v1 -->\n```json\n%s\n```\n' "$_2061_payload")"
  _2061_login=loop-runner
  case "$_2061_case" in forged|writer) _2061_login=outsider ;; esac
  MOCK_PERMS=''
  [ "$_2061_case" != writer ] || MOCK_PERMS='outsider=write'
  MOCK_ISSUE_COMMENTS="$(jq -cn --argjson comments "$_2061_comments" --argjson summary "$(_ledger_comment "$_2061_login" NONE 30 "$_2061_summary")" '$comments + $summary')"
  [ "$_2061_case" != edited ] || MOCK_ISSUE_COMMENTS="$(printf '%s' "$MOCK_ISSUE_COMMENTS" | jq '.[1].body += " amended"')"
  [ "$_2061_case" != deleted ] || MOCK_ISSUE_COMMENTS="$(printf '%s' "$MOCK_ISSUE_COMMENTS" | jq 'map(select(.id != 20))')"
  if [ "$_2061_case" = missing ]; then
    MOCK_ISSUE_COMMENTS="$_2061_comments"
    run_test "2064_missing_input_has_no_ledger" 0 \
      "$(printf '%s' "$MOCK_ISSUE_COMMENTS" | jq '[.[] | select(.body | contains("reviewer-loop-history:v1"))] | length')"
  fi
  result=""
  result="$(run_helper_platform "$_codex_config")"
  if [ "$_2061_case" = missing ]; then
    run_test "2064_missing_fresh_comment_read" observed \
      "$(if grep -Fq 'issues/42/comments' "$_CALL_LOG"; then printf observed; else printf absent; fi)"
  fi
  if [ "$_2061_case" != security ] && [ "$_2061_case" != outside ] && [ "$_2061_case" != malformed ]; then
    run_test "2064_${_2061_case}_ticket_labels" labeled "$(field "$result" RESULT)"
  else
    run_test "2061_${_2061_case}_proof_refuses_label" 0 "$(grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true)"
    run_test "2061_${_2061_case}_proof_refuses_exit" 1 "${result%%|*}"
  fi
done
unset _2061_request _2061_case _2061_body _2061_comments _2061_hash _2061_status _2061_payload _2061_summary _2061_login
HEAD="$_2061_saved_head"
MOCK_PR_JSON="$_2061_saved_pr"
unset _2061_saved_head _2061_saved_pr _ledger_evidence_hash
_ledger_platform='coderabbit-cli'
MOCK_HEAD_CONFIG='review:
  on_ready:
    github:
      - coderabbit-cli'
MOCK_BASE_CONFIG='review:
  on_ready:
    github:
      - coderabbit-cli'
MOCK_ISSUE_COMMENTS="$(_ledger_comment loop-runner OWNER 940 "$(_ledger_entry no_verdict_yet "$HEAD" 3)")"
result="$(run_helper_platform "$_codex_config")"
run_test "1789_coderabbit_cli_no_verdict_yet_ledger_refuses_reason" "reviewer-check-absent" "$(field "$result" REASON)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_ISSUE_COMMENTS='[]'
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_GH_USER=''
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_PERMS=''

echo ""
echo "=== Area 18: --dry-run and PR ownership guard (#1837) ==="

# --dry-run: a clean gate reports the label it WOULD apply without applying
# it — no `gh pr edit --add-label` call at all.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_DRY_RUN=true
result="$(run_helper)"
MOCK_DRY_RUN=false
run_test "dry_run_clean_exit" "0" "${result%%|*}"
run_test "dry_run_clean_result" "would-label" "$(field "$result" RESULT)"
run_test "dry_run_clean_reason" "gate-passed" "$(field "$result" REASON)"
run_test "dry_run_clean_dry_run_flag" "true" "$(field "$result" DRY_RUN)"
run_test "dry_run_clean_applies_nothing" "0" "$(edit_count)"

# --dry-run on a refusal path: the verdict (RESULT/REASON) is unchanged, and
# still nothing is mutated.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_DRY_RUN=true
result="$(run_helper)"
MOCK_DRY_RUN=false
run_test "dry_run_refused_exit" "1" "${result%%|*}"
run_test "dry_run_refused_result" "refused" "$(field "$result" RESULT)"
run_test "dry_run_refused_reason" "reviewer-check-absent" "$(field "$result" REASON)"
run_test "dry_run_refused_dry_run_flag" "true" "$(field "$result" DRY_RUN)"
run_test "dry_run_refused_applies_nothing" "0" "$(edit_count)"

# --dry-run must not even remove a STALE readiness label the PR already
# carries on a refusal — applying nothing means nothing, not "nothing except
# the removal this gate would otherwise do".
MOCK_PR_JSON="$_label_present_pr"
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_DRY_RUN=true
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_DRY_RUN=false
run_test "dry_run_refused_no_stale_label_removed" "0" \
  "$(grep -c -- '--remove-label ready-for-human-review' "$_LABEL_LOG" || true)"
run_test "dry_run_refused_with_stale_label_result" "refused" "$(field "$result" RESULT)"

# A normal (non-dry-run) run reports DRY_RUN=false for symmetry.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
result="$(run_helper)"
run_test "normal_run_dry_run_flag_false" "false" "$(field "$result" DRY_RUN)"
run_test "normal_run_still_labels_result" "labeled" "$(field "$result" RESULT)"

# --- PR ownership guard (#1837, mirrors #1444's pr-ownership-guard.sh) ------

# Planted failing case: --branch names a different branch than the PR's own
# head — the exact parallel-wave incident this issue files (a transposed
# --pr labeling a sibling's PR). Must refuse before reading any reviewer/CI
# state, and must not attempt any mutation.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_OWNERSHIP_BRANCH='fix/9999-someone-elses-branch'
result="$(run_helper)"
MOCK_OWNERSHIP_BRANCH=''
run_test "ownership_mismatch_exit" "1" "${result%%|*}"
run_test "ownership_mismatch_result" "refused" "$(field "$result" RESULT)"
run_test "ownership_mismatch_reason" "ownership-mismatch" "$(field "$result" REASON)"
run_test "ownership_mismatch_applies_nothing" "0" "$(edit_count)"
run_test "ownership_mismatch_reports_pr_head_branch" "$_BRANCH" \
  "$(field "$result" OWNERSHIP_PR_HEAD_BRANCH)"

# A cross-repository PR (fork with the same branch name) is not owned either,
# even when the branch name matches.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_OWNERSHIP_PR_JSON='{"headRefName":"'"$_BRANCH"'","headRepositoryOwner":{"login":"someone-else"},"headRepository":{"name":"widgets"},"isCrossRepository":true}'
result="$(run_helper)"
MOCK_OWNERSHIP_PR_JSON=''
run_test "ownership_cross_repo_reason" "ownership-mismatch" "$(field "$result" REASON)"
run_test "ownership_cross_repo_applies_nothing" "0" "$(edit_count)"

# An unresolvable ownership check (the guard's own `gh pr view` response is
# missing the cross-repository flag) escalates fail-closed, never a silent
# pass.
MOCK_PR_JSON="$_empty_rollup"
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_OWNERSHIP_PR_JSON='{"headRefName":"'"$_BRANCH"'"}'
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_OWNERSHIP_PR_JSON=''
run_test "ownership_unresolved_exit" "2" "${result%%|*}"
run_test "ownership_unresolved_result" "escalate" "$(field "$result" RESULT)"
run_test "ownership_unresolved_reason" "ownership-unverified" "$(field "$result" REASON)"
run_test "ownership_unresolved_applies_nothing" "0" "$(edit_count)"

# The matching-branch case (every other test in this file) proves the
# positive path: an explicit --branch that DOES match the PR's own head
# branch proceeds to the reviewer/CI gate as before.
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_PR_JSON="$_empty_rollup"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_CHECK_RUNS="$_bugbot_ok"
MOCK_OWNERSHIP_BRANCH="$_BRANCH"
result="$(run_helper)"
# shellcheck disable=SC2034 # Assigned for functions in the sourced readiness fixture.
MOCK_OWNERSHIP_BRANCH=''
run_test "ownership_match_proceeds_result" "labeled" "$(field "$result" RESULT)"
run_test "ownership_match_reports_owned" "owned" \
  "$(field "$result" OWNERSHIP_RESULT)"

# #1828: the helper's GraphQL is only ever exercised against a mocked `gh`,
# which accepts any query text, so an unbalanced literal shipped and GitHub
# rejected every occupancy fetch (escalate codex-occupancy-timeline-fetch-failed).
# Every self-contained query='...' literal must have correctly nested braces,
# parens, and brackets — order, not just totals (`query{a}}{` balances by count).
unbalanced_graphql_literals() {
  python3 - "$1" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
pairs = {"}": "{", ")": "(", "]": "["}
# One pass over the query, as a GraphQL lexer would: "..." strings (with
# backslash escapes), """block""" strings, and # comments to end of line are
# skipped, so delimiters inside them are neither counted nor able to hide
# real ones. An unterminated string or block string is malformed.
def well_nested(q):
    stack, i, n = [], 0, len(q)
    while i < n:
        if q.startswith('"""', i):
            j = i + 3
            while j < n and not q.startswith('"""', j):
                j += 4 if q.startswith('\\"""', j) else 1
            if j >= n:
                return False
            i = j + 3
            continue
        c = q[i]
        if c == '"':
            j = i + 1
            while j < n and q[j] not in '"\r\n':
                j += 2 if q[j] == '\\' and j + 1 < n and q[j + 1] not in '\r\n' else 1
            if j >= n or q[j] != '"':
                return False
            i = j + 1
            continue
        if c == '#':
            while i < n and q[i] not in '\r\n':
                i += 1
            continue
        if c in "{([":
            stack.append(c)
        elif c in pairs:
            if not stack or stack.pop() != pairs[c]:
                return False
        i += 1
    return not stack

for m in re.finditer(r"query='([^']*)'", text):
    if not well_nested(m.group(1)):
        print(text[:m.start()].count("\n") + 1)
PY
}
# Scanner self-test: a planted unbalanced literal must be reported at its
# line, and the balanced form must report nothing — so a scanner that stops
# recognising queries cannot pass silently.
_gql_fixture="$TMP_ROOT/gql-fixture.sh"
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query{repository{pullRequest{id}}}}'" > "$_gql_fixture"
run_test "graphql_scanner_reports_planted_unbalanced_line" "3" "$(unbalanced_graphql_literals "$_gql_fixture")"
# Equal totals, wrong order: counting alone would miss this.
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query{repository}}{'" > "$_gql_fixture"
run_test "graphql_scanner_reports_misnested_line" "3" "$(unbalanced_graphql_literals "$_gql_fixture")"
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query(\$a:Int{x)}'" > "$_gql_fixture"
run_test "graphql_scanner_reports_crossed_delimiters_line" "3" "$(unbalanced_graphql_literals "$_gql_fixture")"
# Delimiters inside GraphQL string values are data, not syntax.
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query{a(s:\")}\\\"(\"){id} b(t:\"\"\"{)\"\"\"){id}}'" > "$_gql_fixture"
run_test "graphql_scanner_ignores_delimiters_in_strings" "" "$(unbalanced_graphql_literals "$_gql_fixture")"
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query{a(s:\"}\"){id}'" > "$_gql_fixture"
run_test "graphql_scanner_reports_unbalanced_beside_string_line" "3" "$(unbalanced_graphql_literals "$_gql_fixture")"
# Comments are skipped (a `})` in one is not syntax), and quotes inside a
# comment cannot open a string that would swallow a missing brace.
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query # })" '{' ' field' "}'" > "$_gql_fixture"
run_test "graphql_scanner_ignores_delimiters_in_comments" "" "$(unbalanced_graphql_literals "$_gql_fixture")"
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query # \"" '{' ' field' "# \"'" > "$_gql_fixture"
run_test "graphql_scanner_reports_brace_hidden_by_comment_quotes" "3" "$(unbalanced_graphql_literals "$_gql_fixture")"
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query{a(s:\"})'" > "$_gql_fixture"
run_test "graphql_scanner_reports_unterminated_string_line" "3" "$(unbalanced_graphql_literals "$_gql_fixture")"
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query(\$a:[Int!){x}'" > "$_gql_fixture"
run_test "graphql_scanner_reports_unbalanced_bracket_line" "3" "$(unbalanced_graphql_literals "$_gql_fixture")"
# A backslash cannot carry a "..." string across a line break.
cat > "$_gql_fixture" <<'GQL'
#!/usr/bin/env bash
echo filler
gh api graphql -f query='query{a(s:"\
}"){id}}'
GQL
run_test "graphql_scanner_reports_string_escaped_across_newline_line" "3" "$(unbalanced_graphql_literals "$_gql_fixture")"
printf '%s\n' '#!/usr/bin/env bash' 'echo filler' \
  "gh api graphql -f query='query{repository{pullRequest{id}}}'" > "$_gql_fixture"
run_test "graphql_scanner_accepts_balanced_fixture" "" "$(unbalanced_graphql_literals "$_gql_fixture")"

run_test "graphql_literals_have_balanced_braces" "" "$(unbalanced_graphql_literals "$HELPER")"
run_test "graphql_literal_scan_finds_queries" "yes" \
  "$(grep -c "query='" "$HELPER" | awk '$1 > 0 {print "yes"}')"

echo ""
# #1970: release CI excludes only coherent, exact configured reviewer checks.
MOCK_HEAD_CONFIG=$'review:\n  on_draft:\n    github: [pr-agent]\n  on_ready:\n    github: [local-ai-reviewer]'
MOCK_BASE_CONFIG="$MOCK_HEAD_CONFIG"
printf '%s\n' "$MOCK_HEAD_CONFIG" > "$TMP_ROOT/workflow.yaml"
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_COMMENTS='[]'
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_REVIEWS='[]'
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_CHECK_RUNS='{"check_runs":[]}'
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_ISSUE_COMMENTS='[]'
MOCK_FINAL_REVALIDATE_HEAD=''
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_REVALIDATE_HEAD=''
MOCK_REVALIDATE_PR_JSON=''
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_LATE_CI_PR_JSON=''
MOCK_LABEL="ready-for-human-review"
_release_1970=$(jq --arg h "$HEAD" '{headRefOid:$h,headRefName:"release/v0.0.0",labels:[],statusCheckRollup:[{__typename:"CheckRun",name:"ShellCheck",status:"COMPLETED",conclusion:"SUCCESS"},{__typename:"CheckRun",name:"PR-Agent review",status:"COMPLETED",conclusion:"FAILURE"}]}' <<< '{}')
MOCK_PR_JSON="$_release_1970"
result="$(run_helper)"
run_test "release_failed_reviewer_passes_1970" "labeled" "$(field "$result" RESULT)"
MOCK_REVALIDATE_PR_JSON=$(jq '.statusCheckRollup[1] += {status:"IN_PROGRESS",conclusion:null}' <<< "$_release_1970")
result="$(run_helper)"
run_test "release_live_pending_reviewer_passes_1970" "labeled" "$(field "$result" RESULT)"
for _ci_state in FAILURE PENDING; do
  MOCK_REVALIDATE_PR_JSON=$(jq --arg c "$_ci_state" '.statusCheckRollup[0] += (if $c == "PENDING" then {status:"IN_PROGRESS",conclusion:null} else {conclusion:$c} end)' <<< "$_release_1970")
  result="$(run_helper)"
  run_test "release_live_ordinary_${_ci_state}_blocks_1970" "refused" "$(field "$result" RESULT)"
  run_test "release_live_ordinary_${_ci_state}_no_label_1970" "0" "$(edit_count)"
  MOCK_LABEL="ready-for-regression"
  result="$(run_helper)"
  _regression_expected=refused
  [ "$_ci_state" != PENDING ] || _regression_expected=labeled
  run_test "release_regression_ordinary_${_ci_state}_1970" "$_regression_expected" "$(field "$result" RESULT)"
  MOCK_LABEL="ready-for-human-review"
done
MOCK_REVALIDATE_PR_JSON=''
MOCK_FINAL_REVALIDATE_HEAD='bbbb222000000000000'
result="$(run_helper)"
run_test "release_head_change_blocks_1970" "head-changed-before-apply" "$(field "$result" REASON)"
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_FINAL_REVALIDATE_HEAD=''
for _negative in 'del(.__typename)' '.name = "PR-Agent review extra"' '.status = "UNRECOGNIZED"' '.status = "IN_PROGRESS"' '.conclusion = "SUCCESS" | .state = "FAILURE"'; do
  MOCK_PR_JSON=$(jq ".statusCheckRollup[1] |= ($_negative)" <<< "$_release_1970")
  result="$(run_helper)"
  run_test "release_unknown_evidence_retained_1970_${_negative}" "1" "$(field "$result" FAILING_CHECK_COUNT)"
done
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_PR_JSON="$_release_1970"
# shellcheck disable=SC2034 # Consumed by the sourced fixture.
MOCK_REVALIDATE_PR_JSON=''
result="$(run_helper)"
run_test "release_correction_passes_1970" "labeled" "$(field "$result" RESULT)"
printf '%s\n' "$MOCK_HEAD_CONFIG" | sed 's/github: \[pr-agent\]/github: []/' > "$TMP_ROOT/workflow.yaml"
result="$(run_helper)"
run_test "release_unconfigured_reviewer_blocks_1970" "ci-failing" "$(field "$result" REASON)"

# shellcheck disable=SC2154 # Counters provided by the sourced fixture.
echo "$pass passed, $fail failed"

if [ "$fail" -ne 0 ]; then
  exit 1
fi
