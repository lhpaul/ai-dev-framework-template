#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/development-workflow/run-epic-risk-classifier.sh --pr <number> [--why-safe-file <file>] [--max-risk <low|medium|high>] [--repo-root <path>] [--product-repo <name>] [--merge-session <path>] [--json]
  ./scripts/development-workflow/run-epic-risk-classifier.sh --input <file> [--why-safe-file <file>] [--max-risk <low|medium|high>] [--repo-root <path>] [--product-repo <name>] [--merge-session <path>] [--json]
  ./scripts/development-workflow/run-epic-risk-classifier.sh --paths-only --input <file> --json [--repo-root <path>] [--product-repo <name>]

--paths-only (#1449) classifies only the changed paths in --input
(changed_files), with the same built-in categories, project path risk map and
high floors as the default mode. It skips blockers, CI policy, why-safe
evidence and merge-session metadata, and prints
{risk, reasons, files, read_only_guarantee}; each files entry is
{path, risk, reasons, floor}, where floor is true for a path the map cannot
lower. It requires --input and --json, rejects --pr, --why-safe-file and
--merge-session (exit 64), and ignores --max-risk. The /run-item bounded
prelude uses it for the advisory expected merge risk.

--merge-session adds read-only durable budget metadata; it never changes risk
classification, blockers or merge authority.

Classifies delegated /run-epic PR merge risk. The classifier is read-only: it
does not run reviewers, poll CI, edit labels, update trackers, merge PRs, close
issues, post comments, or delete branches.

In workflow_hub mode, pass --repo-root and --product-repo (or include
productRepo.name / github_repo in the evidence) so hub ci_policy is applied when
the evidence omits ciPolicy / ci_policy.

--pr <number> reads live PR state via `gh pr view` / `gh pr diff`. On its own
it has no way to attach why_safe_to_merge evidence, so a PR that classifies as
medium risk will always end up "blocked" ("medium-risk PR is missing complete
why_safe_to_merge evidence") unless you also pass --why-safe-file.

--why-safe-file <file> merges a why_safe_to_merge object into the classified
state before evaluation, for either --pr or --input mode (it overrides any
why_safe_to_merge already present in an --input file's contents). Required
shape -- all five fields are required, non-blank strings:

  {
    "scope": "what changed and why, in one or two sentences",
    "tests": "what was run/verified locally and what it showed",
    "reviewer_outcome": "delegated review disposition (e.g. clean / advisories accepted with rationale)",
    "ci_outcome": "CI state summary (e.g. all required checks green)",
    "rollback_or_cleanup_risk": "what happens if this needs to be reverted"
  }

Any other key (for example a misspelled "rollback_cleanup_risk") is ignored and
reported as a WARNING on stderr; the classification and stdout are unchanged.

--input <file> expects the SAME normalized shape --pr builds internally, not
raw `gh pr view` JSON. Worked example (only pr_number is required; every other
field is optional and defaults per classify_state's rules):

  {
    "pr_number": 42,
    "title": "fix: example change",
    "base": "develop",
    "head": "fix/42-example",
    "github_repo": "owner/repo",
    "merge_state": "CLEAN",
    "is_draft": false,
    "labels": ["ready-for-human-review"],
    "review_decision": "APPROVED",
    "status_checks": [
      {"name": "ci", "status": "COMPLETED", "conclusion": "SUCCESS", "completed_at": "2026-08-20T12:00:00Z"}
    ],
    "changed_files": ["scripts/development-workflow/run-epic-risk-classifier.sh"],
    "why_safe_to_merge": {
      "scope": "...",
      "tests": "...",
      "reviewer_outcome": "...",
      "ci_outcome": "...",
      "rollback_or_cleanup_risk": "..."
    }
  }

This is NOT the same schema run-epic-delegated-gate.sh --input expects (that
gate needs a top-level .pr{} identity object, top-level .statusChecks[], and a
top-level .policy{} -- see that script's --help for its worked example). Do
not feed this script's --json output directly into that gate's --input;
assemble each evidence file to its own documented shape (nest this script's
result under a top-level "risk" key for the delegated gate instead).
EOF
}

pr_number=""
input_file=""
why_safe_file=""
repo_root=""
merge_session=""
product_repo=""
max_risk="low"
json_output=0
paths_only=0

error_exit() {
  echo "ERROR: $*" >&2
  exit 1
}

require_value() {
  local option="$1"
  if [ "$#" -lt 2 ] || [ -z "${2:-}" ] || [ "${2#--}" != "$2" ]; then
    echo "$option requires a value." >&2
    usage >&2
    exit 64
  fi
}

is_positive_int() {
  case "$1" in
    ''|*[!0-9]*) return 1 ;;
    0*) return 1 ;;
    *) return 0 ;;
  esac
}

valid_max_risk() {
  case "$1" in
    low|medium|high) return 0 ;;
    *) return 1 ;;
  esac
}

