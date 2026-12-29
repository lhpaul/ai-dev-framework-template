#!/usr/bin/env bash
# test-reviewer-loop-guard-workflow.sh - Static checks for consolidated PR policy workflow.
#
# Usage: bash scripts/development-workflow/tests/test-reviewer-loop-guard-workflow.sh
# covers: .github/workflows/pr-policy.yml
# The three workflows below no longer exist — they were consolidated into
# pr-policy.yml, and this suite asserts they stay gone. Declaring them is
# deliberate, not a stale path: re-adding any of them must run this suite.
# covers: .github/workflows/reviewer-loop-guard.yml
# covers: .github/workflows/apply-regression-label.yml
# covers: .github/workflows/remove-regression-label-on-push.yml

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
WORKFLOW="$REPO_ROOT/.github/workflows/pr-policy.yml"

# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$REPO_ROOT/scripts/development-workflow/workflow-lib.sh"

# Every assertion in this suite is a static check of pr-policy.yml, a workflow
# this template ships. Consumers that sync the template are not required to
# adopt it, and in a repository without the file the whole suite failed, turning
# a successful sync into a red required check (#1631). A missing file is still a
# hard failure in the template itself, where its absence is a real regression.
if [ ! -f "$WORKFLOW" ]; then
  if [ "$(workflow_template_is_template "$REPO_ROOT/.ai-dev-workflow.yaml")" = "true" ]; then
    echo "FAIL: workflow_exists - $WORKFLOW not found in a template repository"
    exit 1
  fi
  echo "SKIP: consolidated PR policy workflow static checks - $WORKFLOW is not present in this repository"
  exit 0
fi

PASS_COUNT=0
FAIL_COUNT=0

