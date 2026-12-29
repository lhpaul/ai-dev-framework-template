#!/usr/bin/env bash
#
# batch-merge.sh — Deterministic merge pipeline for parallel batch PRs.
#
# Handles PR discovery (auto or explicit), metadata collection, merge ordering,
# and single-PR merge execution with structured key-value output.  The agent
# protocol (94-batch-merge-protocol.md) drives the human-interaction loop and
# calls this script once per PR in the approved merge order.
#
# Usage:
#   # --- Discovery mode ---
#   ./scripts/development-workflow/batch-merge.sh [--base <branch>] discover
#   ./scripts/development-workflow/batch-merge.sh [--base <branch>] discover --prs 101,102,103
#   ./scripts/development-workflow/batch-merge.sh [--base <branch>] discover --include-checkpointed --prs 101,102,103
#
#   # --- Per-PR merge mode ---
#   ./scripts/development-workflow/batch-merge.sh [--base <branch>] merge --pr 101 --expected-head-sha <sha>
#
#   # --- Safe branch deletion (MERGED-state guard) ---
#   ./scripts/development-workflow/batch-merge.sh [--base <branch>] delete-branch --pr 101
#
#   --base defaults to 'develop'; override to merge into an epic integration branch.
#
# Discovery output (one block per candidate PR):
#   DISCOVERY_RESULT=found|none
#   PR_NUMBER=<n>
#   PR_TITLE=<title>
#   PR_BRANCH=<branch>
#   PR_HEAD_SHA=<headRefOid>
#   PR_BASE=<base-branch>
#   PR_LABELS=<label1,label2,...>
#   PR_READY_LABEL=true|false
#   PR_IS_DRAFT=true|false
#   PR_HAS_NEEDS_FIXES=true|false
#   PR_HAS_HUMAN_CHECKPOINT=true|false
#   PR_HAS_CHANGELOG=true|false
#   PR_CREATED_AT=<ISO-8601>
#   PR_ORDER=<1-based index in merge order>
#   ---
#
# Merge output:
#   MERGE_PR_NUMBER=<n>
#   MERGE_RESULT=clean|conflict|failed|waiting|interrupted|deferred
#   CHANGELOG_DEDUPED=true|false          (only when MERGE_RESULT=clean; true when
#                                          duplicate ### headers were auto-consolidated)
#   CONFLICTED_FILES=<file1,file2,...>   (only when MERGE_RESULT=conflict)
#   ERROR_MESSAGE=<text>                  (only when MERGE_RESULT=failed)
#
# Note: cmd_merge pushes the merge commit to origin/<base> and calls
# `gh pr merge --merge` so GitHub records the PR as MERGED (not CLOSED).
# Durable merge_api and merge_verify steps independently read back GitHub state.
# Queued submissions return waiting; unknown or failed follow-up stops the
# selected sequence with interrupted/deferred until explicit verified resume.
#
# Delete-branch output:
#   DELETE_PR_NUMBER=<n>
#   DELETE_RESULT=deleted|skipped|not_found
#   DELETE_BRANCH=<branch-name>          (absent when metadata fetch fails before branch is known)
#   DELETE_IS_CROSS_REPOSITORY=true|false
#   DELETE_PR_STATE=<state>              (only when DELETE_RESULT=skipped due to non-MERGED state)
#   ERROR_MESSAGE=<text>                 (when DELETE_RESULT=skipped; covers non-MERGED state and push failures)
#
# Exit codes:
#   0  — operation succeeded (clean merge, discovery complete, branch deleted/not_found, or branch deletion safely skipped — e.g. PR not yet MERGED)
#   1  — conflict detected (caller must classify and resolve)
#   2  — fatal error (invalid usage, git failure, etc.)
#

set -euo pipefail

# Duplicate the script's real stderr onto fd 3. cmd_discover captures
# fetch_pr_meta's combined stdout+stderr locally
# (`meta="$(fetch_pr_meta "$pr_num" 2>&1)"`) so it can cache and later replay
# a PR's KEY=VALUE metadata block; any diagnostic fetch_pr_meta writes to fd
# 2 gets swept into that capture and re-emitted on real stdout inside the
# candidate block, which is not stderr and violates the documented
# KEY=VALUE-only discovery record contract. fd 3 is opened here, before that
# local capture exists, so a diagnostic written to fd 3 bypasses it and lands
# on this script's real stderr instead.
exec 3>&2

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./workflow-lib.sh
. "$SCRIPT_DIR/workflow-lib.sh"

cd_workflow_repo_root

# TARGET_BASE: base integration branch for merge and discover subcommands.
# Resolution order (highest priority first):
#   1. --base flag (parsed at entry point before subcommand dispatch)
#   2. TARGET_BASE environment variable
#   3. Default: "develop"
TARGET_BASE="${TARGET_BASE:-develop}"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

