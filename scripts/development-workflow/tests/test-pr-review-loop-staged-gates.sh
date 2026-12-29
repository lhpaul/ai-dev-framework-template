#!/usr/bin/env bash
# test-pr-review-loop-staged-gates.sh — pr-review-loop.sh harness: expensive-
# reviewer gate, strict ledgers, missed-finding telemetry, staged reviewers.
# duration: 10
# covers: scripts/development-workflow/pr-review-loop.sh
# covers: scripts/development-workflow/tests/lib/pr-review-loop-harness.sh
# covers: docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
#
# The pr-review-loop.sh harness is split across these suites (#1876), which
# share their preamble — snapshot re-exec, --area filter, gh/git mocks, the
# HARNESS_MODE source of pr-review-loop.sh, and the run_test helpers — through
# tests/lib/pr-review-loop-harness.sh:
#
#   test-pr-review-loop.sh
#   test-pr-review-loop-cycles-labels.sh
#   test-pr-review-loop-failure-paths-1.sh
#   test-pr-review-loop-failure-paths-2.sh
#   test-pr-review-loop-failure-paths-3.sh
#   test-pr-review-loop-failure-paths-4.sh
#   test-pr-review-loop-release-bugbot.sh
#   test-pr-review-loop-pr-agent-coderabbit.sh
#   test-pr-review-loop-coderabbit-refusal.sh
#   test-pr-review-loop-staged-gates.sh
#   test-pr-review-loop-no-verdict-yet.sh
#
# Areas in this suite:
#   Area 1649: expensive reviewer gate
#   Area 1650: strict_spec ledger object
#   Area 1655: strict_plan ledger object
#   Area 1651: missed-finding telemetry
#   Area 1653: stage evidence forwarding
#   Area 1656: second local pass
#   Area 1692: per-head reviewer staging
#
# Usage: bash scripts/development-workflow/tests/test-pr-review-loop-staged-gates.sh [--area <name>]... [--list-areas]
# No external tooling required beyond bash, git, and jq (git only locates the
# repository root at startup; mock gh commands replace all network calls).
#
# Exit code: 0 if all tests pass, 1 if any test fails, 2 on a usage error.
#
# Many assignments here set pr-review-loop.sh globals that the functions under
# test read. ShellCheck does not follow that source, so each such assignment
# carries its own `# shellcheck disable=SC2034` with the reason inline.

set -euo pipefail

# Resolve the shared harness from the checked-in suite path. Inside a snapshot
# run $0 is a temp copy, so TEST_PR_REVIEW_LOOP_ORIGIN (set by the harness on
# re-exec, or by hand for an out-of-tree copy) takes precedence.
_prl_harness="$(dirname -- "${TEST_PR_REVIEW_LOOP_ORIGIN:-$0}")/lib/pr-review-loop-harness.sh"
if [ ! -f "$_prl_harness" ]; then
  echo "ERROR: shared harness not found: $_prl_harness" >&2
  echo "  Run the checked-in suite, or set TEST_PR_REVIEW_LOOP_ORIGIN to its path." >&2
  exit 2
fi
# shellcheck source=scripts/development-workflow/tests/lib/pr-review-loop-harness.sh
source "$_prl_harness" "$@"
# Synthetic current evidence for current-head staging. Legacy rows without a
# fingerprint are tested separately and cannot establish current evidence.
_2061_install_snapshot_stub() {
  workflow_collect_review_evidence() {
    printf '%s\n' '{"snapshot_sha256":"synthetic-current"}' >"$4"
  }
}
_2061_install_snapshot_stub
unset _prl_harness

# Carried state. In the single-file harness, Area 13 exported this for every
# later area; keep the suites that held those areas running under the same
# environment so the split changes where tests live, not what they exercise.
export CODEX_GITHUB_PRE_TRIGGER_WAIT=0

# Carried state: Area 15 (test-pr-review-loop-release-bugbot.sh) left this
# exported for every later area in the single-file harness.
export MOCK_GH_OUTPUT='[]'

# ---------------------------------------------------------------------------
# Area 1649: expensive reviewer gate
# Scenarios 1–14, 14b, 18, 19, 19b (composition/override live in
# test-expensive-reviewer-gate.sh).
# ---------------------------------------------------------------------------
echo "=== Area 1649: expensive reviewer gate ==="

_1649_head="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
_1649_other="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

# --- Scenario 1: is_expensive_reviewer_platform ---
run_test "1649_s1_matches_codex" "0" \
  "$(is_expensive_reviewer_platform codex-github; printf '%s' $?)"
run_test "1649_s1_rejects_local" "1" \
  "$(is_expensive_reviewer_platform local-ai-reviewer; printf '%s' $?)"
run_test "1649_s1_rejects_pr_agent" "1" \
  "$(is_expensive_reviewer_platform pr-agent; printf '%s' $?)"
run_test "1649_s1_rejects_bugbot" "1" \
  "$(is_expensive_reviewer_platform bugbot; printf '%s' $?)"

# --- Scenario 6 / 6b: reorder ---
platforms=(codex-github pr-agent local-ai-reviewer)
phase_after_clean_platforms=()
expensive_reviewers_reordered=0
reorder_expensive_reviewers_last
run_test "1649_s6_moves_codex_last" "pr-agent,local-ai-reviewer,codex-github" \
  "$(IFS=,; printf '%s' "${platforms[*]}")"
run_test "1649_s6_flag_set" "1" "$expensive_reviewers_reordered"

platforms=(pr-agent local-ai-reviewer codex-github)
expensive_reviewers_reordered=0
reorder_expensive_reviewers_last
run_test "1649_s6_already_correct_untouched" "0" "$expensive_reviewers_reordered"

platforms=(codex-github pr-agent local-ai-reviewer bugbot)
phase_after_clean_platforms=(bugbot)
expensive_reviewers_reordered=0
reorder_expensive_reviewers_last
run_test "1649_s6b_phase_bucket" "pr-agent,local-ai-reviewer,codex-github,bugbot" \
  "$(IFS=,; printf '%s' "${platforms[*]}")"
run_test "1649_s6b_codex_before_bugbot" "1" \
  "$(printf '%s\n' "${platforms[@]}" | awk '/codex-github/{c=NR} /bugbot/{b=NR} END{print (c<b)?1:0}')"

# --- Scenario 14b: resolve max deferrals ---
unset PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS
run_test "1649_s14b_unset" "3" "$(expensive_gate_resolve_max_deferrals)"
PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS=
run_test "1649_s14b_empty" "3" "$(expensive_gate_resolve_max_deferrals)"
PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS=1
run_test "1649_s14b_one" "1" "$(expensive_gate_resolve_max_deferrals)"
PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS=999999
run_test "1649_s14b_max" "999999" "$(expensive_gate_resolve_max_deferrals)"
for bad in 0 -1 1000000 abc 2.5 " 2 "; do
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS="$bad"
  _warn="$(expensive_gate_resolve_max_deferrals 2>&1 >/dev/null)" || true
  _val="$(PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS="$bad" expensive_gate_resolve_max_deferrals 2>/dev/null)"
  run_test "1649_s14b_reject_${bad// /ws}" "3" "$_val"
  run_contains "1649_s14b_warn_${bad// /ws}" "WARN" "$_warn"
done
unset PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS
expensive_gate_max_deferrals="$(expensive_gate_resolve_max_deferrals)"

# Shared stubs for gate evaluation (conditions 3–4 satisfied unless overridden).
_1649_stub_green_evidence() {
  expensive_gate_unresolved_threads_status() {
    printf 'ok 0 %s\n' "${MOCK_THREADS_HEAD:-$_1649_head}"
  }
  expensive_gate_baseline_checks_status() {
    printf '%s %s\n' "${MOCK_CHECKS_STATE:-green}" "${MOCK_CHECKS_HEAD:-$_1649_head}"
  }
}

_1649_run_gate() {
  local out rc=0
  local pr="${1:-42}"
  local platform="${2:-codex-github}"
  # Allow explicit empty head (scenario 12); only default when unset.
  local head="${3-$_1649_head}"
  if [ "${_1649_preserve_repo_platforms:-0}" -eq 0 ]; then
    repo_review_platforms=("${platforms[@]}")
  fi
  out="$(expensive_reviewer_gate "$pr" "$platform" "$head" 2>/dev/null)" || rc=$?
  printf '%s\n---RC=%s\n' "$out" "$rc"
}

_1649_kv() {
  local key="$1" blob="$2"
  printf '%s\n' "$blob" | grep "^${key}=" | head -1 | cut -d= -f2-
}

# --- Scenario 2: all conditions met → dispatched ---
_1649_stub_green_evidence
platforms=(local-ai-reviewer pr-agent codex-github)
repo_review_platforms=(local-ai-reviewer pr-agent codex-github)
phase_after_clean_platforms=()
platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
platform_peer_evidence=("local-ai-reviewer|clean|" "pr-agent|clean|")
EXPENSIVE_GATE_MOCK_LEDGER_BODY=""
expensive_gate_max_deferrals=3
_out="$(_1649_run_gate)"
run_test "1649_s2_dispatched" "dispatched" "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"
run_test "1649_s2_reason_empty" "" "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
run_test "1649_s2_rc0" "0" "$(grep -E '^---RC=' <<<"$_out" | cut -d= -f2)"

# --- Scenario 3: stale local evidence ---
platform_reviewed_heads=("local-ai-reviewer:$_1649_other")
_out="$(_1649_run_gate)"
run_test "1649_s3_deferred" "deferred" "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"
run_test "1649_s3_stale" "local_evidence_stale" "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
run_test "1649_s3_rc1" "1" "$(grep -E '^---RC=' <<<"$_out" | cut -d= -f2)"

# --- Scenario 4: unexpected / absent local evidence values ---
# Stub configured/head_current helpers directly for allow-list rows.
_orig_cfg="$(declare -f expensive_gate_local_ai_configured)"
_orig_hc="$(declare -f expensive_gate_local_ai_head_current)"
_1649_stub_row() {
  local cfg="$1" hc="$2"
  expensive_gate_local_ai_configured() { printf '%s\n' "$cfg"; }
  expensive_gate_local_ai_head_current() { printf '%s\n' "$hc"; }
  platform_peer_evidence=("local-ai-reviewer|clean|" "pr-agent|clean|")
  platforms=(local-ai-reviewer pr-agent codex-github)
  platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
  _out="$(_1649_run_gate)"
  printf '%s\n' "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
}
run_test "1649_s4_empty_cfg" "local_evidence_missing" "$(_1649_stub_row "" "1")"
run_test "1649_s4_cfg_2" "local_evidence_missing" "$(_1649_stub_row "2" "1")"
run_test "1649_s4_cfg_true" "local_evidence_missing" "$(_1649_stub_row "true" "1")"
run_test "1649_s4_empty_hc" "local_evidence_missing" "$(_1649_stub_row "1" "")"
run_test "1649_s4_hc_2" "local_evidence_missing" "$(_1649_stub_row "1" "2")"
run_test "1649_s4_hc_yes" "local_evidence_missing" "$(_1649_stub_row "1" "yes")"
eval "$_orig_cfg"
eval "$_orig_hc"

# --- Scenario 5: local reviewer not configured ---
_1649_preserve_repo_platforms=1
platforms=(pr-agent codex-github)
repo_review_platforms=(pr-agent codex-github)
platform_reviewed_heads=()
platform_peer_evidence=("pr-agent|clean|")
_out="$(_1649_run_gate)"
run_test "1649_s5_not_configured" "local_reviewer_not_configured" \
  "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
unset _1649_preserve_repo_platforms

# Restore for peer scenarios
platforms=(local-ai-reviewer pr-agent codex-github)
platform_reviewed_heads=("local-ai-reviewer:$_1649_head")

# --- Scenario 7: peer set phase-scoped ---
platforms=(local-ai-reviewer pr-agent codex-github bugbot)
phase_after_clean_platforms=(bugbot)
platform_peer_evidence=("local-ai-reviewer|clean|" "pr-agent|clean|")
# bugbot has not run — must still dispatch (not in peer set for draft codex)
_out="$(_1649_run_gate)"
run_test "1649_s7_draft_ignores_ready_peer" "dispatched" \
  "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"

# Ready-phase expensive waits on whole draft bucket
platforms=(local-ai-reviewer pr-agent codex-github)
phase_after_clean_platforms=(codex-github)
platform_peer_evidence=("local-ai-reviewer|clean|" "pr-agent|clean|")
_out="$(_1649_run_gate)"
run_test "1649_s7_ready_waits_draft" "dispatched" \
  "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"

# Suppressed reorder: peer not run
platforms=(codex-github local-ai-reviewer pr-agent)
phase_after_clean_platforms=()
platform_peer_evidence=()
platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
# Force configured=1 and head current via reviewed heads, but no peers ran
# Condition 1 needs local-ai in platforms AND reviewed head — local-ai is in list
# but hasn't "run" as peer yet; for condition 1 we only need membership + heads.
# Peer set = empty (codex is first) → dispatched on empty peer set?
# Actually peer set is empty when expensive is first → check_peers returns empty → OK for peers.
# The plan says suppressed reorder so a same-bucket peer has not run → deferred peer_reviewer_not_run.
# So we need: list order codex, pr-agent with pr-agent not in peer evidence... wait if codex is first,
# peers before it are empty. The scenario means: after reorder would put codex last, but without
# reorder codex is first and when we get to pr-agent later... Actually when gate runs for codex
# at index 0, peer set is empty so peers pass. The "suppressed reorder" case needs:
# platforms with pr-agent BEFORE codex in the list that the gate sees, but pr-agent not yet in
# platform_peer_evidence — which can't happen in sequential iteration unless we call the gate
# as if somehow out of order. The plan says: "Reorder suppressed so a same-bucket peer has not run"
# So: list is [local-ai, pr-agent, codex] but peer evidence only has local-ai (pr-agent missing).
platforms=(local-ai-reviewer pr-agent codex-github)
platform_peer_evidence=("local-ai-reviewer|clean|")
_out="$(_1649_run_gate)"
run_test "1649_s7_peer_not_run" "peer_reviewer_not_run" \
  "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"

# Local reviewer itself must be clean; accepted skip reasons only apply to
# ordinary peer reviewers.
platforms=(local-ai-reviewer codex-github)
phase_after_clean_platforms=()
platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
platform_peer_evidence=("local-ai-reviewer|skipped|explicit-skip")
_out="$(_1649_run_gate)"
run_test "1649_s7a_local_skip_not_enough" "local_evidence_not_clean" \
  "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"

# --- Scenario 8: peer evidence acceptance ---
_1649_peer_row() {
  local result="$1" reason="$2"
  platforms=(local-ai-reviewer pr-agent codex-github)
  phase_after_clean_platforms=()
  platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
  platform_peer_evidence=("local-ai-reviewer|clean|" "pr-agent|${result}|${reason}")
  _out="$(_1649_run_gate)"
  printf '%s|%s\n' "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")" "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
}
run_test "1649_s8_clean" "dispatched|" "$(_1649_peer_row clean "")"
run_test "1649_s8_skip_not_configured" "dispatched|" "$(_1649_peer_row skipped not_configured)"
run_test "1649_s8_skip_explicit" "dispatched|" "$(_1649_peer_row skipped explicit-skip)"
run_test "1649_s8_skip_release" "dispatched|" "$(_1649_peer_row skipped release_pr)"
run_test "1649_s8_skip_unsupported" "dispatched|" "$(_1649_peer_row skipped unsupported-platform)"
run_test "1649_s8_skip_unavailable" "deferred|peer_reviewer_not_clean" "$(_1649_peer_row skipped unavailable)"
run_test "1649_s8_skip_timeout" "deferred|peer_reviewer_not_clean" "$(_1649_peer_row skipped timeout)"
run_test "1649_s8_skip_unauthorized" "deferred|peer_reviewer_not_clean" "$(_1649_peer_row skipped unauthorized)"
run_test "1649_s8_needs_fixes" "deferred|peer_reviewer_not_clean" "$(_1649_peer_row needs_fixes "")"
run_test "1649_s8_escalate" "deferred|peer_reviewer_not_clean" "$(_1649_peer_row escalate "")"
run_test "1649_s8_skip_unknown" "deferred|peer_reviewer_not_clean" "$(_1649_peer_row skipped some_future_reason)"
run_test "1649_s8_skip_empty" "deferred|peer_reviewer_not_clean" "$(_1649_peer_row skipped "")"

# --- Scenario 9: unresolved threads ---
platforms=(local-ai-reviewer pr-agent codex-github)
platform_peer_evidence=("local-ai-reviewer|clean|" "pr-agent|clean|")
platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
expensive_gate_unresolved_threads_status() { printf 'ok 1 %s\n' "$_1649_head"; }
expensive_gate_baseline_checks_status() { printf 'green %s\n' "$_1649_head"; }
_out="$(_1649_run_gate)"
run_test "1649_s9_unresolved" "unresolved_threads" "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
expensive_gate_unresolved_threads_status() { printf 'ok 0 %s\n' "$_1649_head"; }
_out="$(_1649_run_gate)"
run_test "1649_s9_outdated_ok" "dispatched" "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"

# --- Scenario 10: baseline checks ---
_1649_checks_row() {
  local state="$1"
  expensive_gate_unresolved_threads_status() { printf 'ok 0 %s\n' "$_1649_head"; }
  expensive_gate_baseline_checks_status() { printf '%s %s\n' "$state" "$_1649_head"; }
  _out="$(_1649_run_gate)"
  printf '%s|%s\n' "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")" "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
}
run_test "1649_s10_failed" "deferred|baseline_checks_not_green" "$(_1649_checks_row failed)"
run_test "1649_s10_pending" "deferred|baseline_checks_pending" "$(_1649_checks_row pending)"
run_test "1649_s10_green" "dispatched|" "$(_1649_checks_row green)"
run_test "1649_s10_empty" "deferred|baseline_checks_unobserved" "$(_1649_checks_row empty)"

# --- Scenario 10 real helper (no stub): parse rollup, exclude reviewer checks ---
unset -f expensive_gate_baseline_checks_status
HARNESS_MODE=1 source "$REPO_ROOT/scripts/development-workflow/pr-review-loop.sh"
_2061_install_snapshot_stub
expensive_gate_unresolved_threads_status() { printf 'ok 0 %s\n' "$_1649_head"; }
# Pin harness mock + clear command hash; earlier areas may leave a different gh
# ahead on PATH or hashed from a temporary mock dir that was later removed.
export PATH="$MOCK_BIN:$PATH"
hash -r
# Deterministic reviewer-check names so exclusion cases do not depend on the
# live .ai-dev-workflow.yaml / local override contents in this checkout.
configured_reviewer_check_names_json() { printf '["Cursor Bugbot"]\n'; }

_1649_baseline_helper_row() {
  local rollup="$1"
  export MOCK_GH_PR_VIEW_ROLLUP="$rollup"
  export MOCK_GH_EXIT=0
  expensive_gate_baseline_checks_status 42 "$_1649_head"
}

_1649_green_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS"}],"headRefOid":"'"$_1649_head"'"}'
_1649_fail_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"FAILURE"},{"name":"lint","status":"COMPLETED","conclusion":"SUCCESS"}],"headRefOid":"'"$_1649_head"'"}'
_1649_pending_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"IN_PROGRESS","conclusion":null},{"name":"lint","status":"COMPLETED","conclusion":"SUCCESS"}],"headRefOid":"'"$_1649_head"'"}'
_1649_exclude_rollup='{"statusCheckRollup":[{"__typename":"CheckRun","name":"Cursor Bugbot","status":"IN_PROGRESS","conclusion":null},{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS"}],"headRefOid":"'"$_1649_head"'"}'
_1649_empty_rollup='{"statusCheckRollup":[],"headRefOid":"'"$_1649_head"'"}'
_1649_reviewer_only_rollup='{"statusCheckRollup":[{"__typename":"CheckRun","name":"Cursor Bugbot","status":"COMPLETED","conclusion":"SUCCESS"}],"headRefOid":"'"$_1649_head"'"}'

run_test "1649_s10_real_green" "green $_1649_head" \
  "$(_1649_baseline_helper_row "$_1649_green_rollup")"
run_test "1649_s10_real_failed" "failed $_1649_head" \
  "$(_1649_baseline_helper_row "$_1649_fail_rollup")"
run_test "1649_s10_real_pending" "pending $_1649_head" \
  "$(_1649_baseline_helper_row "$_1649_pending_rollup")"
# Pending reviewer-owned check + green non-reviewer → green (exclusion)
run_test "1649_s10_real_exclude_reviewer" "green $_1649_head" \
  "$(_1649_baseline_helper_row "$_1649_exclude_rollup")"
run_test "1649_s10_real_empty" "empty $_1649_head" \
  "$(_1649_baseline_helper_row "$_1649_empty_rollup")"
run_test "1649_s10_real_reviewer_only" "empty $_1649_head" \
  "$(_1649_baseline_helper_row "$_1649_reviewer_only_rollup")"
# A reviewer name without a genuine CheckRun type stays in baseline CI.
_1970_unknown_reviewer_rollup=$(printf '%s\n' "$_1649_exclude_rollup" | jq 'del(.statusCheckRollup[0].__typename)')
run_test "1970_unknown_reviewer_type_retained" "pending $_1649_head" \
  "$(_1649_baseline_helper_row "$_1970_unknown_reviewer_rollup")"