run_test() {
  local name="$1"
  local expected="$2"
  local actual="$3"
  if [ "$actual" = "$expected" ]; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name - expected '${expected}', got '${actual}'"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

contains() {
  local pattern="$1"
  grep -Fq -- "$pattern" "$WORKFLOW" && echo yes || echo no
}

not_contains() {
  local pattern="$1"
  grep -Fq -- "$pattern" "$WORKFLOW" && echo no || echo yes
}

echo ""
echo "=== Consolidated PR policy workflow static checks ==="

run_test "workflow_exists" "yes" "$([ -f "$WORKFLOW" ] && echo yes || echo no)"
if [ "$(workflow_template_is_template "$REPO_ROOT/.ai-dev-workflow.yaml")" = "true" ]; then
  run_test "old_apply_workflow_removed" "yes" "$([ ! -f "$REPO_ROOT/.github/workflows/apply-regression-label.yml" ] && echo yes || echo no)"
  run_test "old_remove_workflow_removed" "yes" "$([ ! -f "$REPO_ROOT/.github/workflows/remove-regression-label-on-push.yml" ] && echo yes || echo no)"
  run_test "old_guard_workflow_removed" "yes" "$([ ! -f "$REPO_ROOT/.github/workflows/reviewer-loop-guard.yml" ] && echo yes || echo no)"
else
  echo "SKIP: template legacy policy workflow removal - consumer-owned adoption"
fi
run_test "pull_request_target_trigger_present" "yes" "$(contains "pull_request_target:")"
run_test "issue_comment_trigger_absent" "yes" "$(not_contains "issue_comment:")"
run_test "workflow_dispatch_trigger_present" "yes" "$(contains "workflow_dispatch:")"
run_test "workflow_dispatch_pr_number_input_present" "yes" "$(contains "pr_number:")"
run_test "workflow_dispatch_pr_number_required" "yes" "$(contains "required: true")"
run_test "pr_number_positive_integer_validated" "yes" "$(contains 'pr_number must be a positive integer')"
run_test "pr_event_types_preserved" "yes" "$(contains "types: [opened, reopened, ready_for_review, synchronize]")"
run_test "summary_dispatch_gets_separate_concurrency" "yes" "$(contains "'summary-dispatch' ||")"
run_test "dispatch_concurrency_uses_pr_number_input" "yes" "$(contains "github.event.inputs.pr_number")"
run_test "synchronize_events_get_separate_concurrency" "yes" "$(contains "'pr-synchronize' ||")"
run_test "pr_lifecycle_events_get_separate_concurrency" "yes" "$(contains "'pr-label-and-guard' ||")"
run_test "pr_events_get_separate_concurrency" "yes" "$(contains "'pr-event'")"
# PR events cancel their stale runs; summary dispatches queue (#2237).
run_test "guard_path_cancels_stale_runs" "yes" \
  "$(contains "cancel-in-progress: \${{ github.event_name != 'workflow_dispatch' }}")"

run_test "no_default_max_wait" "yes" "$(not_contains "GUARD_MAX_WAIT")"
run_test "no_poll_interval" "yes" "$(not_contains "GUARD_POLL_INTERVAL")"
# The guard never waits for a summary. The one allowed wait is for a policy
# run to finish (#2237).
run_test "no_sleep_polling" "1" "$(grep -c "sleep " "$WORKFLOW" || true)"
# PR #1818 codex-github round 13: the privileged job loads the readiness
# helper from the repository's TRUSTED default branch, never from the PR head
# revision (thread PRRT_kwDORWAxaM6m0pQc: a same-repo author could plant
# shell in the head revision and have it executed with this job's write
# token; the fork guard does not cover same-repo branches).
run_test "helper_checkout_pinned" "yes" "$(contains 'uses: actions/checkout@93cb6efe18208431cddfb8368fd83d5badbf9bfd')"
run_test "helper_checkout_targets_default_branch" "yes" "$(contains 'ref: ${{ github.event.repository.default_branch }}')"
run_test "helper_checkout_persists_no_credentials" "yes" "$(contains 'persist-credentials: false')"
# Thread PRRT_kwDORWAxaM6m0pQl: the helper sources workflow-lib.sh from its
# own SCRIPT_DIR, so an API fetch of the single file died with "workflow-lib.sh:
# No such file or directory"; the default-branch checkout ships the closure.
run_test "helper_runs_from_trusted_workspace" "yes" "$(contains 'bash "$GITHUB_WORKSPACE/scripts/development-workflow/apply-readiness-labels.sh"')"
run_test "no_contents_api_fetch_of_helper" "yes" "$(not_contains 'contents/scripts/development-workflow/apply-readiness-labels.sh')"
run_test "no_pr_head_ref_fetch_of_helper" "yes" "$(not_contains '?ref=$HEAD_SHA')"
run_test "missing_summary_fails_without_elapsed_wait" "yes" "$(contains "No reviewer-loop summary found. Run the automated reviewer loop before merging.")"

run_test "summary_marker_one_checked" "yes" "$(contains "MARKER1=\"### Automated Reviewer Loop Summary\"")"
run_test "summary_marker_two_checked" "yes" "$(contains "MARKER2='*Posted automatically by \`pr-review-loop.sh\`.*'")"
run_test "summary_marker_two_required_in_comment_scan" "yes" "$(contains '(.body // "" | contains($m2))')"
run_test "no_comment_body_payload_branch" "yes" "$(not_contains "COMMENT_BODY")"
run_test "no_non_summary_comment_skip_branch" "yes" "$(not_contains "Issue comment does not contain the canonical reviewer-loop summary markers; skipping.")"
run_test "no_summary_comment_payload_fallback" "yes" "$(not_contains "Fresh comment listing did not include triggering summary comment; counting event payload.")"
run_test "dispatch_path_applies_regression_policy" "yes" "$(contains 'EVENT_NAME" = "workflow_dispatch"')"
run_test "dispatch_path_calls_regression_helper" "yes" "$(contains "apply_regression_policy_after_clean_summary")"
run_test "comment_path_fetches_current_pr" "yes" "$(contains 'gh api "repos/$REPO/pulls/$PR_NUMBER"')"
run_test "comment_path_fetches_current_comments" "yes" "$(contains 'gh api "repos/$REPO/issues/$PR_NUMBER/comments"')"
run_test "metadata_fetch_failure_posts_status" "yes" "$(contains "Could not fetch PR metadata. Re-run the workflow to retry.")"
run_test "missing_head_sha_failure_posts_status" "yes" "$(contains "Could not resolve PR head SHA. Re-run the workflow to retry.")"
run_test "missing_head_branch_failure_posts_status" "yes" "$(contains "Could not resolve PR head branch. Re-run the workflow to retry.")"
run_test "missing_base_branch_failure_posts_status" "yes" "$(contains "Could not resolve PR base branch. Re-run the workflow to retry.")"
run_test "missing_head_repo_failure_posts_status" "yes" "$(contains "Could not resolve PR head repository. Re-run the workflow to retry.")"
run_test "metadata_failure_uses_event_sha" "yes" "$(contains '${EVENT_HEAD_SHA:-}')"
run_test "failure_status_helper_present" "yes" "$(contains "post_failure_status_if_possible()")"