usage() {
  cat >&2 <<'EOF'
Usage:
  batch-merge.sh [--base <branch>] discover [--include-checkpointed] [--prs <num1,num2,...>]
  batch-merge.sh recheck-remaining --prs <num1,num2,...> --after-merged-pr <number> --base <branch> [--approved-unready-prs <num1,num2,...>] [--reviewed-head-shas <num>:<sha>,...] [--annotate]
          --after-merged-pr must itself be one of the numbers listed in --prs
          (the frozen in-scope list). Passing a merged PR that is absent from
          --prs exits with reason=after_merged_pr_not_in_frozen_list.
          --reviewed-head-shas (one entry per remaining PR; a partial map is
          refused with reason=reviewed_head_sha_missing) binds each remaining PR to the headRefOid its
          reviewer-loop / CI / risk verdicts were produced at (discover emits
          it as PR_HEAD_SHA). A PR whose live head differs is reported
          classification=merge_blocked reason=head_sha_changed with
          verdicts_voided listing what the new head invalidates (#1558) —
          even when its merge state is CLEAN. If the live head cannot be read
          at all, reason=head_sha_unavailable carries the same
          verdicts_voided and required_action=reverify_at_current_head —
          an unreadable head must not be read as "nothing to re-verify".
          --annotate writes (or updates in place) a <!-- batch-merge-hold:v1 -->
          comment on every PR held by a sibling's effect (head_sha_changed,
          head_sha_unavailable, merge_state_non_clean, checks_failed) so the
          hold reason, the invalidating sibling, and the re-verification
          requirement are on the PR itself; label and draft holds are not
          annotated. A PR that rechecks clean gets its hold comment marked
          lifted (annotation=lifted, or none when it never had one).
          Every record carries head_sha, reviewed_head_sha, verdicts_voided,
          required_action, and (with --annotate) annotation.
  batch-merge.sh annotate-hold --pr <number> --reason <text> [--held-by <who>] [--invalidating-sibling <number>] [--head-sha <sha>]
          Record a hold on the PR itself (same marker comment as --annotate)
          when a PR is held outside a recheck — a risk-guardrail hold, a
          human hold. A held PR is not a parked PR: it stays in the frozen
          recheck list and gets the same conflict maintenance (#1558).
  batch-merge.sh [--base <branch>] merge --pr <number> --expected-head-sha <sha>
  batch-merge.sh [--base <branch>] delete-branch --pr <number>

  --base  Target integration branch (default: develop).
          Override when merging PRs into an epic integration branch.

  --include-checkpointed
          Discovery only. Include PRs labeled human-checkpoint-required in the
          candidate output after protocol-level confirmation. Merge mode still
          refuses that label until checkpoint satisfaction evidence removes it.
EOF
  exit 2
}

is_nonnegative_integer() {
  case "${1:-}" in
    ''|*[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

run_with_timeout() {
  local seconds="$1"
  shift

  local output_file pid start now status
  output_file="$(mktemp)"
  "$@" >"$output_file" 2>/dev/null &
  pid=$!
  start="$(date +%s)"

  while kill -0 "$pid" 2>/dev/null; do
    now="$(date +%s)"
    if [ $((now - start)) -ge "$seconds" ]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      rm -f "$output_file"
      return 124
    fi
    sleep 1
  done

  status=0
  wait "$pid" || status=$?
  cat "$output_file"
  rm -f "$output_file"
  return "$status"
}

emit_recheck_record() {
  jq -cn \
    --arg record_type "$1" \
    --arg pr "$2" \
    --arg original_index "$3" \
    --arg invalidating_sibling_pr "$4" \
    --arg base_ref "$5" \
    --arg head_ref "$6" \
    --arg merge_state "$7" \
    --arg checks_state "$8" \
    --arg classification "$9" \
    --arg retryable "${10}" \
    --arg attempts "${11}" \
    --arg deadline_seconds "${12}" \
    --arg outcome "${13}" \
    --arg reason "${14}" \
    --arg head_sha "${15:-}" \
    --arg reviewed_head_sha "${16:-}" '
      def maybe_number:
        if . == "" or . == "null" then null
        elif test("^[0-9]+$") then tonumber
        else null end;
      def maybe_string:
        if . == "" or . == "null" then null else . end;
      # What a hold means for the runner, derived from the reason so every
      # consumer reads one vocabulary (#1558). A new head voids every verdict
      # computed against the old one; a dirty PR will get a new head once its
      # conflict is resolved, so the re-verification requirement is the same —
      # it just comes one step later. An unreadable head is treated the same
      # as a changed one: the caller cannot prove the head still matches the
      # reviewed SHA, so it must not read as "nothing to re-verify".
      def verdicts_voided:
        if $reason == "head_sha_changed" or $reason == "head_sha_unavailable"
        then ["reviewer_loop", "ci", "risk_classification", "delegated_gate"]
        else [] end;
      def non_clean_state: ($merge_state | IN("DIRTY", "BLOCKED", "BEHIND", "UNSTABLE", "HAS_HOOKS"));
      def required_action:
        # A moved head that is ALSO unmergeable needs the conflict resolved
        # first; re-verifying alone would leave it blocked.
        if ($reason == "head_sha_changed" or $reason == "head_sha_unavailable") and non_clean_state then "resolve_conflict_then_reverify"
        elif $reason == "head_sha_changed" or $reason == "head_sha_unavailable" then "reverify_at_current_head"
        elif $reason == "merge_state_non_clean" then "resolve_conflict_then_reverify"
        elif $reason == "checks_failed" then "fix_ci_then_reverify"
        else null end;
      {
        record_type: $record_type,
        pr: ($pr | maybe_number),
        original_index: ($original_index | maybe_number),
        invalidating_sibling_pr: ($invalidating_sibling_pr | maybe_number),
        base_ref: ($base_ref | maybe_string),
        head_ref: ($head_ref | maybe_string),
        merge_state: ($merge_state | maybe_string),
        checks_state: ($checks_state | maybe_string),
        classification: $classification,
        retryable: ($retryable == "true"),
        attempts: ($attempts | tonumber),
        deadline_seconds: ($deadline_seconds | maybe_number),
        outcome: $outcome,
        reason: $reason,
        head_sha: ($head_sha | maybe_string),
        reviewed_head_sha: ($reviewed_head_sha | maybe_string),
        verdicts_voided: verdicts_voided,
        required_action: required_action
      }'
}

# annotate_hold_comment <pr> <record-json> [held-by]
#
# Puts the hold on the PR itself (#1558 AC-4): one marker comment, created
# once and then updated in place, so the PR page says why it is held, which
# sibling invalidated it, what head it is at, and what must be re-verified
# before any merge decision. Prints created|updated|failed:<why>.
budget_hold_write() {
  local pr="$1" body="$2" marker="$3" binding repo step body_file status=0
  shift 3
  [ -n "${WORKFLOW_MERGE_BUDGET_SESSION:-}" ] || { echo "Hold write requires merge session" >&2; return 2; }
  repo="$(repo_slug)" || return 2
  local step_args=()
  [ -z "${WORKFLOW_MERGE_BUDGET_STEP:-}" ] || step_args+=(--step "$WORKFLOW_MERGE_BUDGET_STEP")
  binding="$(workflow_merge_budget_helper check --session "$WORKFLOW_MERGE_BUDGET_SESSION" \
    --repo "$repo" --pr "$pr" --phase hold --audit-target "$pr" --audit-repo "$repo" --marker "$marker" \
    ${step_args[@]+"${step_args[@]}"})" || return 2
  step="$(printf '%s' "$binding" | jq -er '.stepId')" || return 2
  body_file="$(mktemp "$(dirname "$WORKFLOW_MERGE_BUDGET_SESSION")/hold-body.XXXXXX")" || return 2
  printf '%s' "$body" >"$body_file"
  workflow_merge_budget_helper run-step --session "$WORKFLOW_MERGE_BUDGET_SESSION" --repo "$repo" \
    --pr "$pr" --phase hold --step "$step" --expected-file "$body_file" -- "$@" >/dev/null || status=$?
  rm -f -- "$body_file"
  return "$status"
}

annotate_hold_comment() {
  local pr="$1"
  local record="$2"
  local held_by="${3:-batch-merge.sh recheck-remaining}"
  local marker='<!-- batch-merge-hold:v1 -->'
  local body existing_id status

  body="$(printf '%s\n' "$record" | jq -r --arg marker "$marker" --arg held_by "$held_by" --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    def sha: if . == null or . == "" then "unknown" else . end;
    def list: if length == 0 then "none" else join(", ") end;
    [ $marker,
      "### Batch merge hold",
      "",
      "**Held:** `" + (.reason // "unknown") + "` (recorded by " + $held_by + ")",
      "**Invalidating sibling:** " + (if .invalidating_sibling_pr then "#" + (.invalidating_sibling_pr | tostring) + " (merged)" else "none" end),
      "**Head now:** `" + (.head_sha | sha) + "` — **reviewed head:** `" + (.reviewed_head_sha | sha) + "`",
      "**Merge state:** " + (.merge_state // "unknown") + " — **checks:** " + (.checks_state // "unknown"),
      "**Verdicts void at this head:** " + ((.verdicts_voided // []) | list),
      "**Required before any merge decision:** `" + (.required_action // "none") + "`",
      "",
      "_Recorded at " + $ts + "; updated in place on every recheck. A held PR is not a parked PR: keep it conflict-free and re-verify the reviewer loop, CI, risk classification and the delegated gate at the current head before any merge decision (#1558). Normal implementation PRs should use `changelog.d/` fragments, but if the only conflicting file is legacy direct `CHANGELOG.md` AND this head already has a clean verdict and green CI, `batch-merge.sh merge` resolves it at merge time without moving this head (Protocol 94 Step 4.3); a conflicting PR gets no `pull_request` CI, so any further push must resolve the conflict on the branch first. Check with `git merge-tree --write-tree --name-only origin/<base> origin/<head>`._"
    ] | join("\n")' 2>/dev/null)" || { printf 'failed:render\n'; return 0; }

  # Look up separately from filtering so a real gh api failure (auth,
  # network, rate limit) is reported as failed:lookup instead of being read
  # as "no existing comment", which would create a duplicate on every
  # subsequent recheck instead of updating the one hold comment in place.
  local comments_raw
  if ! comments_raw="$(gh api --paginate "repos/{owner}/{repo}/issues/${pr}/comments?per_page=100" 2>/dev/null)"; then
    printf 'failed:lookup\n'
    return 0
  fi
  existing_id="$(printf '%s\n' "$comments_raw" | jq -r --arg marker "$marker" \
    '[.[] | select((.body // "") | contains($marker))] | last | .id // empty' 2>/dev/null | tail -n 1)"
  status=0
  if [ -n "$existing_id" ]; then
    budget_hold_write "$pr" "$body" "$marker" gh api "repos/{owner}/{repo}/issues/comments/${existing_id}" -X PATCH -f body="$body" || status=$?
    [ "$status" -eq 0 ] && { printf 'updated\n'; return 0; }
    printf 'failed:update\n'
    return 0
  fi
  budget_hold_write "$pr" "$body" "$marker" gh api "repos/{owner}/{repo}/issues/${pr}/comments" -f body="$body" || status=$?
  [ "$status" -eq 0 ] && { printf 'created\n'; return 0; }
  printf 'failed:create\n'
}

# annotate_hold_lifted <pr> — when a previously held PR rechecks clean, the
# marker comment must not keep saying it is held. Appends a "hold lifted" line
# in place. Prints lifted | none (no marker comment to update) | failed:<why>.
annotate_hold_lifted() {
  local pr="$1"
  local marker='<!-- batch-merge-hold:v1 -->'
  local existing_json existing_id body status
  existing_json="$(gh api --paginate "repos/{owner}/{repo}/issues/${pr}/comments?per_page=100" 2>/dev/null)" || { printf 'failed:lookup\n'; return 0; }
  existing_id="$(printf '%s\n' "$existing_json" | jq -r --arg marker "$marker" '[.[] | select((.body // "") | contains($marker))] | last | .id // empty' 2>/dev/null | tail -n 1)"
  [ -n "$existing_id" ] || { printf 'none\n'; return 0; }
  body="$(gh api "repos/{owner}/{repo}/issues/comments/${existing_id}" --jq '.body' 2>/dev/null)" || { printf 'failed:lookup\n'; return 0; }
  case "$body" in *"**Hold lifted**"*) printf 'lifted\n'; return 0 ;; esac
  body="$(printf '%s\n\n**Hold lifted** at %s: rechecked clean after the latest sibling merge; the verdicts recorded above no longer describe this PR.\n' "$body" "$(date -u +%Y-%m-%dT%H:%M:%SZ)")"
  status=0
  budget_hold_write "$pr" "$body" "$marker" gh api "repos/{owner}/{repo}/issues/comments/${existing_id}" -X PATCH -f body="$body" || status=$?
  [ "$status" -eq 0 ] && { printf 'lifted\n'; return 0; }
  printf 'failed:update\n'
}

# emit_remaining_pr_record <args as emit_recheck_record> — emits a remaining_pr
# record and, when --annotate is in force, keeps the PR's hold comment current:
# a hold caused by a sibling merge (head moved, conflict, failed checks) is
# written onto the PR; a PR that rechecks clean gets its existing hold lifted.
# Label and draft holds are not annotated — they describe the PR's own stage,
# not a sibling's effect on it, and the orchestrator already reports them.
# The result lands in the record's `annotation` field so nothing is computed
# and then dropped.
emit_remaining_pr_record() {
  local record annotation
  record="$(emit_recheck_record "$@")"
  if [ "${RECHECK_ANNOTATE:-false}" = "true" ]; then
    local classification reason pr
    classification="$(printf '%s\n' "$record" | jq -r '.classification')"
    reason="$(printf '%s\n' "$record" | jq -r '.reason')"
    pr="$(printf '%s\n' "$record" | jq -r '.pr')"
    if [ "$classification" = "clean" ]; then
      annotation="$(annotate_hold_lifted "$pr")"
      record="$(printf '%s\n' "$record" | jq -c --arg a "$annotation" '.annotation = $a')"
    elif [ "$classification" = "merge_blocked" ]; then
      case "$reason" in
        head_sha_changed|head_sha_unavailable|merge_state_non_clean|checks_failed) ;;
        *) printf '%s\n' "$record"; return 0 ;;
      esac
      annotation="$(annotate_hold_comment "$pr" "$record")"
      # -c is mandatory: this record is printed straight to stdout as a JSONL
      # line (Protocol 94 Step 4.5 parses one JSON object per line). Without
      # it jq pretty-prints the object across ~20 lines and corrupts the
      # stream for every consumer downstream of --annotate.
      record="$(printf '%s\n' "$record" | jq -c --arg a "$annotation" '.annotation = $a')"
    fi
  fi
  printf '%s\n' "$record"
}

emit_recheck_error() {
  emit_recheck_record \
    "error" \
    "null" \
    "null" \
    "${1:-null}" \
    "null" \
    "null" \
    "null" \
    "null" \
    "helper_failed" \
    "false" \
    "0" \
    "${2:-null}" \
    "error" \
    "$3"
}

die() {
  echo "ERROR: $*" >&2
  exit 2
}

# _list_has_exact_line <needle> <haystack>
#
# Returns 0 (true) when the newline-separated <haystack> contains a line
# exactly equal to <needle>, 1 otherwise.
#
# Why this exists instead of `producer | grep -q needle`: under
# `set -o pipefail` (enabled at the top of this script), a `cmd | grep -q`
# pipeline is racy. `grep -q` exits as soon as it finds its first match,
# closing its stdin (the pipe's read end) while `cmd` may still be writing
# more output. That kills `cmd` with SIGPIPE, so `cmd` itself exits non-zero
# (128+SIGPIPE) even though it did nothing wrong and `grep` genuinely found a
# match. Bash's pipefail exit-status rule ("last command, scanning
# right-to-left, to exit non-zero") then reports the *pipeline* as failed —
# even though grep's own exit status was 0 (match found) — because it finds
# `cmd`'s non-zero SIGPIPE exit before it finds grep's exit. The failure is
# therefore data- and timing-dependent: it only reproduces when `cmd` still
# has buffered output left to write at the moment `grep -q` finds its match,
# which is why the bug in #1516 was intermittent rather than deterministic.
#
# The fix here is to never let a downstream consumer's early exit signal an
# upstream producer at all: capture the producer's full output into a plain
# bash variable first (a `$(...)` command substitution always drains its
# command to completion — nothing downstream can close its pipe early), then
# match against that variable with pure bash string comparison (`case`, no
# subprocess, no pipe, nothing to SIGPIPE). Because there is no pipe on the
# matching side, this construction cannot reintroduce the race regardless of
# how large the haystack is or how early the needle appears in it.
#
# Constraint: <needle> must not itself contain a literal newline, or the
# `$'\n'"$needle"$'\n'` pattern would need an embedded newline in the exact
# position the haystack's line separators appear, which the glob match above
# does not attempt to satisfy. Every call site passes a hardcoded, newline-
# free literal (a label name or "CHANGELOG.md"), so this is a documented
# caller contract, not a runtime check.
_list_has_exact_line() {
  local needle="$1" haystack="$2"
  case $'\n'"$haystack"$'\n' in
    *$'\n'"$needle"$'\n'*) return 0 ;;
    *) return 1 ;;
  esac
}

# Fetch PR metadata from GitHub for a given PR number.
# Prints key=value lines (prefixed with "PR_") to stdout.
fetch_pr_meta() {
  local pr_num="$1"

  local json
  json="$(gh pr view "$pr_num" \
    --json number,title,headRefName,headRefOid,baseRefName,labels,createdAt,isDraft \
    2>/dev/null)" || {
    echo "FETCH_ERROR=could not fetch PR #${pr_num}" >&2
    return 1
  }

  local number title branch head_sha base created_at labels_csv label_lines ready_label is_draft has_needs_fixes has_human_checkpoint

  number="$(printf '%s' "$json" | jq -r '.number')"
  title="$(printf '%s' "$json" | jq -r '.title')"
  branch="$(printf '%s' "$json" | jq -r '.headRefName')"
  head_sha="$(printf '%s' "$json" | jq -r '.headRefOid // ""')"
  base="$(printf '%s' "$json" | jq -r '.baseRefName')"
  created_at="$(printf '%s' "$json" | jq -r '.createdAt')"
  labels_csv="$(printf '%s' "$json" | jq -r '[.labels[].name] | join(",")')"
  is_draft="$(printf '%s' "$json" | jq -r '.isDraft')"

  # Capture the full label list once, then match against it with pure bash
  # (see _list_has_exact_line above). The original `jq | grep -q` shape here
  # had the same SIGPIPE race as the CHANGELOG check below: jq streams one
  # label per line, and grep -q closing the pipe after its match can kill jq
  # with SIGPIPE before it finishes writing the remaining labels.
  label_lines="$(printf '%s' "$json" | jq -r '.labels[].name')"
  if _list_has_exact_line 'ready-for-human-review' "$label_lines"; then
    ready_label="true"
  else
    ready_label="false"
  fi
  if _list_has_exact_line 'needs-fixes' "$label_lines"; then
    has_needs_fixes="true"
  else
    has_needs_fixes="false"
  fi
  if _list_has_exact_line 'human-checkpoint-required' "$label_lines"; then
    has_human_checkpoint="true"
  else
    has_human_checkpoint="false"
  fi

  # Check whether the PR diff touches CHANGELOG.md. This remains a merge-order
  # signal for legacy direct changelog edits; normal implementation PRs should
  # carry changelog.d fragments instead. Capture the full file list first (see
  # _list_has_exact_line above) so a match never races the `gh pr diff` producer
  # via a `| grep -q` pipe. Also distinguish a genuine `gh` failure from
  # "CHANGELOG.md legitimately not in the diff": both used to collapse to
  # has_changelog=false silently, so a transient `gh` outage could be
  # misreported as a real "no CHANGELOG entry" finding.
  local has_changelog="false"
  local diff_files diff_exit=0
  diff_files="$(gh pr diff --name-only "$pr_num" 2>/dev/null)" || diff_exit=$?
  if [ "$diff_exit" -ne 0 ]; then
    # fd 3, not fd 2: see the `exec 3>&2` comment near the top of this file.
    # cmd_discover captures fetch_pr_meta's combined stdout+stderr locally to
    # cache and replay the KEY=VALUE metadata block; fd 2 would leak this
    # diagnostic into that block instead of reaching real stderr.
    echo "WARNING: gh pr diff failed for PR #${pr_num} (exit ${diff_exit}) — cannot determine whether CHANGELOG.md is in the diff; reporting PR_HAS_CHANGELOG=false" >&3
  elif _list_has_exact_line 'CHANGELOG.md' "$diff_files"; then
    has_changelog="true"
  fi

  print_kv PR_NUMBER         "$number"
  print_kv_escaped PR_TITLE  "$title"
  print_kv PR_BRANCH         "$branch"
  print_kv PR_HEAD_SHA       "$head_sha"
  print_kv PR_BASE           "$base"
  print_kv PR_LABELS         "$labels_csv"
  print_kv PR_READY_LABEL    "$ready_label"
  print_kv PR_IS_DRAFT       "$is_draft"
  print_kv PR_HAS_NEEDS_FIXES "$has_needs_fixes"
  print_kv PR_HAS_HUMAN_CHECKPOINT "$has_human_checkpoint"
  print_kv PR_HAS_CHANGELOG  "$has_changelog"
  print_kv PR_CREATED_AT     "$created_at"
}

# ---------------------------------------------------------------------------
# Command: discover
# ---------------------------------------------------------------------------

cmd_discover() {
  local explicit_prs=""
  local include_checkpointed="false"

  while [ $# -gt 0 ]; do
    case "$1" in
      --include-checkpointed)
        include_checkpointed="true"
        shift
        ;;
      --prs)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--prs requires a comma-separated value (e.g. --prs 101,102)"
        explicit_prs="$2"
        shift 2
        ;;
      --base)
        # Per-subcommand --base overrides the global TARGET_BASE (and env var).
        [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--base requires a branch name"
        TARGET_BASE="$2"
        shift 2
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
  done

  require_gh

  # Temp files for bash 3 compatibility (no mapfile/readarray available).
  # Each PR's metadata is cached from the single fetch call so the output loop
  # reads from the cache instead of re-fetching — avoids double API calls and
  # ensures DISCOVERY_RESULT=found is never emitted before all output is ready.
  local pr_list_file no_changelog_file changelog_file meta_cache_dir
  pr_list_file="$(mktemp)"
  no_changelog_file="$(mktemp)"
  changelog_file="$(mktemp)"
  meta_cache_dir="$(mktemp -d)"
  # Single trap covers all temp files/dirs.
  # shellcheck disable=SC2064
  trap "rm -rf '$pr_list_file' '$no_changelog_file' '$changelog_file' '$meta_cache_dir'" EXIT INT TERM

  if [ -n "$explicit_prs" ]; then
    # Parse comma-separated list; strip leading '#' and validate numeric.
    local -a _pr_tokens
    IFS=',' read -r -a _pr_tokens <<< "$explicit_prs"
    for raw in "${_pr_tokens[@]}"; do
      local pr_id="${raw#\#}"
      # Reject non-numeric tokens to prevent path traversal via cache file names.
      case "$pr_id" in
        ''|*[!0-9]*) die "Invalid PR number '${pr_id}' — must be a positive integer" ;;
      esac
      printf '%s\n' "$pr_id" >> "$pr_list_file"
    done
  else
    # Auto-discover PRs labeled ready-for-human-review targeting TARGET_BASE.
    # Distinguish a real API failure (exit non-zero + no output) from an
    # empty result (exit 0 + no output) so API errors are not silently
    # treated as DISCOVERY_RESULT=none.
    local gh_exit=0
    gh pr list \
      --base "$TARGET_BASE" \
      --label "ready-for-human-review" \
      --state open \
      --json number \
      --jq '.[].number' \
      2>/dev/null > "$pr_list_file" || gh_exit=$?
    if [ "$gh_exit" -ne 0 ] && [ ! -s "$pr_list_file" ]; then
      die "gh pr list failed (exit ${gh_exit}) — check gh authentication and network connectivity"
    fi
  fi

  if [ ! -s "$pr_list_file" ]; then
    print_kv DISCOVERY_RESULT "none"
    return 0
  fi

  # Fetch metadata once per PR.  Cache the result so the output loop can reuse
  # it without a second API call.  Defer DISCOVERY_RESULT until after filtering
  # so a list that is entirely filtered out emits =none, not a misleading =found
  # with zero PR blocks.
  while IFS= read -r pr_num; do
    [ -z "$pr_num" ] && continue

    local meta
    if ! meta="$(fetch_pr_meta "$pr_num" 2>&1)"; then
      if [ -n "$explicit_prs" ]; then
        die "could not fetch metadata for explicitly requested PR #${pr_num}; aborting explicit batch discovery"
      fi
      echo "WARNING: skipping PR #${pr_num} — could not fetch metadata" >&2
      continue
    fi

    local base has_changelog is_draft has_needs_fixes has_human_checkpoint
    base="$(printf '%s\n' "$meta" | awk -F'=' '$1=="PR_BASE"{print $2}')"
    has_changelog="$(printf '%s\n' "$meta" | awk -F'=' '$1=="PR_HAS_CHANGELOG"{print $2}')"
    is_draft="$(printf '%s\n' "$meta" | awk -F'=' '$1=="PR_IS_DRAFT"{print $2}')"
    has_needs_fixes="$(printf '%s\n' "$meta" | awk -F'=' '$1=="PR_HAS_NEEDS_FIXES"{print $2}')"
    has_human_checkpoint="$(printf '%s\n' "$meta" | awk -F'=' '$1=="PR_HAS_HUMAN_CHECKPOINT"{print $2}')"

    # Filter: only target develop (explicit mode may include any PR numbers)
    if [ "$base" != "$TARGET_BASE" ]; then
      echo "WARNING: PR #${pr_num} targets '${base}', not '${TARGET_BASE}' — skipping" >&2
      continue
    fi

    # Filter: skip draft PRs (not ready for merge regardless of label)
    if [ "$is_draft" = "true" ]; then
      echo "WARNING: PR #${pr_num} is a draft — skipping" >&2
      continue
    fi

    # Filter: skip PRs labeled needs-fixes (review cycle not complete)
    if [ "$has_needs_fixes" = "true" ]; then
      echo "WARNING: PR #${pr_num} is labeled needs-fixes — skipping" >&2
      continue
    fi

    # Filter: skip unsatisfied human checkpoints unless the caller has already
    # completed the protocol-level checkpoint confirmation path. Merge mode has
    # a second hard guard and will still refuse a stale checkpoint label.
    if [ "$has_human_checkpoint" = "true" ] && [ "$include_checkpointed" != "true" ]; then
      echo "WARNING: PR #${pr_num} is labeled human-checkpoint-required — skipping until the named checkpoint is satisfied or waived and labels are synced" >&2
      continue
    fi

    # Cache metadata to avoid a second API call during output.
    printf '%s\n' "$meta" > "${meta_cache_dir}/${pr_num}.meta"

    if [ "$has_changelog" = "true" ]; then
      printf '%s\n' "$pr_num" >> "$changelog_file"
    else
      printf '%s\n' "$pr_num" >> "$no_changelog_file"
    fi
  done < "$pr_list_file"

  # If every PR was filtered out, report none.
  if [ ! -s "$no_changelog_file" ] && [ ! -s "$changelog_file" ]; then
    print_kv DISCOVERY_RESULT "none"
    return 0
  fi

  print_kv DISCOVERY_RESULT "found"

  # Emit ordered output: non-CHANGELOG PRs first (sorted numerically),
  # then CHANGELOG PRs (sorted numerically).  Read from cache — no re-fetch.
  local order=0

  for group_file in "$no_changelog_file" "$changelog_file"; do
    [ -s "$group_file" ] || continue
    while IFS= read -r pr_num; do
      [ -z "$pr_num" ] && continue
      local cache_file="${meta_cache_dir}/${pr_num}.meta"
      if [ ! -f "$cache_file" ]; then
        echo "WARNING: no cached metadata for PR #${pr_num} — skipping output" >&2
        continue
      fi
      order=$((order + 1))
      cat "$cache_file"
      print_kv PR_ORDER "$order"
      echo "---"
    done < <(sort -n "$group_file")
  done
}

# ---------------------------------------------------------------------------
# Command: recheck-remaining
# ---------------------------------------------------------------------------

normalize_checks_state() {
  local json="$1"
  # Superseded runs are collapsed by the shared definition in workflow-lib.sh
  # (#1559); this function only classifies the latest run per check.
  printf '%s\n' "$json" | jq -r "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
    def check_name: (.name // .context // .workflowName // "");
    def state:
      if .__typename == "StatusContext" then ((.state // "") | ascii_downcase)
      else
        (((.status // "") | ascii_downcase) + ":" + ((.conclusion // "") | ascii_downcase))
      end;
    (.statusCheckRollup // []) as $checks |
    (
      $checks
      | dedupe_status_check_rollup
      | map(select((check_name | test("^E2E regression \\(placeholder\\)$") | not)))
    ) as $required |
    if ($checks | length) == 0 then "pending"
    elif ($required | length) == 0 then "pending"
    elif ($required | any(.[]; (state | test("failure|error|cancelled|timed_out|action_required|startup_failure")))) then "failure"
    elif ($required | any(.[]; (state | test("pending|queued|in_progress|waiting|requested|expected")))) then "pending"
    elif ($required | all(.[]; (state | test("success|completed:success|completed:skipped|completed:neutral")))) then "success"
    else "unknown" end
  ' 2>/dev/null
}

list_contains_number() {
  local csv="$1"
  local needle="$2"
  local token
  [ -n "$needle" ] || return 1
  needle="${needle#\#}"
  csv="${csv},"
  while [ -n "$csv" ]; do
    token="${csv%%,*}"
    csv="${csv#*,}"
    token="$(printf '%s' "$token" | tr -d '[:space:]')"
    token="${token#\#}"
    if [ "$token" = "$needle" ]; then
      return 0
    fi
  done
  return 1
}

classify_recheck_json() {
  local json="$1"
  local bound_exhausted="$2"
  local pr_num="${3:-}"
  local approved_unready_prs="${4:-}"

  local state is_draft base_ref merge_state checks_state labels_type checks_type
  state="$(printf '%s\n' "$json" | jq -r '.state // ""' 2>/dev/null)" || return 1
  is_draft="$(printf '%s\n' "$json" | jq -r 'if has("isDraft") then (.isDraft | tostring) else "" end' 2>/dev/null)" || return 1
  base_ref="$(printf '%s\n' "$json" | jq -r '.baseRefName // ""' 2>/dev/null)" || return 1
  merge_state="$(printf '%s\n' "$json" | jq -r '.mergeStateStatus // ""' 2>/dev/null)" || return 1
  checks_state="$(normalize_checks_state "$json")" || return 1
  labels_type="$(printf '%s\n' "$json" | jq -r 'if has("labels") then (.labels | type) else "" end' 2>/dev/null)" || return 1
  checks_type="$(printf '%s\n' "$json" | jq -r 'if has("statusCheckRollup") then (.statusCheckRollup | type) else "" end' 2>/dev/null)" || return 1

  if [ -z "$state" ] || [ -z "$is_draft" ] || [ -z "$base_ref" ] ||
     [ "$labels_type" != "array" ] || [ "$checks_type" != "array" ]; then
    printf 'helper_failed|false|error|missing_required_field|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
    return 0
  fi

  if [ "$state" != "OPEN" ]; then
    printf 'merge_blocked|false|hold|pr_not_open|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
    return 0
  fi
  if [ "$is_draft" = "true" ]; then
    printf 'merge_blocked|false|hold|draft_pr|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
    return 0
  fi
  if ! printf '%s\n' "$json" | jq -e '.labels[].name | select(. == "ready-for-human-review")' >/dev/null 2>&1 &&
     ! list_contains_number "$approved_unready_prs" "$pr_num"; then
    printf 'merge_blocked|false|hold|label_gate_failed|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
    return 0
  fi
  if printf '%s\n' "$json" | jq -e '.labels[].name | select(. == "needs-fixes" or . == "do-not-merge" or . == "human-checkpoint-required")' >/dev/null 2>&1; then
    printf 'merge_blocked|false|hold|label_gate_failed|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
    return 0
  fi
  if [ "$base_ref" != "$TARGET_BASE" ]; then
    printf 'merge_blocked|false|hold|base_ref_mismatch|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
    return 0
  fi
  case "$merge_state" in
    DIRTY|BLOCKED|BEHIND|UNSTABLE|HAS_HOOKS)
      printf 'merge_blocked|false|hold|merge_state_non_clean|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
      return 0
      ;;
  esac
  if [ "$checks_state" = "failure" ]; then
    printf 'merge_blocked|false|hold|checks_failed|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
    return 0
  fi
  if [ "$checks_state" = "pending" ] || [ "$checks_state" = "unknown" ]; then
    if [ -n "$bound_exhausted" ]; then
      printf 'merge_blocked|false|hold|%s|%s|%s|%s\n' "$bound_exhausted" "$base_ref" "$merge_state" "$checks_state"
    else
      printf 'retryable|true|hold|checks_not_settled|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
    fi
    return 0
  fi

  case "$merge_state" in
    CLEAN)
      printf 'clean|false|continue|refreshed_clean|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
      ;;
    ""|UNKNOWN)
      if [ -n "$bound_exhausted" ]; then
        printf 'merge_blocked|false|hold|%s|%s|%s|%s\n' "$bound_exhausted" "$base_ref" "$merge_state" "$checks_state"
      else
        printf 'retryable|true|hold|merge_state_unknown|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
      fi
      ;;
    *)
      printf 'helper_failed|false|error|unclassified_state|%s|%s|%s\n' "$base_ref" "$merge_state" "$checks_state"
      ;;
  esac
}

# Command: annotate-hold (#1558 AC-3/AC-4)
# Record a hold on the PR itself for holds that happen outside a recheck —
# a risk-guardrail hold, a human hold — using the same marker comment that
# recheck-remaining --annotate maintains, so one comment on the PR always
# carries the current hold state.
cmd_annotate_hold() {
  local pr="" reason="" held_by="" sibling="" head_sha="" record annotation
  while [ $# -gt 0 ]; do
    case "$1" in
      --merge-step) [ $# -ge 2 ] || die "--merge-step requires a value"; export WORKFLOW_MERGE_BUDGET_STEP="$2"; shift 2 ;;
      --pr) [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--pr requires a PR number"; pr="${2#\#}"; shift 2 ;;
      --reason) [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--reason requires a value"; reason="$2"; shift 2 ;;
      --held-by) [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--held-by requires a value"; held_by="$2"; shift 2 ;;
      --invalidating-sibling) [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--invalidating-sibling requires a PR number"; sibling="${2#\#}"; shift 2 ;;
      --head-sha) [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--head-sha requires a commit SHA"; head_sha="$2"; shift 2 ;;
      --base) [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--base requires a branch"; TARGET_BASE="$2"; shift 2 ;;
      *) die "Unknown annotate-hold argument: $1" ;;
    esac
  done
  case "$pr" in ''|*[!0-9]*) die "--pr must be a PR number" ;; esac
  [ -n "$reason" ] || die "--reason is required"
  case "$reason" in *[!A-Za-z0-9_.:/-]*|'') die "--reason must be a single token such as risk_guardrail_hold or human_hold (letters, digits, _ . : / -)" ;; esac
  if [ -n "$sibling" ]; then case "$sibling" in *[!0-9]*) die "--invalidating-sibling must be a PR number" ;; esac; fi
  if [ -n "$head_sha" ] && ! [[ "$head_sha" =~ ^[0-9a-f]{40}$ ]]; then die "--head-sha must be a 40-character lowercase commit SHA"; fi
  require_gh
  local merge_state="null" checks_state="null" pr_json
  if [ -z "$head_sha" ]; then
    pr_json="$(gh pr view "$pr" --json headRefOid,mergeStateStatus,statusCheckRollup 2>/dev/null)" || die "Could not read PR #${pr}"
    head_sha="$(printf '%s\n' "$pr_json" | jq -r '.headRefOid // ""')"
    merge_state="$(printf '%s\n' "$pr_json" | jq -r '.mergeStateStatus // "null"')"
    checks_state="$(normalize_checks_state "$pr_json" 2>/dev/null)" || checks_state="null"
  fi
  record="$(emit_recheck_record "hold" "$pr" "" "${sibling:-null}" "null" "null" "$merge_state" "$checks_state" "merge_blocked" "false" "0" "null" "hold" "$reason" "$head_sha" "")"
  # A held PR's verdicts are not void yet — but it must be kept conflict-free
  # and re-verified at whatever head it has when the hold lifts.
  record="$(printf '%s\n' "$record" | jq -c '.required_action = "keep_conflict_free_then_reverify_before_merge"')"
  annotation="$(annotate_hold_comment "$pr" "$record" "${held_by:-batch-merge.sh annotate-hold}")"
  print_kv PR "$pr"
  print_kv HOLD_REASON "$reason"
  print_kv HEAD_SHA "$head_sha"
  print_kv ANNOTATE_RESULT "$annotation"
  case "$annotation" in failed:*) return 1 ;; esac
  return 0
}

cmd_recheck_remaining() {
  local explicit_prs=""
  local after_merged_pr=""
  local approved_unready_prs="${BATCH_MERGE_APPROVED_UNREADY_PRS:-}"
  local reviewed_head_shas=""
  local RECHECK_ANNOTATE="false"

  while [ $# -gt 0 ]; do
    case "$1" in
      --prs)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || {
          emit_recheck_error "null" "null" "invalid_pr_list"
          exit 2
        }
        explicit_prs="$2"
        shift 2
        ;;
      --after-merged-pr)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || {
          emit_recheck_error "null" "null" "missing_after_merged_pr"
          exit 2
        }
        after_merged_pr="$2"
        shift 2
        ;;
      --base)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || {
          emit_recheck_error "${after_merged_pr:-null}" "null" "missing_base"
          exit 2
        }
        TARGET_BASE="$2"
        shift 2
        ;;
      --approved-unready-prs)
        [ $# -ge 2 ] || {
          emit_recheck_error "${after_merged_pr:-null}" "null" "invalid_approved_unready_prs"
          exit 2
        }
        approved_unready_prs="$2"
        shift 2
        ;;
      --reviewed-head-shas)
        [ $# -ge 2 ] || {
          emit_recheck_error "${after_merged_pr:-null}" "null" "invalid_reviewed_head_shas"
          exit 2
        }
        reviewed_head_shas="$2"
        shift 2
        ;;
      --annotate)
        RECHECK_ANNOTATE="true"
        shift
        ;;
      *)
        emit_recheck_error "${after_merged_pr:-null}" "null" "invalid_argument"
        exit 2
        ;;
    esac
  done

  local attempts_limit sleep_seconds deadline_seconds
  attempts_limit="${BATCH_MERGE_RECHECK_ATTEMPTS:-3}"
  sleep_seconds="${BATCH_MERGE_RECHECK_SLEEP_SECONDS:-10}"
  deadline_seconds="${BATCH_MERGE_RECHECK_DEADLINE_SECONDS:-60}"
  if ! is_nonnegative_integer "$attempts_limit" || [ "$attempts_limit" -lt 1 ] ||
     ! is_nonnegative_integer "$sleep_seconds" ||
     ! is_nonnegative_integer "$deadline_seconds"; then
    emit_recheck_error "${after_merged_pr:-null}" "${deadline_seconds:-null}" "invalid_retry_config"
    exit 2
  fi

  case "$after_merged_pr" in
    ''|*[!0-9]*)
      emit_recheck_error "null" "$deadline_seconds" "missing_after_merged_pr"
      exit 2
      ;;
  esac
  if [ -z "$explicit_prs" ]; then
    emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_pr_list"
    exit 2
  fi
  case "$explicit_prs" in
    ,*|*,|*,,*)
      emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_pr_list"
      exit 2
      ;;
  esac
  if [ -n "$approved_unready_prs" ]; then
    case "$approved_unready_prs" in
      ,*|*,|*,,*)
        emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_approved_unready_prs"
        exit 2
        ;;
    esac
  fi

  require_gh

  local pr_file seen_file approved_seen_file
  pr_file="$(mktemp)"
  seen_file="$(mktemp)"
  approved_seen_file="$(mktemp)"
  # shellcheck disable=SC2064
  trap "rm -f '$pr_file' '$seen_file' '$approved_seen_file'" EXIT INT TERM

  local raw pr_id index=0
  IFS=',' read -r -a _recheck_tokens <<< "$explicit_prs"
  for raw in "${_recheck_tokens[@]}"; do
    pr_id="${raw#\#}"
    case "$pr_id" in
      ''|*[!0-9]*)
        emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_pr_list"
        exit 2
        ;;
    esac
    if grep -qx "$pr_id" "$seen_file"; then
      emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_pr_list"
      exit 2
    fi
    printf '%s\n' "$pr_id" >> "$seen_file"
    printf '%s\t%s\n' "$index" "$pr_id" >> "$pr_file"
    index=$((index + 1))
  done

  if [ -n "$approved_unready_prs" ]; then
    IFS=',' read -r -a _approved_unready_tokens <<< "$approved_unready_prs"
    for raw in "${_approved_unready_tokens[@]}"; do
      pr_id="${raw#\#}"
      case "$pr_id" in
        ''|*[!0-9]*)
          emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_approved_unready_prs"
          exit 2
          ;;
      esac
      if grep -qx "$pr_id" "$approved_seen_file"; then
        emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_approved_unready_prs"
        exit 2
      fi
      if ! grep -qx "$pr_id" "$seen_file"; then
        emit_recheck_error "$after_merged_pr" "$deadline_seconds" "approved_unready_pr_not_in_frozen_list"
        exit 2
      fi
      printf '%s\n' "$pr_id" >> "$approved_seen_file"
    done
  fi

  if ! grep -qx "$after_merged_pr" "$seen_file"; then
    emit_recheck_error "$after_merged_pr" "$deadline_seconds" "after_merged_pr_not_in_frozen_list"
    exit 2
  fi

  # --reviewed-head-shas: <pr>:<40-hex-sha>,... — each PR must be in the
  # frozen list. The SHA is the head the PR's verdicts were produced at.
  local reviewed_file
  reviewed_file="$(mktemp)"
  # shellcheck disable=SC2064
  trap "rm -f '$pr_file' '$seen_file' '$approved_seen_file' '$reviewed_file'" EXIT INT TERM
  if [ -n "$reviewed_head_shas" ]; then
    case "$reviewed_head_shas" in
      ,*|*,|*,,*)
        emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_reviewed_head_shas"
        exit 2
        ;;
    esac
    IFS=',' read -r -a _reviewed_tokens <<< "$reviewed_head_shas"
    for raw in "${_reviewed_tokens[@]}"; do
      raw="${raw#\#}"
      if ! [[ "$raw" =~ ^([0-9]+):([0-9a-f]{40})$ ]]; then
        emit_recheck_error "$after_merged_pr" "$deadline_seconds" "invalid_reviewed_head_shas"
        exit 2
      fi
      if ! grep -qx "${BASH_REMATCH[1]}" "$seen_file"; then
        emit_recheck_error "$after_merged_pr" "$deadline_seconds" "reviewed_head_sha_not_in_frozen_list"
        exit 2
      fi
      printf '%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" >> "$reviewed_file"
    done
    # A partial map is a silent bypass: an unbound PR skips the head
    # comparison and can recheck clean with every verdict stale. Require a
    # binding for every remaining PR in the frozen list.
    while IFS="$(printf '\t')" read -r _ri _rpr; do
      [ "$_rpr" = "$after_merged_pr" ] && continue
      if ! awk -F'\t' -v pr="$_rpr" '$1 == pr { found=1 } END { exit !found }' "$reviewed_file"; then
        emit_recheck_error "$after_merged_pr" "$deadline_seconds" "reviewed_head_sha_missing"
        exit 2
      fi
    done < "$pr_file"
    unset _ri _rpr
  fi

  while IFS="$(printf '\t')" read -r original_index pr_num; do
    [ "$pr_num" = "$after_merged_pr" ] && continue
    local reviewed_head_sha head_sha
    reviewed_head_sha="$(awk -F'\t' -v pr="$pr_num" '$1 == pr { print $2; exit }' "$reviewed_file")"
    head_sha=""

    local start_ts attempt json fetch_status classification_line bound_exhausted emitted
    start_ts="$(date +%s)"
    attempt=0
    classification_line=""
    emitted=""

    while [ "$attempt" -lt "$attempts_limit" ]; do
      local now elapsed remaining
      now="$(date +%s)"
      elapsed=$((now - start_ts))
      remaining=$((deadline_seconds - elapsed))
      if [ "$deadline_seconds" -gt 0 ] && [ "$remaining" -le 0 ]; then
        bound_exhausted="retry_deadline_exhausted"
        break
      fi
      [ "$deadline_seconds" -eq 0 ] && remaining=30

      attempt=$((attempt + 1))
      json=""
      fetch_status=0
      json="$(run_with_timeout "$remaining" gh pr view "$pr_num" --json number,state,isDraft,labels,baseRefName,headRefName,headRefOid,mergeStateStatus,statusCheckRollup)" || fetch_status=$?
      if [ "$fetch_status" -eq 124 ]; then
        bound_exhausted="retry_deadline_exhausted"
        break
      fi
      if [ "$fetch_status" -ne 0 ] || [ -z "$json" ]; then
        emit_recheck_record "error" "$pr_num" "$original_index" "$after_merged_pr" "null" "null" "null" "null" "helper_failed" "false" "$attempt" "$deadline_seconds" "error" "github_query_failed"
        exit 2
      fi
      if [ "$(printf '%s\n' "$json" | jq -r '.state // ""' 2>/dev/null || true)" = "MERGED" ]; then
        local merged_base_ref merged_head_ref merged_merge_state merged_checks_state
        merged_base_ref="$(printf '%s\n' "$json" | jq -r '.baseRefName // "null"' 2>/dev/null)" || merged_base_ref="null"
        merged_head_ref="$(printf '%s\n' "$json" | jq -r '.headRefName // "null"' 2>/dev/null)" || merged_head_ref="null"
        merged_merge_state="$(printf '%s\n' "$json" | jq -r '.mergeStateStatus // "UNKNOWN"' 2>/dev/null)" || merged_merge_state="UNKNOWN"
        merged_checks_state="$(normalize_checks_state "$json")" || merged_checks_state="unknown"
        emit_remaining_pr_record "remaining_pr" "$pr_num" "$original_index" "$after_merged_pr" "$merged_base_ref" "$merged_head_ref" "$merged_merge_state" "$merged_checks_state" "merge_blocked" "false" "$attempt" "$deadline_seconds" "hold" "already_merged"
        emitted="true"
        break
      fi

      # Head binding (#1558): a sibling merge that forced a conflict resolution
      # produces a new head, and every verdict — reviewer loop, CI, risk
      # classification, delegated gate — was computed against the old one.
      # A CLEAN merge state at a new head is not admission; it is a PR that
      # needs re-verification. Checked before classification so a pending CI
      # run at the new head is not retried into a false "clean".
      head_sha="$(printf '%s\n' "$json" | jq -r '.headRefOid // ""' 2>/dev/null)" || head_sha=""
      if [ -n "$reviewed_head_sha" ] && [ "$head_sha" != "$reviewed_head_sha" ]; then
        local hb_base_ref hb_head_ref hb_merge_state hb_checks_state hb_reason
        hb_base_ref="$(printf '%s\n' "$json" | jq -r '.baseRefName // "null"' 2>/dev/null)" || hb_base_ref="null"
        hb_head_ref="$(printf '%s\n' "$json" | jq -r '.headRefName // "null"' 2>/dev/null)" || hb_head_ref="null"
        hb_merge_state="$(printf '%s\n' "$json" | jq -r '.mergeStateStatus // "UNKNOWN"' 2>/dev/null)" || hb_merge_state="UNKNOWN"
        hb_checks_state="$(normalize_checks_state "$json")" || hb_checks_state="unknown"
        hb_reason="head_sha_changed"
        [ -n "$head_sha" ] || hb_reason="head_sha_unavailable"
        emit_remaining_pr_record "remaining_pr" "$pr_num" "$original_index" "$after_merged_pr" "$hb_base_ref" "$hb_head_ref" "$hb_merge_state" "$hb_checks_state" "merge_blocked" "false" "$attempt" "$deadline_seconds" "hold" "$hb_reason" "$head_sha" "$reviewed_head_sha"
        emitted="true"
        break
      fi

      if [ "$attempt" -ge "$attempts_limit" ]; then
        bound_exhausted="retry_attempts_exhausted"
      else
        bound_exhausted=""
      fi
      classification_line="$(classify_recheck_json "$json" "$bound_exhausted" "$pr_num" "$approved_unready_prs")" || {
        emit_recheck_record "error" "$pr_num" "$original_index" "$after_merged_pr" "null" "null" "null" "null" "helper_failed" "false" "$attempt" "$deadline_seconds" "error" "malformed_response"
        exit 2
      }

      local classification retryable outcome reason base_ref head_ref merge_state checks_state
      IFS='|' read -r classification retryable outcome reason base_ref merge_state checks_state <<< "$classification_line"
      head_ref="$(printf '%s\n' "$json" | jq -r '.headRefName // ""' 2>/dev/null)" || head_ref=""
      if [ "$classification" != "retryable" ]; then
        emit_remaining_pr_record "remaining_pr" "$pr_num" "$original_index" "$after_merged_pr" "$base_ref" "$head_ref" "$merge_state" "$checks_state" "$classification" "$retryable" "$attempt" "$deadline_seconds" "$outcome" "$reason" "$head_sha" "$reviewed_head_sha"
        emitted="true"
        if [ "$classification" = "helper_failed" ]; then
          exit 2
        fi
        break
      fi

      if [ "$attempt" -ge "$attempts_limit" ]; then
        emit_remaining_pr_record "remaining_pr" "$pr_num" "$original_index" "$after_merged_pr" "$base_ref" "$head_ref" "$merge_state" "$checks_state" "merge_blocked" "false" "$attempt" "$deadline_seconds" "hold" "retry_attempts_exhausted" "$head_sha" "$reviewed_head_sha"
        emitted="true"
        break
      fi

      now="$(date +%s)"
      elapsed=$((now - start_ts))
      remaining=$((deadline_seconds - elapsed))
      if [ "$deadline_seconds" -gt 0 ] && [ "$remaining" -le 0 ]; then
        emit_remaining_pr_record "remaining_pr" "$pr_num" "$original_index" "$after_merged_pr" "$base_ref" "$head_ref" "$merge_state" "$checks_state" "merge_blocked" "false" "$attempt" "$deadline_seconds" "hold" "retry_deadline_exhausted" "$head_sha" "$reviewed_head_sha"
        emitted="true"
        break
      fi
      if [ "$sleep_seconds" -gt 0 ]; then
        local sleep_for="$sleep_seconds"
        if [ "$deadline_seconds" -gt 0 ] && [ "$sleep_for" -gt "$remaining" ]; then
          sleep_for="$remaining"
        fi
        [ "$sleep_for" -gt 0 ] && sleep "$sleep_for"
      fi
    done

    if [ -z "$emitted" ]; then
      emit_remaining_pr_record "remaining_pr" "$pr_num" "$original_index" "$after_merged_pr" "null" "null" "UNKNOWN" "unknown" "merge_blocked" "false" "$attempt" "$deadline_seconds" "hold" "${bound_exhausted:-retry_deadline_exhausted}" "$head_sha" "$reviewed_head_sha"
    fi
  done < "$pr_file"

  local observation_json observation_status observation_timeout
  observation_timeout="$deadline_seconds"
  [ "$observation_timeout" -eq 0 ] && observation_timeout=30
  observation_status=0
  observation_json="$(run_with_timeout "$observation_timeout" gh pr list --base "$TARGET_BASE" --state open --json number,headRefName,baseRefName,mergeStateStatus,statusCheckRollup 2>/dev/null)" || observation_status=$?
  if [ "$observation_status" -ne 0 ]; then
    emit_recheck_error "$after_merged_pr" "$deadline_seconds" "github_query_failed"
    exit 2
  fi
  if [ -z "$observation_json" ]; then
    emit_recheck_error "$after_merged_pr" "$deadline_seconds" "malformed_response"
    exit 2
  fi
  if ! printf '%s\n' "$observation_json" | jq -e 'type == "array"' >/dev/null 2>&1; then
    emit_recheck_error "$after_merged_pr" "$deadline_seconds" "malformed_response"
    exit 2
  fi

  local observation_lines
  observation_lines="$(printf '%s\n' "$observation_json" | jq -c '.[]' 2>/dev/null)" || {
    emit_recheck_error "$after_merged_pr" "$deadline_seconds" "malformed_response"
    exit 2
  }

  local observation_lines_file
  observation_lines_file="$(mktemp)"
  printf '%s\n' "$observation_lines" > "$observation_lines_file"
  while IFS= read -r item; do
    [ -z "$item" ] && continue
    local observed_pr observed_base observed_head observed_merge observed_checks
    if ! printf '%s\n' "$item" | jq -e 'type == "object" and (.number | type == "number")' >/dev/null 2>&1; then
      rm -f "$observation_lines_file"
      emit_recheck_error "$after_merged_pr" "$deadline_seconds" "malformed_response"
      exit 2
    fi
    observed_pr="$(printf '%s\n' "$item" | jq -r '.number // ""')"
    [ -z "$observed_pr" ] && continue
    grep -qx "$observed_pr" "$seen_file" && continue
    observed_base="$(printf '%s\n' "$item" | jq -r '.baseRefName // "null"')"
    observed_head="$(printf '%s\n' "$item" | jq -r '.headRefName // "null"')"
    observed_merge="$(printf '%s\n' "$item" | jq -r '.mergeStateStatus // "null"')"
    observed_checks="$(normalize_checks_state "$item")" || observed_checks="unknown"
    emit_recheck_record "out_of_scope_observation" "$observed_pr" "null" "$after_merged_pr" "$observed_base" "$observed_head" "$observed_merge" "$observed_checks" "out_of_scope_observation" "false" "1" "$deadline_seconds" "observe" "not_in_frozen_scope"
  done < "$observation_lines_file"
  rm -f "$observation_lines_file"
}