# Stale failed duplicate + newer green same name → green (pr-ci-loop normalization)
_1649_dup_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-01-01T00:00:00Z"},{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-01-01T01:00:00Z"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1649_s10_real_dup_latest_green" "green $_1649_head" \
  "$(_1649_baseline_helper_row "$_1649_dup_rollup")"
# #1879: the loop's own completion-guard StatusContext is not a baseline check.
# All real checks green + guard failing (left red by an earlier non-clean
# summary) -> green, so the gate cannot deadlock on its own output.
_1879_guard_fail_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"StatusContext","context":"Reviewer-loop completion guard (#42)","state":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1879_guard_failure_excluded_green" "green $_1649_head" \
  "$(_1649_baseline_helper_row "$_1879_guard_fail_rollup")"
_1879_guard_pending_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"StatusContext","context":"Reviewer-loop completion guard (#42)","state":"PENDING"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1879_guard_pending_excluded_green" "green $_1649_head" \
  "$(_1649_baseline_helper_row "$_1879_guard_pending_rollup")"
# Planted violation: a failing real check alongside the failing guard is
# still reported failed — the exclusion removes only the guard.
_1879_planted_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"FAILURE"},{"__typename":"StatusContext","context":"Reviewer-loop completion guard (#42)","state":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1879_planted_real_failure_still_failed" "failed $_1649_head" \
  "$(_1649_baseline_helper_row "$_1879_planted_rollup")"
# A failing status whose name only resembles the guard is not excluded.
_1879_lookalike_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"StatusContext","context":"Reviewer-loop completion guard","state":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1879_lookalike_status_still_failed" "failed $_1649_head" \
  "$(_1649_baseline_helper_row "$_1879_lookalike_rollup")"
# Only the guard on the rollup -> nothing to vouch for the head -> empty.
_1879_guard_only_rollup='{"statusCheckRollup":[{"__typename":"StatusContext","context":"Reviewer-loop completion guard (#42)","state":"SUCCESS"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1879_guard_only_empty" "empty $_1649_head" \
  "$(_1649_baseline_helper_row "$_1879_guard_only_rollup")"
# #1884: only the policy CheckRun from PR policy is review-owned. Real
# failures beside it and policy checks from other workflows still hold the gate.
_1884_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"policy","workflowName":"PR policy","status":"COMPLETED","conclusion":"FAILURE"},{"__typename":"StatusContext","context":"Reviewer-loop completion guard (#42)","state":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1884_policy_failure_excluded_green" "green $_1649_head" \
  "$(_1649_baseline_helper_row "$_1884_rollup")"
_1884_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"policy","workflowName":"PR policy","status":"IN_PROGRESS","conclusion":null}],"headRefOid":"'"$_1649_head"'"}'
run_test "1884_policy_pending_excluded_green" "green $_1649_head" \
  "$(_1649_baseline_helper_row "$_1884_rollup")"
_1884_rollup='{"statusCheckRollup":[{"__typename":"CheckRun","name":"policy","workflowName":"Other","status":"COMPLETED","conclusion":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1884_policy_other_workflow_still_failed" "failed $_1649_head" \
  "$(_1649_baseline_helper_row "$_1884_rollup")"
_1884_rollup='{"statusCheckRollup":[{"__typename":"CheckRun","name":"policy","status":"COMPLETED","conclusion":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1884_policy_missing_workflow_still_failed" "failed $_1649_head" \
  "$(_1649_baseline_helper_row "$_1884_rollup")"
_1884_rollup='{"statusCheckRollup":[{"__typename":"StatusContext","context":"policy","workflowName":"PR policy","state":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1884_policy_status_context_still_failed" "failed $_1649_head" \
  "$(_1649_baseline_helper_row "$_1884_rollup")"