run_test "fork_head_guard_present" "yes" "$(contains 'HEAD_REPO" != "$REPO')"
run_test "fork_head_skip_no_mutation" "yes" "$(contains "skipping privileged PR policy mutation")"
run_test "out_of_scope_success_preserved" "yes" "$(contains "Not an implementation branch; guard skipped.")"
run_test "status_context_preserved" "yes" "$(contains 'Reviewer-loop completion guard (#${PR_NUMBER})')"
run_test "in_scope_prefixes_preserved" "yes" "$(contains "IN_SCOPE_PREFIXES: \"feature/ feat/ fix/ refactor/ hotfix/\"")"
run_test "branch_scope_helper_present" "yes" "$(contains "branch_is_in_scope()")"

run_test "regression_label_constant_preserved" "yes" "$(contains "LABEL_NAME=\"ready-for-regression\"")"
run_test "regression_label_create_preserved" "yes" "$(contains 'gh label create "$LABEL_NAME"')"
run_test "regression_label_create_race_handled" "yes" "$(contains "Concurrent creator race")"
run_test "label_waits_on_open_reopen_ready" "yes" "$(contains "regression waits for current-head reviewer-loop clean evidence")"
run_test "label_add_failure_continues_to_guard" "yes" "$(contains "Continuing to reviewer-loop guard status.")"
run_test "label_add_routes_through_readiness_helper" "yes" "$(contains "apply-readiness-labels.sh")"
run_test "no_direct_regression_label_apply" "yes" "$(not_contains '--add-label "$LABEL_NAME"')"
run_test "helper_invoked_with_pr_and_label" "yes" "$(contains 'apply-readiness-labels.sh" --pr "$PR_NUMBER"')"
run_test "helper_invoked_with_repo" "yes" "$(contains 'apply-readiness-labels.sh" --pr "$PR_NUMBER" --repo "$REPO"')"
run_test "helper_refused_does_not_hard_fail" "yes" "$(contains "refused to apply \${LABEL_NAME}")"
run_test "regression_workflow_default_present" "yes" "$(contains "vars.PR_POLICY_REGRESSION_WORKFLOW || 'e2e-regression.yml'")"
run_test "regression_dispatch_disable_var_present" "yes" "$(contains "vars.PR_POLICY_REGRESSION_DISPATCH_ENABLED || 'true'")"
run_test "regression_dispatch_disable_guard_present" "yes" "$(contains "Regression workflow dispatch disabled by PR_POLICY_REGRESSION_DISPATCH_ENABLED")"
run_test "regression_workflow_dispatch_present" "yes" "$(contains 'gh workflow run "$REGRESSION_WORKFLOW"')"
run_test "summary_result_parser_present" "yes" "$(contains "summarize_reviewer_loop_result()")"
run_test "clean_summary_allows_regression" "yes" "$(contains 'LATEST_SUMMARY_RESULT="clean"')"
run_test "skipped_summary_allows_regression" "yes" "$(contains 'LATEST_SUMMARY_RESULT="skipped"')"
run_test "non_clean_summary_blocks_regression" "yes" "$(contains 'LATEST_SUMMARY_RESULT="non_clean"')"
run_test "summary_head_reads_latest_history_entry" "yes" "$(contains ".entries[-1].head_sha // \"\"")"
run_test "summary_head_match_required" "yes" "$(contains 'LATEST_SUMMARY_HEAD_MATCHES" = "true"')"
run_test "summary_dispatch_owner_present" "yes" "$(contains "apply_regression_policy_after_clean_summary()")"
run_test "non_clean_summary_skips_regression" "yes" "$(contains "Reviewer-loop summary is not clean/skipped for the live head; skipping \${LABEL_NAME} and regression dispatch.")"
run_test "regression_dispatch_uses_head_ref" "yes" "$(contains '--ref "$BRANCH"')"
run_test "regression_dispatch_uses_pr_number" "yes" "$(contains '-f pr_number="$PR_NUMBER"')"
run_test "regression_dispatch_uses_head_sha" "yes" "$(contains '-f head_sha="$HEAD_SHA"')"
run_test "regression_dispatch_uses_base_ref" "yes" "$(contains '-f base_ref="$BASE_BRANCH"')"
run_test "regression_dispatch_gates_base_branch" "yes" "$(contains "develop|develop-*|main)")"
run_test "dispatch_disabled_skips_label" "yes" "$(contains "skipping \${LABEL_NAME}")"
run_test "dispatch_failure_skips_label" "yes" "$(contains "Skipping \${LABEL_NAME} and continuing to reviewer-loop guard status.")"
run_test "dispatch_revalidates_head_before_label" "yes" "$(contains "refresh_pr_metadata()")"
run_test "dispatch_revalidates_immediately_before_label" "yes" "$(contains "changed immediately before applying \${LABEL_NAME}")"
run_test "dispatch_revalidates_metadata_after_dispatch" "yes" "$(contains "Could not verify PR head after dispatch")"
run_test "dispatch_skips_on_head_move_after_dispatch" "yes" "$(contains "until reviewer-loop clean evidence exists for the new head")"
run_test "dispatch_does_not_redispatch_unreviewed_head" "yes" "$(not_contains "Redispatching regression for the current head.")"
run_test "synchronize_removes_stale_label" "yes" "$(contains 'EVENT_ACTION" = "synchronize"')"
run_test "label_remove_preserved" "yes" "$(contains '--remove-label "$LABEL_NAME"')"
run_test "label_removal_skips_on_comment_failure" "yes" "$(contains "Skipping label removal to avoid dropping a loop-applied label on API failure.")"
run_test "label_removal_skips_after_current_head_clean_summary" "yes" "$(contains 'Reviewer loop has already run clean for current head on PR #${PR_NUMBER}')"
run_test "label_removal_requires_current_head_clean_summary" "yes" "$(contains "without current-head reviewer-loop clean evidence")"
run_test "label_policy_failure_flag_present" "yes" "$(contains "LABEL_POLICY_FAILED=true")"
run_test "label_policy_failure_after_guard_status" "yes" "$(contains "PR policy label mutation failed after reviewer-loop guard status was posted.")"