# ---------------------------------------------------------------------------
# CHANGELOG deduplication helper
# ---------------------------------------------------------------------------
#
# consolidate_changelog_duplicates FILE
#
# Rewrites FILE in-place so that each ### sub-header (Added, Changed, etc.)
# appears at most once within any ## section.  When duplicates are detected,
# their bullet lists are merged under the first occurrence of that header,
# preserving the original section order.  Sections without duplicates pass
# through verbatim to guarantee idempotency on already-clean input.
#
# Returns 0 always (idempotent on already-clean input).

consolidate_changelog_duplicates() {
  local file="$1"
  [ -f "$file" ] || return 0

  # Run the deduplication via Python3 to avoid awk quoting complexity with
  # multi-line state.  Python3 is available on macOS (system) and all common
  # Linux distributions.
  #
  # Strategy: parse each ## section, collect ### sub-sections in order.
  # When a duplicate ### header is found, append its bullets to the first
  # occurrence and drop the duplicate header.  The original section order is
  # preserved (no reordering) — only sections with actual duplicates are
  # reconstructed; clean sections pass through verbatim.
  python3 - "$file" <<'PYEOF'
import sys, re, os, tempfile

filepath = sys.argv[1]
with open(filepath, "r") as fh:
    lines = fh.readlines()

result = []
i = 0
while i < len(lines):
    line = lines[i]
    # Detect ## section boundary
    if re.match(r'^## ', line):
        # Collect the full ## section (up to next ## or EOF)
        section_lines = [line]
        i += 1
        while i < len(lines) and not re.match(r'^## ', lines[i]):
            section_lines.append(lines[i])
            i += 1

        # Check whether this section has duplicate ### headers; pass through
        # verbatim if clean (idempotency guarantee for already-clean input).
        seen_check = {}
        has_dup = False
        for sl in section_lines[1:]:
            if re.match(r'^### ', sl):
                hdr = sl[4:].strip()
                if hdr in seen_check:
                    has_dup = True
                    break
                seen_check[hdr] = True
        if not has_dup:
            result.extend(section_lines)
            continue

        # Duplicates found — reconstruct this section merging duplicate bodies.
        # Each entry: (header_text, [body lines], original_header_line)
        subsections = []   # in first-appearance order
        seen_idx = {}      # header_text -> index in subsections
        preamble = []      # lines before the first ### in this ## block

        j = 1  # skip the ## header line itself
        while j < len(section_lines):
            sl = section_lines[j]
            if re.match(r'^### ', sl):
                hdr = sl[4:].strip()
                body = []
                j += 1
                while (j < len(section_lines) and
                       not re.match(r'^### ', section_lines[j]) and
                       not re.match(r'^## ', section_lines[j])):
                    body.append(section_lines[j])
                    j += 1
                if hdr in seen_idx:
                    # Merge into the first occurrence: append bullets, strip
                    # surrounding blank lines so output is clean.
                    idx = seen_idx[hdr]
                    existing = subsections[idx][1]
                    while existing and existing[-1].strip() == "":
                        existing.pop()
                    stripped = list(body)
                    while stripped and stripped[0].strip() == "":
                        stripped.pop(0)
                    while stripped and stripped[-1].strip() == "":
                        stripped.pop()
                    if stripped:
                        existing.extend(stripped)
                    subsections[idx] = (hdr, existing, subsections[idx][2])
                else:
                    seen_idx[hdr] = len(subsections)
                    subsections.append((hdr, body, sl))
            else:
                if not subsections:
                    preamble.append(sl)
                elif (sl.strip() == "" and
                      j + 1 < len(section_lines) and
                      re.match(r'^### ', section_lines[j + 1])):
                    # Blank line immediately before an upcoming ###: drop it;
                    # a consistent blank separator is added during output.
                    pass
                else:
                    if subsections:
                        subsections[-1][1].append(sl)
                    else:
                        preamble.append(sl)
                j += 1

        # Reconstruct: ## header, preamble, then sub-sections in original order
        result.append(section_lines[0])
        result.extend(preamble)
        for k, (hdr, body, orig_hdr_line) in enumerate(subsections):
            result.append(orig_hdr_line)
            while body and body[-1].strip() == "":
                body.pop()
            result.extend(body)
            # Blank line after each sub-section (separator before next ### or ##)
            result.append("\n")
    else:
        result.append(line)
        i += 1

# Write atomically via a uniquely named temp file in the same directory.
# This avoids collisions and ensures we never replace the target with a
# partially written file if an exception occurs mid-write.
tmp_dir = os.path.dirname(filepath) or "."
fd = None
tmp = None
try:
    fd, tmp = tempfile.mkstemp(prefix=".dedup.", suffix=".tmp", dir=tmp_dir)
    with os.fdopen(fd, "w") as fh:
        fd = None
        fh.writelines(result)
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, filepath)
    tmp = None