risk_rank() {
  case "$1" in
    low) echo 1 ;;
    medium) echo 2 ;;
    high) echo 3 ;;
    blocked) echo 99 ;;
    *) echo 99 ;;
  esac
}

json_has_string_array_value() {
  local json="$1"
  local path="$2"
  local value="$3"

  printf '%s\n' "$json" |
    jq -e --arg value "$value" "${path} // [] | index(\$value) != null" >/dev/null
}

json_bool_true() {
  local json="$1"
  local path="$2"

  printf '%s\n' "$json" | jq -e "${path} == true" >/dev/null
}

append_json_array_string() {
  local json="$1"
  local value="$2"

  printf '%s\n' "$json" | jq --arg value "$value" '. + [$value]'
}

normalize_fixture() {
  local file="$1"
  local raw

  if [ ! -f "$file" ]; then
    error_exit "input file not found: $file"
  fi
  if [ ! -s "$file" ]; then
    error_exit "input file is empty: $file"
  fi
  if ! raw="$(jq -c '.' "$file" 2>/dev/null)"; then
    error_exit "input file is not valid JSON: $file"
  fi
  if [ -z "$raw" ]; then
    error_exit "input file is not valid JSON: $file"
  fi

  printf '%s\n' "$raw"
}

live_pr_state() {
  local number="$1"
  local pr_json files_output files_json file_count

  require_gh

  if ! pr_json="$(gh pr view "$number" \
    --json number,title,baseRefName,headRefName,headRefOid,url,mergeStateStatus,labels,statusCheckRollup,reviewDecision,isDraft 2>/dev/null)"; then
    error_exit "failed to read PR #$number"
  fi
  if [ -z "$pr_json" ]; then
    error_exit "empty PR response for #$number"
  fi
  if ! files_output="$(gh pr diff "$number" --name-only 2>/dev/null)"; then
    error_exit "failed to read changed files for PR #$number"
  fi
  file_count="$(printf '%s\n' "$files_output" | sed '/^$/d' | wc -l | tr -d ' ')"
  if [ "$file_count" -gt 1000 ]; then
    error_exit "changed file list exceeds explicit risk classifier limit of 1000 files"
  fi
  if ! files_json="$(printf '%s\n' "$files_output" | jq -R -s -c 'split("\n") | map(select(length > 0))')"; then
    error_exit "failed to normalize changed files for PR #$number"
  fi

  # The live rollup keeps superseded runs; collapse them with the shared
  # definition (workflow-lib.sh, #1559) BEFORE projecting, and qualify a check
  # run's name with its workflow so same-named jobs in two workflows are not
  # merged by collect_check_blockers below.
  printf '%s\n' "$pr_json" | jq --argjson files "$files_json" "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'{
    pr_number: .number,
    title: .title,
    base: .baseRefName,
    head: .headRefName,
    head_sha: (.headRefOid // null),
    # The PR URL names the target repository, including for fork PRs.
    github_repo: ((.url // "" | split("/")) | if length >= 5 then .[3:5] | join("/") else "" end),
    merge_state: .mergeStateStatus,
    is_draft: .isDraft,
    labels: [.labels[]?.name],
    review_decision: (.reviewDecision // ""),
    status_checks: [
      (.statusCheckRollup | dedupe_status_check_rollup | .[]) |
      if .__typename == "CheckRun" then
        {
          name: (
            if (.workflowName // "") != "" and .workflowName != .name
            then .workflowName + " / " + .name
            else .name
            end
          ),
          # Identity fields ride along so the dedupe in collect_check_blockers
          # keys this run by workflow + job and never merges it with a status
          # context whose name happens to read "workflow / job".
          workflowName: (.workflowName // ""),
          status: (.status // ""),
          conclusion: (.conclusion // ""),
          completed_at: (.completedAt // .startedAt // "")
        }
      else
        {
          name: .context,
          context: .context,
          status: (if (.state // "") == "SUCCESS" then "COMPLETED" else (.state // "") end),
          conclusion: (.state // ""),
          completed_at: (.startedAt // "")
        }
      end
    ],
    changed_files: $files
  }'
}

check_status_is_success() {
  local status="$1"
  local conclusion="$2"

  status="$(printf '%s\n' "$status" | tr '[:upper:]' '[:lower:]')"
  conclusion="$(printf '%s\n' "$conclusion" | tr '[:upper:]' '[:lower:]')"

  if [ "$status" = "completed" ]; then
    case "$conclusion" in
      success|skipped|neutral) return 0 ;;
      *) return 1 ;;
    esac
  fi

  [ -z "$status" ] && [ "$conclusion" = "success" ]
}

collect_check_blockers() {
  local state_json="$1"
  local blockers='[]'
  local checks_json check_count
  local encoded decoded status conclusion name

  if [ "$(printf '%s\n' "$state_json" | jq -r '.ciPolicy // .ci_policy // "required"')" = "none" ]; then
    printf '%s\n' "$blockers"
    return 0
  fi

  # Superseded runs for the same check collapse to the latest one via the
  # shared definition (workflow-lib.sh, #1559): newest timestamp when every
  # duplicate carries one, otherwise the latest input entry.
  if ! checks_json="$(printf '%s\n' "$state_json" | jq -c "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
    [.status_checks[]?, .required_checks[]?, .checks[]?]
    | dedupe_status_check_rollup
  ')"; then
    error_exit "failed to normalize required CI checks"
  fi

  check_count="$(printf '%s\n' "$checks_json" | jq 'length')"
  if [ "$check_count" -eq 0 ]; then
    append_json_array_string "$blockers" "required CI state is missing or unavailable"
    return
  fi

  while IFS= read -r encoded; do
    [ -n "$encoded" ] || continue
    if ! decoded="$(printf '%s' "$encoded" | base64_decode)"; then
      error_exit "failed to decode required CI check state"
    fi
    if ! status="$(printf '%s\n' "$decoded" | jq -r '.status // .state // ""')"; then
      error_exit "failed to parse required CI check status"
    fi
    if ! conclusion="$(printf '%s\n' "$decoded" | jq -r '.conclusion // .state // ""')"; then
      error_exit "failed to parse required CI check conclusion"
    fi
    if ! name="$(printf '%s\n' "$decoded" | jq -r '.name // .context // "unnamed check"')"; then
      error_exit "failed to parse required CI check name"
    fi
    if [ -z "$status" ] && [ -z "$conclusion" ]; then
      blockers="$(append_json_array_string "$blockers" "required CI state is missing or ambiguous: ${name}")"
      continue
    fi
    if ! check_status_is_success "$status" "$conclusion"; then
      blockers="$(append_json_array_string "$blockers" "required CI is not successful: ${name}")"
    fi
  done < <(printf '%s\n' "$checks_json" | jq -r '.[] | @base64')

  printf '%s\n' "$blockers"
}

base64_decode() {
  if grep -q -- '--decode' <<<"$(base64 --help 2>&1)"; then
    base64 --decode
  else
    base64 -D
  fi
}

# ci_workflow_is_test_or_lint <path> — true when a .github/workflows file only
# carries a test or lint job, judged by filename.
#
# Issue #1565: every .github/workflows change scored `high`, so a PR that wires
# a test suite into CI exceeded a medium ceiling and could not be merged under
# delegated policy — the risk model penalised closing a test-coverage gap.
# Adding a test or lint job is close to the safest workflow edit there is;
# changing deployment, release, or permission behavior is not.
#
# Filename is the only signal available: the classifier is handed a list of
# changed paths (--input carries `changed_files` and nothing else), never file
# contents, so it cannot inspect what a workflow actually does. That makes this
# deliberately an allowlist, and one that yields to the deny-list below — an
# unrecognised workflow stays `high`. Misjudging a deployment workflow as a
# test job is far worse than making someone name a test workflow conventionally.
ci_workflow_is_test_or_lint() {
  [ "$#" -eq 1 ] && [ -n "${1:-}" ] \
    || error_exit "ci_workflow_is_test_or_lint requires exactly one workflow path"
  local base="${1##*/}"

  # Deny-list wins. A name claiming both ("test-release.yml") is not a test job
  # for this purpose.
  case "$base" in
    *deploy*|*release*|*publish*|*tag*|*secret*|*credential*|*permission*|*policy*|*token*)
      return 1
      ;;
  esac

  case "$base" in
    test-*.yml|test-*.yaml|\
    *-test.yml|*-test.yaml|*-tests.yml|*-tests.yaml|\
    *lint*.yml|*lint*.yaml|\
    shellcheck.yml|shellcheck.yaml)
      return 0
      ;;
  esac
  return 1
}

protected_risk_path() {
  case "$1" in
    scripts/*release*.sh|scripts/*release*.py|.github/workflows/*release*|\
    .claude/commands/*release*.md|.cursor/commands/*release*.md|\
    .agents/skills/*release*/*|.codex/skills/*release*/*|\
    *branch-deletion*|*delete-branch*|\
    auth/*|*/auth/*|*/auth|authentication/*|*/authentication/*|*/authentication|\
    secret/*|*/secret/*|*/secret|secrets/*|*/secrets/*|*/secrets|\
    credential/*|*/credential/*|*/credential|credentials/*|*/credentials/*|*/credentials|\
    permission/*|*/permission/*|*/permission|permissions/*|*/permissions/*|*/permissions)
      return 0 ;;
  esac
  return 1
}

changed_file_risk() {
  local state_json="$1"
  local risk="low"
  local reasons='[]'
  local files='[]'
  local file reason_count file_risk file_reasons floor_reason project_match project_risk floor_flag

  while IFS= read -r file; do
    [ -n "$file" ] || continue
    file_risk="low"
    floor_reason=""
    file_reasons='[]'
    if protected_risk_path "$file"; then
      file_risk="high"
      floor_reason="sensitive or broad file category: ${file}"
    else
      case "$file" in
      .github/workflows/*)
        # Split before the sensitive category below, which would otherwise
        # collapse every workflow edit into `high` (issue #1565).
        if ci_workflow_is_test_or_lint "$file"; then
          file_risk="medium"
          file_reasons="$(append_json_array_string "$file_reasons" "test or lint CI workflow change: ${file}")"
        else
          file_risk="high"
          floor_reason="sensitive or broad file category: ${file}"
        fi
        ;;
      scripts/development-workflow/tests/*|test/*|tests/*)
        file_reasons="$(append_json_array_string "$file_reasons" "low-risk docs or tests change: ${file}")"
        ;;
      scripts/development-workflow/*.sh)
        file_risk="medium"
        file_reasons="$(append_json_array_string "$file_reasons" "workflow script or harness change: ${file}")"
        ;;
      docs/workflow/development-workflow/protocols/*|.agents/skills/run-epic/*|.claude/commands/run-epic.md|.cursor/commands/run-epic.md)
        file_reasons="$(append_json_array_string "$file_reasons" "workflow guidance change: ${file}")"
        ;;
      docs/*|*.md)
        file_reasons="$(append_json_array_string "$file_reasons" "low-risk docs or tests change: ${file}")"
        ;;
      *)
        file_risk="medium"
        file_reasons="$(append_json_array_string "$file_reasons" "uncategorized implementation file: ${file}")"
        ;;
      esac
    fi

    if ! project_match="$(printf '%s\n' "$state_json" | jq -c --arg file "$file" '.risk_path_matches.matches[$file] // null')"; then
      error_exit "could not read validated project risk match"
    fi
    if [ "$project_match" != null ]; then
      if ! project_risk="$(printf '%s\n' "$project_match" | jq -er '.risk')" \
          || ! file_reasons="$(printf '%s\n' "$project_match" | jq -ec '.reasons')"; then
        error_exit "invalid project risk match result"
      fi
      file_risk="$project_risk"
    fi
    # Floors apply after the map, independently of docs/test/CI ordering.
    if [ -n "$floor_reason" ]; then
      file_risk="high"
      file_reasons="$(append_json_array_string "$file_reasons" "$floor_reason")"
    fi
    if [ "$(risk_rank "$file_risk")" -gt "$(risk_rank "$risk")" ]; then
      risk="$file_risk"
    fi
    reasons="$(jq -n --argjson a "$reasons" --argjson b "$file_reasons" '$a + $b')"
    # Additive per-path detail (#1449). floor is true exactly when a floor
    # reason was set, so the map could not lower this path.
    floor_flag=false
    [ -n "$floor_reason" ] && floor_flag=true
    files="$(jq -n --argjson a "$files" --arg path "$file" --arg risk "$file_risk" \
      --argjson reasons "$file_reasons" --argjson floor "$floor_flag" \
      '$a + [{path: $path, risk: $risk, reasons: $reasons, floor: $floor}]')"
  done < <(printf '%s\n' "$state_json" | jq -r '.changed_files[]?')

  if ! reason_count="$(printf '%s\n' "$reasons" | jq -e 'length')"; then
    reason_count=0
  fi
  if [ "$reason_count" -eq 0 ]; then
    reasons="$(append_json_array_string "$reasons" "changed-file evidence is missing")"
    risk="high"
  fi

  jq -n --arg risk "$risk" --argjson reasons "$reasons" --argjson files "$files" \
    '{risk: $risk, reasons: $reasons, files: $files}'
}

why_safe_complete() {
  local state_json="$1"

  printf '%s\n' "$state_json" | jq -e '
    .why_safe_to_merge as $why |
    ($why | type) == "object" and
    (($why.scope // "" | gsub("\\s"; "") | length) > 0) and
    (($why.tests // "" | gsub("\\s"; "") | length) > 0) and
    (($why.reviewer_outcome // "" | gsub("\\s"; "") | length) > 0) and
    (($why.ci_outcome // "" | gsub("\\s"; "") | length) > 0) and
    (($why.rollback_or_cleanup_risk // "" | gsub("\\s"; "") | length) > 0)
  ' >/dev/null
}

classify_state() {
  local state_json="$1"
  local blockers='[]'
  local reasons='[]'
  local file_result file_risk file_reasons
  local assigned_risk merge_permitted max_rank risk_rank_value

  if json_has_string_array_value "$state_json" '.labels' "needs-setup"; then
    blockers="$(append_json_array_string "$blockers" "needs-setup label is present")"
  fi
  if json_bool_true "$state_json" '.force_push_required'; then
    blockers="$(append_json_array_string "$blockers" "force-push is required")"
  fi
  if json_bool_true "$state_json" '.destructive_action_required'; then
    blockers="$(append_json_array_string "$blockers" "destructive action is required")"
  fi
  if json_bool_true "$state_json" '.missing_credentials'; then
    blockers="$(append_json_array_string "$blockers" "required credentials are missing")"
  fi
  if json_bool_true "$state_json" '.ambiguous_tracker_state'; then
    blockers="$(append_json_array_string "$blockers" "tracker state is ambiguous")"
  fi
  if json_bool_true "$state_json" '.unclear_base_branch'; then
    blockers="$(append_json_array_string "$blockers" "target or base branch is unclear")"
  fi
  if json_bool_true "$state_json" '.is_draft'; then
    blockers="$(append_json_array_string "$blockers" "PR is still draft")"
  fi

  case "$(printf '%s\n' "$state_json" | jq -r '.merge_state // .mergeStateStatus // ""')" in
    CLEAN|clean)
      ;;
    "")
      blockers="$(append_json_array_string "$blockers" "merge state is missing")"
      ;;
    *)
      blockers="$(append_json_array_string "$blockers" "merge state is not clean")"
      ;;
  esac

  case "$(printf '%s\n' "$state_json" | jq -r '.reviewer.status // .reviewer_status // ""')" in
    failed|failure|blocking)
      blockers="$(append_json_array_string "$blockers" "configured reviewer reported failure")"
      ;;
    unavailable)
      blockers="$(append_json_array_string "$blockers" "configured reviewer state is unavailable")"
      ;;
  esac

  if [ "$(printf '%s\n' "$state_json" | jq -r '(.reviewer.blocking_count // .blocking_count // 0)')" -gt 0 ]; then
    blockers="$(append_json_array_string "$blockers" "configured reviewer has blocking findings")"
  fi
  if [ "$(printf '%s\n' "$state_json" | jq -r '(.reviewer.unresolved_blocking_threads // .unresolved_blocking_threads // 0)')" -gt 0 ]; then
    blockers="$(append_json_array_string "$blockers" "unresolved blocking review threads remain")"
  fi

  if ! check_blockers="$(collect_check_blockers "$state_json")"; then
    error_exit "collect_check_blockers failed"
  fi
  if ! printf '%s\n' "$check_blockers" | jq -e 'type == "array"' >/dev/null; then
    error_exit "collect_check_blockers returned invalid JSON"
  fi
  blockers="$(jq -n --argjson a "$blockers" --argjson b "$check_blockers" '$a + $b')"

  if [ "$(printf '%s\n' "$blockers" | jq 'length')" -gt 0 ]; then
    assigned_risk="blocked"
    reasons="$blockers"
  else
    if ! file_result="$(changed_file_risk "$state_json")"; then
      error_exit "changed_file_risk failed"
    fi
    if ! printf '%s\n' "$file_result" | jq -e 'type == "object" and (.reasons | type == "array")' >/dev/null; then
      error_exit "changed_file_risk returned invalid JSON"
    fi
    file_risk="$(printf '%s\n' "$file_result" | jq -r '.risk')"
    file_reasons="$(printf '%s\n' "$file_result" | jq -c '.reasons')"
    assigned_risk="$file_risk"
    reasons="$file_reasons"

    if [ "$assigned_risk" = "medium" ] && ! why_safe_complete "$state_json"; then
      assigned_risk="blocked"
      blockers="$(append_json_array_string "$blockers" "medium-risk PR is missing complete why_safe_to_merge evidence")"
      reasons="$(jq -n --argjson a "$reasons" --argjson b "$blockers" '$a + $b')"
    fi
  fi

  max_rank="$(risk_rank "$max_risk")"
  risk_rank_value="$(risk_rank "$assigned_risk")"
  merge_permitted="false"
  if [ "$assigned_risk" != "blocked" ] && [ "$risk_rank_value" -le "$max_rank" ]; then
    merge_permitted="true"
  fi

  local gate_reason=""
  if [ "$assigned_risk" = "blocked" ]; then
    gate_reason="blocked risk is never mergeable"
  elif [ "$risk_rank_value" -gt "$max_rank" ]; then
    gate_reason="assigned risk ${assigned_risk} exceeds max risk ${max_risk}"
  else
    gate_reason="assigned risk ${assigned_risk} is within max risk ${max_risk}"
  fi

  printf '%s\n' "$state_json" | jq \
    --arg risk "$assigned_risk" \
    --arg maxRisk "$max_risk" \
    --argjson mergePermitted "$merge_permitted" \
    --arg gateReason "$gate_reason" \
    --argjson reasons "$reasons" \
    --argjson blockers "$blockers" \
    '{
      pr_number: (.pr_number // .number // null),
      title: (.title // null),
      head_sha: (.head_sha // .headRefOid // null),
      risk: $risk,
      max_risk: $maxRisk,
      merge_permitted: $mergePermitted,
      gate_reason: $gateReason,
      reasons: $reasons,
      blockers: $blockers,
      why_safe_to_merge: (.why_safe_to_merge // null),
      read_only_guarantee: "No tracker status updates, labels, comments, reviewer-loop runs, CI polling, merges, issue closure, or branch deletion were performed."
    }'
}

print_text_result() {
  local result_json="$1"

  printf 'PR Risk Classification\n'
  printf 'Risk: %s\n' "$(printf '%s\n' "$result_json" | jq -r '.risk')"
  printf 'Max risk: %s\n' "$(printf '%s\n' "$result_json" | jq -r '.max_risk')"
  printf 'Merge permitted: %s\n' "$(printf '%s\n' "$result_json" | jq -r '.merge_permitted')"
  printf 'Gate reason: %s\n' "$(printf '%s\n' "$result_json" | jq -r '.gate_reason')"
  printf 'Reasons:\n'
  printf '%s\n' "$result_json" | jq -r '.reasons[]? | "- " + .'
  if [ "$(printf '%s\n' "$result_json" | jq '.blockers | length')" -gt 0 ]; then
    printf 'Blockers:\n'
    printf '%s\n' "$result_json" | jq -r '.blockers[]? | "- " + .'
  fi
  if printf '%s\n' "$result_json" | jq -e '.why_safe_to_merge != null' >/dev/null; then
    printf 'Why safe to merge:\n'
    printf '%s\n' "$result_json" | jq -r '
      .why_safe_to_merge |
      "- Scope: " + (.scope // "") + "\n" +
      "- Tests: " + (.tests // "") + "\n" +
      "- Reviewer outcome: " + (.reviewer_outcome // "") + "\n" +
      "- CI outcome: " + (.ci_outcome // "") + "\n" +
      "- Rollback or cleanup risk: " + (.rollback_or_cleanup_risk // "")
    '
  fi
  printf 'Read-only guarantee: %s\n' "$(printf '%s\n' "$result_json" | jq -r '.read_only_guarantee')"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --pr)
      require_value "$@"
      pr_number="$2"
      shift 2
      ;;
    --input)
      require_value "$@"
      input_file="$2"
      shift 2
      ;;
    --why-safe-file)
      require_value "$@"
      why_safe_file="$2"
      shift 2
      ;;
    --max-risk)
      require_value "$@"
      max_risk="$2"
      shift 2
      ;;
    --repo-root)
      require_value "$@"
      repo_root="$2"
      shift 2
      ;;
    --merge-session)
      require_value "$@"
      merge_session="$2"
      shift 2
      ;;
    --product-repo)
      require_value "$@"
      product_repo="$2"
      shift 2
      ;;
    --json)
      json_output=1
      shift
      ;;
    --paths-only)
      paths_only=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 64
      ;;
  esac
done

if [ "$paths_only" -eq 1 ]; then
  if [ -n "$pr_number" ] || [ -n "$why_safe_file" ] || [ -n "$merge_session" ]; then
    echo "ERROR: --paths-only does not accept --pr, --why-safe-file or --merge-session." >&2
    exit 64
  fi
  if [ -z "$input_file" ] || [ "$json_output" -ne 1 ]; then
    echo "ERROR: --paths-only requires --input <file> and --json." >&2
    exit 64
  fi
fi
if [ -n "$pr_number" ] && [ -n "$input_file" ]; then
  echo "ERROR: pass exactly one of --pr or --input, not both." >&2
  exit 64
fi
if [ -z "$pr_number" ] && [ -z "$input_file" ]; then
  echo "ERROR: pass exactly one of --pr or --input." >&2
  exit 64
fi
if [ -n "$pr_number" ] && ! is_positive_int "$pr_number"; then
  echo "ERROR: --pr must be a positive integer." >&2
  exit 64
fi
# --paths-only ignores --max-risk: it reports path risk, never a gate decision.
if [ "$paths_only" -ne 1 ] && ! valid_max_risk "$max_risk"; then
  echo "ERROR: --max-risk must be one of low, medium, or high." >&2
  exit 64
fi

state_json=""
if [ -n "$input_file" ]; then
  state_json="$(normalize_fixture "$input_file")"
else
  state_json="$(live_pr_state "$pr_number")"
fi

if [ -n "$why_safe_file" ]; then
  why_safe_json="$(normalize_fixture "$why_safe_file")"
  if ! printf '%s\n' "$why_safe_json" | jq -e 'type == "object"' >/dev/null 2>&1; then
    error_exit "--why-safe-file must contain a JSON object: $why_safe_file"
  fi
  # A misspelled key is otherwise treated as a missing field with no feedback
  # (#1841). Warn on stderr only: the classification and --json stdout are
  # unchanged, and the missing-field blocker still reports the real gap.
  # Keys print JSON-quoted so an empty-string key renders as "" rather than
  # as nothing, which would otherwise suppress the warning.
  if ! unknown_why_safe_keys="$(printf '%s\n' "$why_safe_json" | jq -r '
      del(.scope, .tests, .reviewer_outcome, .ci_outcome, .rollback_or_cleanup_risk)
      | keys_unsorted | select(length > 0) | map(@json) | join(", ")')"; then
    error_exit "could not inspect --why-safe-file keys: $why_safe_file"
  fi
  if [ -n "$unknown_why_safe_keys" ]; then
    echo "WARNING: --why-safe-file has unknown key(s) that are ignored: $unknown_why_safe_keys (valid keys: scope, tests, reviewer_outcome, ci_outcome, rollback_or_cleanup_risk)" >&2
  fi
  if ! state_json="$(printf '%s\n' "$state_json" | jq --argjson why "$why_safe_json" '.why_safe_to_merge = $why')"; then
    error_exit "failed to merge --why-safe-file into classified state"
  fi
fi

effective_root="${repo_root:-$(workflow_repo_root)}"
# Rebuild match evidence from project-owned configuration even in --input mode;
# caller-provided match objects must never become risk policy.
if ! risk_path_matches="$(printf '%s\n' "$state_json" | python3 "$SCRIPT_DIR/workflow-risk-paths.py" \
    --repo-root "$effective_root" --product-repo "$product_repo")"; then
  error_exit "project risk path configuration or evidence is invalid"
fi
if ! printf '%s\n' "$risk_path_matches" | jq -e 'type == "object" and (.matches | type == "object")' >/dev/null; then
  error_exit "project risk path helper returned invalid evidence"
fi
if ! state_json="$(printf '%s\n' "$state_json" | jq --argjson matches "$risk_path_matches" '.risk_path_matches = $matches')"; then
  error_exit "could not attach validated project risk matches"
fi

if [ "$paths_only" -eq 1 ]; then
  # Path risk only (#1449): no blockers, CI policy, why-safe or session data.
  if ! paths_result="$(changed_file_risk "$state_json")"; then
    error_exit "changed_file_risk failed"
  fi
  if ! printf '%s\n' "$paths_result" | jq -e 'type == "object" and (.files | type == "array")' >/dev/null; then
    error_exit "changed_file_risk returned invalid JSON"
  fi
  printf '%s\n' "$paths_result" | jq \
    '{risk, reasons, files, read_only_guarantee: "No tracker status updates, labels, comments, reviewer-loop runs, CI polling, merges, issue closure, or branch deletion were performed."}'
  exit 0
fi
state_json="$(workflow_merge_ci_policy_into_json "$state_json" "$effective_root" "$product_repo")"

result_json="$(classify_state "$state_json")"
if [ -n "$merge_session" ]; then
  budget_repo="$(printf '%s\n' "$state_json" | jq -r '.github_repo // .repository // .repo // ""')"
  budget_pr="$(printf '%s\n' "$state_json" | jq -r '.pr_number // .number // ""')"
  budget_head="$(printf '%s\n' "$state_json" | jq -r '.head_sha // .headRefOid // ""')"
  budget_base="$(printf '%s\n' "$state_json" | jq -r '.base // .baseRefName // ""')"
  if ! budget_evidence="$(python3 "$SCRIPT_DIR/workflow-merge-budget.py" check \
      --session "$merge_session" --repo "$budget_repo" --pr "$budget_pr" \
      --head "$budget_head" --base "$budget_base" --repo-root "$effective_root" 2>&1)"; then
    if ! printf '%s\n' "$budget_evidence" | jq -e 'type == "object"' >/dev/null 2>&1; then
      budget_evidence='{"outcome":"Deferred","reason":"optional merge-session binding is unreadable"}'
    fi
  fi
  result_json="$(printf '%s\n' "$result_json" | jq --argjson budget "$budget_evidence" '.budget = $budget')"
fi
if [ "$json_output" -eq 1 ]; then
  printf '%s\n' "$result_json" | jq '.'
else
  print_text_result "$result_json"
fi