run_test "permissions_include_issues_write" "yes" "$(contains "issues: write")"
run_test "permissions_include_pull_requests_write" "yes" "$(contains "pull-requests: write")"
run_test "permissions_include_statuses_write" "yes" "$(contains "statuses: write")"
run_test "permissions_include_actions_write" "yes" "$(contains "actions: write")"
# Thread PRRT_kwDORWAxaM6m0pQq: the job now checks out repository contents
# (trusted default branch), which needs contents: read — least privilege —
# or the checkout fails in private downstream repos.
run_test "permissions_include_contents_read" "yes" "$(contains "contents: read")"
# Thread PRRT_kwDORWAxaM6nBzBW: the readiness helper reads
# commits/<sha>/check-runs for check-run reviewers (bugbot, ronda, haystack);
# without checks: read that read 403s and escalates check-run-fetch-failed,
# so the workflow_dispatch summary path could never apply ready-for-regression.
run_test "permissions_include_checks_read" "yes" "$(contains "checks: read")"

echo ""
echo "=== Reviewer-loop guard verdict (behavioral, #1810) ==="

# Extract a shell function defined inside the workflow's run block, by its
# 10-space indentation, and strip that indentation so it can be sourced.
extract_workflow_function() {
  local name="$1"
  awk -v start="          ${name}() {" '
    $0 == start { found=1 }
    found { print; if ($0 == "          }") exit }
  ' "$WORKFLOW" | sed 's/^          //'
}

GUARD_FUNCTIONS="$(
  extract_workflow_function summarize_reviewer_loop_result
  extract_workflow_function reviewer_loop_guard_verdict
)"
run_test "guard_functions_extractable" "yes" \
  "$(printf '%s\n' "$GUARD_FUNCTIONS" | grep -c '() {' | grep -x 2 > /dev/null && echo yes || echo no)"
eval "$GUARD_FUNCTIONS"

LIVE_HEAD="1111111111111111111111111111111111111111"
STALE_HEAD="2222222222222222222222222222222222222222"

summary_fixture() {
  local result="$1"
  local head="$2"
  local padding_bytes="${3:-0}"
  printf '### Automated Reviewer Loop Summary\n\n**Result:** %s\n' "$result"
  # Synthetic prose after the early marker exceeds the pipe buffer. Keep the
  # history at the end, as in reviewer-loop summaries; never use real PR data.
  awk -v bytes="$padding_bytes" 'BEGIN {
    line="synthetic padding with spaces * [ ] ? / and no result marker here"
    while (bytes > 0) {
      n = bytes < length(line) ? bytes : length(line)
      print substr(line, 1, n)
      bytes -= n
    }
  }'
  if [ -n "$head" ]; then
    printf '\n<details>\n```json\n{"entries":[{"head_sha":"%s"}]}\n```\n</details>\n' "$head"
  fi
  printf '\n*Posted automatically by `pr-review-loop.sh`.*\n'
}