_1884_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"FAILURE"},{"__typename":"CheckRun","name":"policy","workflowName":"PR policy","status":"COMPLETED","conclusion":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1884_planted_real_failure_still_failed" "failed $_1649_head" \
  "$(_1649_baseline_helper_row "$_1884_rollup")"
_1884_rollup='{"statusCheckRollup":[{"name":"ShellCheck","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"policy","workflowName":"PR policy","status":"COMPLETED","conclusion":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1884_planted_real_failure_removed_green" "green $_1649_head" \
  "$(_1649_baseline_helper_row "$_1884_rollup")"
_1884_rollup='{"statusCheckRollup":[{"__typename":"CheckRun","name":"policy","workflowName":"PR policy","status":"COMPLETED","conclusion":"FAILURE"}],"headRefOid":"'"$_1649_head"'"}'
run_test "1884_policy_only_empty" "empty $_1649_head" \
  "$(_1649_baseline_helper_row "$_1884_rollup")"
unset _1884_rollup
unset _1879_guard_fail_rollup _1879_guard_pending_rollup _1879_planted_rollup \
  _1879_lookalike_rollup _1879_guard_only_rollup
export MOCK_GH_EXIT=1
run_test "1649_s10_real_unavailable" "unavailable" \
  "$(expensive_gate_baseline_checks_status 42 "$_1649_head" | awk '{print $1}')"
export MOCK_GH_EXIT=0
unset MOCK_GH_PR_VIEW_ROLLUP
unset -f configured_reviewer_check_names_json
# Restore stubs for remaining gate scenarios.
expensive_gate_unresolved_threads_status() { printf 'ok 0 %s\n' "${MOCK_THREADS_HEAD:-$_1649_head}"; }
expensive_gate_baseline_checks_status() {
  printf '%s %s\n' "${MOCK_CHECKS_STATE:-green}" "${MOCK_CHECKS_HEAD:-$_1649_head}"
}
platforms=(local-ai-reviewer pr-agent codex-github)
platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
platform_peer_evidence=("local-ai-reviewer|clean|" "pr-agent|clean|")

expensive_gate_unresolved_threads_status() { printf 'ok 0 %s\n' "$_1649_other"; }
expensive_gate_baseline_checks_status() { printf 'green %s\n' "$_1649_head"; }
_out="$(_1649_run_gate)"
run_test "1649_s11_threads_head_moved" "evidence_head_moved" "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
expensive_gate_unresolved_threads_status() { printf 'ok 0 %s\n' "$_1649_head"; }
expensive_gate_baseline_checks_status() { printf 'green %s\n' "$_1649_other"; }
_out="$(_1649_run_gate)"
run_test "1649_s11_checks_head_moved" "evidence_head_moved" "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"

# --- Scenario 12: unreadable inputs ---
_out="$(_1649_run_gate 42 codex-github "")"
run_test "1649_s12_empty_head" "evidence_unavailable_head" "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
expensive_gate_unresolved_threads_status() { printf 'unavailable - \n'; }
expensive_gate_baseline_checks_status() { printf 'green %s\n' "$_1649_head"; }
_out="$(_1649_run_gate)"
run_test "1649_s12_threads_fail" "evidence_unavailable_review_threads" \
  "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"
expensive_gate_unresolved_threads_status() { printf 'ok 0 %s\n' "$_1649_head"; }
expensive_gate_baseline_checks_status() { printf 'unavailable \n'; }
_out="$(_1649_run_gate)"
run_test "1649_s12_checks_fail" "evidence_unavailable_checks" \
  "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"

# Restore green stubs
_1649_stub_green_evidence
platforms=(local-ai-reviewer pr-agent codex-github)
platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
platform_peer_evidence=("local-ai-reviewer|clean|" "pr-agent|clean|")

# --- Scenario 13 / 14: deferral cap + head-scoped ---
_1649_ledger_entries() {
  local n="$1" head="${2:-$_1649_head}"
  local i
  local _1649_json_entries="["
  for i in $(seq 1 "$n"); do
    [ "$i" -gt 1 ] && _1649_json_entries+=","
    _1649_json_entries+="{\"result\":\"needs_fixes\",\"reason\":\"expensive_gate_deferred\",\"head_sha\":\"$head\",\"expensive_gate\":{\"platform\":\"codex-github\",\"result\":\"deferred\",\"reason\":\"baseline_checks_pending\",\"head\":\"$head\"}}"
  done
  _1649_json_entries+="]"
  printf '%s\n' "<!-- reviewer-loop-history:v1 -->
\`\`\`json
{\"schema\":\"reviewer_loop_history.v1\",\"history_status\":\"available\",\"entries\":${_1649_json_entries}}
\`\`\`"
}

# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
expensive_gate_max_deferrals=3
# Force a defer reason (stale local) with 3 prior deferrals → cap
platform_reviewed_heads=("local-ai-reviewer:$_1649_other")
EXPENSIVE_GATE_MOCK_LEDGER_BODY="$(_1649_ledger_entries 3)"
_out="$(_1649_run_gate)"
run_test "1649_s13_cap" "deferral_cap" "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"
run_test "1649_s13_escalation" "expensive_gate_deferral_cap" \
  "$(_1649_kv EXPENSIVE_GATE_ESCALATION "$_out")"
run_test "1649_s13_reason_preserved" "local_evidence_stale" \
  "$(_1649_kv EXPENSIVE_GATE_REASON "$_out")"

EXPENSIVE_GATE_MOCK_LEDGER_BODY="$(_1649_ledger_entries 2)"
_out="$(_1649_run_gate)"
run_test "1649_s13_under_cap_defers" "deferred" "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"

# Scenario 14: deferrals on other head do not count
EXPENSIVE_GATE_MOCK_LEDGER_BODY="$(_1649_ledger_entries 3 "$_1649_other")"
_out="$(_1649_run_gate)"
run_test "1649_s14_other_head_ignored" "deferred" "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"
run_test "1649_s14_deferrals_zero" "0" "$(_1649_kv EXPENSIVE_GATE_DEFERRALS "$_out")"

# --- Scenario 18: legacy ledger without expensive_gate still parses ---
_legacy_body='<!-- reviewer-loop-history:v1 -->
```json
{"schema":"reviewer_loop_history.v1","history_status":"available","entries":[{"iteration":1,"result":"clean","reason":"","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","platforms":[]}]}
```'
_legacy_payload="$(reviewer_loop_history_payload_from_existing "$_legacy_body" needs_fixes expensive_gate_deferred "codex-github" 0 0 0 "" 0 0 "")"
run_test "1649_s18_legacy_parses" "available" \
  "$(printf '%s\n' "$_legacy_payload" | jq -r '.history_status')"
run_test "1649_s18_has_entries" "2" \
  "$(printf '%s\n' "$_legacy_payload" | jq -r '.entries | length')"

# --- Scenario 19: unreadable budget ---
EXPENSIVE_GATE_MOCK_LEDGER_BODY="<!-- reviewer-loop-history:v1 -->
\`\`\`json
{not-json
\`\`\`"
platform_reviewed_heads=("local-ai-reviewer:$_1649_other")
_out="$(_1649_run_gate)"
run_test "1649_s19_unreadable" "deferral_cap" "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"
run_test "1649_s19_escalation" "expensive_gate_deferral_budget_unreadable" \
  "$(_1649_kv EXPENSIVE_GATE_ESCALATION "$_out")"
run_test "1649_s19_deferrals_neg1" "-1" "$(_1649_kv EXPENSIVE_GATE_DEFERRALS "$_out")"

# --- Scenario 19b: absent ledger → 0 ---
unset EXPENSIVE_GATE_MOCK_LEDGER_BODY
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
EXPENSIVE_GATE_MOCK_LEDGER_BODY=""
_out="$(_1649_run_gate)"
run_test "1649_s19b_absent_zero" "0" "$(_1649_kv EXPENSIVE_GATE_DEFERRALS "$_out")"
run_test "1649_s19b_defers_normally" "deferred" "$(_1649_kv EXPENSIVE_GATE_RESULT "$_out")"

# Build entry includes expensive_gate object
expensive_gate_last_platform="codex-github"
expensive_gate_last_result="deferred"
expensive_gate_last_reason="local_evidence_stale"
expensive_gate_last_head="$_1649_head"
loop_head_sha="$_1649_head"
pr_number=""
current_run_id="test-run"
platform_reviewed_heads=("local-ai-reviewer:$_1649_head")
_entry="$(reviewer_loop_history_build_entry 1 needs_fixes expensive_gate_deferred "local-ai-reviewer,codex-github" 0 0 0 "" 0 0 "")"
run_test "1649_history_has_gate" "deferred" \
  "$(printf '%s\n' "$_entry" | jq -r '.expensive_gate.result')"
run_test "1649_history_gate_reason" "local_evidence_stale" \
  "$(printf '%s\n' "$_entry" | jq -r '.expensive_gate.reason')"

# Cleanup stubs / state
unset EXPENSIVE_GATE_MOCK_LEDGER_BODY
unset -f expensive_gate_unresolved_threads_status expensive_gate_baseline_checks_status 2>/dev/null || true
# Re-source would be heavy; leave defaults — later suites redefine if needed.
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
expensive_gate_last_platform=""
expensive_gate_last_result=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
expensive_gate_last_reason=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
expensive_gate_last_head=""
platform_peer_evidence=()
platform_reviewed_heads=()
platforms=()
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
phase_after_clean_platforms=()
unset _1649_head _1649_other _out _entry _legacy_body _legacy_payload _warn _val
unset _orig_cfg _orig_hc

echo "=== Area 1649 complete ==="

# ---------------------------------------------------------------------------
# Area 1650: strict_spec ledger object (#1650 scenario 12)
# ---------------------------------------------------------------------------
echo "=== Area 1650: strict_spec ledger object ==="

pr_number=""
current_run_id="1650-ledger"
unresolved_thread_count=0
late_thread_count=0
expensive_gate_last_result=""

# Applied: state + count + checks present; reason absent
strict_spec_recorded=1
strict_spec_state="applied"
strict_spec_count="3"
strict_spec_checks="ac_consistency,gate_matrix"
strict_spec_applied="ac_consistency,gate_matrix"
strict_spec_unknown_count=""
strict_spec_reason=""
_entry="$(reviewer_loop_history_build_entry 1 clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "")"
run_test "1650_ledger_applied_state" "applied" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec.state')"
run_test "1650_ledger_applied_count" "3" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec.count')"
run_test "1650_ledger_applied_has_checks" "true" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec | has("checks")')"
run_test "1650_ledger_applied_has_applied" "true" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec | has("applied")')"
run_test "1650_ledger_applied_no_reason" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec | has("reason")')"

# not_applicable: only state; count/checks/reason absent
strict_spec_state="not_applicable"
strict_spec_count=""
strict_spec_checks=""
strict_spec_applied=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_spec_unknown_count=""
strict_spec_reason=""
_entry="$(reviewer_loop_history_build_entry 1 clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "")"
run_test "1650_ledger_na_state" "not_applicable" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec.state')"
run_test "1650_ledger_na_no_count" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec | has("count")')"
run_test "1650_ledger_na_no_checks" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec | has("checks")')"
run_test "1650_ledger_na_no_reason" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec | has("reason")')"

# No local reviewer: object itself absent
strict_spec_recorded=0
strict_spec_state=""
_entry="$(reviewer_loop_history_build_entry 1 clean "" "bugbot" 0 0 0 "" 0 0 "")"
run_test "1650_ledger_absent_object" "false" \
  "$(printf '%s\n' "$_entry" | jq -r 'has("strict_spec")')"

# unavailable carries reason only
strict_spec_recorded=1
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_spec_state="unavailable"
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_spec_reason="checklist_unreadable"
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_spec_count=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_spec_checks=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_spec_applied=""
_entry="$(reviewer_loop_history_build_entry 1 clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "")"
run_test "1650_ledger_unavail_reason" "checklist_unreadable" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec.reason')"
run_test "1650_ledger_unavail_no_count" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_spec | has("count")')"

unset strict_spec_recorded strict_spec_state strict_spec_count strict_spec_checks strict_spec_applied
unset strict_spec_unknown_count strict_spec_reason _entry current_run_id
unset unresolved_thread_count late_thread_count pr_number

echo "=== Area 1650 complete ==="

# ---------------------------------------------------------------------------
# Area 1655: strict_plan ledger object (#1655 scenario 16)
# ---------------------------------------------------------------------------
echo "=== Area 1655: strict_plan ledger object ==="

pr_number=""
current_run_id="1655-ledger"
unresolved_thread_count=0
late_thread_count=0
expensive_gate_last_result=""

strict_plan_recorded=1
strict_plan_state="applied"
strict_plan_count="2"
strict_plan_checks="phase_ordering,dependency_state"
strict_plan_applied="source_declaration,phase_ordering,dependency_state,reversal_risk"
strict_plan_unknown_count=""
strict_plan_reason=""
_entry="$(reviewer_loop_history_build_entry 1 clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "")"
run_test "1655_ledger_applied_state" "applied" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan.state')"
run_test "1655_ledger_applied_count" "2" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan.count')"
run_test "1655_ledger_applied_checks" "true" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan | has("checks")')"
run_test "1655_ledger_applied_applied" "true" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan | has("applied")')"
run_test "1655_ledger_applied_no_reason" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan | has("reason")')"

strict_plan_state="not_applicable"
strict_plan_count=""
strict_plan_checks=""
strict_plan_applied=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_plan_unknown_count=""
strict_plan_reason="stage_not_plan"
_entry="$(reviewer_loop_history_build_entry 1 clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "")"
run_test "1655_ledger_na_state" "not_applicable" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan.state')"
run_test "1655_ledger_na_reason" "stage_not_plan" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan.reason')"
run_test "1655_ledger_na_no_count" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan | has("count")')"
run_test "1655_ledger_na_no_applied" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan | has("applied")')"

strict_plan_recorded=0
strict_plan_state=""
_entry="$(reviewer_loop_history_build_entry 1 clean "" "bugbot" 0 0 0 "" 0 0 "")"
run_test "1655_ledger_absent_object" "false" \
  "$(printf '%s\n' "$_entry" | jq -r 'has("strict_plan")')"

# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_plan_recorded=1
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_plan_state="unavailable"
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_plan_reason="checklist_unreadable"
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_plan_count=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_plan_checks=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_plan_applied=""
_entry="$(reviewer_loop_history_build_entry 1 clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "")"
run_test "1655_ledger_unavail_reason" "checklist_unreadable" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan.reason')"
run_test "1655_ledger_unavail_no_count" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.strict_plan | has("count")')"

unset strict_plan_recorded strict_plan_state strict_plan_count strict_plan_checks
unset strict_plan_applied strict_plan_unknown_count strict_plan_reason _entry
unset current_run_id unresolved_thread_count late_thread_count pr_number

echo "=== Area 1655 complete ==="

# ---------------------------------------------------------------------------
# Area 1651: missed-finding telemetry
# Scenarios 1–3, 6–16 (ancestry 4/5 live in test-reviewer-loop-commit-ancestry.sh)
# ---------------------------------------------------------------------------
echo "=== Area 1651: missed-finding telemetry ==="

HARNESS_MODE=1 source "$REPO_ROOT/scripts/development-workflow/pr-review-loop.sh"
_2061_install_snapshot_stub

# Fixed 40-hex SHAs — harness git is mocked and rejects real rev-parse.
# Ancestry relationships are stubbed below for evidence-state cases; real
# ancestry coverage lives in test-reviewer-loop-commit-ancestry.sh.
_1651_descendant='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
_1651_ancestor='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
_1651_unrelated='cccccccccccccccccccccccccccccccccccccccc'

# Stub ancestry so evidence-state tests do not depend on real git objects.
_1651_real_ancestry="$(declare -f reviewer_loop_commit_ancestry)"
reviewer_loop_commit_ancestry() {
  local clean="${1:-}" reviewed="${2:-}"
  [ -n "$clean" ] && [ -n "$reviewed" ] || { printf 'undecidable\n'; return 0; }
  if [ "$clean" = "$reviewed" ]; then printf 'same\n'; return 0; fi
  if [ "$clean" = "$_1651_ancestor" ] && [ "$reviewed" = "$_1651_descendant" ]; then
    printf 'ancestor\n'; return 0
  fi
  if [ "$clean" = "$_1651_descendant" ] && [ "$reviewed" = "$_1651_ancestor" ]; then
    printf 'descendant\n'; return 0
  fi
  if [ "$clean" = "$_1651_unrelated" ] || [ "$reviewed" = "$_1651_unrelated" ]; then
    printf 'unrelated\n'; return 0
  fi
  printf 'undecidable\n'
}

_1651_cfg=$'local-ai-reviewer\ncodex-github\nbugbot\n'

# --- Scenario 1 / AC-4a: most recent verdict, not most recent clean ---
_1651_hist="$(jq -nc --arg a "$_1651_ancestor" --arg d "$_1651_descendant" '
  {schema:"reviewer_loop_history.v1", entries:[
    {iteration:2, platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}],
     reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$a,state:"current",reason:""}]},
    {iteration:5, platform_results:[{platform:"local-ai-reviewer",result:"needs_fixes",raw_result:"needs_fixes",raw_reason:""}],
     reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$d,state:"current",reason:""}]}
  ]}')"
_1651_v="$(reviewer_loop_local_latest_verdict "$_1651_hist" "$_1651_cfg")"
run_test "1651_s1_recency_over_clean" "needs_fixes" \
  "$(printf '%s\n' "$_1651_v" | jq -r '.outcome')"
run_test "1651_s1_iteration_5" "5" \
  "$(printf '%s\n' "$_1651_v" | jq -r '.iteration')"

# --- Scenario 1a: current round wins (synthetic composition) ---
platform_result_records=(
  "$(reviewer_loop_platform_result_record_json local-ai-reviewer clean "")"
  "$(reviewer_loop_platform_result_record_json codex-github needs_fixes "")"
)
platform_reviewed_heads=(
  "local-ai-reviewer:${_1651_descendant}"
  "codex-github:${_1651_descendant}"
)
platform_blocking_outputs=(
  $'codex-github\036RESULT=needs_fixes\nBLOCKING_COUNT=2\nBLOCKING_1_PATH=a.ts\nBLOCKING_2_PATH=b.ts\n'
)
loop_head_sha="$_1651_descendant"
# Prior history says needs_fixes; current round local is clean — AC-1 same-round case
_1651_prior="$(jq -nc --arg h "$_1651_ancestor" '
  {schema:"reviewer_loop_history.v1", entries:[
    {iteration:1, platform_results:[{platform:"local-ai-reviewer",result:"needs_fixes",raw_result:"needs_fixes",raw_reason:""}],
     reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$h,state:"current",reason:""}]}
  ]}')"
missed_finding_attribution_reports=""
_1651_recs="$(reviewer_loop_missed_finding_records "$_1651_prior" "$_1651_cfg" 2)"
run_test "1651_s1a_confirmed_miss" "confirmed_miss" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[0].classification')"
run_test "1651_s1a_same_commit_state" "clean_same_commit" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[0].local_evidence_state')"

# --- Scenario 1b: no prior entry — current round still used ---
_1651_recs="$(reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1)"
run_test "1651_s1b_no_prior_confirmed" "confirmed_miss" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[0].classification')"

# --- Scenario 2 / 2b: not_yet_run vs not_configured; whole-line membership ---
_1651_empty='{"schema":"reviewer_loop_history.v1","entries":[]}'
run_test "1651_s2_not_yet_run" "not_yet_run" \
  "$(reviewer_loop_local_latest_verdict "$_1651_empty" "$_1651_cfg" | jq -r '.outcome')"
run_test "1651_s2_not_configured" "not_configured" \
  "$(reviewer_loop_local_latest_verdict "$_1651_empty" $'bugbot\ncodex-github\n' | jq -r '.outcome')"
run_test "1651_s2b_substring_rejected" "not_configured" \
  "$(reviewer_loop_local_latest_verdict "$_1651_empty" $'local-ai-reviewer-v2\n' | jq -r '.outcome')"
run_test "1651_s2b_sole_entry" "not_yet_run" \
  "$(reviewer_loop_local_latest_verdict "$_1651_empty" $'local-ai-reviewer\n' | jq -r '.outcome')"

# --- Scenario 2c: long configured list with early match (here-string, not pipe) ---
_1651_long="$(printf 'local-ai-reviewer\n'; for _i in $(seq 1 499); do printf 'other-%s\n' "$_i"; done)"
run_test "1651_s2c_long_list" "not_yet_run" \
  "$(reviewer_loop_local_latest_verdict "$_1651_empty" "$_1651_long" | jq -r '.outcome')"

# --- Scenario 2d: filtered invocation must not hide prior local verdict ---
_1651_hist="$(jq -nc --arg h "$_1651_descendant" '
  {schema:"reviewer_loop_history.v1", entries:[
    {iteration:1, platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}],
     reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$h,state:"current",reason:""}]}
  ]}')"
run_test "1651_s2d_filtered_invocation_uses_history" "clean" \
  "$(reviewer_loop_local_latest_verdict "$_1651_hist" $'bugbot\ncodex-github\n' | jq -r '.outcome')"

# --- Scenario 2a: skipped/not_configured while list contains reviewer → unavailable ---
_1651_hist="$(jq -nc --arg h "$_1651_descendant" '
  {schema:"reviewer_loop_history.v1", entries:[
    {iteration:1, platform_results:[{platform:"local-ai-reviewer",result:"not_configured",raw_result:"skipped",raw_reason:"not_configured"}],
     reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$h,state:"current",reason:""}]}
  ]}')"
run_test "1651_s2a_list_wins" "unavailable" \
  "$(reviewer_loop_local_latest_verdict "$_1651_hist" "$_1651_cfg" | jq -r '.outcome')"

# --- Scenario 3 / 3a: entries exist but no platform_results → unknown ---
_1651_hist="$(jq -nc '{schema:"reviewer_loop_history.v1", entries:[{iteration:1, platforms:["local-ai-reviewer"], result:"clean"}]}')"
run_test "1651_s3_no_platform_results" "unknown" \
  "$(reviewer_loop_local_latest_verdict "$_1651_hist" "$_1651_cfg" | jq -r '.outcome')"
run_test "1651_s3a_ignore_aggregate_clean" "unknown" \
  "$(reviewer_loop_local_latest_verdict "$_1651_hist" "$_1651_cfg" | jq -r '.outcome')"

# --- Scenario 3b: local platform_results, not aggregate ---
_1651_hist="$(jq -nc --arg h "$_1651_descendant" '
  {schema:"reviewer_loop_history.v1", entries:[
    {iteration:1, result:"needs_fixes",
     platform_results:[
       {platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""},
       {platform:"codex-github",result:"needs_fixes",raw_result:"needs_fixes",raw_reason:""}
     ],
     reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$h,state:"current",reason:""}]}
  ]}')"
run_test "1651_s3b_local_not_aggregate" "clean" \
  "$(reviewer_loop_local_latest_verdict "$_1651_hist" "$_1651_cfg" | jq -r '.outcome')"

# --- Scenario 6: evidence-state mapping (normalized outcomes) ---
_1651_verdict() { jq -nc --arg o "$1" --arg h "$2" '{outcome:$o, head_sha:$h, iteration:1}'; }
run_test "1651_s6_same" "clean_same_commit" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict clean "$_1651_descendant")" "$_1651_descendant")"
run_test "1651_s6_earlier" "clean_earlier_commit" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict clean "$_1651_ancestor")" "$_1651_descendant")"
run_test "1651_s6_later" "clean_later_commit" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict clean "$_1651_descendant")" "$_1651_ancestor")"
run_test "1651_s6_unrelated" "clean_unrelated_commit" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict clean "$_1651_unrelated")" "$_1651_descendant")"
run_test "1651_s6_not_clean" "not_clean" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict needs_fixes "$_1651_descendant")" "$_1651_descendant")"
run_test "1651_s6_skipped" "skipped" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict skipped "")" "$_1651_descendant")"
run_test "1651_s6_unavailable" "unavailable" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict unavailable "")" "$_1651_descendant")"
run_test "1651_s6_not_yet_run" "not_yet_run" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict not_yet_run "")" "$_1651_descendant")"
run_test "1651_s6_not_configured" "not_configured" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict not_configured "")" "$_1651_descendant")"
run_test "1651_s6_unknown_outcome" "unknown" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict weird "")" "$_1651_descendant")"
run_test "1651_s6a_empty_local_head" "unknown" \
  "$(reviewer_loop_local_evidence_state "$(_1651_verdict clean "")" "$_1651_descendant")"

# --- Scenario 6b: normalization table ---
run_test "1651_s6b_clean" "clean" "$(reviewer_loop_normalize_platform_outcome clean "")"
run_test "1651_s6b_needs_fixes" "needs_fixes" "$(reviewer_loop_normalize_platform_outcome needs_fixes "")"
run_test "1651_s6b_skipped_unavail" "unavailable" "$(reviewer_loop_normalize_platform_outcome skipped unavailable)"
run_test "1651_s6b_skipped_not_cfg" "not_configured" "$(reviewer_loop_normalize_platform_outcome skipped not_configured)"
run_test "1651_s6b_skipped_other" "skipped" "$(reviewer_loop_normalize_platform_outcome skipped deliberate)"
run_test "1651_s6b_escalate" "unavailable" "$(reviewer_loop_normalize_platform_outcome escalate timeout)"
run_test "1651_s6b_unknown" "unknown" "$(reviewer_loop_normalize_platform_outcome weird "")"
_1651_rec="$(reviewer_loop_platform_result_record_json codex-github skipped unavailable)"
run_test "1651_s6b_raw_retained" "skipped" "$(printf '%s\n' "$_1651_rec" | jq -r '.raw_result')"
run_test "1651_s6b_raw_reason" "unavailable" "$(printf '%s\n' "$_1651_rec" | jq -r '.raw_reason')"
run_test "1651_s6b_no_head_field" "false" "$(printf '%s\n' "$_1651_rec" | jq -r 'has("reviewed_head") or has("head")')"

# --- Scenario 7: local reviewer findings produce no record ---
platform_result_records=("$(reviewer_loop_platform_result_record_json local-ai-reviewer needs_fixes "")")
platform_reviewed_heads=("local-ai-reviewer:${_1651_descendant}")
platform_blocking_outputs=($'local-ai-reviewer\036RESULT=needs_fixes\nBLOCKING_COUNT=1\nBLOCKING_1_PATH=x.ts\n')
_1651_recs="$(reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1)"
run_test "1651_s7_local_excluded" "0" "$(printf '%s\n' "$_1651_recs" | jq 'length')"

# --- Scenario 8: advisory-only (non needs_fixes) produces no record ---
platform_result_records=("$(reviewer_loop_platform_result_record_json codex-github clean "")")
platform_reviewed_heads=("codex-github:${_1651_descendant}")
platform_blocking_outputs=()
_1651_recs="$(reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1)"
run_test "1651_s8_advisory_excluded" "0" "$(printf '%s\n' "$_1651_recs" | jq 'length')"

# --- Scenario 9: not_clean still produces a denominator record ---
platform_result_records=(
  "$(reviewer_loop_platform_result_record_json local-ai-reviewer needs_fixes "")"
  "$(reviewer_loop_platform_result_record_json codex-github needs_fixes "")"
)
platform_reviewed_heads=(
  "local-ai-reviewer:${_1651_descendant}"
  "codex-github:${_1651_descendant}"
)
platform_blocking_outputs=($'codex-github\036RESULT=needs_fixes\nBLOCKING_COUNT=1\nBLOCKING_1_PATH=a.ts\n')
_1651_recs="$(reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1)"
run_test "1651_s9_denominator_not_clean" "not_a_miss" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[0].classification')"
run_test "1651_s9_state_not_clean" "not_clean" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[0].local_evidence_state')"

# --- Scenario 10: two rounds accumulate (builder called twice independently) ---
platform_result_records=(
  "$(reviewer_loop_platform_result_record_json local-ai-reviewer clean "")"
  "$(reviewer_loop_platform_result_record_json codex-github needs_fixes "")"
)
platform_reviewed_heads=("local-ai-reviewer:${_1651_descendant}" "codex-github:${_1651_descendant}")
platform_blocking_outputs=($'codex-github\036RESULT=needs_fixes\nBLOCKING_COUNT=1\nBLOCKING_1_PATH=a.ts\n')
_1651_r1="$(reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1)"
_1651_r2="$(reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 2)"
run_test "1651_s10_two_records" "2" \
  "$(jq -nc --argjson a "$_1651_r1" --argjson b "$_1651_r2" '$a + $b | length')"

# --- Scenario 13a / 13a-i: path dedupe + full path list in record ---
platform_result_records=(
  "$(reviewer_loop_platform_result_record_json local-ai-reviewer clean "")"
  "$(reviewer_loop_platform_result_record_json codex-github needs_fixes "")"
)
platform_reviewed_heads=("local-ai-reviewer:${_1651_descendant}" "codex-github:${_1651_descendant}")
_1651_out=$'codex-github\036RESULT=needs_fixes\nBLOCKING_COUNT=8\n'
for _i in 1 2 3 4 5 6 7 8; do
  case "$_i" in
    1|2|3) _p=a.ts ;;
    4|5) _p=b.ts ;;
    *) _p=c.ts ;;
  esac
  _1651_out="${_1651_out}BLOCKING_${_i}_PATH=${_p}"$'\n'
done
platform_blocking_outputs=("$_1651_out")
_1651_recs="$(reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1)"
run_test "1651_s13a_path_total_deduped" "3" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[0].path_total')"
run_test "1651_s13a_distinct_paths" "3" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[0].paths | unique | length')"

# twelve-file record for 13a-i
_1651_paths="$(jq -nc '[range(1;13) | "file-\(.).ts"]')"
_1651_rec="$(jq -nc --arg h "$_1651_descendant" --argjson paths "$_1651_paths" '
  {reviewer:"codex-github", reviewed_head:$h, blocking_count:12, paths:$paths, path_total:12,
   local_evidence_state:"clean_same_commit", classification:"confirmed_miss"}')"
run_test "1651_s13ai_record_holds_all" "12" \
  "$(printf '%s\n' "$_1651_rec" | jq -r '.paths | length')"
_1651_line="$(reviewer_loop_missed_finding_summary_line "$_1651_rec")"
run_test "1651_s13_line_le_200" "1" "$([ "${#_1651_line}" -le 200 ] && echo 1 || echo 0)"
run_contains "1651_s13c_iii_enum" "[confirmed_miss]" "$_1651_line"
run_contains "1651_s13c_iii_label" "Clean, same commit" "$_1651_line"
run_contains "1651_s13c_remainder" "+9 more" "$_1651_line"

# zero-path long paths (budget derived)
_1651_longpath="$(printf 'p%.0s' {1..90})"
_1651_rec="$(jq -nc --arg h "$_1651_descendant" --arg p "$_1651_longpath" '
  {reviewer:"codex-github", reviewed_head:$h, blocking_count:7, paths:[$p,$p,$p], path_total:12,
   local_evidence_state:"clean_same_commit", classification:"confirmed_miss"}')"
_1651_line="$(reviewer_loop_missed_finding_summary_line "$_1651_rec")"
run_test "1651_s13_zero_path_le_200" "1" "$([ "${#_1651_line}" -le 200 ] && echo 1 || echo 0)"
run_contains "1651_s13_zero_path_remainder" "+12 more" "$_1651_line"

# --- Scenario 13c-ii: worst realistic line ---
_1651_rec="$(jq -nc --arg h "$_1651_descendant" '
  {reviewer:"claude-code-action", reviewed_head:$h, blocking_count:9999999, path_total:9999999,
   paths:["short.ts","mid.ts","ok.ts"], local_evidence_state:"clean_earlier_commit",
   classification:"possible_miss"}')"
_1651_line="$(reviewer_loop_missed_finding_summary_line "$_1651_rec")"
run_test "1651_s13cii_le_200" "1" "$([ "${#_1651_line}" -le 200 ] && echo 1 || echo 0)"
run_contains "1651_s13cii_exact_counts" "9999999 blocking, 9999999 files" "$_1651_line"
run_contains "1651_s13cii_possible" "[possible_miss]" "$_1651_line"

# --- Scenario 13d: no REVIEWED_HEAD → no record even with loop_head_sha ---
platform_result_records=(
  "$(reviewer_loop_platform_result_record_json local-ai-reviewer clean "")"
  "$(reviewer_loop_platform_result_record_json codex-github needs_fixes "")"
)
platform_reviewed_heads=("local-ai-reviewer:${_1651_descendant}" "codex-github:")
platform_blocking_outputs=($'codex-github\036RESULT=needs_fixes\nBLOCKING_COUNT=1\nBLOCKING_1_PATH=a.ts\n')
loop_head_sha="$_1651_descendant"
missed_finding_attribution_reports=""
missed_findings_json='[]'
reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1 >/dev/null
_1651_recs="$missed_findings_json"
run_test "1651_s13d_no_record" "0" "$(printf '%s\n' "$_1651_recs" | jq 'length')"
run_contains "1651_s13d_attribution_report" "could not be established" "$missed_finding_attribution_reports"

# --- Scenario 13e: single commit_id emits head; two distinct commits do not ---
_1651_head_out="$(printf '%s\n' "{\"commit_id\":\"$_1651_descendant\"}" \
  | reviewer_loop_print_reviewed_head_from_json_lines | grep '^REVIEWED_HEAD=' | cut -d= -f2- || true)"
run_test "1651_s13e_single_commit" "$_1651_descendant" "$_1651_head_out"
_1651_head_count="$(printf '%s\n' \
  "{\"commit_id\":\"$_1651_descendant\"}" \
  "{\"commit_id\":\"$_1651_ancestor\"}" \
  | reviewer_loop_print_reviewed_head_from_json_lines | grep -c '^REVIEWED_HEAD=' || true)"
run_test "1651_s13e_two_commits_no_head" "0" "$_1651_head_count"

# --- Scenario 13f: issue-comment-only / no-head adapters produce no record ---
for _1651_plat in claude-code-action pr-agent; do
  platform_result_records=(
    "$(reviewer_loop_platform_result_record_json local-ai-reviewer clean "")"
    "$(reviewer_loop_platform_result_record_json "$_1651_plat" needs_fixes "")"
  )
  platform_reviewed_heads=("local-ai-reviewer:${_1651_descendant}" "${_1651_plat}:")
  platform_blocking_outputs=("${_1651_plat}"$'\036'"RESULT=needs_fixes"$'\n'"BLOCKING_COUNT=1"$'\n'"BLOCKING_1_PATH=a.ts"$'\n')
  loop_head_sha="$_1651_descendant"
  missed_finding_attribution_reports=""
  missed_findings_json='[]'
  reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1 >/dev/null
  run_test "1651_s13f_${_1651_plat}_no_record" "0" \
    "$(printf '%s\n' "$missed_findings_json" | jq 'length')"
  run_contains "1651_s13f_${_1651_plat}_report" "could not be established" "$missed_finding_attribution_reports"
done
unset _1651_plat _1651_head_out _1651_head_count

# --- Scenario 14: history entry fields ---
pr_number=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
current_run_id="1651-ledger"
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
unresolved_thread_count=0
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
late_thread_count=0
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
expensive_gate_last_result=""
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
strict_spec_recorded=0
platform_reviewed_heads=("local-ai-reviewer:${_1651_descendant}")
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
platform_results_json="$(jq -nc '[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}]')"
missed_findings_json='[]'
loop_head_sha="$_1651_descendant"
_entry="$(reviewer_loop_history_build_entry 1 clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "")"
for _field in iteration recorded_at head_sha classification_head reviewed_heads run_id result reason platforms \
  blocking_count suggestion_count unresolved_thread_count late_threads_found phase_after_clean \
  small_findings_only small_findings_stop small_findings_rounds small_findings_required_rounds \
  small_findings_paths platform_results missed_findings; do
  run_test "1651_s14_has_${_field}" "true" \
    "$(printf '%s\n' "$_entry" | jq -r --arg f "$_field" 'has($f)')"
done
run_test "1651_s14a_no_head_in_platform_results" "false" \
  "$(printf '%s\n' "$_entry" | jq -r '.platform_results[0] | has("reviewed_head") or has("head")')"

# --- Scenario 15: twenty records ≤ 4000 chars / 20 lines ---
_1651_lines=""
_1651_total=0
for _i in $(seq 1 20); do
  _1651_rec="$(jq -nc --arg h "$_1651_descendant" --arg r "codex-github" '
    {reviewer:$r, reviewed_head:$h, blocking_count:99, path_total:12,
     paths:["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.ts",
            "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.ts",
            "cccccccccccccccccccccccccccccccccccccccccccccccccc.ts"],
     local_evidence_state:"clean_same_commit", classification:"confirmed_miss"}')"
  _1651_line="$(reviewer_loop_missed_finding_summary_line "$_1651_rec")"
  _1651_lines="${_1651_lines}${_1651_line}"$'\n'
  _1651_total=$((_1651_total + ${#_1651_line}))
done
run_test "1651_s15_line_count" "20" "$(printf '%s' "$_1651_lines" | grep -c .)"
run_test "1651_s15_char_budget" "1" "$([ "$_1651_total" -le 4000 ] && echo 1 || echo 0)"

# --- Scenario 16 / 16a: classification enum ---
run_test "1651_s16a_confirmed" "confirmed_miss" "$(reviewer_loop_missed_finding_classification clean_same_commit)"
run_test "1651_s16a_possible" "possible_miss" "$(reviewer_loop_missed_finding_classification clean_earlier_commit)"
for _st in clean_later_commit clean_unrelated_commit not_clean skipped unavailable not_yet_run not_configured unknown; do
  run_test "1651_s16a_${_st}" "not_a_miss" "$(reviewer_loop_missed_finding_classification "$_st")"
done

# --- Scenario 16b: two platforms, different heads ---
platform_result_records=(
  "$(reviewer_loop_platform_result_record_json local-ai-reviewer clean "")"
  "$(reviewer_loop_platform_result_record_json codex-github needs_fixes "")"
  "$(reviewer_loop_platform_result_record_json bugbot needs_fixes "")"
)
platform_reviewed_heads=(
  "local-ai-reviewer:${_1651_descendant}"
  "codex-github:${_1651_descendant}"
  "bugbot:${_1651_ancestor}"
)
platform_blocking_outputs=(
  $'codex-github\036RESULT=needs_fixes\nBLOCKING_COUNT=1\nBLOCKING_1_PATH=a.ts\n'
  $'bugbot\036RESULT=needs_fixes\nBLOCKING_COUNT=1\nBLOCKING_1_PATH=b.ts\n'
)
_1651_recs="$(reviewer_loop_missed_finding_records '{"schema":"reviewer_loop_history.v1","entries":[]}' "$_1651_cfg" 1)"
run_test "1651_s16b_two_records" "2" "$(printf '%s\n' "$_1651_recs" | jq 'length')"
run_test "1651_s16b_codex_head" "$_1651_descendant" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[] | select(.reviewer=="codex-github") | .reviewed_head')"
run_test "1651_s16b_bugbot_head" "$_1651_ancestor" \
  "$(printf '%s\n' "$_1651_recs" | jq -r '.[] | select(.reviewer=="bugbot") | .reviewed_head')"

# --- Scenario 11: unappendable history preserves prior block ---
_1651_prior_body="$(printf '%s\n' "<!-- reviewer-loop-history:v1 -->" '```json' '{"schema":"reviewer_loop_history.v1","history_status":"available","entries":[{"iteration":1,"result":"clean"}]}' '```')"
# wrap as details for extract
_1651_prior_full="$(printf '<details>\n<summary>Reviewer-loop history</summary>\n\n%s\n</details>\n' "$_1651_prior_body")"
# Force malformed so append_safe=0 but marker present
_1651_malformed="$(printf '%s\n' "### Automated Reviewer Loop Summary" "" "<details>" "<summary>x</summary>" "<!-- reviewer-loop-history:v1 -->" '```json' '{not-json' '```' "</details>")"
reviewer_loop_history_last_append_safe=1
# Invoke in the current shell so append_safe globals survive, then capture stdout.
_1651_out_file="$(mktemp)"
reviewer_loop_history_append_to_summary "### Automated Reviewer Loop Summary"$'\n'"body" "$_1651_malformed" clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "" >"$_1651_out_file"
_1651_out="$(cat "$_1651_out_file")"
rm -f "$_1651_out_file"
run_test "1651_s11_append_safe_0" "0" "${reviewer_loop_history_last_append_safe}"
run_contains "1651_s11_preserves_malformed" '{not-json' "$_1651_out"
# Ensure stub with entries:[] is NOT written over it
if grep -Fq '"entries": []' <<< "$_1651_out"; then
  run_contains "1651_s11_malformed_still_present" '{not-json' "$_1651_out"
else
  run_test "1651_s11_no_empty_stub" "1" "1"
fi

# missing_history_json reason vocabulary
_1651_missing_marker="$(printf '%s\n' "### Automated Reviewer Loop Summary" "<!-- reviewer-loop-history:v1 -->" "no json block")"
reviewer_loop_history_payload_from_existing "$_1651_missing_marker" clean "" "x" 0 0 >/dev/null
# shellcheck disable=SC2154  # assigned by the sourced pr-review-loop.sh function called above
run_test "1651_s11a_missing_json_reason" "missing_history_json" \
  "${reviewer_loop_history_last_unavailable_reason}"

unset platform_result_records platform_reviewed_heads platform_blocking_outputs
unset platform_results_json missed_findings_json loop_head_sha
unset missed_finding_attribution_reports
unset _1651_ancestor _1651_descendant _1651_unrelated _1651_cfg
unset _1651_hist _1651_v _1651_recs _1651_rec _1651_line _1651_prior _1651_empty
unset _1651_long _1651_out _1651_paths _1651_r1 _1651_r2
unset _1651_lines _1651_total _1651_prior_body _1651_prior_full _1651_malformed
unset _1651_missing_marker _entry _field _st _i _p
unset -f _1651_verdict 2>/dev/null || true
eval "$_1651_real_ancestry"
unset _1651_real_ancestry
unset pr_number current_run_id unresolved_thread_count late_thread_count
unset expensive_gate_last_result strict_spec_recorded

echo "=== Area 1651 complete ==="

# ---------------------------------------------------------------------------
# Area 1653 — emit_prefixed_platform_output forwards REVIEW_* keys
# ---------------------------------------------------------------------------
echo "=== Area 1653: stage evidence forwarding ==="

_1653_platform_out="$(emit_prefixed_platform_output 1 "$(cat <<'KV'
RESULT=clean
REVIEW_STAGE=implementation
REVIEW_STAGE_SOURCE=branch+files
REVIEW_CHECKLISTS=Code Review Checklist,Workflow Policy Review Checklist
KV
)")"
run_test "1653_s13_review_stage" "PLATFORM_1_REVIEW_STAGE=implementation" \
  "$(printf '%s\n' "$_1653_platform_out" | grep '^PLATFORM_1_REVIEW_STAGE=' | head -n 1)"
run_test "1653_s13_review_source" "PLATFORM_1_REVIEW_STAGE_SOURCE=branch+files" \
  "$(printf '%s\n' "$_1653_platform_out" | grep '^PLATFORM_1_REVIEW_STAGE_SOURCE=' | head -n 1)"
run_test "1653_s13_review_lists" "PLATFORM_1_REVIEW_CHECKLISTS=Code Review Checklist,Workflow Policy Review Checklist" \
  "$(printf '%s\n' "$_1653_platform_out" | grep '^PLATFORM_1_REVIEW_CHECKLISTS=' | head -n 1)"
run_test "1653_s13_no_fabricated_key" "0" \
  "$(printf '%s\n' "$_1653_platform_out" | grep -c '^PLATFORM_1_Workflow Policy Review Checklist=' || true)"

echo "=== Area 1653 complete ==="

# ---------------------------------------------------------------------------
# Area 1656 — second local pass before ready-phase gate
# ---------------------------------------------------------------------------
echo "=== Area 1656: second local pass ==="

compare_mode=0
compare_verdicts=()

_1656_head="cccccccccccccccccccccccccccccccccccccccc"
_1656_ancestor="dddddddddddddddddddddddddddddddddddddddd"
_1656_unrelated="eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
_1656_cfg=$'local-ai-reviewer\ncodex-github'

_1656_hist_clean_same() {
  jq -nc --arg head "$_1656_head" '{
    schema: "reviewer_loop_history.v1",
    entries: [{
      iteration: 1,
      platform_results: [{platform: "local-ai-reviewer", evidence_snapshot_sha256: "synthetic-current", result: "clean", raw_result: "clean", raw_reason: ""}],
      reviewed_heads: [{platform: "local-ai-reviewer", reviewed_head: $head, classification: "current"}]
    }]
  }'
}

_1656_hist_clean_ancestor() {
  jq -nc --arg head "$_1656_ancestor" --arg loop "$_1656_head" '{
    schema: "reviewer_loop_history.v1",
    entries: [{
      iteration: 1,
      platform_results: [{platform: "local-ai-reviewer", evidence_snapshot_sha256: "synthetic-current", result: "clean", raw_result: "clean", raw_reason: ""}],
      reviewed_heads: [{platform: "local-ai-reviewer", reviewed_head: $head, classification: "current"}]
    }]
  }'
}

_1656_hist_needs_fixes() {
  jq -nc --arg head "$_1656_head" '{
    schema: "reviewer_loop_history.v1",
    entries: [{
      iteration: 1,
      platform_results: [{platform: "local-ai-reviewer", result: "needs_fixes", raw_result: "needs_fixes", raw_reason: ""}],
      reviewed_heads: [{platform: "local-ai-reviewer", reviewed_head: $head, classification: "current"}]
    }]
  }'
}

_1656_hist_no_local() {
  jq -nc '{
    schema: "reviewer_loop_history.v1",
    entries: [{
      iteration: 1,
      platform_results: [{platform: "codex-github", result: "clean", raw_result: "clean", raw_reason: ""}],
      reviewed_heads: [{platform: "codex-github", reviewed_head: "ffffffffffffffffffffffffffffffffffffffff", classification: "current"}]
    }]
  }'
}

run_test "1656_s1_not_required" "not_required" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_clean_same)" "$_1656_head" "$_1656_cfg")"
run_test "1656_s2_head_changed_ancestor" "head_changed" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_clean_ancestor)" "$_1656_head" "$_1656_cfg")"
run_test "1656_s3_head_changed_unrelated" "head_changed" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_clean_same | jq --arg u "$_1656_unrelated" '.entries[0].reviewed_heads[0].reviewed_head = $u')" "$_1656_head" "$_1656_cfg")"
run_test "1656_s4_prior_findings" "prior_findings" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_needs_fixes)" "$_1656_head" "$_1656_cfg")"
run_test "1656_s5_no_evidence" "no_evidence" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_no_local)" "$_1656_head" "$_1656_cfg")"
run_test "1656_s6_no_local_reviewer" "no_local_reviewer" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_no_local)" "$_1656_head" "codex-github")"
run_test "1656_s6b_no_local_reviewer_ignores_history" "no_local_reviewer" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_clean_same)" "$_1656_head" "codex-github")"

_1656_stale_head="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
_1656_fresh_head="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
platform_reviewed_heads=("local-ai-reviewer:${_1656_stale_head}" "codex-github:${_1656_head}")
platform_result_records=("$(reviewer_loop_platform_result_record_json local-ai-reviewer needs_fixes blocking)" \
  "$(reviewer_loop_platform_result_record_json codex-github clean "")")
compare_verdicts=("local-ai-reviewer" "unavailable" "codex-github" "clean")
reviewer_loop_replace_current_round_platform_record "local-ai-reviewer"
run_test "1656_s6c_replace_heads" "codex-github:${_1656_head}" \
  "$(printf '%s\n' "${platform_reviewed_heads[@]}")"
run_test "1656_s6c_replace_records" "1" \
  "$(printf '%s\n' "${platform_result_records[@]}" | jq -s 'map(.platform) | length')"
run_test "1656_s6c_replace_compare_verdicts" "codex-github clean" \
  "$(printf '%s %s\n' "${compare_verdicts[@]}")"
total_comment_count=0
total_blocking_count=0
total_suggestion_count=0
compare_mode=0
compare_verdicts=()
declare -a platform_peer_evidence=() aggregate_blocking_paths=() aggregate_blocking_findings=()
_sl_clean_out=$'RESULT=clean\nREVIEWED_HEAD='"${_1656_fresh_head}"$'\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n'
reviewer_loop_process_platform_output "local-ai-reviewer" 99 "$_sl_clean_out" 0 0
run_test "1656_s6c_latest_local_head" "${_1656_fresh_head}" \
  "$(printf '%s\n' "${platform_reviewed_heads[@]}" | awk -F: '/^local-ai-reviewer:/{h=$2} END{print h}')"
loop_head_sha="${_1656_fresh_head}"
platform_reviewed_heads=("local-ai-reviewer:${_1656_stale_head}" "local-ai-reviewer:${_1656_fresh_head}")
run_test "1656_s6d_expensive_gate_latest_head" "1" \
  "$(expensive_gate_local_ai_head_current "$_1656_fresh_head")"
platform_peer_evidence=("local-ai-reviewer|skipped|unavailable" "local-ai-reviewer|clean|")
run_test "1656_s6e_peer_evidence_latest" "clean|" \
  "$(expensive_gate_lookup_peer_evidence local-ai-reviewer)"
platform_peer_evidence=("local-ai-reviewer|skipped|unavailable")
reviewer_loop_replace_current_round_platform_record "local-ai-reviewer"
platform_peer_evidence+=("local-ai-reviewer|clean|")
run_test "1656_s6e_peer_replace_latest" "clean|" \
  "$(expensive_gate_lookup_peer_evidence local-ai-reviewer)"
platform_peer_evidence=("local-ai-reviewer|skipped|unavailable")
platform_blocking_outputs=("local-ai-reviewer"$'\036'$'RESULT=skipped\nREASON=unavailable\nCOMMENT_COUNT=1\nBLOCKING_COUNT=1\nSUGGESTION_COUNT=1\nBLOCKING_1_PATH=stale.md\nBLOCKING_1_BODY=stale\n')
total_comment_count=1
total_blocking_count=1
total_suggestion_count=1
reviewer_failed_required=1
aggregate_blocking_paths=("stale.md")
aggregate_blocking_findings=('{"path":"stale.md","body":"stale"}')
_sl_clean_out=$'RESULT=clean\nREVIEWED_HEAD='"${_1656_fresh_head}"$'\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n'
reviewer_loop_process_platform_output "local-ai-reviewer" 100 "$_sl_clean_out" 0 0 >/dev/null
run_test "1656_s6f_replacement_clears_reviewer_failed_required" "0" "$reviewer_failed_required"
run_test "1656_s6f_replacement_recomputes_comment_count" "0" "$total_comment_count"
run_test "1656_s6f_replacement_recomputes_blocking_count" "0" "$total_blocking_count"
run_test "1656_s6f_replacement_recomputes_suggestion_count" "0" "$total_suggestion_count"
run_test "1656_s6f_replacement_clears_blocking_paths" "0" "${#aggregate_blocking_paths[@]}"
run_test "1656_s6f_replacement_keeps_clean_peer" "clean|" \
  "$(expensive_gate_lookup_peer_evidence local-ai-reviewer)"
unset _1656_stale_head _1656_fresh_head platform_reviewed_heads platform_result_records _sl_clean_out loop_head_sha total_comment_count total_blocking_count total_suggestion_count platform_peer_evidence aggregate_blocking_paths aggregate_blocking_findings compare_mode compare_verdicts platform_blocking_outputs reviewer_failed_required

run_test "1656_s7_gate_needs_fixes" "needs_fixes" \
  "$(reviewer_loop_second_local_pass_gate_result needs_fixes blocking | cut -f1)"
run_test "1656_s7_gate_needs_fixes_reason" "blocking" \
  "$(reviewer_loop_second_local_pass_gate_result needs_fixes blocking | cut -f2)"
run_test "1656_s7_gate_skipped" "escalate" \
  "$(reviewer_loop_second_local_pass_gate_result skipped unavailable | cut -f1)"
run_test "1656_s7_gate_skipped_reason" "local_pass_unavailable" \
  "$(reviewer_loop_second_local_pass_gate_result skipped unavailable | cut -f2)"

repo_review_platforms=(local-ai-reviewer codex-github)
platforms=(codex-github)
run_test "1656_s2b_repo_configured" "no_evidence" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_no_local)" "$_1656_head" "$(reviewer_loop_repo_configured_platforms)")"

# Scenario 5a / P8: shared processor key=value output is stable and omits second-pass keys
_1656_s5a_clean_out=$'RESULT=clean\nREVIEWED_HEAD='"$_1656_head"$'\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\nREASON=\n'
_1656_s5a_reset_processing_globals() {
  total_comment_count=0
  total_blocking_count=0
  total_suggestion_count=0
  reviewer_failed_required=0
  compare_mode=0
  compare_verdicts=()
  platform_peer_evidence=()
  platform_result_records=()
  platform_reviewed_heads=()
  platform_result_tokens=()
  platform_blocking_outputs=()
  aggregate_blocking_paths=()
  aggregate_blocking_findings=()
  platform_policy_status_notes=()
  aggregate_result="clean"
  aggregate_reason=""
  aggregate_output=""
  aggregate_status=0
  loop_head_sha="$_1656_head"
}
_1656_s5a_capture_output() {
  _1656_s5a_reset_processing_globals
  {
    reviewer_loop_process_platform_output "local-ai-reviewer" 1 "$_1656_s5a_clean_out" 0 1
  } 2>/dev/null
}
_1656_s5a_first="$(_1656_s5a_capture_output)"
_1656_s5a_second="$(_1656_s5a_capture_output)"
run_test "1656_s5a_extraction_byte_identical" "$_1656_s5a_first" "$_1656_s5a_second"
run_test "1656_s5a_no_second_pass_keys" "0" \
  "$(printf '%s' "$_1656_s5a_first" | grep -Ec '^(LOCAL_SECOND_PASS|LOCAL_SECOND_PASS_REASON)=' || true)"
run_test "1656_s5a_platform_result" "clean" \
  "$(printf '%s' "$_1656_s5a_first" | awk -F= '/^PLATFORM_1_RESULT=/{print $2; exit}')"
unset _1656_s5a_clean_out _1656_s5a_first _1656_s5a_second
unset -f _1656_s5a_reset_processing_globals _1656_s5a_capture_output 2>/dev/null || true

# Planted-violation proofs (REVIEW.md): wrong helpers live only in this harness.
_1656_pv_plant_p2_pass_required() {
  local payload="${1:-}" head="${2:-}" configured="${3:-}"
  local verdict outcome verdict_head
  if ! grep -Fxq -- 'local-ai-reviewer' <<<"$configured"; then
    printf 'no_local_reviewer\n'; return 0
  fi
  verdict="$(reviewer_loop_local_latest_verdict "$payload" "$configured")"
  outcome="$(printf '%s' "$verdict" | jq -r '.outcome // "unknown"')"
  verdict_head="$(printf '%s' "$verdict" | jq -r '.head_sha // ""')"
  case "$outcome" in
    not_configured) printf 'no_local_reviewer\n'; return 0 ;;
    not_yet_run|unknown) printf 'not_required\n'; return 0 ;;
    clean) ;;
    *) printf 'prior_findings\n'; return 0 ;;
  esac
  if [ -n "$head" ] && [ "$verdict_head" = "$head" ]; then
    printf 'not_required\n'
  else
    printf 'head_changed\n'
  fi
}
_1656_pv_plant_p10_pass_required() {
  local payload="${1:-}" head="${2:-}" configured="${3:-}"
  local verdict outcome verdict_head
  if ! grep -Fxq -- 'local-ai-reviewer' <<<"$configured"; then
    printf 'no_evidence\n'; return 0
  fi
  verdict="$(reviewer_loop_local_latest_verdict "$payload" "$configured")"
  outcome="$(printf '%s' "$verdict" | jq -r '.outcome // "unknown"')"
  verdict_head="$(printf '%s' "$verdict" | jq -r '.head_sha // ""')"
  case "$outcome" in
    not_configured|not_yet_run|unknown) printf 'no_evidence\n'; return 0 ;;
    clean) ;;
    *) printf 'prior_findings\n'; return 0 ;;
  esac
  if [ -n "$head" ] && [ "$verdict_head" = "$head" ]; then
    printf 'not_required\n'
  else
    printf 'head_changed\n'
  fi
}
run_test "1656_pv_P2_plant" "not_required" \
  "$(_1656_pv_plant_p2_pass_required "$(_1656_hist_no_local)" "$_1656_head" "$_1656_cfg")"
run_test "1656_pv_P2_correct" "no_evidence" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_no_local)" "$_1656_head" "$_1656_cfg")"
run_test "1656_pv_P2_plant_differs" "different" \
  "$( [ "$(_1656_pv_plant_p2_pass_required "$(_1656_hist_no_local)" "$_1656_head" "$_1656_cfg")" \
      != "$(reviewer_loop_local_pass_required "$(_1656_hist_no_local)" "$_1656_head" "$_1656_cfg")" ] \
     && echo different || echo same)"
run_test "1656_pv_P10_plant" "no_evidence" \
  "$(_1656_pv_plant_p10_pass_required "$(_1656_hist_no_local)" "$_1656_head" "codex-github")"
run_test "1656_pv_P10_correct" "no_local_reviewer" \
  "$(reviewer_loop_local_pass_required "$(_1656_hist_no_local)" "$_1656_head" "codex-github")"
run_test "1656_pv_P10_plant_differs" "different" \
  "$( [ "$(_1656_pv_plant_p10_pass_required "$(_1656_hist_no_local)" "$_1656_head" "codex-github")" \
      != "$(reviewer_loop_local_pass_required "$(_1656_hist_no_local)" "$_1656_head" "codex-github")" ] \
     && echo different || echo same)"
unset -f _1656_pv_plant_p2_pass_required _1656_pv_plant_p10_pass_required 2>/dev/null || true

# Guard validates pass-output REVIEWED_HEAD, not the first platform_reviewed_heads entry
_1656_fresh_head="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
run_test "1656_s5b_output_head_current" "current" \
  "$(reviewer_loop_head_evidence_classify "$_1656_fresh_head" "$_1656_fresh_head" | cut -d'|' -f1)"
run_test "1656_s5b_stale_head_not_current" "not-current" \
  "$(reviewer_loop_head_evidence_classify "dddddddddddddddddddddddddddddddddddddddd" "$_1656_fresh_head" | cut -d'|' -f1)"
unset _1656_fresh_head

# LOCAL_AI_* keys follow repository config, not invocation-filtered platforms[]
platforms=(codex-github)
repo_review_platforms=(local-ai-reviewer codex-github)
platform_reviewed_heads=("local-ai-reviewer:$_1656_head")
loop_head_sha="$_1656_head"
_1656_local_ai_keys="$(reviewer_loop_emit_local_ai_head_evidence_keys 2>/dev/null)"
run_test "1656_s2c_local_ai_configured" "1" "$(printf '%s\n' "$_1656_local_ai_keys" | awk -F= '/^LOCAL_AI_CONFIGURED=/{print $2; exit}')"
run_test "1656_s2c_local_ai_head_current" "1" "$(printf '%s\n' "$_1656_local_ai_keys" | awk -F= '/^LOCAL_AI_HEAD_CURRENT=/{print $2; exit}')"
unset platforms repo_review_platforms platform_reviewed_heads loop_head_sha _1656_local_ai_keys

# --- Guard integration (extracted function) ---
_1656_guard_head="ffffffffffffffffffffffffffffffffffffffff"
_1656_guard_hist_clean="$(jq -nc --arg head "$_1656_guard_head" '{
  schema: "reviewer_loop_history.v1",
  entries: [{
    iteration: 1,
    platform_results: [{platform: "local-ai-reviewer", evidence_snapshot_sha256: "synthetic-current", result: "clean", raw_result: "clean", raw_reason: ""}],
    reviewed_heads: [{platform: "local-ai-reviewer", reviewed_head: $head, classification: "current"}]
  }]
}')"
_1656_guard_hist_failed="$(jq -nc --arg head "$_1656_guard_head" '{
  schema: "reviewer_loop_history.v1",
  entries: [{iteration: 1, local_second_pass_failed_head: $head, result: "escalate"}]
}')"

reviewer_loop_prior_history_payload_from_pr() {
  if [ -n "${_1656_guard_hist_payload:-}" ]; then
    printf '%s\n' "$_1656_guard_hist_payload"
  else
    printf '%s\n' '{"schema":"reviewer_loop_history.v1","entries":[]}'
  fi
}

_1656_run_platform_review_calls=0
run_platform_review() {
  _1656_run_platform_review_calls=$((_1656_run_platform_review_calls + 1))
  case "${_1656_stub_pass_result:-clean}" in
    clean) printf 'RESULT=clean\nREVIEWED_HEAD=%s\n' "${loop_head_sha:-}" ;;
    clean_no_head) printf 'RESULT=clean\n' ;;
    skipped) printf 'RESULT=skipped\nREASON=unavailable\n' ;;
    needs_fixes) printf 'RESULT=needs_fixes\nREASON=blocking\nBLOCKING_COUNT=1\n' ;;
    needs_fixes_evidence) printf 'RESULT=needs_fixes\nREASON=blocking\nBLOCKING_COUNT=1\nREVIEWED_HEAD=%s\nEVIDENCE_SNAPSHOT_SHA256=synthetic-current\n' "${loop_head_sha:-}" ;;
    needs_rerun) printf 'RESULT=needs_rerun\nREASON=stale_verdict\n' ;;
    escalate_pass) printf 'RESULT=escalate\nREASON=timeout\n' ;;
    waiting_pass) printf 'RESULT=waiting_on_reviewer\nREASON=reviewer-no-verdict-yet\nNO_VERDICT_YET=1\nWAIT_EXPIRED_DETAIL=stopped_at_budget\nPENDING_REVIEWER=local-ai-reviewer\nPENDING_REVIEW_HEAD_SHA=%s\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n' "${loop_head_sha:-}"; return 4 ;;
    unparseable) printf 'not-key=value-garbage\n' ;;
    *) printf 'RESULT=escalate\nREASON=unknown\n' ;;
  esac
  return 0
}

gh() {
  if [ "${1:-}" = "pr" ] && [ "${2:-}" = "view" ]; then
    local _gh_head=""
    if [ "${_1656_stub_pr_head:-}" = "UNAVAILABLE" ]; then
      return 1
    fi
    if [ -n "${_1656_stub_pr_head:-}" ]; then
      _gh_head="$_1656_stub_pr_head"
    else
      _gh_head="${loop_head_sha:-}"
    fi
    if [[ "$*" == *"--jq"* ]]; then
      printf '%s\n' "$_gh_head"
    else
      printf '{"headRefOid":"%s"}\n' "$_gh_head"
    fi
    return 0
  fi
  command gh "$@"
}

_1656_reset_guard_globals() {
  retry_local_review_head=""
  local_review_retry_head_record=""
  # shellcheck disable=SC2034 # Consumed by the production history writer.
  local_review_retry_attempt_json=null
  # shellcheck disable=SC2034 # Binds the synthetic reserved attempt metadata.
  current_run_id="run-synthetic"
  phase_after_clean_enabled=1
  phase_after_clean_started=0
  local_second_pass=0
  local_second_pass_reason="not_required"
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  local_second_pass_result=""
  local_second_pass_failed_head_record=""
  local_second_pass_failed_kind_record=""
  local_second_pass_failed_evidence_record=""
  loop_head_sha="$_1656_guard_head"
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  branch_name="refactor/1656-second-local-pass"
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  pr_number=1693
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  poll_interval=1
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  max_wait=10
  platforms=(local-ai-reviewer codex-github)
  repo_review_platforms=(local-ai-reviewer codex-github)
  platform_result_records=()
  platform_reviewed_heads=()
  platform_peer_evidence=()
  platform_result_tokens=()
  platform_blocking_outputs=()
  aggregate_result="clean"
  aggregate_reason=""
  aggregate_output=""
  aggregate_status=0
  total_comment_count=0
  total_blocking_count=0
  total_suggestion_count=0
  reviewer_failed_required=0
  compare_mode=0
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  compare_first_blocking_result=""
  _1656_run_platform_review_calls=0
  _1656_stub_pass_result="clean"
  _1656_stub_pr_head=""
}

# Scenario 4 / not_required: clean on loop_head_sha — no dispatch
_1656_reset_guard_globals
_1656_guard_hist_payload="$_1656_guard_hist_clean"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s4_guard_proceed" "0" "$_st"
run_test "1656_s4_guard_no_dispatch" "0" "$_1656_run_platform_review_calls"
run_test "1656_s4_guard_reason" "not_required" "$local_second_pass_reason"
run_test "1656_s4_guard_retains_head" "local-ai-reviewer:${_1656_guard_head}" \
  "$(printf '%s\n' "${platform_reviewed_heads[@]:-}")"
run_test "1656_s4_guard_retains_peer" "clean|retained_history" \
  "$(expensive_gate_lookup_peer_evidence local-ai-reviewer)"
run_test "1656_s4_guard_retains_result" "clean" \
  "$(printf '%s\n' "${platform_result_records[@]:-}" | jq -sr 'map(select(.platform == "local-ai-reviewer")) | last | .result // ""')"

# not_required must still re-read the live head before proceeding to ready-phase
_1656_moved_head="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
_1656_reset_guard_globals
_1656_guard_hist_payload="$_1656_guard_hist_clean"
_1656_stub_pr_head="$_1656_moved_head"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s4a_not_required_head_moved" "1" "$_st"
run_test "1656_s4a_not_required_no_dispatch" "0" "$_1656_run_platform_review_calls"
run_test "1656_s4a_not_required_reason" "head_moved_during_pass" "$local_second_pass_reason"
run_test "1656_s4a_not_required_aggregate" "head_moved_during_run" "$aggregate_reason"

_1656_reset_guard_globals
_1656_guard_hist_payload="$_1656_guard_hist_clean"
_1656_stub_pr_head="UNAVAILABLE"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s4b_not_required_unread_head" "1" "$_st"
run_test "1656_s4b_not_required_no_dispatch" "0" "$_1656_run_platform_review_calls"
run_test "1656_s4b_not_required_unavailable" "local_pass_unavailable" "$local_second_pass_reason"

_1656_reset_guard_globals
repo_review_platforms=(codex-github)
_1656_guard_hist_payload="$_1656_guard_hist_clean"
_1656_stub_pr_head="$_1656_moved_head"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s4c_no_local_head_moved" "1" "$_st"
run_test "1656_s4c_no_local_no_dispatch" "0" "$_1656_run_platform_review_calls"
run_test "1656_s4c_no_local_reason" "head_moved_during_pass" "$local_second_pass_reason"
run_test "1656_s4c_no_local_no_retained_peer" "" \
  "$(expensive_gate_lookup_peer_evidence local-ai-reviewer)"

# Scenario 8c: failed head refusal — no dispatch, escalate (P1/P9 restored)
_1656_reset_guard_globals
_1656_guard_hist_payload="$_1656_guard_hist_failed"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s8c_guard_refuse" "1" "$_st"
run_test "1656_s8c_guard_no_dispatch" "0" "$_1656_run_platform_review_calls"
run_test "1656_s8c_guard_escalate" "escalate" "$aggregate_result"
run_test "1656_s8c_guard_failed_reason" "failed_for_head" "$aggregate_reason"
run_test "1656_s8c_phase_not_started" "0" "$phase_after_clean_started"

# #2045: recovery is explicit, head-bound and executes a fresh local review.
_2045_infra_hist="$(printf '%s' "$_1656_guard_hist_failed" | jq '.entries[0].reason = "local_pass_unavailable"')"
_1656_reset_guard_globals
_1656_guard_hist_payload="$_2045_infra_hist"
retry_local_review_head="$_1656_guard_head"
local_review_retry_head_record="$_1656_guard_head"
local_review_retry_attempt_json="$(jq -cn --arg head "$_1656_guard_head" '{id:"00000000-0000-4000-8000-000000000001",head_sha:$head,run_id:"run-synthetic"}')"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "2045_retry_clean_proceeds" "0" "$_st"
run_test "2045_retry_dispatches" "1" "$local_second_pass"
run_test "2045_retry_consumed" "" "$retry_local_review_head"
run_test "2045_retry_audit_head" "$_1656_guard_head" "$local_review_retry_head_record"
run_test "2045_retry_does_not_erase_failure" "1" \
  "$(printf '%s' "$_1656_guard_hist_payload" | jq --arg head "$_1656_guard_head" '[.entries[] | select(.local_second_pass_failed_head == $head)] | length')"

# A local reviewer infrastructure failure forwarded as REASON=malformed_output
# (missing CLI, unusable verdict) qualifies for the explicit retry like
# local_pass_unavailable; an unrecognized escalation reason stays blocked.
retry_local_review_head="$_1656_guard_head"
_retry_malformed_hist="$(printf '%s' "$_1656_guard_hist_failed" | jq '.entries[0].reason = "malformed_output"')"
reviewer_loop_local_retry_allowed "$_retry_malformed_hist" "$_1656_guard_head" && _st=0 || _st=1
run_test "retry_malformed_output_admitted" "0" "$_st"
_retry_unrecognized_hist="$(printf '%s' "$_1656_guard_hist_failed" | jq '.entries[0].reason = "unrecognized_reason"')"
reviewer_loop_local_retry_allowed "$_retry_unrecognized_hist" "$_1656_guard_head" && _st=0 || _st=1
run_test "retry_unrecognized_escalation_blocked" "1" "$_st"
# Planted-violation proof: the shipped guard with its malformed_output
# admission removed must refuse the same history (the pre-#2341 behavior), so
# retry_malformed_output_admitted fails if that line is dropped.
_retry_planted_fn="$(declare -f reviewer_loop_local_retry_allowed \
  | sed -e 's/^reviewer_loop_local_retry_allowed ()/_retry_planted_guard ()/' \
        -e '/\.reason == "malformed_output" or/d')"
case "$_retry_planted_fn" in
  *malformed_output*) _retry_planted_removed=0 ;;
  *) _retry_planted_removed=1 ;;
esac
run_test "retry_malformed_output_plant_removes_admission" "1" "$_retry_planted_removed"
eval "$_retry_planted_fn"
_retry_planted_guard "$_retry_malformed_hist" "$_1656_guard_head" && _st=0 || _st=1
run_test "retry_malformed_output_plant_rejected" "1" "$_st"
unset -f _retry_planted_guard
retry_local_review_head=""
unset _retry_malformed_hist _retry_unrecognized_hist _retry_planted_fn _retry_planted_removed

# #2061: a persisted finding can be reviewed again on the identical SHA;
# only the fresh reviewer result resolves it, and prior history remains.
_1656_reset_guard_globals
_1656_guard_hist_payload="$(printf '%s' "$_2045_infra_hist" | jq '.entries[0].result="needs_fixes"')"
retry_local_review_head="$_1656_guard_head"
local_review_retry_head_record="$_1656_guard_head"
local_review_retry_attempt_json="$(jq -cn --arg head "$_1656_guard_head" '{id:"00000000-0000-4000-8000-000000000002",head_sha:$head,run_id:"run-synthetic"}')"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "2061_same_sha_findings_retry_fresh_review" 0 "$_st"
run_test "2061_same_sha_findings_retry_dispatches" 1 "$local_second_pass"
run_test "2061_same_sha_findings_retry_preserves_history" 1 \
  "$(printf '%s' "$_1656_guard_hist_payload" | jq --arg head "$_1656_guard_head" '[.entries[] | select(.local_second_pass_failed_head == $head)] | length')"

# The consumed authorization cannot be reused, even within the same process.
platform_result_records=()
platform_reviewed_heads=()
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "2045_retry_one_use" "1" "$_st"
run_test "2045_retry_one_use_reason" "failed_for_head" "$aggregate_reason"

for _2045_case in wrong_head ambiguous unavailable moved unreadable failed skipped missing_reviewed_head; do
  _1656_reset_guard_globals
  _1656_guard_hist_payload="$_2045_infra_hist"
  retry_local_review_head="$_1656_guard_head"
  case "$_2045_case" in
    wrong_head) retry_local_review_head="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ;;
    findings) _1656_guard_hist_payload="$(printf '%s' "$_2045_infra_hist" | jq '.entries[0].result = "needs_fixes"')" ;;
    ambiguous) _1656_guard_hist_payload="$_1656_guard_hist_failed" ;;
    unavailable) _1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","history_status":"unavailable","entries":[]}' ;;
    moved) _1656_stub_pr_head="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ;;
    unreadable) _1656_stub_pr_head="UNAVAILABLE" ;;
    failed) _1656_stub_pass_result="escalate_pass" ;;
    skipped) _1656_stub_pass_result="skipped" ;;
    missing_reviewed_head) _1656_stub_pass_result="clean_no_head" ;;
  esac
  local_review_retry_head_record=""
  local_review_retry_attempt_json=null
  if reviewer_loop_local_retry_allowed "$_1656_guard_hist_payload" "$_1656_guard_head"; then
    local_review_retry_head_record="$_1656_guard_head"
    # shellcheck disable=SC2034 # Read by the sourced production second-pass guard.
    local_review_retry_attempt_json="$(jq -cn --arg head "$_1656_guard_head" '{id:"00000000-0000-4000-8000-000000000001",head_sha:$head,run_id:"run-synthetic"}')"
  fi
  reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
  run_test "2045_${_2045_case}_blocked" "1" "$_st"
  run_test "2045_${_2045_case}_no_ready_phase" "0" "$phase_after_clean_started"
  case "$_2045_case" in
    wrong_head|findings|ambiguous|unavailable|moved|unreadable)
      run_test "2045_${_2045_case}_no_dispatch" "0" "$local_second_pass" ;;
    failed|skipped)
      run_test "2045_${_2045_case}_failed_head_retained" "$_1656_guard_head" "$local_second_pass_failed_head_record" ;;
  esac
done
unset _2045_infra_hist _2045_case

# #1853: the failed-head refusal is keyed on the head AND the review inputs.
# The synthetic snapshot stub reports current evidence "synthetic-current".
_1853_entry() { # <iteration> <run_id> <kind|-> [evidence]
  jq -cn --arg head "$_1656_guard_head" --argjson it "$1" --arg run "$2" --arg kind "$3" --arg ev "${4:-}" '
    {iteration:$it, run_id:$run, local_second_pass_failed_head:$head, result:"needs_fixes"}
    + (if $kind == "-" then {} else {local_second_pass_failed_kind:$kind} end)
    + (if $ev == "" then {} else {local_second_pass_failed_evidence:$ev} end)'
}
_1853_hist() { jq -cn '{schema:"reviewer_loop_history.v1", entries:[inputs]}' < <(printf '%s\n' "$@"); }
_1853_decide() { reviewer_loop_local_failed_head_decision "$1" "$_1656_guard_head" "${2-synthetic-current}"; }
# run_platform_review runs in a command substitution, so dispatch is observed
# through local_second_pass and the guard's stderr diagnostic.
_1853_diag="$(mktemp)"

run_test "1853_decision_no_record" none \
  "$(_1853_decide "$(_1853_hist)")"
run_test "1853_decision_other_head_ignored" none \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 needs_fixes old | jq -c '.local_second_pass_failed_head="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"')")")"
run_test "1853_decision_body_edit_rereviews" review_inputs_changed \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 needs_fixes seen-before-edit)")")"
run_test "1853_decision_unchanged_inputs_refuse" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 needs_fixes synthetic-current)")")"
run_test "1853_decision_any_unchanged_finding_refuses" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 needs_fixes old)" "$(_1853_entry 2 r2 needs_fixes synthetic-current)")")"
run_test "1853_decision_finding_without_evidence_refuses" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 needs_fixes)")")"
run_test "1853_decision_unknown_current_evidence_refuses" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 needs_fixes old)")" "")"
run_test "1853_decision_legacy_record_refuses" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 -)")")"
run_test "1853_decision_unknown_kind_refuses" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 surprise)")")"
run_test "1853_decision_malformed_payload_refuses" refuse "$(_1853_decide '{')"
run_test "1853_decision_one_timeout_retries" infrastructure_retry \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 infrastructure)")")"
run_test "1853_decision_second_timeout_refuses" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 infrastructure)" "$(_1853_entry 2 r2 infrastructure)")")"
# PR_REVIEW_LOOP_RUN_ID is shared across the invocations of one orchestration
# run, so each failed invocation (ledger iteration) counts, not each run_id.
run_test "1853_decision_shared_run_id_counts_each_invocation" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 infrastructure)" "$(_1853_entry 2 r1 infrastructure)")")"
run_test "1853_decision_shared_run_id_four_timeouts_refuse" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 infrastructure)" "$(_1853_entry 2 r1 infrastructure)" "$(_1853_entry 3 r1 infrastructure)" "$(_1853_entry 4 r1 infrastructure)")")"
run_test "1853_decision_replayed_iteration_counts_once" infrastructure_retry \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 infrastructure)" "$(_1853_entry 1 r1 infrastructure)")")"
run_test "1853_decision_iterationless_entries_count_each" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 infrastructure | jq -c 'del(.iteration)')" "$(_1853_entry 1 r1 infrastructure | jq -c 'del(.iteration)')")")"
run_test "1853_decision_changed_finding_after_timeout" review_inputs_changed \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 infrastructure)" "$(_1853_entry 2 r2 needs_fixes old)")")"
run_test "1853_decision_spent_retry_still_refuses_after_edit" refuse \
  "$(_1853_decide "$(_1853_hist "$(_1853_entry 1 r1 infrastructure)" "$(_1853_entry 2 r2 infrastructure)" "$(_1853_entry 3 r3 needs_fixes old)")")"

# Recording: kind and evidence; needs_fixes never downgrades within a run, and
# two findings that saw different evidence keep none (so the record refuses).
_1656_reset_guard_globals
reviewer_loop_record_local_failed_head needs_fixes ev-1
run_test "1853_record_head" "$_1656_guard_head" "$local_second_pass_failed_head_record"
run_test "1853_record_kind" needs_fixes "$local_second_pass_failed_kind_record"
run_test "1853_record_evidence" ev-1 "$local_second_pass_failed_evidence_record"
reviewer_loop_record_local_failed_head infrastructure
run_test "1853_record_no_downgrade" needs_fixes "$local_second_pass_failed_kind_record"
run_test "1853_record_no_downgrade_keeps_evidence" ev-1 "$local_second_pass_failed_evidence_record"
reviewer_loop_record_local_failed_head needs_fixes ev-2
run_test "1853_record_conflicting_evidence_cleared" "" "$local_second_pass_failed_evidence_record"
_1656_reset_guard_globals
reviewer_loop_record_local_failed_head infrastructure ignored
run_test "1853_record_infrastructure_kind" infrastructure "$local_second_pass_failed_kind_record"
run_test "1853_record_infrastructure_no_evidence" "" "$local_second_pass_failed_evidence_record"
reviewer_loop_record_local_failed_head needs_fixes ev-3
run_test "1853_record_upgrade_to_findings" "needs_fixes|ev-3" \
  "${local_second_pass_failed_kind_record}|${local_second_pass_failed_evidence_record}"

# The ledger entry carries the key, and omits it when nothing failed.
_1853_entry_json="$(reviewer_loop_history_build_entry 1 needs_fixes blocking "local-ai-reviewer" 1 0 0 "" 0 0 "")"
run_test "1853_ledger_kind" needs_fixes "$(printf '%s' "$_1853_entry_json" | jq -r '.local_second_pass_failed_kind // ""')"
run_test "1853_ledger_evidence" ev-3 "$(printf '%s' "$_1853_entry_json" | jq -r '.local_second_pass_failed_evidence // ""')"
_1656_reset_guard_globals
local_second_pass_failed_kind_record=""
local_second_pass_failed_evidence_record=""
_1853_entry_json="$(reviewer_loop_history_build_entry 1 clean "" "local-ai-reviewer" 0 0 0 "" 0 0 "")"
run_test "1853_ledger_no_key_without_failure" "false|false" \
  "$(printf '%s' "$_1853_entry_json" | jq -r '"\(has("local_second_pass_failed_kind"))|\(has("local_second_pass_failed_evidence"))"')"

# Guard integration. Acceptance Test 1: needs_fixes on H, then a PR body edit,
# then a re-run on H dispatches the review.
_1656_reset_guard_globals
_1656_guard_hist_payload="$(_1853_hist "$(_1853_entry 1 r1 needs_fixes seen-before-edit)")"
reviewer_loop_second_local_pass_before_ready_gate 1693 2>"$_1853_diag" && _st=0 || _st=$?
run_test "1853_t1_body_edit_dispatches" 1 "$local_second_pass"
run_test "1853_t1_body_edit_diagnostic" 1 "$(grep -c 'after a failed local review (review_inputs_changed)' "$_1853_diag")"
run_test "1853_t1_body_edit_reason" review_inputs_changed "$local_second_pass_reason"
run_test "1853_t1_body_edit_clean_proceeds" 0 "$_st"

# A finding on the re-review records the new inputs, so the next unchanged
# re-run refuses again.
_1656_reset_guard_globals
_1656_guard_hist_payload="$(_1853_hist "$(_1853_entry 1 r1 needs_fixes seen-before-edit)")"
_1656_stub_pass_result=needs_fixes_evidence
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1853_t1_refinding_blocks" 1 "$_st"
run_test "1853_t1_refinding_kind" needs_fixes "$local_second_pass_failed_kind_record"
run_test "1853_t1_refinding_evidence" synthetic-current "$local_second_pass_failed_evidence_record"

# Acceptance Test 2: needs_fixes on H with no change still refuses.
_1656_reset_guard_globals
_1656_guard_hist_payload="$(_1853_hist "$(_1853_entry 1 r1 needs_fixes synthetic-current)")"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1853_t2_unchanged_refuses" 1 "$_st"
run_test "1853_t2_unchanged_no_dispatch" 0 "$local_second_pass"
run_test "1853_t2_unchanged_reason" failed_for_head "$aggregate_reason"
run_test "1853_t2_unchanged_escalates" escalate "$aggregate_result"

# Unreadable current evidence is treated as unchanged inputs.
_1656_reset_guard_globals
_1656_guard_hist_payload="$(_1853_hist "$(_1853_entry 1 r1 needs_fixes seen-before-edit)")"
_1853_unreadable_case() (
  workflow_collect_review_evidence() { return 1; }
  reviewer_loop_second_local_pass_before_ready_gate 1693 >/dev/null 2>&1 && _st=0 || _st=$?
  printf '%s|%s|%s\n' "$_st" "$local_second_pass" "$aggregate_reason"
)
run_test "1853_unreadable_evidence_refuses" "1|0|failed_for_head" "$(_1853_unreadable_case)"

# A legacy or infrastructure-only record never reads the evidence.
_1853_evidence_reads_case() (
  _1853_reads=0
  workflow_collect_review_evidence() { _1853_reads=$((_1853_reads + 1)); printf '%s\n' '{"snapshot_sha256":"synthetic-current"}' >"$4"; }
  reviewer_loop_second_local_pass_before_ready_gate 1693 >/dev/null 2>&1 || true
  printf '%s\n' "$_1853_reads"
)
_1656_reset_guard_globals
_1656_guard_hist_payload="$(_1853_hist "$(_1853_entry 1 r1 -)")"
run_test "1853_legacy_record_reads_no_evidence" 0 "$(_1853_evidence_reads_case)"
_1656_reset_guard_globals
_1656_guard_hist_payload="$(_1853_hist "$(_1853_entry 1 r1 infrastructure)")"
run_test "1853_infrastructure_record_reads_no_evidence" 0 "$(_1853_evidence_reads_case)"

# Acceptance Test 3: a timeout on H allows exactly one retry on H.
_1656_reset_guard_globals
_1656_guard_hist_payload="$(_1853_hist "$(_1853_entry 1 r1 infrastructure)")"
_1656_stub_pass_result=escalate_pass
reviewer_loop_second_local_pass_before_ready_gate 1693 2>"$_1853_diag" && _st=0 || _st=$?
run_test "1853_t3_first_retry_dispatches" 1 "$local_second_pass"
run_test "1853_t3_first_retry_reason" 1 "$(grep -c 'after a failed local review (infrastructure_retry)' "$_1853_diag")"
run_test "1853_t3_retry_timeout_blocks" "1|escalate" "${_st}|${aggregate_result}"
run_test "1853_t3_retry_timeout_recorded" "infrastructure|$_1656_guard_head" \
  "${local_second_pass_failed_kind_record}|${local_second_pass_failed_head_record}"
_1853_after_retry="$(_1853_hist "$(_1853_entry 1 r1 infrastructure)" "$(_1853_entry 2 r2 infrastructure)")"
_1656_reset_guard_globals
_1656_guard_hist_payload="$_1853_after_retry"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1853_t3_second_retry_refused" 1 "$_st"
run_test "1853_t3_second_retry_no_dispatch" 0 "$local_second_pass"
run_test "1853_t3_second_retry_reason" failed_for_head "$aggregate_reason"

# The explicit retry still recovers a spent automatic retry.
_1656_reset_guard_globals
_1656_guard_hist_payload="$_1853_after_retry"
retry_local_review_head="$_1656_guard_head"
local_review_retry_head_record="$_1656_guard_head"
local_review_retry_attempt_json="$(jq -cn --arg head "$_1656_guard_head" '{id:"00000000-0000-4000-8000-000000001853",head_sha:$head,run_id:"run-synthetic"}')"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1853_explicit_retry_after_spent_retry" "0|1" "${_st}|${local_second_pass}"
run_test "1853_explicit_retry_consumed" "" "$retry_local_review_head"
# Every automatic same-head re-review spends a cycle on both axes, so repeated
# input edits cannot evade max_cycles / max_total_cycles.
_1853_cycle_body() { # <payload>
  printf '### Automated Reviewer Loop Summary\n\n<!-- reviewer-loop-history:v1 -->\n```json\n%s\n```\n' "$1"
}
_1853_rereviews="$(jq -cn --arg head "$_1656_guard_head" '{schema:"reviewer_loop_history.v1", history_status:"available",
  entries:([{iteration:1, head_sha:$head, result:"needs_fixes", run_id:"run-A", local_second_pass_reason:"no_evidence"}]
    + [range(2;22) | {iteration:., head_sha:$head, result:"needs_fixes", run_id:"run-A",
                      local_second_pass_reason:"review_inputs_changed"}])}')"
run_test "1853_cycles_each_rereview_counts" "21 21 available" \
  "$(reviewer_loop_history_entries_count "$(_1853_cycle_body "$_1853_rereviews")" run-A)"
run_test "1853_cycles_rereview_exceeds_cap" "1" \
  "$(read -r _l _r _s < <(reviewer_loop_history_entries_count "$(_1853_cycle_body "$_1853_rereviews")" run-A); [ "$_r" -ge 10 ] && echo 1 || echo 0)"
_1853_infra_retry="$(jq -cn --arg head "$_1656_guard_head" '{schema:"reviewer_loop_history.v1", history_status:"available",
  entries:[{iteration:1, head_sha:$head, result:"needs_fixes", run_id:"run-A", local_second_pass_reason:"prior_findings"},
           {iteration:2, head_sha:$head, result:"needs_fixes", run_id:"run-A", local_second_pass_reason:"infrastructure_retry"}]}')"
run_test "1853_cycles_infrastructure_retry_counts" "2 2 available" \
  "$(reviewer_loop_history_entries_count "$(_1853_cycle_body "$_1853_infra_retry")" run-A)"
# Ordinary same-head entries keep the historical (head_sha, result) dedupe.
_1853_plain="$(jq -cn --arg head "$_1656_guard_head" '{schema:"reviewer_loop_history.v1", history_status:"available",
  entries:[range(1;4) | {iteration:., head_sha:$head, result:"needs_fixes", run_id:"run-A", local_second_pass_reason:"prior_findings"}]}')"
run_test "1853_cycles_ordinary_same_head_dedupe_unchanged" "1 1 available" \
  "$(reviewer_loop_history_entries_count "$(_1853_cycle_body "$_1853_plain")" run-A)"
unset -f _1853_cycle_body
unset _1853_rereviews _1853_infra_retry _1853_plain _l _r _s
unset -f _1853_entry _1853_hist _1853_decide _1853_unreadable_case _1853_evidence_reads_case
rm -f "$_1853_diag"
unset _1853_entry_json _1853_after_retry _1853_diag

# #2093: recover a retained raw needs_rerun without rewriting legacy history.
run_test "2093_normalize_needs_rerun" needs_rerun \
  "$(reviewer_loop_normalize_platform_outcome needs_rerun evidence_changed_during_review)"
_2093_history="$(jq -cn --arg head "$_1656_guard_head" '{
  schema:"reviewer_loop_history.v1", entries:[{
    head_sha:$head, classification_head:$head, result:"needs_rerun",
    platform_results:[{platform:"local-ai-reviewer", result:"unknown",
      raw_result:"needs_rerun", raw_reason:"evidence_changed_during_review"}]
  }]
}')"
for _2093_case in legacy normalized unknown missing_raw whitespace_raw wrong_platform wrong_head no_flag unavailable empty malformed aggregate_unknown; do
  _2093_payload="$_2093_history"
  retry_local_review_head="$_1656_guard_head"
  _2093_expected=1
  case "$_2093_case" in
    legacy) _2093_expected=0 ;;
    normalized)
      _2093_payload="$(printf '%s' "$_2093_payload" | jq '.entries[0].platform_results[0].result="needs_rerun"')"
      _2093_expected=0 ;;
    unknown) _2093_payload="$(printf '%s' "$_2093_payload" | jq '.entries[0].platform_results[0].raw_result="unrecognized"')" ;;
    missing_raw) _2093_payload="$(printf '%s' "$_2093_payload" | jq 'del(.entries[0].platform_results[0].raw_result)')" ;;
    whitespace_raw) _2093_payload="$(printf '%s' "$_2093_payload" | jq '.entries[0].platform_results[0].raw_result="  "')" ;;
    wrong_platform) _2093_payload="$(printf '%s' "$_2093_payload" | jq '.entries[0].platform_results[0].platform="pr-agent"')" ;;
    wrong_head) retry_local_review_head="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ;;
    no_flag) unset retry_local_review_head ;;
    unavailable) _2093_payload="$(printf '%s' "$_2093_payload" | jq '.history_status="unavailable"')" ;;
    empty) _2093_payload='{"schema":"reviewer_loop_history.v1","entries":[]}' ;;
    malformed) _2093_payload='{' ;;
    aggregate_unknown) _2093_payload="$(printf '%s' "$_2093_payload" | jq '.entries[0].result="unknown"')" ;;
  esac
  reviewer_loop_local_retry_allowed "$_2093_payload" "$_1656_guard_head" && _st=0 || _st=1
  run_test "2093_retry_${_2093_case}" "$_2093_expected" "$_st"
done
retry_local_review_head=""
run_test "2093_history_preserved" unknown \
  "$(printf '%s' "$_2093_history" | jq -r '.entries[0].platform_results[0].result')"
unset _2093_history _2093_payload _2093_case _2093_expected

# #2251: an unconfirmed local finding carries no confirmed verdict, so it must
# not spend the head's explicit retry. History: the unconfirmed escalation, then
# the failed_for_head refusal it caused.
_2251_history="$(jq -cn --arg head "$_1656_guard_head" '{
  schema:"reviewer_loop_history.v1", entries:[
    {iteration:1, head_sha:$head, classification_head:$head,
     result:"escalate", reason:"local_finding_unconfirmed",
     local_second_pass_failed_head:$head},
    {iteration:2, head_sha:$head, classification_head:$head,
     result:"escalate", reason:"failed_for_head",
     local_second_pass_failed_head:$head}]
}')"
_1656_reset_guard_globals
_1656_guard_hist_payload="$_2251_history"
retry_local_review_head="$_1656_guard_head"
reviewer_loop_local_retry_allowed "$_2251_history" "$_1656_guard_head" && _st=0 || _st=1
run_test "2251_unconfirmed_retry_allowed" "0" "$_st"
if [ "$_st" -eq 0 ]; then
  local_review_retry_head_record="$_1656_guard_head"
  # shellcheck disable=SC2034 # Read by the sourced production second-pass guard.
  local_review_retry_attempt_json="$(jq -cn --arg head "$_1656_guard_head" '{id:"00000000-0000-4000-8000-000000000004",head_sha:$head,run_id:"run-synthetic"}')"
fi
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "2251_unconfirmed_retry_proceeds" "0" "$_st"
run_test "2251_unconfirmed_retry_dispatches" "1" "$local_second_pass"
run_test "2251_unconfirmed_retry_reason" "explicit_retry" "$local_second_pass_reason"
# Another reason on the same head still refuses the retry.
reviewer_loop_local_retry_allowed \
  "$(printf '%s' "$_2251_history" | jq '.entries[0].reason="synthetic_other"')" \
  "$_1656_guard_head" && _st=0 || _st=1
run_test "2251_other_reason_still_refused" "1" "$_st"
retry_local_review_head=""
unset _2251_history

# #2107: a failure recorded before the local reviewer gave a verdict must not
# spend the head's explicit retry. History: a transient base lookup failure,
# then the failed_for_head refusal it caused.
_2107_history="$(jq -cn --arg head "$_1656_guard_head" '{
  schema:"reviewer_loop_history.v1", entries:[
    {iteration:1, head_sha:$head, classification_head:$head,
     result:"escalate", reason:"base_branch_unavailable",
     local_second_pass_failed_head:$head},
    {iteration:2, head_sha:$head, classification_head:$head,
     result:"escalate", reason:"failed_for_head",
     local_second_pass_failed_head:$head}]
}')"
_1656_reset_guard_globals
_1656_guard_hist_payload="$_2107_history"
retry_local_review_head="$_1656_guard_head"
reviewer_loop_local_retry_allowed "$_2107_history" "$_1656_guard_head" && _st=0 || _st=1
run_test "2107_base_branch_unavailable_retry_allowed" "0" "$_st"
if [ "$_st" -eq 0 ]; then
  local_review_retry_head_record="$_1656_guard_head"
  # shellcheck disable=SC2034 # Read by the sourced production second-pass guard.
  local_review_retry_attempt_json="$(jq -cn --arg head "$_1656_guard_head" '{id:"00000000-0000-4000-8000-000000000005",head_sha:$head,run_id:"run-synthetic"}')"
fi
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "2107_base_branch_unavailable_retry_proceeds" "0" "$_st"
run_test "2107_base_branch_unavailable_retry_dispatches" "1" "$local_second_pass"
run_test "2107_base_branch_unavailable_retry_reason" "explicit_retry" "$local_second_pass_reason"
# Every no-verdict escalation local-ai-reviewer.sh can report is admitted, so a
# reason added there without updating the guard fails here. The script reports
# them in two forms: a literal print_result call, and a result=escalate
# assignment followed by its reason= assignment.
retry_local_review_head="$_1656_guard_head"
_2107_reasons() { # <reviewer script>
  awk '
    $1 == "print_result" && $2 == "escalate" { print $6 }
    prev == "result=escalate" && $1 ~ /^reason=/ { sub(/^reason=/, "", $1); print $1 }
    { prev = $1 }
  ' "$1" | sort -u
}
_2107_blocked() { # <reviewer script>: reasons the guard refuses, one per line
  local reason
  for reason in $(_2107_reasons "$1"); do
    reviewer_loop_local_retry_allowed \
      "$(printf '%s' "$_2107_history" | jq --arg r "$reason" '.entries[0].reason=$r')" \
      "$_1656_guard_head" || printf '%s\n' "$reason"
  done
}
_2107_script="$REPO_ROOT/scripts/development-workflow/local-ai-reviewer.sh"
_2107_found="$(_2107_reasons "$_2107_script")"
for _2107_reason in base_branch_unavailable quota_exhausted evidence_context_unavailable; do
  run_test "2107_reason_found_${_2107_reason}" "1" "$(grep -cFx "$_2107_reason" <<<"$_2107_found")"
done
run_test "2107_all_no_verdict_reasons_admitted" "" "$(_2107_blocked "$_2107_script")"
# Planted-violation proof of that comparison: the shipped script plus one new
# reason in each form is reported, and nothing else is.
_2107_planted_script="$(mktemp)"
{
  cat "$_2107_script"
  printf '  print_result escalate 0 0 0 planted_literal planted_literal\n'
  printf '      result=escalate\n      reason=planted_assigned\n'
} >"$_2107_planted_script"
run_test "2107_drift_plant_reported" "planted_assigned planted_literal" \
  "$(_2107_blocked "$_2107_planted_script" | paste -s -d ' ' -)"
rm -f "$_2107_planted_script"
# Reasons that may carry a verdict, or no reason at all, still refuse.
for _2107_reason in synthetic_other local_ai_review_findings ""; do
  reviewer_loop_local_retry_allowed \
    "$(printf '%s' "$_2107_history" | jq --arg r "$_2107_reason" '.entries[0].reason=$r')" \
    "$_1656_guard_head" && _st=0 || _st=1
  run_test "2107_reason_${_2107_reason:-empty}_still_refused" "1" "$_st"
done
# Planted-violation proof: without the base_branch_unavailable admission the
# shipped guard refuses the same history (the pre-#2107 behavior).
_2107_planted_fn="$(declare -f reviewer_loop_local_retry_allowed \
  | sed -e 's/^reviewer_loop_local_retry_allowed ()/_2107_planted_guard ()/' \
        -e 's/"base_branch_unavailable", //')"
case "$_2107_planted_fn" in
  *base_branch_unavailable*) _st=0 ;;
  *) _st=1 ;;
esac
run_test "2107_plant_removes_admission" "1" "$_st"
eval "$_2107_planted_fn"
_2107_planted_guard "$_2107_history" "$_1656_guard_head" && _st=0 || _st=1
run_test "2107_plant_rejected" "1" "$_st"
_2107_planted_guard "$(printf '%s' "$_2107_history" | jq '.entries[0].reason="diff_unavailable"')" \
  "$_1656_guard_head" && _st=0 || _st=1
run_test "2107_plant_still_valid_guard" "0" "$_st"
unset -f _2107_planted_guard _2107_reasons _2107_blocked
retry_local_review_head=""
unset _2107_history _2107_reason _2107_found _2107_script _2107_planted_script _2107_planted_fn

# #2153: when the draft dispatch already re-ran the local reviewer and the round
# holds a clean evaluation of the current head, the explicit retry is consumed
# at the ready gate and no identical second pass is dispatched.
_1656_reset_guard_globals
_1656_guard_hist_payload="$_1656_guard_hist_clean"
retry_local_review_head="$_1656_guard_head"
local_review_retry_head_record="$_1656_guard_head"
# shellcheck disable=SC2034 # Read by the sourced production second-pass guard.
local_review_retry_attempt_json="$(jq -cn --arg head "$_1656_guard_head" '{id:"00000000-0000-4000-8000-000000000003",head_sha:$head,run_id:"run-synthetic"}')"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "2093_retry_clean_round_proceeds" "0" "$_st"
run_test "2093_retry_clean_round_no_dispatch" "0" "$_1656_run_platform_review_calls"
run_test "2093_retry_clean_round_no_second_pass" "0" "$local_second_pass"
run_test "2093_retry_clean_round_reason" "not_required" "$local_second_pass_reason"
run_test "2093_retry_clean_round_consumed" "" "$retry_local_review_head"
run_test "2093_retry_clean_round_audit_head" "$_1656_guard_head" "$local_review_retry_head_record"
run_test "2093_retry_clean_round_retains_head" "local-ai-reviewer:${_1656_guard_head}" \
  "$(printf '%s\n' ${platform_reviewed_heads[@]+"${platform_reviewed_heads[@]}"})"

# The consumed authorization still re-confirms the live head before ready.
_1656_reset_guard_globals
_1656_guard_hist_payload="$_1656_guard_hist_clean"
_1656_stub_pr_head="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
retry_local_review_head="$_1656_guard_head"
local_review_retry_head_record="$_1656_guard_head"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "2093_retry_clean_round_head_moved_blocks" "1" "$_st"
run_test "2093_retry_clean_round_head_moved_no_dispatch" "0" "$_1656_run_platform_review_calls"
run_test "2093_retry_clean_round_head_moved_reason" "head_moved_during_pass" "$local_second_pass_reason"

# Prior ledger unavailable — close gate before dispatch (P9 / cross-invocation)
_1656_guard_hist_unavail='{"schema":"reviewer_loop_history.v1","history_status":"unavailable","history_unavailable_reason":"comment_read_failed","entries":[]}'
_1656_reset_guard_globals
_1656_guard_hist_payload="$_1656_guard_hist_unavail"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s8d_guard_unavail_blocked" "1" "$_st"
run_test "1656_s8d_guard_no_dispatch" "0" "$_1656_run_platform_review_calls"
run_test "1656_s8d_guard_unavailable" "local_pass_unavailable" "$local_second_pass_reason"
run_test "1656_s8d_phase_not_started" "0" "$phase_after_clean_started"
unset _1656_guard_hist_unavail

# Scenario 7a: skipped pass — escalate, phase not started
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="skipped"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s7a_guard_blocked" "1" "$_st"
run_test "1656_s7a_guard_dispatch" "1" "$local_second_pass"
run_test "1656_s7a_guard_unavailable" "local_pass_unavailable" "$local_second_pass_reason"
run_test "1656_s7a_guard_escalate_reason" "local_pass_unavailable" "$aggregate_reason"
run_test "1656_s7a_phase_not_started" "0" "$phase_after_clean_started"

# Scenario 7: needs_fixes pass — gate closed, failed head recorded, phase not started
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="needs_fixes"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s7_guard_blocked" "1" "$_st"
run_test "1656_s7_guard_needs_fixes" "needs_fixes" "$aggregate_result"
run_test "1656_s7_guard_failed_head" "$_1656_guard_head" "$local_second_pass_failed_head_record"
run_test "1656_s7_phase_not_started" "0" "$phase_after_clean_started"

# Scenario 7b: needs_rerun pass — unavailable escalation, phase not started
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="needs_rerun"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s7b_guard_blocked" "1" "$_st"
run_test "1656_s7b_guard_unavailable" "local_pass_unavailable" "$local_second_pass_reason"
run_test "1656_s7b_guard_escalate" "escalate" "$aggregate_result"
run_test "1656_s7b_phase_not_started" "0" "$phase_after_clean_started"

# Escalate pass — unavailable escalation through shared processor mapping
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="escalate_pass"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s7c_guard_blocked" "1" "$_st"
run_test "1656_s7c_guard_escalate" "escalate" "$aggregate_result"
run_test "1656_s7c_guard_timeout" "timeout" "$aggregate_reason"
run_test "1656_s7c_guard_telemetry" "local_pass_unavailable" "$local_second_pass_reason"
run_test "1656_s7c_phase_not_started" "0" "$phase_after_clean_started"

# #1789 (T2.9): a second local pass with no verdict yet — aggregate waiting,
# no failed-for-head record, not local_pass_unavailable, label not required.
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="waiting_pass"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1789_T2.9_second_pass_waiting_blocked" "1" "$_st"
run_test "1789_T2.9_second_pass_waiting_aggregate" "waiting_on_reviewer" "$aggregate_result"
run_test "1789_T2.9_second_pass_waiting_reason" "reviewer-no-verdict-yet" "$aggregate_reason"
run_test "1789_T2.9_second_pass_waiting_status" "4" "$aggregate_status"
run_test "1789_T2.9_second_pass_waiting_pending_reviewer" "local-ai-reviewer" \
  "$(kv_value_default PENDING_REVIEWER "$aggregate_output" "")"
run_test "1789_T2.9_second_pass_waiting_no_failed_head" "" "$local_second_pass_failed_head_record"
run_test "1789_T2.9_second_pass_waiting_label_not_required" "0" "$reviewer_failed_required"
run_test "1789_T2.9_second_pass_waiting_ledger_no_verdict_yet" "no_verdict_yet" \
  "$(printf '%s\n' "${platform_result_records[@]:-}" | jq -sr 'map(select(.platform == "local-ai-reviewer")) | last | .result // ""')"
run_test "1789_T2.9_second_pass_waiting_phase_not_started" "0" "$phase_after_clean_started"
run_test "1789_T2.9_gate_result_waiting" "waiting_on_reviewer|reviewer-no-verdict-yet" \
  "$(reviewer_loop_second_local_pass_gate_result waiting_on_reviewer reviewer-no-verdict-yet | tr '\t' '|')"

# Unparseable pass output — unavailable escalation (P15 / scenario 7b shape)
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="unparseable"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s7d_guard_blocked" "1" "$_st"
run_test "1656_s7d_guard_unavailable" "local_pass_unavailable" "$local_second_pass_reason"
run_test "1656_s7d_phase_not_started" "0" "$phase_after_clean_started"

# Clean pass without REVIEWED_HEAD — must not proceed (current-head evidence contract)
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="clean_no_head"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s3c_guard_no_reviewed_head" "1" "$_st"
run_test "1656_s3c_guard_reason" "local_pass_unavailable" "$local_second_pass_reason"
run_test "1656_s3c_guard_unavailable" "local_pass_unavailable" "$aggregate_reason"
run_test "1656_s3c_phase_not_started" "0" "$phase_after_clean_started"

# Scenario 3a: head moves during clean pass — needs_fixes, head_moved_during_run
_1656_moved_head="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pr_head="$_1656_moved_head"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s3a_guard_blocked" "1" "$_st"
run_test "1656_s3a_guard_dispatch" "1" "$local_second_pass"
run_test "1656_s3a_guard_reason" "head_moved_during_pass" "$local_second_pass_reason"
run_test "1656_s3a_aggregate_reason" "head_moved_during_run" "$aggregate_reason"
run_test "1656_s3a_phase_not_started" "0" "$phase_after_clean_started"

# gh head re-read unavailable after clean pass — must not proceed
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pr_head="UNAVAILABLE"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s3d_guard_blocked" "1" "$_st"
run_test "1656_s3d_guard_unavailable" "local_pass_unavailable" "$local_second_pass_reason"
run_test "1656_s3d_no_failed_head_record" "" "$local_second_pass_failed_head_record"
run_test "1656_s3d_phase_not_started" "0" "$phase_after_clean_started"

# Scenarios 9/10 (P3): second pass must not increment cycle counters
_1656_reset_guard_globals
cycle_count=2
lifetime_cycle_count=5
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="clean"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s9_dispatch_cycle_count" "2" "$cycle_count"
run_test "1656_s9_dispatch_lifetime_count" "5" "$lifetime_cycle_count"

# Dispatched clean success path proceeds when gh --jq returns raw head SHA
_1656_reset_guard_globals
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1656_stub_pass_result="clean"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s5_guard_clean_proceed" "0" "$_st"
run_test "1656_s5_guard_clean_dispatch" "1" "$local_second_pass"
run_test "1656_s5_guard_clean_reason" "no_evidence" "$local_second_pass_reason"

_1656_reset_guard_globals
cycle_count=4
lifetime_cycle_count=7
_1656_guard_hist_payload="$_1656_guard_hist_failed"
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s10_refuse_cycle_count" "4" "$cycle_count"
run_test "1656_s10_refuse_lifetime_count" "7" "$lifetime_cycle_count"
unset cycle_count lifetime_cycle_count

# Scenario 13: no ready-phase — guard no-op
_1656_reset_guard_globals
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
phase_after_clean_enabled=0
_1656_guard_hist_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
reviewer_loop_second_local_pass_before_ready_gate 1693 && _st=0 || _st=$?
run_test "1656_s13_guard_noop" "0" "$_st"
run_test "1656_s13_guard_no_dispatch" "0" "$_1656_run_platform_review_calls"

unset _1656_guard_head _1656_guard_hist_clean _1656_guard_hist_failed _1656_guard_hist_payload
unset _1656_run_platform_review_calls _1656_stub_pass_result _1656_stub_pr_head _1656_moved_head _st
unset -f reviewer_loop_prior_history_payload_from_pr run_platform_review 2>/dev/null || true
if declare -F gh >/dev/null 2>&1; then
  unset -f gh
fi

unset _1656_head _1656_ancestor _1656_unrelated _1656_cfg
unset repo_review_platforms platforms
unset -f _1656_hist_clean_same _1656_hist_clean_ancestor _1656_hist_needs_fixes _1656_hist_no_local 2>/dev/null || true

echo "=== Area 1656 complete ==="

# ---------------------------------------------------------------------------
# Area 1692: per-head reviewer staging
# ---------------------------------------------------------------------------
#
# The loop must not re-dispatch a reviewer that the persisted ledger already
# records clean on the current head, must still dispatch on every other
# evidence state, and must never let a later-phase reviewer's clean stand in
# for an earlier-phase reviewer that is not clean on the same head.
echo ""
echo "=== Area 1692: per-head reviewer staging ==="

_1692_head="1111111111111111111111111111111111111111"
_1692_other="2222222222222222222222222222222222222222"

# <platform> <result> <head> — one-entry ledger.
_1692_hist_one() {
  jq -nc --arg platform "$1" --arg result "$2" --arg head "$3" '{
    schema: "reviewer_loop_history.v1",
    entries: [{
      iteration: 1,
      platform_results: [{platform: $platform, evidence_snapshot_sha256: "synthetic-current", result: $result, raw_result: $result, raw_reason: ""}],
      reviewed_heads: [{platform: $platform, reviewed_head: $head, state: "current", reason: ""}]
    }]
  }'
}

# Scenario A: local clean on head H → skip local on later cycles of H.
run_test "1692_sA_clean_current" "clean_current" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one local-ai-reviewer clean "$_1692_head")" local-ai-reviewer "$_1692_head")"

# Scenario B: new head after ready-phase findings → the reviewer runs again.
run_test "1692_sB_head_changed" "head_changed" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one local-ai-reviewer clean "$_1692_other")" local-ai-reviewer "$_1692_head")"

# Scenario C: later-tool clean + earlier tool not clean on the same head must
# not read as loop-complete. bugbot (on_ready) is clean on H, local
# (on_draft) is not: the skip refuses for local, and the #1656 ready gate
# still owes a pass, so the ready phase cannot proceed on bugbot's evidence.
_1692_mixed="$(jq -nc --arg head "$_1692_head" '{
  schema: "reviewer_loop_history.v1",
  entries: [{
    iteration: 1,
    platform_results: [
      {platform: "local-ai-reviewer", result: "needs_fixes", raw_result: "needs_fixes", raw_reason: "blocking"},
      {platform: "bugbot", result: "clean", raw_result: "clean", raw_reason: ""}
    ],
    reviewed_heads: [
      {platform: "local-ai-reviewer", reviewed_head: $head, state: "current", reason: ""},
      {platform: "bugbot", reviewed_head: $head, state: "current", reason: ""}
    ]
  }]
}')"
run_test "1692_sC_later_tool_clean_current" "clean_current" \
  "$(reviewer_loop_platform_clean_for_head "$_1692_mixed" bugbot "$_1692_head")"
run_test "1692_sC_earlier_tool_not_clean" "not_clean" \
  "$(reviewer_loop_platform_clean_for_head "$_1692_mixed" local-ai-reviewer "$_1692_head")"
run_test "1692_sC_ready_gate_still_owes_pass" "prior_findings" \
  "$(reviewer_loop_local_pass_required "$_1692_mixed" "$_1692_head" $'local-ai-reviewer\n')"

# Newest entry governs: a clean on H followed by needs_fixes on H dispatches.
_1692_regressed="$(jq -nc --arg head "$_1692_head" '{
  schema: "reviewer_loop_history.v1",
  entries: [
    {iteration: 1,
     platform_results: [{platform: "pr-agent", evidence_snapshot_sha256: "synthetic-current", result: "clean", raw_result: "clean", raw_reason: ""}],
     reviewed_heads: [{platform: "pr-agent", reviewed_head: $head, state: "current", reason: ""}]},
    {iteration: 2,
     platform_results: [{platform: "pr-agent", result: "needs_fixes", raw_result: "needs_fixes", raw_reason: "blocking"}],
     reviewed_heads: [{platform: "pr-agent", reviewed_head: $head, state: "current", reason: ""}]}
  ]
}')"
run_test "1692_sD_newest_entry_governs" "not_clean" \
  "$(reviewer_loop_platform_clean_for_head "$_1692_regressed" pr-agent "$_1692_head")"

# Unknown is never clean: absent platform, absent reviewed head, empty and
# unparseable payloads, and empty arguments all dispatch.
run_test "1692_sE_absent_platform" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head")" bugbot "$_1692_head")"
run_test "1692_sE_no_reviewed_head" "head_changed" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head" | jq -c 'del(.entries[0].reviewed_heads)')" pr-agent "$_1692_head")"
run_test "1692_sE_empty_payload" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "" pr-agent "$_1692_head")"
run_test "1692_sE_unparseable_payload" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "not-json" pr-agent "$_1692_head")"
run_test "1692_sE_empty_head" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head")" pr-agent "")"
run_test "1692_sE_empty_platform" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head")" "" "$_1692_head")"
run_test "1692_sE_skipped_is_not_clean" "not_clean" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent skipped "$_1692_head")" pr-agent "$_1692_head")"

# The replayed verdict carries the same evidence a dispatch would have carried.
stage_skip_history_payload="$(_1692_hist_one local-ai-reviewer clean "$_1692_head")"
_1692_skip_out="$(reviewer_loop_stage_skip_output "$_1692_head" local-ai-reviewer)"
run_test "1692_sF_skip_output_result" "clean" \
  "$(printf '%s\n' "$_1692_skip_out" | awk -F= '/^RESULT=/{print $2; exit}')"
run_test "1692_sF_skip_output_reason" "already_clean_current_head" \
  "$(printf '%s\n' "$_1692_skip_out" | awk -F= '/^REASON=/{print $2; exit}')"
run_test "1692_sF_skip_output_reviewed_head" "$_1692_head" \
  "$(printf '%s\n' "$_1692_skip_out" | awk -F= '/^REVIEWED_HEAD=/{print $2; exit}')"
run_test "1692_sF_skip_output_no_blocking" "0" \
  "$(printf '%s\n' "$_1692_skip_out" | awk -F= '/^BLOCKING_COUNT=/{print $2; exit}')"

_1692_reset_processing_globals() {
  total_comment_count=0
  total_blocking_count=0
  total_suggestion_count=0
  reviewer_failed_required=0
  compare_mode=0
  compare_verdicts=()
  platform_peer_evidence=()
  platform_result_records=()
  platform_reviewed_heads=()
  platform_result_tokens=()
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  platform_blocking_outputs=()
  aggregate_blocking_paths=()
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  aggregate_blocking_findings=()
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  platform_policy_status_notes=()
  aggregate_result="skipped"
  aggregate_reason=""
  aggregate_output=""
  aggregate_status=0
  # shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
  aggregate_advisory_labels=""
  reviewer_loop_platform_loop_should_break=0
  loop_head_sha="$_1692_head"
}
_1692_reset_processing_globals
reviewer_loop_process_platform_output "local-ai-reviewer" 1 "$_1692_skip_out" 0 1 >/dev/null 2>&1
run_test "1692_sF_replayed_aggregate" "clean" "$aggregate_result"
run_test "1692_sF_replayed_no_break" "0" "$reviewer_loop_platform_loop_should_break"
run_test "1692_sF_replayed_reviewed_head" "local-ai-reviewer:${_1692_head}" \
  "$(printf '%s\n' "${platform_reviewed_heads[@]}")"
run_test "1692_sF_replayed_peer_evidence" "clean|already_clean_current_head" \
  "$(expensive_gate_lookup_peer_evidence local-ai-reviewer)"
run_test "1692_sF_replayed_peer_acceptable" "acceptable" \
  "$(expensive_gate_peer_evidence_acceptable clean already_clean_current_head && echo acceptable || echo refused)"
run_test "1692_sF_replayed_ledger_record" "clean" \
  "$(printf '%s\n' "${platform_result_records[@]}" | jq -r 'select(.platform == "local-ai-reviewer") | .result')"
run_test "1692_sF_replayed_no_reviewer_failed" "0" "$reviewer_failed_required"
run_test "1692_sF_replayed_token" "local-ai-reviewer:clean (already clean on head)" \
  "$(printf '%s\n' "${platform_result_tokens[@]}")"
run_test "1692_sF_replayed_head_current" "1" \
  "$(expensive_gate_local_ai_head_current "$_1692_head")"

# Check 0.6 (#1648) sees the replayed head, so a skipped local reviewer still
# produces current-head evidence rather than the empty LOCAL_AI_HEAD_CURRENT
# that refuses readiness.
_1692_saved_platforms=()
if declare -p platforms >/dev/null 2>&1 && [ "${#platforms[@]}" -gt 0 ]; then
  _1692_saved_platforms=("${platforms[@]}")
fi
platforms=(local-ai-reviewer)
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
repo_review_platforms=(local-ai-reviewer)
_1692_local_ai_keys="$(reviewer_loop_emit_local_ai_head_evidence_keys 2>/dev/null)"
run_test "1692_sF_check06_configured" "1" \
  "$(printf '%s\n' "$_1692_local_ai_keys" | awk -F= '/^LOCAL_AI_CONFIGURED=/{print $2; exit}')"
run_test "1692_sF_check06_head_current" "1" \
  "$(printf '%s\n' "$_1692_local_ai_keys" | awk -F= '/^LOCAL_AI_HEAD_CURRENT=/{print $2; exit}')"
run_test "1692_sF_check06_reviewed_head" "$_1692_head" \
  "$(printf '%s\n' "$_1692_local_ai_keys" | awk -F= '/^LOCAL_AI_REVIEWED_HEAD=/{print $2; exit}')"

# The composed current-round payload makes the #1656 ready gate a no-op, so a
# skipped local reviewer is not immediately re-dispatched by the second pass.
_1692_composed="$(reviewer_loop_compose_current_round_payload '{"schema":"reviewer_loop_history.v1","entries":[]}' 1)"
run_test "1692_sG_second_pass_not_required" "not_required" \
  "$(reviewer_loop_local_pass_required "$_1692_composed" "$_1692_head" $'local-ai-reviewer\n')"
# ...and a head change after the skip still owes a pass.
run_test "1692_sG_second_pass_after_new_head" "head_changed" \
  "$(reviewer_loop_local_pass_required "$_1692_composed" "$_1692_other" $'local-ai-reviewer\n')"

# Boundary and blank-input coverage for the predicate.
run_test "1692_sE_zero_entries" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head '{"schema":"reviewer_loop_history.v1","entries":[]}' pr-agent "$_1692_head")"
run_test "1692_sE_whitespace_payload" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "   " pr-agent "$_1692_head")"
run_test "1692_sE_whitespace_platform" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head")" "   " "$_1692_head")"
# Quoting safety: a platform name carrying spaces and glob characters must be
# matched literally, never word-split or expanded.
_1692_odd_platform='weird platform *[name]'
run_test "1692_sE_odd_platform_name_clean" "clean_current" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one "$_1692_odd_platform" clean "$_1692_head")" "$_1692_odd_platform" "$_1692_head")"
run_test "1692_sE_odd_platform_name_no_glob_match" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one "$_1692_odd_platform" clean "$_1692_head")" 'weird platform x' "$_1692_head")"
unset _1692_odd_platform

# Stage-skip resolution: every disable condition, and the enabled path.
_1692_stage_hist='{"schema":"reviewer_loop_history.v1","entries":[]}'
_1692_stage_hist_unavailable='{"schema":"reviewer_loop_history.v1","history_status":"unavailable","history_unavailable_reason":"comment_fetch_failed","entries":[]}'
_1692_stage_payload_to_return="$_1692_stage_hist"
reviewer_loop_prior_history_payload_from_pr() { printf '%s\n' "$_1692_stage_payload_to_return"; }
_1692_reset_stage_globals() {
  platforms=(local-ai-reviewer bugbot)
  compare_mode=0
  platform_selection_explicit=0
  loop_head_sha="$_1692_head"
  _1692_stage_payload_to_return="$_1692_stage_hist"
  unset PR_REVIEW_LOOP_DISABLE_STAGE_SKIP
}

_1692_reset_stage_globals
reviewer_loop_stage_skip_resolve 1692
# shellcheck disable=SC2154  # assigned by the sourced reviewer_loop_stage_skip_resolve
run_test "1692_sH_enabled" "1" "$stage_skip_enabled"
# shellcheck disable=SC2154  # assigned by the sourced reviewer_loop_stage_skip_resolve
run_test "1692_sH_enabled_no_reason" "" "$stage_skip_disabled_reason"

_1692_reset_stage_globals
PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=1
reviewer_loop_stage_skip_resolve 1692
run_test "1692_sH_disabled_by_env" "disabled_by_env" "$stage_skip_disabled_reason"
run_test "1692_sH_disabled_by_env_flag" "0" "$stage_skip_enabled"
unset PR_REVIEW_LOOP_DISABLE_STAGE_SKIP

# An empty or absent value is not "1" and must not disable staging.
_1692_reset_stage_globals
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=""
reviewer_loop_stage_skip_resolve 1692
run_test "1692_sH_empty_env_does_not_disable" "1" "$stage_skip_enabled"
unset PR_REVIEW_LOOP_DISABLE_STAGE_SKIP

_1692_reset_stage_globals
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
compare_mode=1
reviewer_loop_stage_skip_resolve 1692
run_test "1692_sH_compare_mode" "compare_mode" "$stage_skip_disabled_reason"

_1692_reset_stage_globals
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
platform_selection_explicit=1
reviewer_loop_stage_skip_resolve 1692
run_test "1692_sH_explicit_platform" "explicit_platform_selection" "$stage_skip_disabled_reason"

_1692_reset_stage_globals
loop_head_sha=""
reviewer_loop_stage_skip_resolve 1692
run_test "1692_sH_head_unknown" "head_unknown" "$stage_skip_disabled_reason"

_1692_reset_stage_globals
reviewer_loop_stage_skip_resolve ""
run_test "1692_sH_no_pr" "head_unknown" "$stage_skip_disabled_reason"

_1692_reset_stage_globals
platforms=()
reviewer_loop_stage_skip_resolve 1692
run_test "1692_sH_no_platforms" "head_unknown" "$stage_skip_disabled_reason"

_1692_reset_stage_globals
_1692_stage_payload_to_return="$_1692_stage_hist_unavailable"
reviewer_loop_stage_skip_resolve 1692
run_test "1692_sH_history_unavailable" "history_unavailable" "$stage_skip_disabled_reason"
run_test "1692_sH_history_unavailable_flag" "0" "$stage_skip_enabled"
# shellcheck disable=SC2154  # assigned by the sourced reviewer_loop_stage_skip_resolve
run_test "1692_sH_history_unavailable_payload_cleared" "" "$stage_skip_history_payload"

unset _1692_stage_hist _1692_stage_hist_unavailable _1692_stage_payload_to_return
unset stage_skip_enabled stage_skip_disabled_reason stage_skip_history_payload
unset compare_mode platform_selection_explicit loop_head_sha
unset -f reviewer_loop_prior_history_payload_from_pr _1692_reset_stage_globals 2>/dev/null || true

# Planted-violation proofs (REVIEW.md): the wrong helpers live only in this
# harness. Each plant is a formulation that passes a naive reading of the
# issue but breaks a stated contract, paired with the correct helper.
#
# P1 — deny-list instead of fail-closed: skip unless the newest result is
# explicitly not clean. Missing evidence then reads as "already clean" and the
# reviewer is never dispatched on a head nobody reviewed.
_1692_pv_plant_p1_deny_list() {
  local payload="${1:-}" platform="${2:-}" head="${3:-}"
  local state
  state="$(reviewer_loop_platform_clean_for_head "$payload" "$platform" "$head")"
  case "$state" in
    not_clean) printf 'not_clean\n' ;;
    *) printf 'clean_current\n' ;;
  esac
}
run_test "1692_pv_P1_plant" "clean_current" \
  "$(_1692_pv_plant_p1_deny_list "$(_1692_hist_one pr-agent clean "$_1692_head")" bugbot "$_1692_head")"
run_test "1692_pv_P1_correct" "no_evidence" \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head")" bugbot "$_1692_head")"
run_test "1692_pv_P1_plant_differs" "different" \
  "$( [ "$(_1692_pv_plant_p1_deny_list "$(_1692_hist_one pr-agent clean "$_1692_head")" bugbot "$_1692_head")" \
      != "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head")" bugbot "$_1692_head")" ] \
     && echo different || echo same)"

# P2 — read the reviewed head from any entry instead of the entry that carries
# the governing verdict. A stale clean on an old head then borrows a newer
# entry's head evidence and skips a reviewer that never saw this commit.
_1692_pv_plant_p2_any_entry_head() {
  local payload="${1:-}" platform="${2:-}" head="${3:-}"
  local outcome verdict_head
  outcome="$(printf '%s' "$payload" | jq -r --arg p "$platform" '
    [(.entries // [])[] | . as $e | ((.platform_results // [])[] | select(.platform == $p)
      | {outcome: (.result // "unknown"), iteration: ($e.iteration // 0)})]
    | if length > 0 then (sort_by(.iteration) | last | .outcome) else "not_yet_run" end')"
  verdict_head="$(printf '%s' "$payload" | jq -r --arg p "$platform" '
    [(.entries // [])[] | (.reviewed_heads // [])[] | select(.platform == $p) | .reviewed_head // ""]
    | map(select(. != "")) | last // ""')"
  case "$outcome" in
    clean) ;;
    not_yet_run|unknown) printf 'no_evidence\n'; return 0 ;;
    *) printf 'not_clean\n'; return 0 ;;
  esac
  if [ -n "$verdict_head" ] && [ "$verdict_head" = "$head" ]; then
    printf 'clean_current\n'
  else
    printf 'head_changed\n'
  fi
}
# Entry 1: clean on the OLD head. Entry 2: a later round where the same
# platform only reported a head (no verdict) on the CURRENT head.
_1692_pv_borrowed="$(jq -nc --arg old "$_1692_other" --arg new "$_1692_head" '{
  schema: "reviewer_loop_history.v1",
  entries: [
    {iteration: 1,
     platform_results: [{platform: "pr-agent", evidence_snapshot_sha256: "synthetic-current", result: "clean", raw_result: "clean", raw_reason: ""}],
     reviewed_heads: [{platform: "pr-agent", reviewed_head: $old, state: "current", reason: ""}]},
    {iteration: 2,
     platform_results: [],
     reviewed_heads: [{platform: "pr-agent", reviewed_head: $new, state: "current", reason: ""}]}
  ]
}')"
run_test "1692_pv_P2_plant" "clean_current" \
  "$(_1692_pv_plant_p2_any_entry_head "$_1692_pv_borrowed" pr-agent "$_1692_head")"
run_test "1692_pv_P2_correct" "head_changed" \
  "$(reviewer_loop_platform_clean_for_head "$_1692_pv_borrowed" pr-agent "$_1692_head")"
run_test "1692_pv_P2_plant_differs" "different" \
  "$( [ "$(_1692_pv_plant_p2_any_entry_head "$_1692_pv_borrowed" pr-agent "$_1692_head")" \
      != "$(reviewer_loop_platform_clean_for_head "$_1692_pv_borrowed" pr-agent "$_1692_head")" ] \
     && echo different || echo same)"
unset _1692_pv_borrowed
unset -f _1692_pv_plant_p1_deny_list _1692_pv_plant_p2_any_entry_head 2>/dev/null || true

# #2061: evidence-dependent clean replay must match the current fingerprint.
run_test "2061_legacy_local_clean_needs_fresh_evidence" no_evidence \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one local-ai-reviewer clean "$_1692_head" | jq 'del(.entries[0].platform_results[0].evidence_snapshot_sha256)')" local-ai-reviewer "$_1692_head")"
run_test "2061_changed_evidence_invalidates_replay" no_evidence \
  "$(reviewer_loop_platform_clean_for_head "$(_1692_hist_one local-ai-reviewer clean "$_1692_head" | jq '.entries[0].platform_results[0].evidence_snapshot_sha256="old"')" local-ai-reviewer "$_1692_head")"
run_test "2061_verification_replay_requires_live_trust_check" no_evidence "$(
  workflow_collect_review_evidence() {
    printf '%s\n' '{"snapshot_sha256":"synthetic-current","comments":[{"body":"Requires further human verification:"}]}' >"$4"
  }
  reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head")" pr-agent "$_1692_head"
)"
# #2238 (AC15): a recorded clean PR-Agent result is reused only for unchanged
# evidence that contains neither phrase, in the description or in a comment.
_2238_reuse() (
  _2238_context="$1"
  workflow_collect_review_evidence() { printf '%s\n' "$_2238_context" >"$4"; }
  reviewer_loop_platform_clean_for_head "$(_1692_hist_one pr-agent clean "$_1692_head")" pr-agent "$_1692_head"
)
run_test "2238_reuse_unchanged_evidence" clean_current \
  "$(_2238_reuse '{"snapshot_sha256":"synthetic-current","body":"Ordinary text","comments":[{"body":"Ordinary comment"}]}')"
run_test "2238_reuse_changed_evidence" no_evidence \
  "$(_2238_reuse '{"snapshot_sha256":"edited","body":"Ordinary text","comments":[{"body":"Ordinary comment"}]}')"
for _2238_phrase in 'Requires further human verification' 'requires  FURTHER human verification' 'PR Code Verified'; do
  run_test "2238_reuse_phrase_in_comment_${_2238_phrase// /_}" no_evidence \
    "$(_2238_reuse "$(jq -cn --arg t "$_2238_phrase" '{snapshot_sha256:"synthetic-current",body:"",comments:[{body:$t}]}')")"
  run_test "2238_reuse_phrase_in_description_${_2238_phrase// /_}" no_evidence \
    "$(_2238_reuse "$(jq -cn --arg t "$_2238_phrase" '{snapshot_sha256:"synthetic-current",body:$t,comments:[]}')")"
done
unset -f _2238_reuse
unset _2238_phrase

# #2238 (AC10): history from an earlier version can carry proof fields. They are
# read without error and decide nothing.
_2238_plain="$(jq -cn --arg head "$_1692_head" --arg other "$_1692_other" '
  def entry($n; $run; $platform; $result; $h): {iteration:$n, run_id:$run, head_sha:$h, result:$result, reason:"",
    platform_results:[{platform:$platform, result:$result, raw_result:$result, raw_reason:"", evidence_snapshot_sha256:"synthetic-current"}],
    reviewed_heads:[{platform:$platform, reviewed_head:$h, state:"current", reason:""}]};
  {schema:"reviewer_loop_history.v1", entries:[
    entry(1; "run-a"; "local-ai-reviewer"; "needs_fixes"; $other),
    entry(2; "run-a"; "local-ai-reviewer"; "clean"; $head),
    entry(3; "run-b"; "pr-agent"; "clean"; $head)]}')"
_2238_with_proof="$(printf '%s' "$_2238_plain" | jq -c '.entries[].platform_results[] +=
  {evidence_verifier:"local-ai-reviewer", evidence_verification:{schema:"review_evidence_verification.v1",
   status:"verified", request_id:10, snapshot_sha256:"synthetic-current", sources:["body"]}}')"
_2238_body() { printf '### Automated Reviewer Loop Summary\n\n<!-- reviewer-loop-history:v1 -->\n```json\n%s\n```\n' "$1"; }
_2238_decisions() {
  local run platform
  for run in run-a run-b; do reviewer_loop_history_entries_count "$(_2238_body "$1")" "$run"; done
  for platform in local-ai-reviewer pr-agent; do
    reviewer_loop_platform_clean_for_head "$1" "$platform" "$_1692_head"
  done
  reviewer_loop_local_pass_required "$1" "$_1692_head" $'local-ai-reviewer\n'
}
run_test "2238_history_with_proof_same_decisions" "$(_2238_decisions "$_2238_plain")" "$(_2238_decisions "$_2238_with_proof")"
run_test "2238_history_with_proof_counts_and_reuse" \
  "1 1 available,1 0 available,clean_current,clean_current,not_required" \
  "$(_2238_decisions "$_2238_with_proof" | paste -sd, -)"
# The next entry reuses the recorded result, leaves the earlier entries as they
# were written and carries no proof (BR9).
_1692_reset_processing_globals
stage_skip_history_payload="$_2238_with_proof"
_2238_skip="$(reviewer_loop_stage_skip_output "$_1692_head" pr-agent)"
run_test "2238_removed_reuse_prints_no_proof" 0 "$(grep -c '^EVIDENCE_VERIFI' <<<"$_2238_skip" || true)"
reviewer_loop_process_platform_output pr-agent 1 "$_2238_skip" 0 1 >/dev/null 2>&1
# shellcheck disable=SC2034  # read by functions sourced from pr-review-loop.sh
platform_results_json="$(printf '%s\n' ${platform_result_records[@]+"${platform_result_records[@]}"} | jq -sc .)"
_2238_next="$(reviewer_loop_history_payload_from_existing "$(_2238_body "$_2238_with_proof")" clean "" pr-agent 0 0)"
run_test "2238_history_earlier_entries_unchanged" "$(printf '%s' "$_2238_with_proof" | jq -cS .entries)" \
  "$(printf '%s' "$_2238_next" | jq -cS '.entries[:3]')"
run_test "2238_history_next_entry_appended" 4 "$(printf '%s' "$_2238_next" | jq '.entries | length')"
run_test "2238_history_next_entry_keeps_snapshot" synthetic-current \
  "$(printf '%s' "$_2238_next" | jq -r '.entries[3].platform_results[0].evidence_snapshot_sha256')"
run_test "2238_removed_history_next_entry_has_no_proof" false \
  "$(printf '%s' "$_2238_next" | jq '.entries[3] | tostring | test("evidence_verif")')"
unset -f _2238_decisions _2238_body
unset _2238_plain _2238_with_proof _2238_next _2238_skip platform_results_json
run_test "2061_replayed_snapshot_persists" synthetic-current \
  "$(printf '%s' "$_1692_composed" | jq -r '.entries[-1].platform_results[] | select(.platform=="local-ai-reviewer") | .evidence_snapshot_sha256')"
# #2103: both fresh recording and current-head reuse must carry the original
# manifest. Replacing it with the live snapshot would conceal post-review edits.
_1692_reset_processing_globals
_2103_manifest='{"schema":"review_evidence_manifest.v1","snapshot_sha256":"synthetic-current","comments":[{"id":20,"body_sha256":"baseline"}]}'
reviewer_loop_process_platform_output local-ai-reviewer 1 "$(printf 'RESULT=clean\nREVIEWED_HEAD=%s\nEVIDENCE_SNAPSHOT_SHA256=synthetic-current\nEVIDENCE_MANIFEST_JSON=%s\n' "$_1692_head" "$_2103_manifest")" 0 1 >/dev/null 2>&1
run_test "2103_fresh_manifest_recorded" "$_2103_manifest" \
  "$(printf '%s' "${platform_result_records[0]}" | jq -c .evidence_manifest)"
stage_skip_history_payload="$(jq -cn --argjson record "${platform_result_records[0]}" \
  '{entries:[{platform_results:[$record]}]}')"
_2103_skip="$(reviewer_loop_stage_skip_output "$_1692_head" local-ai-reviewer)"
run_test "2103_skip_preserves_reviewed_manifest" "$_2103_manifest" \
  "$(kv_value_default EVIDENCE_MANIFEST_JSON "$_2103_skip" '{}')"
_1692_reset_processing_globals
reviewer_loop_process_platform_output local-ai-reviewer 1 "$_2103_skip" 0 1 >/dev/null 2>&1
run_test "2103_reused_manifest_recorded" "$_2103_manifest" \
  "$(printf '%s' "${platform_result_records[0]}" | jq -c .evidence_manifest)"
unset _2103_manifest _2103_skip
_1692_reset_processing_globals

unset _1692_composed _1692_local_ai_keys _1692_skip_out _1692_mixed _1692_regressed
unset platforms repo_review_platforms
if [ "${#_1692_saved_platforms[@]}" -gt 0 ]; then
  platforms=("${_1692_saved_platforms[@]}")
fi
unset _1692_saved_platforms
unset total_comment_count total_blocking_count total_suggestion_count reviewer_failed_required
unset compare_mode compare_verdicts platform_peer_evidence platform_result_records
unset platform_reviewed_heads platform_result_tokens platform_blocking_outputs
unset aggregate_blocking_paths aggregate_blocking_findings platform_policy_status_notes
unset aggregate_result aggregate_reason aggregate_output aggregate_status aggregate_advisory_labels
unset reviewer_loop_platform_loop_should_break loop_head_sha
unset _1692_head _1692_other
unset -f _1692_hist_one _1692_reset_processing_globals 2>/dev/null || true

echo "=== Area 1692 complete ==="

# ---------------------------------------------------------------------------
# Area 2095: evidence freshness at final clean and bounded local drift retry
# ---------------------------------------------------------------------------
echo "=== Area 2095: evidence freshness ==="

# Each scenario runs in its own subshell with fabricated evidence and no network.
# A changed fingerprint represents either a late comment or an in-place edit;
# both are included by the canonical collector. No shared fixture is mutated.
_2095_final() (
  local mode="$1" hash="$2" platform="${3:-local-ai-reviewer}"
  aggregate_result=clean
  aggregate_reason=""
  # shellcheck disable=SC2034 # Consumed by the sourced production function.
  compare_mode=0
  # shellcheck disable=SC2034 # Consumed by the sourced production function.
  pr_number=2095
  loop_head_sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  # shellcheck disable=SC2034 # Deliberately no thread-posting reviewer.
  unresolved_bot_logins=()
  platform_result_records=("$(jq -cn --arg hash "$hash" --arg p "$platform" \
    '{platform:$p,result:"clean",evidence_snapshot_sha256:$hash}')")
  repo_slug() { printf 'synthetic/repo\n'; }
  workflow_collect_review_evidence() {
    [ "$mode" != unavailable ] || return 1
    if [ "$mode" = malformed ]; then
      printf '{}\n' >"$4"
    else
      printf '{"snapshot_sha256":"current"}\n' >"$4"
    fi
  }
  reviewer_loop_final_evidence_guard
  printf '%s|%s\n' "$aggregate_result" "$aggregate_reason"
)
run_test "2095_unchanged_clean" 'clean|' "$(_2095_final available current)"
run_test "2095_blank_fingerprint_requires_review" 'needs_rerun|evidence_changed_during_review' \
  "$(_2095_final available '   ')"
run_test "2095_late_comment_requires_review" 'needs_rerun|evidence_changed_during_review' \
  "$(_2095_final available old)"
run_test "2095_missing_fingerprint_requires_review" 'needs_rerun|evidence_changed_during_review' \
  "$(_2095_final available '')"
run_test "2095_pr_agent_stale_requires_review" 'needs_rerun|evidence_changed_during_review' \
  "$(_2095_final available old pr-agent)"
run_test "2095_unavailable_not_silence" 'escalate|evidence_context_unavailable' \
  "$(_2095_final unavailable current)"
run_test "2095_malformed_not_silence" 'escalate|evidence_context_unavailable' \
  "$(_2095_final malformed current)"
run_test "2095_other_platform_unchanged" 'clean|' "$(_2095_final unavailable '' bugbot)"
run_test "2095_existing_finding_preserved" 'needs_fixes|finding' "$(
  aggregate_result=needs_fixes; aggregate_reason=finding
  reviewer_loop_final_evidence_guard
  printf '%s|%s' "$aggregate_result" "$aggregate_reason"
)"

_2095_retry() (
  local mode="$1" out rc=0
  local fixture fixture_root
  fixture_root="$(mktemp -d)"
  fixture="$fixture_root/review fixture [2095]"
  mkdir -p "$fixture"
  trap 'rm -rf "$fixture_root"' EXIT
  mkdir -p "$fixture/scripts/development-workflow"
  export SYNTHETIC_REVIEW_MODE="$mode" SYNTHETIC_REVIEW_COUNT="$fixture/count"
  cat >"$fixture/scripts/development-workflow/local-ai-reviewer.sh" <<'REVIEWER'
#!/usr/bin/env bash
set -eu
count=0
[ ! -f "$SYNTHETIC_REVIEW_COUNT" ] || count="$(cat "$SYNTHETIC_REVIEW_COUNT")"
count=$((count + 1))
printf '%s' "$count" >"$SYNTHETIC_REVIEW_COUNT"
case "$SYNTHETIC_REVIEW_MODE" in
  retry) [ "$count" -gt 1 ] && { printf 'RESULT=clean\nEVIDENCE_SNAPSHOT_SHA256=current\n'; exit 0; } ;;
  clean) printf 'RESULT=clean\n'; exit 0 ;;
  finding) printf 'RESULT=needs_fixes\nREASON=local_ai_review_findings\n'; exit 1 ;;
  error) printf 'RESULT=escalate\nREASON=evidence_context_unavailable\n'; exit 2 ;;
  pending) printf 'RESULT=waiting_on_reviewer\n'; exit 4 ;;
esac
printf 'RESULT=needs_rerun\nREASON=evidence_changed_during_review\n'
exit 1
REVIEWER
  chmod +x "$fixture/scripts/development-workflow/local-ai-reviewer.sh"
  workflow_repo_root() { printf '%s\n' "$fixture"; }
  repo_slug() { printf 'synthetic/repo\n'; }
  require_gh() { :; }
  # Keep all configuration resolution synthetic; no private source is read.
  # shellcheck disable=SC2034 # Consumed by the sourced production function.
  repo_root="$fixture"
  # shellcheck disable=SC2034 # Consumed by the sourced production function.
  config_file=""
  # shellcheck disable=SC2034 # Consumed by the sourced production function.
  AI_DEV_WORKFLOW_CONFIG_FILE=""
  if [ "$mode" = exhausted ]; then
    date() {
      if [ -f "$fixture/clock" ]; then printf '30\n'; else
        touch "$fixture/clock"; printf '0\n'
      fi
    }
  fi
  out="$(run_local_ai_reviewer_review 2095 fix/2095-evidence 1 30)" || rc=$?
  printf '%s|%s|%s' "$(kv_value_default RESULT "$out" missing)" "$rc" "$(cat "$fixture/count")"
)
run_test "2095_drift_retries_fresh_once" 'clean|0|2' "$(_2095_retry retry)"
run_test "2095_continued_drift_bounded" 'needs_rerun|1|2' "$(_2095_retry drift)"
run_test "2095_clean_runs_once" 'clean|0|1' "$(_2095_retry clean)"
run_test "2095_findings_not_retried" 'needs_fixes|1|1' "$(_2095_retry finding)"
run_test "2095_read_failure_not_retried" 'escalate|2|1' "$(_2095_retry error)"
run_test "2095_exhausted_budget_not_retried" 'needs_rerun|1|1' "$(_2095_retry exhausted)"
run_test "2095_inflight_not_retried" 'waiting_on_reviewer|4|1' "$(_2095_retry pending)"

# Planted-violation proof: bypassing the production guard must make the stale
# evidence assertion fail. Run the deliberate failure in a subshell so it cannot
# alter this suite's counters or leave a modified production file behind.
_2095_plant="$(
  reviewer_loop_final_evidence_guard() { :; }
  run_test "2095_planted_guard_bypass" 'needs_rerun|evidence_changed_during_review' \
    "$(_2095_final available old)"
)"
run_contains "2095_guard_bypass_detected" 'FAIL: 2095_planted_guard_bypass' "$_2095_plant"
unset _2095_plant
unset -f _2095_final _2095_retry

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "Tests: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