finally:
    if fd is not None:
        os.close(fd)
    if tmp is not None and os.path.exists(tmp):
        os.unlink(tmp)
PYEOF
}

# ---------------------------------------------------------------------------
# Command: merge
# ---------------------------------------------------------------------------

# Explain why `git checkout <base>` failed. Git refuses a branch that another
# worktree holds even when this working tree is clean, so name that worktree and
# how to free the branch. Any other failure leads with git's own reason, which
# also covers a worktree that holds the branch mid-rebase: git lists that one as
# detached (#2241).
describe_base_checkout_failure() {
  local base="$1" git_error="$2"
  local current_root worktrees holder holder_root diagnostic
  current_root="$(git rev-parse --show-toplevel 2>/dev/null)" || current_root=""
  worktrees="$(git worktree list --porcelain 2>/dev/null)" || worktrees=""
  # Pass the path through the environment: awk -v would interpret backslashes.
  holder="$(CURRENT_ROOT="$current_root" awk -v branch="branch refs/heads/$base" '
    /^worktree / { wt = substr($0, 10) }
    $0 == branch && wt != ENVIRON["CURRENT_ROOT"] && holder == "" { holder = wt }
    END { print holder }
  ' <<< "$worktrees")"
  diagnostic="$(printf '%s' "$git_error" | workflow_redact_text)" || diagnostic="[diagnostic sanitization failed]"

  if [ -z "$holder" ]; then
    printf "Could not check out '%s' — git reported: %s. If that does not name the cause, ensure the working tree is clean and the branch exists locally" \
      "$base" "${diagnostic:-no reason}"
    return 0
  fi
  # Suggest the detach only when git resolves that path to the same worktree. In
  # a damaged one it would act on an enclosing repository, such as the main
  # checkout around .claude/worktrees/. The command carries no path, so no
  # quoting or ERROR_MESSAGE escaping can change what it does.
  holder_root="$(git -C "$holder" rev-parse --show-toplevel 2>/dev/null)" || holder_root=""
  if [ "$holder_root" != "$holder" ]; then
    printf "Could not check out '%s' — another worktree has it checked out: %s. If that worktree no longer exists, free the branch with: \`git worktree prune\`. git reported: %s" \
      "$base" "$holder" "${diagnostic:-no reason}"
    return 0
  fi
  printf "Could not check out '%s' — another worktree has it checked out: %s. To free the branch, run this in that worktree: \`git checkout --detach\`. git reported: %s" \
    "$base" "$holder" "${diagnostic:-no reason}"
}