guard_state_for() {
  local found="$1"
  local body="$2"
  # Optional third argument: the event name the verdict runs under. Omitted,
  # it stays unset, which is the strict non-pull_request_target posture.
  local event_name="${3:-}"
  # shellcheck disable=SC2034 # read by the eval'd workflow functions
  (
    FOUND="$found"
    if [ -n "$event_name" ]; then
      EVENT_NAME="$event_name"
    else
      unset EVENT_NAME
    fi
    HEAD_SHA="$LIVE_HEAD"
    LATEST_SUMMARY_BODY="$body"
    summarize_reviewer_loop_result
    reviewer_loop_guard_verdict
    printf '%s' "$STATE"
  )
}

run_test "guard_clean_current_head_succeeds" "success" \
  "$(guard_state_for 1 "$(summary_fixture clean "$LIVE_HEAD")")"
run_test "guard_escalated_current_head_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture 'escalate — max_total_cycles_exceeded' "$LIVE_HEAD")")"
run_test "guard_clean_stale_head_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture clean "$STALE_HEAD")")"
run_test "guard_clean_without_head_history_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture clean "")")"
run_test "guard_skipped_without_head_history_succeeds" "success" \
  "$(guard_state_for 1 "$(summary_fixture 'skipped — release/hotfix PR reviewer loop intentionally skipped' "")")"
run_test "guard_skipped_with_stale_history_succeeds" "success" \
  "$(guard_state_for 1 "$(summary_fixture 'skipped — not_configured' "$STALE_HEAD")")"
# Synthetic branch-scoped violation: skipped release evidence must fail on a
# hotfix, while a clean current-head review restores success. Subshells isolate
# all state, so concurrent runs cannot share a fixture or mutate GitHub.
export BRANCH=hotfix/2077-synthetic
run_test "hotfix_skipped_release_summary_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture 'skipped — release_pr' "$LIVE_HEAD")")"
run_test "hotfix_clean_current_head_succeeds" "success" \
  "$(guard_state_for 1 "$(summary_fixture clean "$LIVE_HEAD")")"
export BRANCH=release/v1.0.0
run_test "release_skipped_summary_succeeds" "success" \
  "$(guard_state_for 1 "$(summary_fixture 'skipped — release_pr' "")")"
export BRANCH=backport/hotfix/2077-synthetic
run_test "backport_skipped_summary_unchanged" "success" \
  "$(guard_state_for 1 "$(summary_fixture 'skipped — release_pr' "")")"
unset BRANCH

run_test "guard_missing_summary_fails" "failure" \
  "$(guard_state_for 0 "")"
run_test "guard_no_longer_passes_on_presence_alone" "yes" \
  "$(not_contains 'DESCRIPTION="Reviewer-loop summary present."')"

echo ""
echo "=== Pending window before the loop's summary (#1838) ==="

# Synthetic fixtures only: subshells isolate all state and nothing calls
# GitHub. On pull_request_target the two "loop has not run for this head yet"
# windows report pending; every genuine failure keeps failing, and the
# workflow_dispatch path that resolves the status stays strict.
PRT=pull_request_target
run_test "prt_missing_summary_is_pending" "pending" \
  "$(guard_state_for 0 "" "$PRT")"
run_test "prt_clean_stale_head_is_pending" "pending" \
  "$(guard_state_for 1 "$(summary_fixture clean "$STALE_HEAD")" "$PRT")"
run_test "prt_clean_current_head_succeeds" "success" \
  "$(guard_state_for 1 "$(summary_fixture clean "$LIVE_HEAD")" "$PRT")"
run_test "prt_escalated_current_head_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture 'escalate — max_total_cycles_exceeded' "$LIVE_HEAD")" "$PRT")"
run_test "prt_escalated_stale_head_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture 'escalate — max_total_cycles_exceeded' "$STALE_HEAD")" "$PRT")"
run_test "prt_needs_fixes_stale_head_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture needs_fixes "$STALE_HEAD")" "$PRT")"
run_test "prt_clean_without_head_history_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture clean "")" "$PRT")"
export BRANCH=hotfix/1838-synthetic
run_test "prt_hotfix_skipped_summary_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture 'skipped — release_pr' "$LIVE_HEAD")" "$PRT")"
unset BRANCH
run_test "dispatch_missing_summary_fails" "failure" \
  "$(guard_state_for 0 "" workflow_dispatch)"
run_test "dispatch_clean_stale_head_fails" "failure" \
  "$(guard_state_for 1 "$(summary_fixture clean "$STALE_HEAD")" workflow_dispatch)"
run_test "dispatch_clean_current_head_succeeds" "success" \
  "$(guard_state_for 1 "$(summary_fixture clean "$LIVE_HEAD")" workflow_dispatch)"

# Job exit: failure exits 1 and pending exits 0, after the status is posted.
run_test "pending_exits_zero_after_status" "yes" \
  "$(contains 'echo "Guard PENDING: ${DESCRIPTION} Awaiting the reviewer-loop summary dispatch."')"
run_test "failure_still_exits_nonzero" "yes" "$(contains 'echo "Guard FAILED: ${DESCRIPTION}"')"
run_test "comment_fetch_failure_still_fails" "yes" \
  "$(contains 'Could not fetch PR comments. Re-run the workflow to retry.')"
# The exit decision follows the posted status: the job stays red only for a
# real failure. Exercise the block the workflow runs after posting the status.
extract_guard_exit_block() {
  awk '
    $0 == "          if [ \"$STATE\" = \"failure\" ]; then" { found=1 }
    found { print }
    found && /^          echo "Guard PASSED/ { exit }
  ' "$WORKFLOW" | sed 's/^          //'
}
GUARD_EXIT_BLOCK="$(extract_guard_exit_block)"
guard_exit_for() {
  # shellcheck disable=SC2034 # read by the eval'd exit block
  (
    STATE="$1"
    DESCRIPTION="synthetic"
    eval "$GUARD_EXIT_BLOCK"
  ) > /dev/null 2>&1 && echo 0 || echo 1
}
run_test "guard_exit_block_extractable" "yes" \
  "$(grep -Fq 'Guard PENDING' <<<"$GUARD_EXIT_BLOCK" && echo yes || echo no)"
run_test "guard_exit_pending_is_zero" "0" "$(guard_exit_for pending)"
run_test "guard_exit_failure_is_one" "1" "$(guard_exit_for failure)"
run_test "guard_exit_success_is_zero" "0" "$(guard_exit_for success)"

echo ""
echo "=== Re-run of red policy checks after a clean summary (#2237) ==="

# The workflow's own functions run against a stubbed `gh`; nothing calls
# GitHub. Every case runs in a subshell, and the stub prints each mutation or
# wait, so the output is the exact ordered trace.
RERUN_FUNCTIONS="$(
  extract_workflow_function refresh_pr_metadata
  extract_workflow_function refreshed_metadata_matches_current_head
  extract_workflow_function wait_for_policy_run
  extract_workflow_function rerun_failed_policy_checks
)"
run_test "only_sleep_is_in_rerun_wait" "1" \
  "$(extract_workflow_function wait_for_policy_run | grep -c "sleep " || true)"
RERUN_CALL_SITE="$(
  awk '
    /^          if \[ "\$EVENT_NAME" = "workflow_dispatch" \] && \[ "\$STATE" = "success" \]; then$/ { found=1 }
    found { print }
    found && /^          fi$/ { exit }
  ' "$WORKFLOW" | sed 's/^          //'
)"
run_test "rerun_functions_extractable" "4" "$(grep -c '() {' <<<"$RERUN_FUNCTIONS" || true)"
run_test "rerun_call_site_extractable" "yes" \
  "$(grep -Fq 'rerun_failed_policy_checks' <<<"$RERUN_CALL_SITE" && echo yes || echo no)"

policy_run() {
  # id conclusion|unfinished [head] [event] [PR numbers as a JSON array]
  jq -cn --argjson id "$1" --arg conclusion "$2" --arg head "${3:-$LIVE_HEAD}" \
    --arg event "${4:-$PRT}" --argjson prs "${5:-[2237]}" \
    '{id: $id, run_attempt: 1, head_sha: $head, event: $event,
      status: (if $conclusion == "unfinished" then "in_progress" else "completed" end),
      conclusion: (if $conclusion == "unfinished" then null else $conclusion end),
      pull_requests: ($prs | map({number: .}))}'
}