cmd_merge() {
  local pr_num=""
  local expected_head_sha=""
  local merge_session="${WORKFLOW_MERGE_BUDGET_SESSION:-}"

  while [ $# -gt 0 ]; do
    case "$1" in
      --merge-session) [ $# -ge 2 ] || die "--merge-session requires a path"; merge_session="$2"; shift 2 ;;
      --pr)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--pr requires a PR number value"
        pr_num="$2"
        shift 2
        ;;
      --base)
        # Per-subcommand --base overrides the global TARGET_BASE (and env var).
        [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--base requires a branch name"
        TARGET_BASE="$2"
        shift 2
        ;;
      --expected-head-sha)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--expected-head-sha requires a commit SHA value"
        expected_head_sha="$2"
        shift 2
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
  done

  [ -z "$pr_num" ] && usage

  # Validate numeric (same guard as cmd_discover to prevent cache path issues).
  case "$pr_num" in
    ''|*[!0-9]*) die "Invalid PR number '${pr_num}' — must be a positive integer" ;;
  esac
  [ -n "$expected_head_sha" ] || die "--expected-head-sha is required; pass the reviewed PR headRefOid captured by the readiness gate"
  if ! [[ "$expected_head_sha" =~ ^[0-9a-f]{40}$ ]]; then
    die "Invalid --expected-head-sha '${expected_head_sha}' — must be a 40-character lowercase commit SHA"
  fi

  require_gh

  print_kv MERGE_PR_NUMBER "$pr_num"

  # merge_die: emit structured failure output before exiting so the agent
  # protocol always receives MERGE_RESULT=failed + ERROR_MESSAGE, not just
  # MERGE_PR_NUMBER with no MERGE_RESULT (which would violate the output contract).
  merge_die() {
    print_kv MERGE_RESULT "failed"
    print_kv_escaped ERROR_MESSAGE "$*"
    echo "ERROR: $*" >&2
    exit 2
  }

  # Revalidate the PR immediately before merging. A PR may have been
  # retargeted, closed, or labeled needs-fixes since discovery.
  local pr_json branch base state is_draft current_head_sha
  pr_json="$(gh pr view "$pr_num" --json headRefName,headRefOid,baseRefName,state,labels,isDraft 2>/dev/null)" || \
    merge_die "Could not fetch metadata for PR #${pr_num}"

  branch="$(printf '%s' "$pr_json" | jq -r '.headRefName')"
  current_head_sha="$(printf '%s' "$pr_json" | jq -r '.headRefOid // ""')"
  base="$(printf '%s' "$pr_json" | jq -r '.baseRefName')"
  state="$(printf '%s' "$pr_json" | jq -r '.state')"
  is_draft="$(printf '%s' "$pr_json" | jq -r '.isDraft')"
  if ! [[ "$current_head_sha" =~ ^[0-9a-f]{40}$ ]]; then
    merge_die "Could not determine current headRefOid for PR #${pr_num}"
  fi
  if [ "$current_head_sha" != "$expected_head_sha" ]; then
    merge_die "PR #${pr_num} head changed from reviewed SHA ${expected_head_sha} to ${current_head_sha}; rerun review/CI before merging"
  fi

  [ "$base" = "$TARGET_BASE" ] || \
    merge_die "PR #${pr_num} targets '${base}', not '${TARGET_BASE}'"
  [ "$state" = "OPEN" ] || [ "$state" = "MERGED" ] || \
    merge_die "PR #${pr_num} is not open (state: ${state})"
  [ "$is_draft" = "false" ] || \
    merge_die "PR #${pr_num} is a draft"

  if printf '%s' "$pr_json" | jq -e '.labels[].name | select(. == "needs-fixes")' >/dev/null 2>&1; then
    merge_die "PR #${pr_num} is labeled needs-fixes"
  fi

  if printf '%s' "$pr_json" | jq -e '.labels[].name | select(. == "do-not-merge")' >/dev/null 2>&1; then
    merge_die "PR #${pr_num} is labeled do-not-merge"
  fi

  if printf '%s' "$pr_json" | jq -e '.labels[].name | select(. == "human-checkpoint-required")' >/dev/null 2>&1; then
    merge_die "PR #${pr_num} is labeled human-checkpoint-required — satisfy or waive the checkpoint, record audit evidence, and sync labels before merging"
  fi

  # Guard: refuse to proceed if the working tree has unresolved conflict markers.
  # This prevents a previous merge's conflict state from contaminating this PR's
  # merge (e.g., when the caller accidentally batches multiple merge calls in a
  # single shell loop instead of handling each MERGE_RESULT individually).
  local conflict_state
  conflict_state="$(git status --porcelain 2>/dev/null | grep -E '^(UU|AA|DD|AU|UA|DU|UD)' || true)"
  if [ -n "$conflict_state" ]; then
    local conflict_diagnostic
    conflict_diagnostic="$(printf '%s' "$conflict_state" | workflow_redact_text)" || conflict_diagnostic="[diagnostic sanitization failed]"
    merge_die "Working tree has unresolved conflicts from a previous merge — resolve or abort the in-progress merge before calling merge --pr again. Conflicting paths: $(printf '%s' "$conflict_diagnostic" | awk '{print $2}' | tr '\n' ' ')"
  fi

  local budget_repo budget_result
  budget_repo="$(repo_slug)" || merge_die "Could not bind merge repository"
  if [ -z "$merge_session" ]; then
    budget_result="$(workflow_merge_budget_helper begin --repo-root "$(pwd -P)" \
      --repo "$budget_repo" --pr "$pr_num" --head "$expected_head_sha" --base "$TARGET_BASE")" || {
        print_kv MERGE_RESULT deferred
        printf '%s\n' "$budget_result"
        return 2
      }
    merge_session="$(printf '%s' "$budget_result" | jq -er '.session')" || return 2
  fi
  export WORKFLOW_MERGE_BUDGET_SESSION="$merge_session"
  export WORKFLOW_MERGE_BUDGET_REPO="$budget_repo"
  export WORKFLOW_MERGE_BUDGET_PR="$pr_num"
  print_kv MERGE_BUDGET_SESSION "$merge_session"
  budget_result="$(workflow_merge_budget_helper check --session "$merge_session" --repo "$budget_repo" \
    --pr "$pr_num" --head "$expected_head_sha" --base "$TARGET_BASE" --phase local_merge --executor-pid "$$")" || {
      print_kv MERGE_RESULT deferred; return 2;
    }
  local local_step
  local_step="$(printf '%s' "$budget_result" | jq -er '.stepId')"
  if [ "$state" = MERGED ]; then
    [ "$(printf '%s' "$budget_result" | jq -r '.stepStatus')" = completed ] || {
      print_kv MERGE_RESULT interrupted
      echo "Already MERGED; resume the durable session to verify outstanding effects."
      return 2
    }
    print_kv MERGE_RESULT clean
    print_kv MERGE_API_RESULT already_merged
    return 0
  fi
  if [ "$(printf '%s' "$budget_result" | jq -r '.nestedExecutionAuthorized')" != true ]; then
    exec python3 "$SCRIPT_DIR/workflow-merge-budget.py" run-step --session "$merge_session" \
      --repo "$budget_repo" --pr "$pr_num" --step "$local_step" --phase local_merge -- \
      bash "$SCRIPT_DIR/batch-merge.sh" --merge-session "$merge_session" merge \
      --pr "$pr_num" --expected-head-sha "$expected_head_sha" --base "$TARGET_BASE"
  fi

  # Ensure local TARGET_BASE is current
  # A file, not a command substitution: a background process started by a
  # post-checkout hook would keep the pipe open and stall the merge.
  local checkout_log checkout_error
  checkout_log="$(mktemp)" || merge_die "Could not create a temporary file for the base checkout"
  if ! git checkout "$TARGET_BASE" >/dev/null 2>"$checkout_log"; then
    checkout_error="$(cat "$checkout_log")" || checkout_error=""
    rm -f "$checkout_log"
    merge_die "$(describe_base_checkout_failure "$TARGET_BASE" "$checkout_error")"
  fi
  rm -f "$checkout_log"
  if ! git pull --ff-only origin "$TARGET_BASE" >/dev/null 2>&1; then
    echo "ff-pull failed on first attempt; retrying after 2s (transient stale-ref recovery)..." >&2
    sleep 2
    git fetch origin "$TARGET_BASE" >/dev/null 2>&1 || \
      merge_die "Could not refresh '${TARGET_BASE}' from origin before retry — check network/auth and retry"
    git pull --ff-only origin "$TARGET_BASE" >/dev/null 2>&1 || \
      merge_die "Could not fast-forward local '${TARGET_BASE}' from origin — resolve divergence manually"
  fi

  # Fetch via the pull-request ref (works for both same-repo and fork PRs;
  # `refs/pull/<N>/head` is always available via `origin` on GitHub regardless
  # of whether the head branch belongs to the same repo or a fork).
  local pr_head_ref="refs/pull/${pr_num}/head"
  local merge_ref="FETCH_HEAD"
  git fetch origin "$pr_head_ref" >/dev/null 2>&1 || \
    merge_die "Could not fetch ${pr_head_ref} from origin"
  local fetched_head_sha
  if ! fetched_head_sha="$(git rev-parse "${merge_ref}^{commit}" 2>/dev/null)"; then
    fetched_head_sha=""
  fi
  if [ "$fetched_head_sha" != "$expected_head_sha" ]; then
    merge_die "Fetched ${pr_head_ref} resolved to ${fetched_head_sha:-unknown}, expected reviewed SHA ${expected_head_sha}; rerun review/CI before merging"
  fi

  # Attempt the merge (capture output; the 'if' absorbs the non-zero exit code
  # so set -e does not fire on a failed merge).
  local merge_output
  if merge_output="$(git merge --no-ff --no-edit -m "Merge PR #${pr_num} (${branch})" "$expected_head_sha" 2>&1)"; then
    # Post-merge CHANGELOG deduplication guard.
    # A clean git merge can still produce structural CHANGELOG violations when the
    # incoming PR placed its entries under a category header (e.g. ### Fixed) that
    # already exists earlier in the [Unreleased] block on develop.  Git has no
    # conflict to report — both sides simply have a ### Fixed section — but the
    # result is two ### Fixed blocks in the same ## [Unreleased] section, which
    # violates Keep a Changelog conventions and fails the duplicate-header lint.
    #
    # Strategy: run check-changelog-duplicate-headers.sh immediately after the
    # merge commit; if duplicates are detected, consolidate them in-place and
    # amend the merge commit before pushing so the remote branch stays clean.
    local changelog_deduped="false"
    local lint_script="$SCRIPT_DIR/../lint/check-changelog-duplicate-headers.sh"
    if [ -f "CHANGELOG.md" ] && [ -f "$lint_script" ]; then
      if ! bash "$lint_script" CHANGELOG.md >/dev/null 2>&1; then
        echo "INFO: CHANGELOG duplicate section headers detected after clean merge of PR #${pr_num} — auto-consolidating..." >&2
        # Do not abort merge flow if consolidation tooling is unavailable, but
        # emit an explicit warning so this does not fail silently.
        if ! consolidate_changelog_duplicates CHANGELOG.md; then
          echo "WARNING: CHANGELOG deduplication helper failed (for example, missing python3); continuing without auto-fix." >&2
        fi
        # Verify the fix resolved all duplicates before amending.
        if bash "$lint_script" CHANGELOG.md >/dev/null 2>&1; then
          git add CHANGELOG.md
          # Only amend when CHANGELOG.md actually changed (idempotency guard).
          if ! git diff --cached --quiet; then
            git commit --amend --no-edit >/dev/null 2>&1 || \
              merge_die "CHANGELOG deduplication succeeded but amending the merge commit failed"
            changelog_deduped="true"
            echo "INFO: CHANGELOG duplicate headers consolidated and merge commit amended." >&2
          fi
        else
          # Consolidation could not fully resolve all duplicates — warn but
          # do not block the merge; the lint will catch it in CI.
          echo "WARNING: CHANGELOG deduplication after PR #${pr_num} merge left residual duplicates — manual fix may be required." >&2
        fi
      fi
    fi

    workflow_merge_budget_before base_push base_push || {
      print_kv MERGE_RESULT interrupted; return 2;
    }
    local push_status=0
    git push origin "$TARGET_BASE" >/dev/null 2>&1 || push_status=$?
    workflow_merge_budget_after base_push base_push "$push_status" >/dev/null || {
      print_kv MERGE_RESULT interrupted; return 2;
    }
    workflow_merge_budget_before merge_api merge_api || {
      print_kv MERGE_RESULT interrupted; return 2;
    }
    local api_status=0
    # Preserve gh's already-merged, merge-queue and administrator behavior.
    gh pr merge "$pr_num" --merge --match-head-commit "$expected_head_sha" 2>/dev/null || api_status=$?
    if ! workflow_merge_budget_after merge_api merge_api "$api_status" >/dev/null; then
      local budget_outcome
      budget_outcome="$(workflow_merge_budget_helper report --session "$merge_session" | jq -r '.outcome')"
      case "$budget_outcome" in Waiting) print_kv MERGE_RESULT waiting ;; *) print_kv MERGE_RESULT interrupted ;; esac
      return 2
    fi
    workflow_merge_budget_before merge_verify merge_verify || {
      print_kv MERGE_RESULT interrupted; return 2;
    }
    workflow_merge_budget_after merge_verify merge_verify 0 >/dev/null || {
      print_kv MERGE_RESULT interrupted; return 2;
    }
    print_kv MERGE_RESULT "clean"
    print_kv CHANGELOG_DEDUPED "$changelog_deduped"
    return 0
  fi

  # Merge failed — check for conflicts
  local conflicted_files
  conflicted_files="$(git diff --name-only --diff-filter=U 2>/dev/null | tr '\n' ',' | sed 's/,$//')"

  if [ -n "$conflicted_files" ]; then
    print_kv MERGE_RESULT     "conflict"
    print_kv CONFLICTED_FILES "$conflicted_files"
    # Exit 1 signals "conflict detected" — do NOT abort the merge here;
    # the caller (agent protocol) classifies and resolves or aborts.
    exit 1
  fi

  # Non-conflict failure: abort and report.
  git merge --abort 2>/dev/null || true
  local error_msg
  error_msg="$(printf '%s' "$merge_output" | workflow_redact_text)" || error_msg="[diagnostic sanitization failed]"
  error_msg="$(printf '%s' "$error_msg" | sed -n '1,5p' | tr '\n' ' ')"
  print_kv MERGE_RESULT "failed"
  print_kv_escaped ERROR_MESSAGE "$error_msg"
  exit 2
}