rerun_trace() {
  # event state runs-json-lines [live-head] [failing step: list|wait|rerun-<id>]
  # shellcheck disable=SC2034,SC2329 # used by the eval'd workflow code
  (
    set -euo pipefail
    EVENT_NAME="$1"
    STATE="$2"
    runs="$3"
    live_head="${4:-$LIVE_HEAD}"
    failing="${5:-}"
    REPO=example/repo
    PR_NUMBER=2237
    HEAD_SHA="$LIVE_HEAD"
    BRANCH=fix/2237-synthetic
    BASE_BRANCH=develop
    HEAD_REPO=example/repo
    LABEL_NAME="ready-for-regression"
    # The first read after a re-run still shows the earlier attempt as
    # completed; the new attempt appears after one sleep. Run 31 starts
    # unfinished on its first attempt.
    slept=0
    reran=""
    sleep() { slept=1; }
    gh() {
      local run_id
      case "$*" in
        "api repos/example/repo/actions/workflows/pr-policy.yml/runs?"*)
          [ "$failing" != list ] || return 1
          jq -s '{workflow_runs: .}' <<<"$runs"
          ;;
        "api repos/example/repo/pulls/2237")
          jq -n --arg head "$live_head" '{head: {sha: $head, ref: "fix/2237-synthetic",
            repo: {full_name: "example/repo"}}, base: {ref: "develop"}}'
          ;;
        "api --method POST repos/example/repo/actions/runs/"*"/rerun")
          run_id="${4#repos/example/repo/actions/runs/}"
          run_id="${run_id%/rerun}"
          [ "$failing" != "rerun-$run_id" ] || return 1
          printf 'rerun:%s ' "$run_id" >&3
          slept=0
          reran="$run_id"
          ;;
        "api repos/example/repo/actions/runs/"*)
          if [ "${2##*/}" = 31 ] && [ "$reran" != 31 ]; then
            if [ "$slept" = 1 ] && [ "$failing" != wait ]; then
              printf 'settled:31 ' >&3
              printf '{"run_attempt": 1, "status": "completed"}'
            else
              printf '{"run_attempt": 1, "status": "in_progress"}'
            fi
          elif [ "$slept" = 1 ] && [ "$failing" != wait ]; then
            printf 'finished:%s ' "${2##*/}" >&3
            printf '{"run_attempt": 2, "status": "completed"}'
          else
            printf '{"run_attempt": 1, "status": "completed"}'
          fi
          ;;
        *) printf 'unexpected:%s ' "$*" >&3 ;;
      esac
    }
    eval "$RERUN_FUNCTIONS"
    { log="$(set -euo pipefail; eval "$RERUN_CALL_SITE" 2> /dev/null)"; } 3>&1
    grep -o '::warning::' <<<"$log" || true
    printf 'exit:0'
  ) | tr '\n' ' '
}

ONE_RED="$(policy_run 11 failure)"
TWO_RED="$(policy_run 11 failure; policy_run 12 failure)"
run_test "rerun_one_red_run" "rerun:11 finished:11 exit:0" \
  "$(rerun_trace workflow_dispatch success "$ONE_RED")"
run_test "rerun_waits_between_red_runs" "rerun:11 finished:11 rerun:12 finished:12 exit:0" \
  "$(rerun_trace workflow_dispatch success "$TWO_RED")"
run_test "rerun_accepts_omitted_pr_list" "rerun:11 finished:11 exit:0" \
  "$(rerun_trace workflow_dispatch success "$(policy_run 11 failure "$LIVE_HEAD" "$PRT" '[]')")"
run_test "rerun_ignores_other_runs" "rerun:11 finished:11 exit:0" \
  "$(rerun_trace workflow_dispatch success "$(
    policy_run 21 success
    policy_run 23 failure "$STALE_HEAD"
    policy_run 24 failure "$LIVE_HEAD" workflow_dispatch
    policy_run 25 failure "$LIVE_HEAD" "$PRT" '[9999]'
    policy_run 11 failure
  )")"
# A check cancelled by an interrupted recovery is red on the PR too.
run_test "rerun_recovers_cancelled_run" "rerun:22 finished:22 exit:0" \
  "$(rerun_trace workflow_dispatch success "$(policy_run 22 cancelled)")"
# An unfinished run is never cancelled: it settles before anything is re-run.
UNFINISHED_LAST="$(policy_run 11 failure; policy_run 31 unfinished)"
run_test "rerun_waits_for_unfinished_run" \
  "settled:31 rerun:31 finished:31 rerun:11 finished:11 exit:0" \
  "$(rerun_trace workflow_dispatch success "$UNFINISHED_LAST")"
run_test "rerun_stops_when_unfinished_run_hangs" "::warning:: exit:0" \
  "$(rerun_trace workflow_dispatch success "$UNFINISHED_LAST" "$LIVE_HEAD" wait)"
run_test "rerun_nothing_red" "exit:0" \
  "$(rerun_trace workflow_dispatch success "$(policy_run 21 success)")"
run_test "rerun_not_for_failed_verdict" "exit:0" \
  "$(rerun_trace workflow_dispatch failure "$ONE_RED")"
# A re-run is itself a pull_request_target run, so it must never re-run others.
run_test "rerun_not_from_pr_event" "exit:0" "$(rerun_trace "$PRT" success "$ONE_RED")"
run_test "rerun_skips_moved_head" "exit:0" \
  "$(rerun_trace workflow_dispatch success "$ONE_RED" "$STALE_HEAD")"
run_test "rerun_list_failure_only_warns" "::warning:: exit:0" \
  "$(rerun_trace workflow_dispatch success "$ONE_RED" "$LIVE_HEAD" list)"
run_test "rerun_failure_warns_and_continues" "rerun:12 finished:12 ::warning:: exit:0" \
  "$(rerun_trace workflow_dispatch success "$TWO_RED" "$LIVE_HEAD" rerun-11)"
run_test "rerun_stops_when_wait_fails" "rerun:11 ::warning:: exit:0" \
  "$(rerun_trace workflow_dispatch success "$TWO_RED" "$LIVE_HEAD" wait)"

echo ""
echo "=== Summary parsing under pipefail, synthetic bodies (#2019) ==="

summary_observation() {
  # Isolated subshells make concurrent test invocations safe: no shared writes
  # or GitHub calls. Explicit pipefail also applies inside command substitution.
  # shellcheck disable=SC2034 # read by the eval'd workflow functions
  (
    set -euo pipefail
    HEAD_SHA="$LIVE_HEAD"
    FOUND=1
    LATEST_SUMMARY_BODY="$1"
    if [ "$2" = unset ]; then
      unset LATEST_SUMMARY_BODY
    fi
    summarize_reviewer_loop_result
    reviewer_loop_guard_verdict
    printf '%s|%s|%s|%s' "$LATEST_SUMMARY_RESULT" \
      "$LATEST_SUMMARY_HEAD_SHA" "$LATEST_SUMMARY_HEAD_MATCHES" "$STATE"
  )
}

for padding_bytes in 0 54013 1048576; do
  for result in clean skipped needs_fixes escalate pending_timeout unclean clean_extra skipped_extra; do
    expected_result=non_clean
    expected_state=failure
    case "$result" in
      clean|skipped) expected_result="$result"; expected_state=success ;;
    esac
    run_test "summary_${result}_padding_${padding_bytes}" \
      "${expected_result}|${LIVE_HEAD}|true|${expected_state}" \
      "$(summary_observation "$(summary_fixture "$result" "$LIVE_HEAD" "$padding_bytes")" set)"
  done
done

# A clean result grants success only for the exact full current head. Exercise
# stale, abbreviated, extended and absent history, including a large body.
for history_head in "$STALE_HEAD" "${LIVE_HEAD%1}" "${LIVE_HEAD}1" ""; do
  run_test "summary_clean_rejects_head_${history_head:-absent}" \
    "clean|${history_head}|false|failure" \
    "$(summary_observation "$(summary_fixture clean "$history_head" 1048576)" set)"
done
run_test "summary_empty" "missing||false|failure" "$(summary_observation "" set)"
run_test "summary_unset" "missing||false|failure" "$(summary_observation "" unset)"
run_test "summary_whitespace_only" "non_clean||false|failure" \
  "$(summary_observation $' \t\n ' set)"
run_test "summary_case_insensitive_clean" "clean|${LIVE_HEAD}|true|success" \
  "$(summary_observation "$(summary_fixture CLEAN "$LIVE_HEAD" 1048576)" set)"

echo ""
echo "=== Early JSON fence under pipefail, synthetic bodies (#2022) ==="

# Put the history before a large suffix: awk exits at the first closing fence
# while a piped printf still has more than a pipe buffer left to write.
for result in clean skipped needs_fixes; do
  expected_result="$result"
  expected_state=success
  if [ "$result" = needs_fixes ]; then
    expected_result=non_clean
    expected_state=failure
  fi
  for padding_bytes in 54013 1048576; do
    body="$(
      summary_fixture "$result" "$LIVE_HEAD"
      awk -v bytes="$padding_bytes" 'BEGIN {
        while (bytes-- > 0) printf "x"
        print ""
      }'
      # A later JSON block must not replace the first history block.
      printf '\n```json\n{"entries":[{"head_sha":"%s"}]}\n```\n' "$STALE_HEAD"
    )"
    # Ignoring PIPE exposes EPIPE diagnostics even when the existing || true
    # masks the failed producer's status. Include stderr in the assertion.
    run_test "summary_${result}_early_fence_suffix_${padding_bytes}" \
      "${expected_result}|${LIVE_HEAD}|true|${expected_state}" \
      "$(trap '' PIPE; summary_observation "$body" set 2>&1)"
  done
done

echo ""
echo "Results: ${PASS_COUNT} passed, ${FAIL_COUNT} failed"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