# ---------------------------------------------------------------------------
# Command: delete-branch
# ---------------------------------------------------------------------------
#
# Safely deletes the remote branch for a PR — but ONLY after confirming that
# GitHub has recorded the PR as MERGED.  Deleting the branch before the merge
# push is reflected by GitHub causes the PR to transition to CLOSED (not
# MERGED), losing the merge attribution.  This guard prevents that failure mode.

cmd_delete_branch() {
  local pr_num=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --pr)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--pr requires a PR number value"
        pr_num="$2"
        shift 2
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
  done

  [ -z "$pr_num" ] && usage

  # Validate numeric.
  case "$pr_num" in
    ''|*[!0-9]*) die "Invalid PR number '${pr_num}' — must be a positive integer" ;;
  esac

  require_gh

  print_kv DELETE_PR_NUMBER "$pr_num"

  # delete_die: emit structured failure output before exiting so the caller
  # always receives DELETE_PR_NUMBER + DELETE_RESULT + ERROR_MESSAGE, not a
  # partial tuple that violates the output contract.  Mirrors merge_die in
  # cmd_merge for the same reason.
  delete_die() {
    print_kv DELETE_RESULT "skipped"
    print_kv_escaped ERROR_MESSAGE "$*"
    echo "ERROR: $*" >&2
    exit 2
  }

  # Fetch the current PR state and branch ownership.
  local pr_json branch state is_cross_repository
  pr_json="$(gh pr view "$pr_num" --json headRefName,state,isCrossRepository,headRepository,headRepositoryOwner 2>/dev/null)" || \
    delete_die "Could not fetch metadata for PR #${pr_num}"

  branch="$(printf '%s' "$pr_json" | jq -r '.headRefName')"
  state="$(printf '%s' "$pr_json" | jq -r '.state')"
  is_cross_repository="$(printf '%s' "$pr_json" | jq -r '.isCrossRepository // false')"

  print_kv DELETE_BRANCH "$branch"
  print_kv DELETE_IS_CROSS_REPOSITORY "$is_cross_repository"

  # Guard: only delete the remote branch when GitHub confirms MERGED state.
  # If the PR is CLOSED (not MERGED) it means the merge push has not been
  # reflected yet (or failed) — deleting now would permanently lose merge
  # attribution on the PR.
  if [ "$state" != "MERGED" ]; then
    echo "WARNING: PR #${pr_num} is in state '${state}' (not MERGED) — skipping branch deletion to prevent data loss." >&2
    print_kv DELETE_RESULT   "skipped"
    print_kv DELETE_PR_STATE "$state"
    print_kv_escaped ERROR_MESSAGE "PR #${pr_num} is in state '${state}' (not MERGED) — branch '${branch}' was NOT deleted. Verify the merge push completed and GitHub has updated the PR state before retrying."
    return 0
  fi

  if [ "$is_cross_repository" = "true" ]; then
    echo "INFO: PR #${pr_num} is from a fork — skipping origin branch deletion for head branch '${branch}'." >&2
    print_kv DELETE_RESULT "skipped"
    print_kv DELETE_PR_STATE "$state"
    print_kv_escaped ERROR_MESSAGE "PR #${pr_num} is cross-repository; branch '${branch}' belongs to the head repository, so origin branch deletion was skipped."
    return 0
  fi

  # Delete the remote branch.  Distinguish "branch already gone" (expected
  # when auto-delete-on-merge is enabled or a prior run already deleted it)
  # from genuine errors (network failure, auth, permission denied) — the latter
  # must be surfaced to the caller rather than silently reported as not_found.
  [ -n "${WORKFLOW_MERGE_BUDGET_SESSION:-}" ] || delete_die "Remote deletion requires merge session"
  local deletion_repo deletion_binding deletion_step
  deletion_repo="$(repo_slug)" || delete_die "Repository identity unavailable"
  deletion_binding="$(workflow_merge_budget_helper check --session "$WORKFLOW_MERGE_BUDGET_SESSION" \
    --repo "$deletion_repo" --pr "$pr_num" --phase remote_delete)" || delete_die "Deletion outside admitted frozen scope"
  deletion_step="$(printf '%s' "$deletion_binding" | jq -er '.stepId')"
  local deletion_result
  if ! deletion_result="$(workflow_merge_budget_helper run-step --session "$WORKFLOW_MERGE_BUDGET_SESSION" \
    --repo "$deletion_repo" --pr "$pr_num" --phase remote_delete --step "$deletion_step" -- \
    git push origin --delete "$branch")"; then
    delete_die "Remote branch deletion interrupted; use journal live recovery"
  fi
  if [ "$(printf '%s' "$deletion_result" | jq -r '.childExitCode')" -eq 0 ]; then
    print_kv DELETE_RESULT "deleted"
  else
    print_kv DELETE_RESULT "not_found"
  fi
  return 0


}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

# Parse global flags before the subcommand name.
while [ $# -gt 0 ]; do
  case "$1" in
    --merge-session) [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--merge-session requires a path"; export WORKFLOW_MERGE_BUDGET_SESSION="$2"; shift 2 ;;
    --base)
      [ $# -ge 2 ] && [ -n "${2:-}" ] || die "--base requires a branch name"
      TARGET_BASE="$2"
      shift 2
      ;;
    --) shift; break ;;
    -*) break ;;  # Unknown flag — let the subcommand handle or reject it.
    *)  break ;;
  esac
done

if [ $# -lt 1 ]; then
  usage
fi

COMMAND="$1"
shift

case "$COMMAND" in
  discover)       cmd_discover       "$@" ;;
  recheck-remaining) cmd_recheck_remaining "$@" ;;
  annotate-hold) cmd_annotate_hold "$@" ;;
  merge)          cmd_merge          "$@" ;;
  delete-branch)  cmd_delete_branch  "$@" ;;
  *) die "Unknown command: ${COMMAND}" ;;
esac
