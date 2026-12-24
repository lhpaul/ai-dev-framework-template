#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"
# shellcheck source=scripts/development-workflow/closing-keyword-lib.sh
source "$SCRIPT_DIR/closing-keyword-lib.sh"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/development-workflow/item-completion-self-check.sh \
    --issue <issue> --branch <branch> --stage <stage> --worktree-path <path> \
    [--repo-root <path>] [--pr <number>] [--expected-base <branch>] \
    [--expected-label <label>] [--forbid-label <label>] \
    [--require-clean true|false] [--require-ci-green true|false] \
    [--require-review-summary true|false] [--require-review-threads true|false] \
    [--tracker-required true|false] [--expected-tracker-status <status>] \
    [--changed-file-prefix <prefix>] [--claim <name|required|evidence>] \
    [--followup <issue|LINEAR-ID>=<fixed|deferred>]... \
    [--followup-observed-state <LINEAR-ID>=<status>]...

Prints a stable Markdown section headed "## Ground-Truth Completion Verification".
Rows are marked verified, not_applicable, unavailable_optional,
unavailable_required, or discrepancy. Any discrepancy or unavailable_required
surface exits non-zero.

--followup classifies each follow-up issue filed during the item as "fixed"
(the fix is in this PR's diff; eligible to close on merge) or "deferred"
(future-work issue; must stay open). A deferred issue that is closed, or that
the PR body closes with a closing keyword (Closes/Fixes/Resolves #N), is a
discrepancy. Deferred issues whose state or PR text cannot be read, or checked
without --pr, are unavailable_required. <issue> is a GitHub issue number or a
Linear issue identifier (<TEAM>-<number>, for example LEA-123); malformed
values are rejected. A Linear follow-up is not a GitHub issue, so gh cannot read
its state: a deferred Linear follow-up is checked for a Linear magic word
(close, fix, resolve, complete and implement forms and "linear issue", with
a ':' separator, lists and issue URLs) in the
PR title, body or commit messages (discrepancy when present) and needs its
status read through the Linear MCP as --followup-observed-state LEA-999=<status>. A terminal status (Merged, Released, Done,
Canceled, Cancelled, Duplicate, Closed, Completed) is a discrepancy. Only a
recognized open status verifies (case-insensitive: Backlog, Triage, Todo,
Writing Spec, Spec in Review, Spec Ready, Writing Plan, Plan in Review, Plan
Ready, In Development, Development in Review, In Progress, or the Linear state
types backlog, unstarted and started); a missing or unrecognized status is
unavailable_required. The option may repeat: a terminal status wins whatever the
order, and differing non-terminal statuses are unavailable_required. In workflow_hub mode the issue state is
read from the tracker (hub) repository and only qualified <hub>#N references
count as closing it.

With --require-review-summary true, each human deferral that the reviewer loop
applied to a local-ai-reviewer finding of the current head (#2344) adds its own
"deferred" follow-up row, without --followup. Its follow-up may also be
owner/repo#N or an issue URL, read in that repository. Declaring such an issue
"fixed" is a discrepancy. pull_request.local_reviewer_head is a discrepancy when
a deferral the verdict rests on is no longer valid, and unavailable_required
when that cannot be read.

For tests or constrained runners, WORKFLOW_SELF_CHECK_TRACKER_STATUS can provide
the tracker status directly. Set it to __FAIL__ to simulate an unavailable
tracker read.
EOF
}

require_option_value() {
  local option="$1"
  if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
    workflow_diagnostic "$option requires a value." >&2
    usage >&2
    exit 64
  fi
}

issue=""
expected_branch=""
stage=""
worktree_path=""
repo_root=""
pr_number=""
expected_base=""
require_clean="true"
require_ci_green="true"
require_review_summary="false"
require_review_threads="false"
tracker_required="false"
expected_tracker_status=""
changed_file_prefix=""
expected_labels=()
forbidden_labels=()
claims=()
followups=()
# Linear follow-up statuses read through the Linear MCP, as parallel arrays
# (Bash 3.2 has no maps).
followup_observed_ids=()
followup_observed_values=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --issue)
      require_option_value "$@"
      issue="$2"
      shift 2
      ;;
    --branch)
      require_option_value "$@"
      expected_branch="$2"
      shift 2
      ;;
    --stage)
      require_option_value "$@"
      stage="$2"
      shift 2
      ;;
    --worktree-path)
      require_option_value "$@"
      worktree_path="$2"
      shift 2
      ;;
    --repo-root)
      require_option_value "$@"
      repo_root="$2"
      shift 2
      ;;
    --pr)
      require_option_value "$@"
      pr_number="$2"
      shift 2
      ;;
    --expected-base)
      require_option_value "$@"
      expected_base="$2"
      shift 2
      ;;
    --expected-label)
      require_option_value "$@"
      expected_labels+=("$2")
      shift 2
      ;;
    --forbid-label)
      require_option_value "$@"
      forbidden_labels+=("$2")
      shift 2
      ;;
    --require-clean)
      require_option_value "$@"
      require_clean="$2"
      shift 2
      ;;
    --require-ci-green)
      require_option_value "$@"
      require_ci_green="$2"
      shift 2
      ;;
    --require-review-summary)
      require_option_value "$@"
      require_review_summary="$2"
      shift 2
      ;;
    --require-review-threads)
      require_option_value "$@"
      require_review_threads="$2"
      shift 2
      ;;
    --tracker-required)
      require_option_value "$@"
      tracker_required="$2"
      shift 2
      ;;
    --expected-tracker-status)
      require_option_value "$@"
      expected_tracker_status="$2"
      tracker_required="true"
      shift 2
      ;;
    --changed-file-prefix)
      require_option_value "$@"
      changed_file_prefix="$2"
      shift 2
      ;;
    --claim)
      require_option_value "$@"
      claims+=("$2")
      shift 2
      ;;
    --followup)
      require_option_value "$@"
      if ! [[ "$2" =~ ^([1-9][0-9]*|[A-Z][A-Z0-9]*-[1-9][0-9]*)=(fixed|deferred)$ ]]; then
        workflow_diagnostic "--followup requires <issue-number|LINEAR-ID>=<fixed|deferred>." >&2
        usage >&2
        exit 64
      fi
      followups+=("$2")
      shift 2
      ;;
    --followup-observed-state)
      require_option_value "$@"
      if ! [[ "$2" =~ ^[A-Z][A-Z0-9]*-[1-9][0-9]*=.*[^[:space:]].*$ ]]; then
        workflow_diagnostic "--followup-observed-state requires <LINEAR-ID>=<status>." >&2
        usage >&2
        exit 64
      fi
      followup_observed_ids+=("${2%%=*}")
      followup_observed_values+=("${2#*=}")
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      workflow_diagnostic "Unknown option: $1" >&2
      usage >&2
      exit 64
      ;;
  esac
done

is_true() {
  case "${1:-}" in
    true|1|yes) return 0 ;;
    false|0|no|"") return 1 ;;
    *)
      workflow_diagnostic "ERROR: configuration validation error" >&2
      exit 64
      ;;
  esac
}

validate_bool_option() {
  local option="$1"
  local value="$2"
  case "${value:-}" in
    true|1|yes|false|0|no|"") ;;
    *)
      workflow_diagnostic "ERROR: configuration validation error; key=$option" >&2
      exit 64
      ;;
  esac
}

if [ -z "$issue" ] || [ -z "$expected_branch" ] || [ -z "$stage" ] || [ -z "$worktree_path" ]; then
  usage >&2
  exit 64
fi

validate_bool_option "--require-clean" "$require_clean"
validate_bool_option "--require-ci-green" "$require_ci_green"
validate_bool_option "--require-review-summary" "$require_review_summary"
validate_bool_option "--require-review-threads" "$require_review_threads"
validate_bool_option "--tracker-required" "$tracker_required"

if [ -z "$repo_root" ]; then
  repo_root="$worktree_path"
fi

rows=()
failure_count=0
discrepancy_count=0
unavailable_required_count=0

md_escape() {
  printf '%s' "${1:-}" | workflow_redact_text | tr '\n' ' ' | sed 's/|/\\|/g; s/[[:space:]][[:space:]]*/ /g; s/^ //; s/ $//'
}

add_row() {
  local surface="$1"
  local result="$2"
  local observed="$3"
  local evidence="$4"
  rows+=("| $(md_escape "$surface") | $(md_escape "$result") | $(md_escape "$observed") | $(md_escape "$evidence") |")
  case "$result" in
    discrepancy)
      discrepancy_count=$((discrepancy_count + 1))
      failure_count=$((failure_count + 1))
      ;;
    unavailable_required)
      unavailable_required_count=$((unavailable_required_count + 1))
      failure_count=$((failure_count + 1))
      ;;
  esac
}

# capture_streams <command> [args...]
#
# Runs the command and keeps its stdout in captured_stdout and its stderr in
# captured_stderr. Returns the command's exit status. gh and workflow-lib.sh
# write hints and warnings to stderr on successful reads, so stderr must never
# be part of a value that is parsed or compared (#2336, #1870). Without a
# temporary file the read still runs and only its stderr is lost.
captured_stdout=""
captured_stderr=""
capture_streams() {
  local stderr_file="" status=0
  captured_stdout=""
  captured_stderr=""
  stderr_file="$(mktemp "${TMPDIR:-/tmp}/self-check-stderr.XXXXXX" 2>/dev/null)" || stderr_file="/dev/null"
  captured_stdout="$("$@" 2>"$stderr_file")" || status=$?
  if [ "$stderr_file" != "/dev/null" ]; then
    captured_stderr="$(cat "$stderr_file" 2>/dev/null)" || captured_stderr=""
    rm -f "$stderr_file"
  fi
  return "$status"
}

# stdout_or_error <command> [args...]
#
# Prints only stdout when the command succeeds. When it fails, also prints its
# stderr as failure evidence and returns its exit status.
stdout_or_error() {
  local status=0
  capture_streams "$@" || status=$?
  [ -z "$captured_stdout" ] || printf '%s\n' "$captured_stdout"
  if [ "$status" -ne 0 ] && [ -n "$captured_stderr" ]; then
    printf '%s\n' "$captured_stderr"
  fi
  return "$status"
}

json_field() {
  local json="$1"
  local filter="$2"
  local output=""
  if ! output="$(printf '%s\n' "$json" | jq -r "$filter" 2>&1)"; then
    printf '%s\n' "$output"
    return 1
  fi
  printf '%s\n' "$output"
}

bot_login_for_platform() {
  case "$1" in
    coderabbit) printf 'coderabbitai\n' ;;
    devin) printf 'devin-ai-integration\n' ;;
    greptile) printf 'greptile-apps\n' ;;
    codex-github) printf '%s\n' "${CODEX_GITHUB_BOT_LOGIN:-chatgpt-codex-connector[bot]}" ;;
    claude-code-action) printf '%s\n' "${CLAUDE_CODE_ACTION_BOT_LOGIN:-claude[bot]}" ;;
    copilot) printf '%s\n' "${COPILOT_BOT_LOGIN:-copilot-pull-request-reviewer[bot]}" ;;
    bugbot) printf '%s\n' "${BUGBOT_BOT_LOGIN:-cursor[bot]}" ;;
    ronda) printf '%s\n' "${RONDA_BOT_LOGIN:-ronda[bot]}" ;;
    *) printf '\n' ;;
  esac
}

# Platforms that never post GitHub review threads (local runtime / CLI only).
platform_has_no_review_threads() {
  case "$1" in
    local-ai-reviewer|coderabbit-cli|pr-agent|haystack) return 0 ;;
    *) return 1 ;;
  esac
}

# True when at least one review platform is configured and every configured
# platform is a no-thread platform, so the review-threads row cannot apply.
configured_platforms_all_no_thread() {
  local config_file=""
  local platform=""
  local seen=0

  local resolved_platforms
  config_file="$(workflow_effective_config_file 2>/dev/null || workflow_config_file)"
  resolved_platforms="$(configured_review_platforms "$config_file")" || return 2
  while IFS= read -r platform; do
    [ -n "$platform" ] || continue
    platform_has_no_review_threads "$platform" || return 1
    seen=1
  done <<< "$resolved_platforms"
  [ "$seen" -eq 1 ]
}

thread_bot_login_variants() {
  local bot_login="$1"
  [ -n "$bot_login" ] || return 0

  printf '%s\n' "$bot_login"
  case "$bot_login" in
    *"[bot]") printf '%s\n' "${bot_login%"[bot]"}" ;;
    *) printf '%s[bot]\n' "$bot_login" ;;
  esac
}

configured_review_platforms() {
  local config_file="$1"

  if [ "$config_file" = "$(workflow_config_file)" ]; then
    WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 workflow_config_review_platforms "$config_file"
  else
    workflow_config_review_platforms "$config_file"
  fi
}

configured_thread_bot_logins_json() {
  local config_file=""
  local platform=""
  local bot_login=""
  local -a bot_logins=()

  local resolved_platforms
  config_file="$(workflow_effective_config_file 2>/dev/null || workflow_config_file)"
  resolved_platforms="$(configured_review_platforms "$config_file")" || return 2
  while IFS= read -r platform; do
    [ -n "$platform" ] || continue
    bot_login="$(bot_login_for_platform "$platform")"
    [ -n "$bot_login" ] || continue
    while IFS= read -r bot_login_variant; do
      [ -n "$bot_login_variant" ] || continue
      bot_logins+=("$bot_login_variant")
    done < <(thread_bot_login_variants "$bot_login")
  done <<< "$resolved_platforms"

  if [ "${#bot_logins[@]}" -eq 0 ]; then
    printf '[]\n'
    return 0
  fi

  printf '%s\n' "${bot_logins[@]}" | jq -R . | jq -s 'unique'
}

fetch_review_threads_json() {
  local owner="$1"
  local name="$2"
  local number="$3"
  local cursor=""
  local response=""
  local combined="[]"
  local nodes=""
  local has_next=""
  local end_cursor=""
  local query='
    query($owner: String!, $name: String!, $number: Int!, $cursor: String) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          reviewThreads(first: 100, after: $cursor) {
            nodes { isResolved isOutdated comments(first: 1) { nodes { databaseId author { login } body } } }
            pageInfo { hasNextPage endCursor }
          }
        }
      }
    }'

  while :; do
    if [ -n "$cursor" ]; then
      response="$(stdout_or_error gh api graphql -F owner="$owner" -F name="$name" -F number="$number" -F cursor="$cursor" -f query="$query")" || {
        printf '%s\n' "$response"
        return 1
      }
    else
      response="$(stdout_or_error gh api graphql -F owner="$owner" -F name="$name" -F number="$number" -f query="$query")" || {
        printf '%s\n' "$response"
        return 1
      }
    fi

    nodes="$(printf '%s\n' "$response" | jq -c '.data.repository.pullRequest.reviewThreads.nodes // []' 2>&1)" || {
      printf '%s\n' "$nodes"
      return 1
    }
    combined="$(jq -c --argjson existing "$combined" --argjson nodes "$nodes" '$existing + $nodes' <<< '{}')" || return 1

    has_next="$(printf '%s\n' "$response" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage // false' 2>&1)" || {
      printf '%s\n' "$has_next"
      return 1
    }
    [ "$has_next" = "true" ] || break

    end_cursor="$(printf '%s\n' "$response" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor // ""' 2>&1)" || {
      printf '%s\n' "$end_cursor"
      return 1
    }
    if [ -z "$end_cursor" ] || [ "$end_cursor" = "null" ]; then
      printf 'reviewThreads pagination reported hasNextPage=true without endCursor\n'
      return 1
    fi
    cursor="$end_cursor"
  done

  printf '%s\n' "$combined"
}

fetch_latest_review_summary() {
  local repo="$1"
  local number="$2"
  local records=""
  local latest=""

  records="$(stdout_or_error gh api "repos/$repo/issues/$number/comments" --paginate --jq '
    .[]
    | select((.body // "") | test("Automated Reviewer Loop Summary|Reviewer Loop Summary|No blocking PR feedback"))
    | {body: (.body // ""), updated_at: (.updated_at // ""), created_at: (.created_at // "")}
  ')" || {
    printf '%s\n' "$records"
    return 1
  }

  latest="$(printf '%s\n' "$records" | jq -s -r 'sort_by(.updated_at // .created_at // "") | last | .body // ""' 2>&1)" || {
    printf '%s\n' "$latest"
    return 1
  }

  printf '%s\n' "$latest"
}

extract_reviewer_loop_history_json() {
  awk '
    index($0, "<!-- reviewer-loop-history:v1 -->") > 0 {
      seen_marker = 1
      in_json = 0
      block = ""
      next
    }
    seen_marker && $0 ~ /^```json[[:space:]]*$/ {
      in_json = 1
      block = ""
      next
    }
    in_json && $0 ~ /^```[[:space:]]*$/ {
      latest = block
      in_json = 0
      seen_marker = 0
      next
    }
    in_json {
      block = block $0 "\n"
    }
    END {
      printf "%s", latest
    }
  '
}

local_ai_reviewer_configured() {
  local config_file
  local platform

  local resolved_platforms
  config_file="$(workflow_effective_config_file 2>/dev/null || workflow_config_file)"
  resolved_platforms="$(configured_review_platforms "$config_file")" || return 2
  while IFS= read -r platform; do
    [ "$platform" = "local-ai-reviewer" ] && return 0
  done <<< "$resolved_platforms"
  return 1
}

fetch_unreplied_rest_review_comments_count() {
  local repo="$1"
  local number="$2"
  local bot_logins_json="$3"
  local graph_thread_comment_ids_json="$4"
  local result=""

  result="$(
    gh api "repos/$repo/pulls/$number/comments" --paginate 2>/dev/null \
      | jq -s --argjson botLogins "$bot_logins_json" --argjson graphThreadCommentIds "$graph_thread_comment_ids_json" '
          [ .[][]? ] as $comments
          | (
              [
                $comments[]
                | select(
                    .in_reply_to_id != null and
                    (.user.login as $author | ($botLogins | index($author)) == null) and
                    ((.user.login // "") | test("\\[bot\\]$") | not)
                  )
                | .in_reply_to_id
              ]
              | unique
            ) as $human_replied_ids
          | [
              $comments[]
              | select(.in_reply_to_id == null)
              | select((.body // "") | contains("✅ Addressed") | not)
              | select(.user.login as $author | ($botLogins | index($author)) != null)
              | select(.id as $id | ($human_replied_ids | index($id)) == null)
              | select(.id as $id | ($graphThreadCommentIds | index($id)) == null)
            ]
          | length
        '
  )" || {
    printf '%s\n' "$result"
    return 1
  }

  printf '%s\n' "${result:-0}"
}

reviewer_check_name_for_platform() {
  case "$1" in
    haystack) printf '%s\n' "${HAYSTACK_CHECK_NAME:-Haystack / Review}" ;;
    bugbot) printf '%s\n' "${BUGBOT_CHECK_NAME:-Cursor Bugbot}" ;;
    ronda) printf '%s\n' "${RONDA_CHECK_NAME:-Ronda review}" ;;
    *) printf '\n' ;;
  esac
}

reviewer_check_names_json() {
  local config_file=""
  local platform=""
  local check_name=""
  local -a check_names=()

  local resolved_platforms
  config_file="$(workflow_effective_config_file 2>/dev/null || workflow_config_file)"
  resolved_platforms="$(configured_review_platforms "$config_file")" || return 2
  while IFS= read -r platform; do
    [ -n "$platform" ] || continue
    check_name="$(reviewer_check_name_for_platform "$platform")"
    [ -n "$check_name" ] || continue
    check_names+=("$check_name")
  done <<< "$resolved_platforms"

  if [ "${#check_names[@]}" -eq 0 ]; then
    printf '[]\n'
    return 0
  fi

  printf '%s\n' "${check_names[@]}" | jq -R . | jq -s 'unique'
}

# worktree_path_for_branch <branch> <git-worktree-list---porcelain-output>
#
# Parses `git worktree list --porcelain` output and prints the worktree path
# whose checked-out branch is <branch>, or nothing if no linked worktree has
# that branch checked out. `git worktree list` enumerates every worktree
# linked to the repository regardless of which one it is invoked from, so
# this works even when $repo_root/$worktree_path is the wrong path.
worktree_path_for_branch() {
  local branch="$1"
  local list_output="$2"
  printf '%s\n' "$list_output" | awk -v want="refs/heads/$branch" '
    /^worktree / { path = substr($0, 10) }
    /^branch / { if ($0 == "branch " want) { print path; exit } }
  '
}

workflow_bind_local_config_root "$repo_root" || exit 2
repo_root="$(workflow_local_config_root)"
workflow_command_with_safe_stderr cd "$repo_root"

resolved_repo_root="$(pwd -P)"
resolved_worktree_path="$(CDPATH='' cd -- "$worktree_path" 2>/dev/null && pwd -P || printf '%s' "$worktree_path")"

worktree_list=""
worktree_list_available="true"
if ! worktree_list="$(git worktree list --porcelain 2>&1)"; then
  worktree_list_available="false"
fi

# Detect the "caller passed the wrong --worktree-path" pattern: the expected
# branch IS checked out somewhere in this repository's worktrees, just not at
# the path the caller supplied (e.g. the main clone instead of the actual
# item worktree, or a sibling item's worktree). When true, a branch mismatch
# below is a caller path error, not evidence of branch contamination, and
# gets its own distinct diagnostic row instead of being folded into the
# generic repository.branch discrepancy.
expected_branch_worktree_path=""
resolved_expected_branch_worktree_path=""
caller_worktree_path_mismatch="false"
if [ "$worktree_list_available" = "true" ]; then
  expected_branch_worktree_path="$(worktree_path_for_branch "$expected_branch" "$worktree_list")"
  if [ -n "$expected_branch_worktree_path" ]; then
    resolved_expected_branch_worktree_path="$(CDPATH='' cd -- "$expected_branch_worktree_path" 2>/dev/null && pwd -P || printf '%s' "$expected_branch_worktree_path")"
    if [ "$resolved_expected_branch_worktree_path" != "$resolved_worktree_path" ]; then
      caller_worktree_path_mismatch="true"
    fi
  fi
fi

# detached_head_returned_to_base <pr-number> <expected-base>
#
# Issue #1846: after a merged PR, post-merge-cleanup.sh detaches the caller's
# own worktree onto the updated base instead of deleting the branch it stands
# on (#1386/#1831), so `git rev-parse --abbrev-ref HEAD` reports `HEAD`. That
# detached checkout has returned to the expected base when the PR is merged and
# HEAD equals or descends from the base tip (the local base branch, or the
# origin remote-tracking base when no local branch exists). Prints the
# accepted evidence on success, or the reason the detached HEAD was not
# accepted on failure. A PR that is not merged never qualifies, so unmerged
# items keep the existing branch-name rule.
detached_head_returned_to_base() {
  local pr="$1"
  local base="$2"
  local slug="" state_json="" pr_state="" base_ref="" base_tip="" head_oid=""

  if ! git check-ref-format --branch "$base" >/dev/null 2>&1; then
    printf 'expected base %s is not a valid branch name\n' "$base"
    return 1
  fi
  if ! slug="$(stdout_or_error repo_slug)"; then
    printf 'PR #%s state unavailable: %s\n' "$pr" "$slug"
    return 1
  fi
  if ! state_json="$(stdout_or_error gh pr view "$pr" --repo "$slug" --json state)" \
    || ! pr_state="$(printf '%s\n' "$state_json" | jq -r '.state // ""' 2>/dev/null)"; then
    printf 'PR #%s state unavailable\n' "$pr"
    return 1
  fi
  if [ "$pr_state" != "MERGED" ]; then
    printf 'PR #%s is not merged (state=%s)\n' "$pr" "${pr_state:-unknown}"
    return 1
  fi
  for base_ref in "refs/heads/$base" "refs/remotes/origin/$base"; do
    if base_tip="$(git rev-parse --verify --quiet "${base_ref}^{commit}")" && [ -n "$base_tip" ]; then
      break
    fi
    base_tip=""
  done
  if [ -z "$base_tip" ]; then
    printf 'expected base %s not found locally\n' "$base"
    return 1
  fi
  if ! head_oid="$(git rev-parse --verify --quiet "HEAD^{commit}")" || [ -z "$head_oid" ]; then
    printf 'unable to read detached HEAD\n'
    return 1
  fi
  if ! git merge-base --is-ancestor "$base_tip" "$head_oid" 2>/dev/null; then
    printf 'detached HEAD %s does not equal or descend from %s tip %s\n' "${head_oid:0:12}" "$base_ref" "${base_tip:0:12}"
    return 1
  fi
  if [ "$head_oid" = "$base_tip" ]; then
    printf 'detached HEAD %s equals %s tip; PR #%s merged\n' "${head_oid:0:12}" "$base_ref" "$pr"
  else
    printf 'detached HEAD %s descends from %s tip %s; PR #%s merged\n' "${head_oid:0:12}" "$base_ref" "${base_tip:0:12}" "$pr"
  fi
}

current_branch=""
returned_to_expected_base="false"
returned_to_base_evidence="local checkout returned to expected base; PR head check verifies item branch"
detached_head_rejection=""
if current_branch="$(git rev-parse --abbrev-ref HEAD 2>&1)"; then
  if [ -n "$pr_number" ] && [ -n "$expected_base" ] && [ "$current_branch" = "$expected_base" ]; then
    returned_to_expected_base="true"
  elif [ -n "$pr_number" ] && [ -n "$expected_base" ] && [ "$current_branch" = "HEAD" ] \
    && [ "$current_branch" != "$expected_branch" ]; then
    if detached_evidence="$(detached_head_returned_to_base "$pr_number" "$expected_base")"; then
      returned_to_expected_base="true"
      returned_to_base_evidence="local checkout returned to expected base ($detached_evidence); PR head check verifies item branch"
    else
      detached_head_rejection="$detached_evidence"
    fi
  fi
  if [ "$current_branch" = "$expected_branch" ]; then
    add_row "repository.branch" "verified" "$current_branch" "git rev-parse --abbrev-ref HEAD"
  elif is_true "$returned_to_expected_base"; then
    add_row "repository.branch" "verified" "$current_branch" "$returned_to_base_evidence"
  else
    branch_evidence="git rev-parse --abbrev-ref HEAD"
    if [ -n "$detached_head_rejection" ]; then
      branch_evidence="$branch_evidence; detached HEAD not accepted as expected base: $detached_head_rejection"
    fi
    add_row "repository.branch" "discrepancy" "expected=$expected_branch observed=$current_branch" "$branch_evidence"
    if [ "$caller_worktree_path_mismatch" = "true" ]; then
      add_row "caller.worktree_path" "discrepancy" "expected branch $expected_branch is checked out at $resolved_expected_branch_worktree_path, not the supplied --worktree-path $resolved_worktree_path; re-run this check with --worktree-path $resolved_expected_branch_worktree_path" "git worktree list --porcelain"
    fi
  fi
else
  add_row "repository.branch" "unavailable_required" "$current_branch" "git rev-parse --abbrev-ref HEAD"
fi

head_sha=""
if head_sha="$(git rev-parse --short HEAD 2>&1)" && [ -n "$head_sha" ]; then
  add_row "repository.head" "verified" "$head_sha" "git rev-parse --short HEAD"
else
  add_row "repository.head" "unavailable_required" "unable to read HEAD" "$head_sha"
fi

if [ "$resolved_repo_root" = "$resolved_worktree_path" ]; then
  add_row "workspace.path" "verified" "$resolved_worktree_path" "pwd -P"
else
  add_row "workspace.path" "discrepancy" "expected=$resolved_worktree_path observed=$resolved_repo_root" "pwd -P"
fi

status_short=""
if status_short="$(git status --short 2>&1)"; then
  if [ -z "$status_short" ]; then
    add_row "workspace.status" "verified" "clean" "git status --short"
  elif is_true "$require_clean"; then
    add_row "workspace.status" "discrepancy" "$status_short" "git status --short"
  else
    add_row "workspace.status" "verified" "$status_short" "git status --short (dirty allowed)"
  fi
else
  add_row "workspace.status" "unavailable_required" "$status_short" "git status --short"
fi

if [ "$worktree_list_available" = "true" ]; then
  if grep -Fq "branch refs/heads/$expected_branch" <<<"$worktree_list"; then
    add_row "workspace.worktrees" "verified" "expected branch present; path=$resolved_worktree_path" "git worktree list --porcelain"
  elif is_true "$returned_to_expected_base"; then
    add_row "workspace.worktrees" "verified" "$returned_to_base_evidence" "git worktree list --porcelain"
  else
    add_row "workspace.worktrees" "discrepancy" "expected branch $expected_branch not found in worktree list" "git worktree list --porcelain"
  fi
else
  add_row "workspace.worktrees" "unavailable_required" "$worktree_list" "git worktree list --porcelain"
fi

if [ -n "$pr_number" ]; then
  pr_repo=""
  if ! pr_repo="$(stdout_or_error repo_slug)"; then
    add_row "pull_request" "unavailable_required" "$pr_repo" "repo_slug"
  elif pr_json="$(stdout_or_error gh pr view "$pr_number" --repo "$pr_repo" --json number,baseRefName,headRefName,headRefOid,isDraft,labels,files,statusCheckRollup,comments)"; then
    if ! command -v jq >/dev/null 2>&1; then
      add_row "pull_request" "unavailable_required" "jq not found" "jq is required to parse gh pr view JSON"
    elif ! printf '%s\n' "$pr_json" | jq -e . >/dev/null 2>&1; then
      add_row "pull_request" "unavailable_required" "invalid JSON from gh pr view" "gh pr view $pr_number"
    elif ! pr_head="$(json_field "$pr_json" '.headRefName')" \
      || ! pr_base="$(json_field "$pr_json" '.baseRefName')" \
      || ! pr_head_oid="$(json_field "$pr_json" '.headRefOid // ""')" \
      || ! pr_draft="$(json_field "$pr_json" '.isDraft')" \
      || ! pr_labels="$(json_field "$pr_json" '[(.labels // [])[].name] | join(",")')" \
      || ! pr_files="$(json_field "$pr_json" '[(.files // [])[].path] | join(",")')"; then
      add_row "pull_request" "unavailable_required" "failed to parse PR JSON fields" "gh pr view $pr_number --json ..."
    else

      if [ "$pr_head" = "$expected_branch" ]; then
        add_row "pull_request.head" "verified" "$pr_head" "gh pr view $pr_number --json headRefName"
      else
        add_row "pull_request.head" "discrepancy" "expected=$expected_branch observed=$pr_head" "gh pr view $pr_number --json headRefName"
      fi

      if [ -n "$pr_head_oid" ] && [ "$current_branch" = "$expected_branch" ]; then
        local_head_oid="$(git rev-parse HEAD 2>&1)" || local_head_oid=""
        if [ "$local_head_oid" = "$pr_head_oid" ]; then
          add_row "repository.head.pr_tip" "verified" "${head_sha:-$local_head_oid}" "git rev-parse HEAD matches gh pr view headRefOid"
        else
          add_row "repository.head.pr_tip" "discrepancy" "local=${local_head_oid:-unavailable} pr=$pr_head_oid" "git rev-parse HEAD vs gh pr view headRefOid"
        fi
      elif [ -n "$pr_head_oid" ] && is_true "$returned_to_expected_base"; then
        add_row "repository.head.pr_tip" "verified" "${pr_head_oid:0:12}" "local checkout returned to expected base; PR headRefOid verifies item tip"
      fi

      if [ -z "$expected_base" ] || [ "$pr_base" = "$expected_base" ]; then
        add_row "pull_request.base" "verified" "$pr_base" "gh pr view $pr_number --json baseRefName"
      else
        add_row "pull_request.base" "discrepancy" "expected=$expected_base observed=$pr_base" "gh pr view $pr_number --json baseRefName"
      fi

      if [ "$pr_draft" = "false" ]; then
        add_row "pull_request.readiness" "verified" "isDraft=false" "gh pr view $pr_number --json isDraft"
      else
        add_row "pull_request.readiness" "discrepancy" "isDraft=$pr_draft" "gh pr view $pr_number --json isDraft"
      fi

      if [ "${#expected_labels[@]}" -gt 0 ]; then
        for label in "${expected_labels[@]}"; do
          if grep -Fq ",$label," <<<",$pr_labels,"; then
            add_row "pull_request.label.$label" "verified" "present" "gh pr view $pr_number --json labels"
          else
            add_row "pull_request.label.$label" "discrepancy" "missing; observed=$pr_labels" "gh pr view $pr_number --json labels"
          fi
        done
      fi

      if [ "${#forbidden_labels[@]}" -gt 0 ]; then
        for label in "${forbidden_labels[@]}"; do
          if grep -Fq ",$label," <<<",$pr_labels,"; then
            add_row "pull_request.label.$label" "discrepancy" "forbidden label present; observed=$pr_labels" "gh pr view $pr_number --json labels"
          else
            add_row "pull_request.label.$label" "verified" "absent" "gh pr view $pr_number --json labels"
          fi
        done
      fi

      if [ -n "$changed_file_prefix" ]; then
        if outside_files="$(printf '%s\n' "$pr_json" | jq -r --arg prefix "$changed_file_prefix" '[(.files // [])[].path | select(startswith($prefix) | not)] | join(",")' 2>&1)"; then
          if [ -z "$outside_files" ]; then
            add_row "pull_request.changed_files" "verified" "$pr_files" "all files match prefix $changed_file_prefix"
          else
            add_row "pull_request.changed_files" "discrepancy" "outside_prefix=$outside_files" "gh pr view $pr_number --json files"
          fi
        else
          add_row "pull_request.changed_files" "unavailable_required" "$outside_files" "gh pr view $pr_number --json files"
        fi
      else
        add_row "pull_request.changed_files" "verified" "$pr_files" "gh pr view $pr_number --json files"
      fi

      if ! reviewer_checks="$(reviewer_check_names_json)"; then
        add_row "pull_request.reviewer_configuration" "unavailable_required" "source resolution failed" "configured review platforms"
        reviewer_checks='[]'
      fi
      # Superseded runs stay in the rollup; judge only the latest run per
      # check (shared helper, workflow-lib.sh, #1559).
      if normalized_checks="$(printf '%s\n' "$pr_json" | normalize_status_check_rollup 2>&1)" \
        && check_summary="$(printf '%s\n' "$normalized_checks" | jq -r --argjson reviewerChecks "$reviewer_checks" '
        .
        | map(select(([.name // "", .context // "", .workflowName // ""] | any(. as $n | ($reviewerChecks | index($n)) != null)) | not))
        | map({
            name: (.name // .context // .workflowName // "unknown"),
            state: (.state // ""),
            status: (.status // ""),
            conclusion: (.conclusion // "")
          })
        | map(.name + ":" + (if .conclusion != "" then .conclusion elif .state != "" then .state else .status end))
        | join(",")
      ' 2>&1)" \
        && blocking_checks="$(printf '%s\n' "$normalized_checks" | jq -r --argjson reviewerChecks "$reviewer_checks" '
          [
            .[]
            | select(([.name // "", .context // "", .workflowName // ""] | any(. as $n | ($reviewerChecks | index($n)) != null)) | not)
            | {state: (.state // ""), status: (.status // ""), conclusion: (.conclusion // "")}
            | select(
                ((.state != "") and (.state != "SUCCESS"))
                or
                ((.status != "") and (.status != "COMPLETED"))
                or
                ((.conclusion != "") and (.conclusion != "SUCCESS") and (.conclusion != "SKIPPED") and (.conclusion != "NEUTRAL"))
              )
          ]
          | length
        ' 2>&1)"; then
        if [ "$blocking_checks" = "0" ]; then
          add_row "pull_request.ci" "verified" "${check_summary:-no checks}" "gh pr view $pr_number --json statusCheckRollup"
        elif is_true "$require_ci_green"; then
          add_row "pull_request.ci" "discrepancy" "${check_summary:-blocking checks present}" "gh pr view $pr_number --json statusCheckRollup"
        else
          add_row "pull_request.ci" "verified" "${check_summary:-blocking checks allowed}" "CI green not required for this claim"
        fi
      else
        add_row "pull_request.ci" "unavailable_required" "$check_summary $blocking_checks" "gh pr view $pr_number --json statusCheckRollup"
      fi

      if latest_review_summary="$(fetch_latest_review_summary "$pr_repo" "$pr_number")"; then
        if [ -n "$latest_review_summary" ]; then
          normalized_review_summary="$(printf '%s\n' "$latest_review_summary" | tr -d '*')"
          if grep -Eq 'Result:[[:space:]]*(clean|skipped)|RESULT=(clean|skipped)|No blocking PR feedback' <<<"$normalized_review_summary"; then
            add_row "pull_request.review_summary" "verified" "clean_or_skipped" "paginated issue comments sorted by updated_at"
          elif is_true "$require_review_summary"; then
            add_row "pull_request.review_summary" "discrepancy" "summary present but not clean/skipped" "paginated issue comments sorted by updated_at"
          else
            add_row "pull_request.review_summary" "verified" "non_clean_summary_observed" "review summary clean state not required for this terminal claim"
          fi
        elif is_true "$require_review_summary"; then
          add_row "pull_request.review_summary" "unavailable_required" "missing reviewer-loop summary" "gh api repos/$pr_repo/issues/$pr_number/comments --paginate"
        else
          add_row "pull_request.review_summary" "unavailable_optional" "not claimed" "review summary not required for this terminal claim"
        fi
      else
        if is_true "$require_review_summary"; then
          add_row "pull_request.review_summary" "unavailable_required" "$latest_review_summary" "gh api repos/$pr_repo/issues/$pr_number/comments --paginate"
        else
          add_row "pull_request.review_summary" "unavailable_optional" "$latest_review_summary" "review summary not required for this terminal claim"
        fi
      fi

      if ! is_true "$require_review_summary"; then
        add_row "pull_request.local_reviewer_head" "unavailable_optional" "not claimed" "--require-review-summary not set"
      elif ! configured_review_platforms "$(workflow_effective_config_file 2>/dev/null || workflow_config_file)" >/dev/null; then
        add_row "pull_request.local_reviewer_head" "unavailable_required" "source resolution failed" "configured review platforms"
      elif local_ai_configured_status=0
        local_ai_reviewer_configured || local_ai_configured_status=$?
        [ "$local_ai_configured_status" -ne 0 ]; then
        if [ "$local_ai_configured_status" -eq 1 ]; then
          add_row "pull_request.local_reviewer_head" "unavailable_optional" "local-ai-reviewer not configured" "resolved platform list"
        else
          add_row "pull_request.local_reviewer_head" "unavailable_required" "source resolution failed" "configured review platforms"
        fi
      elif latest_review_summary="$(fetch_latest_review_summary "$pr_repo" "$pr_number")"; then
        if [ -n "$latest_review_summary" ]; then
          ledger_json="$(printf '%s\n' "$latest_review_summary" | extract_reviewer_loop_history_json)"
          if [ -z "$ledger_json" ] \
              || ! ledger_payload="$(printf '%s\n' "$ledger_json" | jq -c '.' 2>&1)"; then
            add_row "pull_request.local_reviewer_head" "unavailable_required" "ledger unreadable" "reviewer_loop_history.v1 in summary comment"
          elif ! printf '%s\n' "$ledger_payload" | jq -e '[.entries[]? | select(.reviewed_heads? | type == "array")] | length > 0' >/dev/null 2>&1; then
            add_row "pull_request.local_reviewer_head" "unavailable_required" "pre-field ledger entry" "reviewed_heads missing from ledger entries"
          elif ledger_local_record="$(printf '%s\n' "$ledger_payload" | jq -c '
              [
                .entries[]? as $entry
                | select(($entry.reviewed_heads? | type) == "array")
                | select(($entry.platform_results? | type) == "array")
                | ($entry.platform_results[]? | select(.platform == "local-ai-reviewer")) as $local_result
                | ($entry.reviewed_heads[]? | select(.platform == "local-ai-reviewer")) as $local_head
                | {result: ($local_result.result // ""), raw_reason: ($local_result.raw_reason // ""),
                   reviewed_head: ($local_head.reviewed_head // "")}
              ]
              | last
              | select(.result == "clean" or (.result == "skipped" and .raw_reason == "human_override"))
              | {reviewed_head, human_override: (.result == "skipped")}
              // empty
            ')"; then
            # Keep this branch self-contained when completion harnesses load it alone.
            # Verify the persisted small-findings exception, not a clean local verdict.
            # These are the existing Protocol 93 terminal fields and counted-round head
            # requirements. The local needs_fixes record remains unchanged (#2124).
            small_findings_completion_evidence() {
              local payload="$1" live_head="$2"
              printf '%s\n' "$payload" | jq -e --arg head "$live_head" '
                def current_head:
                  type == "string" and test("^[0-9a-fA-F]{40}$")
                  and (ascii_downcase == ($head | ascii_downcase));
                def current_small_round:
                  . as $round
                  | .small_findings_only == true
                    and (.classification_head | current_head)
                    and ((.contributing_platforms | type) == "array")
                    and (.contributing_platforms | length > 0)
                    and all(.contributing_platforms[];
                      . as $platform
                      | [$round.reviewed_heads[]? | select(.platform == $platform)] as $heads
                      | ($heads | length == 1)
                        and ($heads[0].reviewed_head | current_head));
                . as $history
                | .entries[-1] as $terminal
                | $terminal.small_findings_required_rounds as $required
                | .schema == "reviewer_loop_history.v1"
                  and ((.history_status // "available") == "available")
                  and ($terminal.result == "clean")
                  and ($terminal.reason == "small_findings_terminal")
                  and ($terminal.small_findings_stop == true)
                  and ($terminal.unresolved_thread_count == 0)
                  and ($required | type == "number" and . >= 1 and . <= 999 and floor == .)
                  and ($terminal.small_findings_rounds | type == "number" and floor == . and . >= $required)
                  and ($history.entries | length >= $required)
                  and all($history.entries[-$required:][]; current_small_round)
                  and ($terminal.contributing_platforms | index("local-ai-reviewer") != null)
                  and ([$terminal.platform_results[]? | select(.platform == "local-ai-reviewer")]
                    | length == 1 and .[0].result == "needs_fixes")
              ' >/dev/null 2>&1
            }
            # #2344: a verdict that depends on human deferrals counts only while
            # they are valid. Checked first, so the small-findings exception
            # cannot hide a withdrawn one.
            local_deferral_json="$(workflow_local_verdict_deferral_state "$pr_repo" "$pr_number" "${pr_head_oid:-}" "$ledger_payload")"
            local_deferral_state="$(printf '%s\n' "$local_deferral_json" | jq -r '.state')"
            local_deferral_note="$(printf '%s\n' "$local_deferral_json" | jq -r '
              if (.deferrals | length) == 0 then "" else
                "; deferred by a human: " + ([.deferrals[] | .finding + " to " + .follow_up] | join(", ")) end')"
            if [ -n "${pr_head_oid:-}" ] && [ "$local_deferral_state" = uncovered ]; then
              add_row "pull_request.local_reviewer_head" "discrepancy" "a human deferral this verdict depends on is no longer valid for ${pr_head_oid}${local_deferral_note}" "live reviewer-finding-deferral markers"
            elif [ -n "${pr_head_oid:-}" ] && [ "$local_deferral_state" = unreadable ] &&
                { [ -n "$ledger_local_record" ] || small_findings_completion_evidence "$ledger_payload" "$pr_head_oid"; }; then
              add_row "pull_request.local_reviewer_head" "unavailable_required" "the finding deferrals of the local verdict are unreadable" "reviewer_loop_history.v1 finding_deferrals + live reviewer-finding-deferral markers"
            elif small_findings_completion_evidence "$ledger_payload" "${pr_head_oid:-}"; then
              add_row "pull_request.local_reviewer_head" "verified" "small_findings_terminal evidence matches live headRefOid; local verdict remains needs_fixes${local_deferral_note}" "reviewer_loop_history.v1 consecutive current-head small rounds and zero unresolved threads"
            elif [ -z "$ledger_local_record" ] && printf '%s\n' "$ledger_payload" | jq -e '.entries[-1].reason == "small_findings_terminal"' >/dev/null 2>&1; then
              add_row "pull_request.local_reviewer_head" "discrepancy" "small_findings_terminal evidence incomplete or stale; rerun reviewer loop on current head and inspect counted rounds, contributor heads, local verdict, and thread audit" "reviewer_loop_history.v1 terminal evidence"
            elif [ -z "$ledger_local_record" ]; then
              add_row "pull_request.local_reviewer_head" "unavailable_required" "local-ai-reviewer head not recorded" "latest local-ai-reviewer reviewed_heads entry"
            elif ! ledger_local_head="$(printf '%s\n' "$ledger_local_record" | jq -r '.reviewed_head // ""')"; then
              add_row "pull_request.local_reviewer_head" "unavailable_required" "ledger parse failed" "reviewer_loop_history.v1 reviewed_heads"
            elif [ -z "${pr_head_oid:-}" ]; then
              add_row "pull_request.local_reviewer_head" "unavailable_required" "live headRefOid unavailable" "gh pr view headRefOid"
            elif [ "$ledger_local_head" = "$pr_head_oid" ] &&
                [ "$(printf '%s\n' "$ledger_local_record" | jq -r '.human_override // false')" = true ]; then
              # #2116: a human override counts only while its live marker is
              # still valid for the live head; the ledger record alone does not.
              if local_override_json="$(workflow_reviewer_human_override_json "$pr_repo" "$pr_number" "$pr_head_oid" local-ai-reviewer)"; then
                add_row "pull_request.local_reviewer_head" "verified" "human override by @$(printf '%s\n' "$local_override_json" | jq -r '.by // ""') matches live headRefOid; local-ai-reviewer did not run on this head" "reviewer_loop_history.v1 reviewed_heads + live reviewer-loop-human-override marker"
              else
                add_row "pull_request.local_reviewer_head" "discrepancy" "ledger records a human override but no valid live override marker exists for ${pr_head_oid}" "live reviewer-loop-human-override marker"
              fi
            elif [ "$ledger_local_head" = "$pr_head_oid" ]; then
              add_row "pull_request.local_reviewer_head" "verified" "ledger head matches live headRefOid${local_deferral_note}" "reviewer_loop_history.v1 reviewed_heads"
            else
              add_row "pull_request.local_reviewer_head" "discrepancy" "ledger head ${ledger_local_head} != live ${pr_head_oid}" "reviewer_loop_history.v1 reviewed_heads"
            fi
          else
            add_row "pull_request.local_reviewer_head" "unavailable_required" "ledger parse failed" "reviewer_loop_history.v1 reviewed_heads"
          fi
        elif is_true "$require_review_summary"; then
          add_row "pull_request.local_reviewer_head" "unavailable_required" "missing reviewer-loop summary" "gh api repos/$pr_repo/issues/$pr_number/comments --paginate"
        else
          add_row "pull_request.local_reviewer_head" "unavailable_optional" "not claimed" "review summary not required for this terminal claim"
        fi
      else
        add_row "pull_request.local_reviewer_head" "unavailable_required" "$latest_review_summary" "gh api repos/$pr_repo/issues/$pr_number/comments --paginate"
      fi

      if is_true "$require_review_threads"; then
        owner="${pr_repo%%/*}"
        name="${pr_repo#*/}"
        if ! thread_bot_logins_json="$(configured_thread_bot_logins_json)"; then
          add_row "pull_request.reviewer_configuration" "unavailable_required" "source resolution failed" "configured review platforms"
          thread_bot_logins_json='[]'
        fi
        threads_json=""
        thread_count=""
        graph_thread_comment_ids="[]"
        if [ "$(printf '%s\n' "$thread_bot_logins_json" | jq -r 'length')" = "0" ]; then
          if configured_platforms_all_no_thread; then
            add_row "pull_request.review_threads" "not_applicable" "configured review platforms post no review threads" "configured review platforms"
          else
            add_row "pull_request.review_threads" "unavailable_required" "no configured bot logins" "configured review platforms"
          fi
        elif threads_json="$(fetch_review_threads_json "$owner" "$name" "$pr_number")" \
          && thread_count="$(printf '%s\n' "$threads_json" | jq -r --argjson botLogins "$thread_bot_logins_json" '
            [
              .[]
              | select(.isResolved == false)
              | select((.isOutdated // false) == false)
              | select((.comments.nodes[0].body // "") | contains("✅ Addressed") | not)
              | select(.comments.nodes[0].author.login as $author | ($botLogins | index($author)) != null)
            ]
            | length
          ' 2>&1)" \
          && graph_thread_comment_ids="$(printf '%s\n' "$threads_json" | jq -c '
            [
              .[]
              | .comments.nodes[0].databaseId // empty
            ]
          ' 2>&1)"; then
          if rest_comment_count="$(fetch_unreplied_rest_review_comments_count "$pr_repo" "$pr_number" "$thread_bot_logins_json" "$graph_thread_comment_ids" 2>&1)"; then
            review_thread_total=$((thread_count + rest_comment_count))
            if [ "$review_thread_total" = "0" ]; then
              add_row "pull_request.review_threads" "verified" "unresolved=0" "gh api graphql reviewThreads; gh api pulls comments"
            else
              add_row "pull_request.review_threads" "discrepancy" "unresolved=$review_thread_total graph=$thread_count rest=$rest_comment_count" "gh api graphql reviewThreads; gh api pulls comments"
            fi
          else
            add_row "pull_request.review_threads" "unavailable_required" "$rest_comment_count" "gh api pulls comments"
          fi
        else
          add_row "pull_request.review_threads" "unavailable_required" "${thread_count:-$threads_json}" "gh api graphql reviewThreads"
        fi
      else
        add_row "pull_request.review_threads" "unavailable_optional" "not claimed" "review thread check not required for this terminal claim"
      fi
    fi
  else
    add_row "pull_request" "unavailable_required" "$pr_json" "gh pr view $pr_number"
  fi
else
  add_row "pull_request" "not_applicable" "no PR supplied" "--pr omitted"
fi

if [ -n "$issue" ]; then
  tracker_status=""
  tracker_result=0
  tracker_stderr=""
  if [ "${WORKFLOW_SELF_CHECK_TRACKER_STATUS:-}" = "__FAIL__" ]; then
    tracker_status="tracker read failed by WORKFLOW_SELF_CHECK_TRACKER_STATUS"
    tracker_result=1
  elif [ -n "${WORKFLOW_SELF_CHECK_TRACKER_STATUS:-}" ]; then
    tracker_status="$WORKFLOW_SELF_CHECK_TRACKER_STATUS"
  else
    capture_streams get_tracker_status_for_issue "$issue" || tracker_result=$?
    tracker_status="$captured_stdout"
    tracker_stderr="$captured_stderr"
  fi
  # Only stdout is the status. Stderr explains a row that is not verified.
  tracker_evidence="get_tracker_status_for_issue $issue${tracker_stderr:+; stderr: $tracker_stderr}"

  if grep -q '^TRACKER_ACTION_REQUIRED=' <<<"$tracker_status"; then
    if is_true "$tracker_required"; then
      add_row "tracker.status" "unavailable_required" "$tracker_status" "get_tracker_status_for_issue $issue"
    else
      add_row "tracker.status" "unavailable_optional" "$tracker_status" "tracker status read deferred"
    fi
  elif [ "$tracker_result" -eq 0 ] && [ -n "$tracker_status" ]; then
    if [ -z "$expected_tracker_status" ] || [ "$tracker_status" = "$expected_tracker_status" ]; then
      add_row "tracker.status" "verified" "$tracker_status" "get_tracker_status_for_issue $issue"
    else
      add_row "tracker.status" "discrepancy" "expected=$expected_tracker_status observed=$tracker_status" "$tracker_evidence"
    fi
  elif is_true "$tracker_required"; then
    add_row "tracker.status" "unavailable_required" "${tracker_status:-no status returned}" "$tracker_evidence"
  else
    add_row "tracker.status" "unavailable_optional" "${tracker_status:-not claimed}" "tracker status not required for this terminal claim${tracker_stderr:+; stderr: $tracker_stderr}"
  fi
fi

# Resolves the statuses observed for a Linear follow-up into
# followup_observed (shown in the row) and followup_observed_kind (missing,
# terminal, open or unknown). Fails closed on repeats: any terminal status
# wins, and differing non-terminal statuses are unknown.
followup_observed_resolve() {
  local wanted="$1" idx=0 value kind followup_observed_conflict="false"
  followup_observed=""
  followup_observed_kind="missing"
  while [ "$idx" -lt "${#followup_observed_ids[@]}" ]; do
    if [ "${followup_observed_ids[$idx]}" = "$wanted" ]; then
      value="${followup_observed_values[$idx]}"
      kind="$(followup_observed_class "$value")"
      if [ "$kind" = "terminal" ]; then
        if [ "$followup_observed_kind" != "terminal" ]; then
          followup_observed="$value"
          followup_observed_kind="terminal"
        fi
      elif [ "$followup_observed_kind" = "missing" ]; then
        followup_observed="$value"
        followup_observed_kind="$kind"
      elif [ "$followup_observed_kind" != "terminal" ] && [ "$followup_observed_conflict" = "false" ] \
        && [ "$(followup_observed_normalize "$value")" != "$(followup_observed_normalize "$followup_observed")" ]; then
        followup_observed="$followup_observed / $value (conflicting)"
        followup_observed_kind="unknown"
        followup_observed_conflict="true"
      fi
    fi
    idx=$((idx + 1))
  done
}

# Classifies an observed Linear status: terminal, open or unknown. Fails closed:
# only a recognized open status (a workflow status before Merged, or a Linear
# open state type) is open; anything unrecognized is unknown, never assumed open.
followup_observed_normalize() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

followup_observed_class() {
  case "$(followup_observed_normalize "$1")" in
    merged|released|done|canceled|cancelled|duplicate|closed|completed) printf 'terminal' ;;
    backlog|triage|unstarted|started|todo|"writing spec"|"spec in review"|"spec ready"|"writing plan"|"plan in review"|"plan ready"|"in development"|"development in review"|"in progress") printf 'open' ;;
    *) printf 'unknown' ;;
  esac
}

# followup_add_deferrals: reads the follow-ups of the applied finding deferrals
# (#2344) into followups. An issue of the tracker repository becomes N, any
# other issue owner/repo#N, and a Linear identifier stays as written. A
# follow-up the caller already listed keeps its one entry.
followup_add_deferrals() {
  local value id repo number existing known tracker
  tracker="$(printf '%s' "$followup_tracker_repo" | tr '[:upper:]' '[:lower:]')"
  while IFS= read -r value; do
    [ -n "$value" ] || continue
    value="${value%/}" # An issue URL may end in a slash.
    case "$value" in
      '#'*) id="${value#\#}" ;;
      */*)
        repo="$(printf '%s' "$value" | sed -E 's#^https://github\.com/##; s@(/issues/|\#)[0-9]+$@@' | tr '[:upper:]' '[:lower:]')"
        number="${value##*[!0-9]}"
        if [ "$repo" = "$tracker" ]; then id="$number"; else id="$repo#$number"; fi ;;
      *) id="$value" ;;
    esac
    followup_deferred_ids="${followup_deferred_ids}${id}"$'\n'
    known=false
    for existing in ${followups[@]+"${followups[@]}"}; do
      [ "${existing%%=*}" != "$id" ] || known=true
    done
    [ "$known" = true ] || followups+=("$id=deferred")
  done <<<"$followup_deferral_values"
}

# followup_closing_refs <repo> <text>...
# Issue numbers of <repo> that a closing keyword names in owner/repo#N or URL
# form. Returns 1 when a scan fails: that is never read as "no closing keyword".
followup_closing_refs() {
  local repo="$1" q_src q_stripped q_hits q_status
  shift
  for q_src in "$@"; do
    q_stripped="$(printf '%s' "$q_src" | strip_fenced_pr_body_blocks)" || return 1
    q_status=0
    q_hits="$(printf '%s' "$q_stripped" | grep -ioE "(^|[^[:alnum:]_])(close[sd]?|fix(es|ed)?|resolve[sd]?)[[:space:]]+(issue[[:space:]]+)?(<?https://github\.com/${repo//./\\.}/issues/|${repo//./\\.}#)[0-9]+")" || q_status=$?
    [ "$q_status" -le 1 ] || return 1
    if [ -n "$q_hits" ]; then
      printf '%s\n' "$q_hits" | grep -oE '[0-9]+$' || return 1
    fi
  done
}

followup_deferral_values="$(printf '%s\n' "${local_deferral_json:-}" | jq -r '.deferrals[]?.follow_up' 2>/dev/null)" || followup_deferral_values=""
followup_deferred_ids=""
if [ "${#followups[@]}" -gt 0 ] || [ -n "$followup_deferral_values" ]; then
  # Two repositories can be involved. The PR lives in the product repository
  # (repo_slug honours WORKFLOW_TARGET_GITHUB_REPO); follow-up issue numbers
  # belong to the tracker repository, which in workflow_hub mode is the hub
  # checkout's own repository (same resolution post-merge-cleanup.sh uses).
  followup_repo=""
  followup_tracker_repo=""
  followup_setup_error=""
  followup_live_refs=""
  followup_text_ok="not_requested"
  followup_text_error=""
  if ! followup_repo="$(stdout_or_error repo_slug)"; then
    followup_setup_error="$followup_repo"
  elif [ -n "${WORKFLOW_TARGET_GITHUB_REPO:-}" ]; then
    # The tracker is the repository that owns these scripts (the hub), not the
    # artifact checkout being verified, which may be the product checkout.
    if ! followup_tracker_repo="$(cd "$(workflow_repo_root)" && stdout_or_error gh repo view --json nameWithOwner --jq '.nameWithOwner')" || [ -z "$followup_tracker_repo" ]; then
      followup_setup_error="cannot resolve tracker repository: $followup_tracker_repo"
    fi
  else
    followup_tracker_repo="$followup_repo"
  fi

  followup_add_deferrals
  if [ -n "$followup_setup_error" ]; then
    for followup in ${followups[@]+"${followups[@]}"}; do
      case "${followup%%=*}" in
        *[!0-9]*) add_row "followup.${followup%%=*}" "unavailable_required" "$followup_setup_error" "repo_slug / tracker repository" ;;
        *) add_row "followup.#${followup%%=*}" "unavailable_required" "$followup_setup_error" "repo_slug / tracker repository" ;;
      esac
    done
  else
    if [ -n "$pr_number" ]; then
      # Same reading post-merge-cleanup.sh uses to decide what to close:
      # title, body and commit messages, fenced/quoted examples stripped, each
      # source stripped separately so one unclosed fence cannot hide another.
      followup_text_title_body=""
      followup_text_commits=""
      if followup_text_title_body="$(stdout_or_error gh pr view "$pr_number" --repo "$followup_repo" --json body,title --jq '(.title // "") + "\n" + (.body // "")')" \
        && followup_text_commits="$(stdout_or_error gh pr view "$pr_number" --repo "$followup_repo" --json commits --jq '[.commits[] | ((.messageHeadline // "") + "\n" + (.messageBody // ""))] | join("\n")')" \
        && followup_live_refs="$(
          {
            # A bare "#N" names an issue in the repository of the PR itself, so it only
            # addresses tracker issues when the two repositories coincide. A
            # failed scan must fail this whole group: it is never read as
            # "no closing keyword".
            # Slugs compare case-insensitively, as post-merge-cleanup.sh does.
            if [ "$(printf '%s' "$followup_tracker_repo" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$followup_repo" | tr '[:upper:]' '[:lower:]')" ]; then
              printf '%s' "$followup_text_title_body" | closing_keyword_live_refs || exit 1
              printf '%s' "$followup_text_commits" | closing_keyword_live_refs || exit 1
            fi
            # Qualified owner/repo#N and URL references to the tracker repository.
            followup_closing_refs "$followup_tracker_repo" "$followup_text_title_body" "$followup_text_commits" || exit 1
            # Follow-ups of finding deferrals in any other repository (#2344).
            for followup in ${followups[@]+"${followups[@]}"}; do
              case "$followup" in */*) ;; *) continue ;; esac
              q_repo="${followup%%#*}"
              q_refs="$(followup_closing_refs "$q_repo" "$followup_text_title_body" "$followup_text_commits")" || exit 1
              if [ "$q_repo" = "$(printf '%s' "$followup_repo" | tr '[:upper:]' '[:lower:]')" ]; then
                q_own="$(printf '%s' "$followup_text_title_body" | closing_keyword_live_refs)" || exit 1
                q_refs="$q_refs"$'\n'"$q_own"
                q_own="$(printf '%s' "$followup_text_commits" | closing_keyword_live_refs)" || exit 1
                q_refs="$q_refs"$'\n'"$q_own"
              fi
              printf '%s\n' "$q_refs" | sed -n "s@^[0-9][0-9]*\$@${q_repo}#&@p" || exit 1
            done
            # Linear identifiers (<TEAM>-<number>) are not tied to a repository,
            # so a closing keyword followed by one counts as written. Emitted
            # upper-cased to match the --followup spelling. Every Linear magic
            # word counts, a ':' separator too, and one word can close a list of
            # issues ("Fixes LEA-1, LEA-2 and LEA-3"), written as identifiers or
            # issue URLs.
            l_words='close[sd]?|closing|fix(e[sd])?|fixing|resolve[sd]?|resolving|complete[sd]?|completing|implement(s|ed|ing)?|linear[[:space:]]+issue'
            l_id='[A-Za-z][A-Za-z0-9]*-[0-9]+'
            l_next="([[:space:]]*,[[:space:]]*(and[[:space:]]+|&[[:space:]]*)?|[[:space:]]+and[[:space:]]+|[[:space:]]*&[[:space:]]*)${l_id}"
            for l_src in "$followup_text_title_body" "$followup_text_commits"; do
              l_stripped="$(printf '%s' "$l_src" | strip_fenced_pr_body_blocks \
                | sed -E 's#<?https://linear\.app/[^/[:space:]]+/issue/([A-Za-z][A-Za-z0-9]*-[0-9]+)(/[^[:space:],>)]*)?>?#\1#g')" || exit 1
              l_status=0
              l_hits="$(printf '%s' "$l_stripped" | grep -ioE "(^|[^[:alnum:]_])(${l_words})[[:space:]:]+(issues?[[:space:]]+)?${l_id}(${l_next})*")" || l_status=$?
              [ "$l_status" -le 1 ] || exit 1
              if [ -n "$l_hits" ]; then
                printf '%s\n' "$l_hits" | grep -oE "$l_id" | tr '[:lower:]' '[:upper:]' || exit 1
              fi
            done
          }
        )"; then
        followup_text_ok="true"
      else
        followup_text_ok="false"
        followup_text_error="${followup_text_title_body:-} ${followup_text_commits:-}"
      fi
    fi
    for followup in ${followups[@]+"${followups[@]}"}; do
      followup_number="${followup%%=*}"
      followup_class="${followup#*=}"
      followup_surface="followup.#$followup_number"
      followup_is_linear=false
      followup_issue="$followup_number"
      followup_issue_repo="$followup_tracker_repo"
      case "$followup_number" in
        */*)
          followup_surface="followup.$followup_number"
          followup_issue="${followup_number##*#}"
          followup_issue_repo="${followup_number%%#*}" ;;
        *[!0-9]*) followup_is_linear=true; followup_surface="followup.$followup_number" ;;
      esac
      followup_closing="unknown"
      if [ "$followup_text_ok" = "true" ]; then
        # Pure-Bash membership: no pipe, temp file or child process, so there is
        # no SIGPIPE or redirection failure that could be mistaken for "absent".
        case $'\n'"$followup_live_refs"$'\n' in
          *$'\n'"$followup_number"$'\n'*) followup_closing="present" ;;
          *) followup_closing="absent" ;;
        esac
      fi
      if [ "$followup_class" = "fixed" ] && [[ $'\n'"$followup_deferred_ids" == *$'\n'"$followup_number"$'\n'* ]]; then
        add_row "$followup_surface" "discrepancy" "declared fixed, but a human deferral moved a reviewer finding to it" "--followup $followup; reviewer_loop_history.v1 finding_deferrals"
        continue
      fi
      if [ "$followup_class" = "fixed" ]; then
        add_row "$followup_surface" "verified" "fixed in this PR; eligible to close on merge; closing keyword $followup_closing" "--followup $followup"
        continue
      fi
      followup_state=""
      if [ "$followup_is_linear" = "true" ]; then
        # Linear state is not readable through gh: the runner passes the status
        # it read through the Linear MCP, and anything else fails closed.
        followup_observed_resolve "$followup_number"
        if [ "$followup_closing" = "present" ]; then
          add_row "$followup_surface" "discrepancy" "deferred but PR title, body or commit messages close it with a closing keyword" "gh pr view $pr_number --json body,title,commits"
        elif [ "$followup_observed_kind" = "terminal" ]; then
          add_row "$followup_surface" "discrepancy" "deferred but observed status=$followup_observed; must remain open" "--followup-observed-state $followup_number=$followup_observed"
        elif [ "$followup_text_ok" = "false" ]; then
          add_row "$followup_surface" "unavailable_required" "deferred; Linear follow-up; PR text unreadable: $followup_text_error" "gh pr view $pr_number --json body,title,commits"
        elif [ "$followup_text_ok" = "not_requested" ]; then
          add_row "$followup_surface" "unavailable_required" "deferred; Linear follow-up; closing keywords not checked because --pr was omitted" "--followup $followup requires --pr to prove the PR does not close it"
        elif [ "$followup_observed_kind" = "missing" ]; then
          add_row "$followup_surface" "unavailable_required" "deferred; Linear follow-up; status not observed; read it through the Linear MCP and pass --followup-observed-state $followup_number=<status>" "--followup-observed-state $followup_number=<status>"
        elif [ "$followup_observed_kind" = "unknown" ]; then
          add_row "$followup_surface" "unavailable_required" "deferred; observed status=$followup_observed is not a recognized open or terminal status; pass the workflow status or the Linear state type (backlog, unstarted, started, completed, canceled)" "--followup-observed-state $followup_number=<status>"
        else
          add_row "$followup_surface" "verified" "deferred to future PR; Linear follow-up, observed status=$followup_observed; not closed by PR (closing keyword absent)" "--followup-observed-state $followup_number=$followup_observed; gh pr view $pr_number --json body,title,commits"
        fi
        continue
      fi
      if ! followup_state="$(stdout_or_error gh issue view "$followup_issue" --repo "$followup_issue_repo" --json state --jq '.state')"; then
        add_row "$followup_surface" "unavailable_required" "deferred; state unreadable: $followup_state" "gh issue view $followup_issue --repo $followup_issue_repo --json state"
      elif [ "$followup_state" != "OPEN" ]; then
        add_row "$followup_surface" "discrepancy" "deferred but state=$followup_state; must remain open" "gh issue view $followup_issue --repo $followup_issue_repo --json state"
      elif [ "$followup_closing" = "present" ]; then
        add_row "$followup_surface" "discrepancy" "deferred but PR title, body or commit messages close it with a closing keyword" "gh pr view $pr_number --json body,title,commits"
      elif [ "$followup_text_ok" = "false" ]; then
        add_row "$followup_surface" "unavailable_required" "deferred; open; PR text unreadable: $followup_text_error" "gh pr view $pr_number --json body,title,commits"
      elif [ "$followup_text_ok" = "not_requested" ]; then
        add_row "$followup_surface" "unavailable_required" "deferred; open; closing keywords not checked because --pr was omitted" "--followup $followup requires --pr to prove the PR does not close it"
      else
        add_row "$followup_surface" "verified" "deferred to future PR; open; not closed by PR (closing keyword absent)" "gh issue view $followup_issue --repo $followup_issue_repo --json state"
      fi
    done
  fi
fi

if [ "${#claims[@]}" -gt 0 ]; then
  for claim in "${claims[@]}"; do
    claim_name="${claim%%|*}"
    claim_rest="${claim#*|}"
    if [ "$claim_rest" = "$claim" ]; then
      claim_rest=""
    fi
    claim_required="${claim_rest%%|*}"
    claim_evidence="${claim_rest#*|}"
    if [ "$claim_evidence" = "$claim_rest" ]; then
      claim_evidence=""
    fi
    claim_name="${claim_name:-external_claim}"
    claim_required="${claim_required:-false}"
    claim_evidence="${claim_evidence:-}"
    if [ -n "$claim_evidence" ]; then
      add_row "external.$claim_name" "verified" "$claim_evidence" "--claim $claim_name"
    elif is_true "$claim_required"; then
      add_row "external.$claim_name" "unavailable_required" "missing evidence" "--claim $claim_name"
    else
      add_row "external.$claim_name" "unavailable_optional" "missing optional evidence" "--claim $claim_name"
    fi
  done
fi

if [ "$unavailable_required_count" -gt 0 ]; then
  overall_result="unavailable_required"
elif [ "$discrepancy_count" -gt 0 ]; then
  overall_result="discrepancy"
elif [ "$failure_count" -eq 0 ]; then
  overall_result="verified"
else
  overall_result="discrepancy"
fi

cat <<EOF | workflow_redact_text
## Ground-Truth Completion Verification

- Item: #$issue
- Stage: $stage
- Branch: $expected_branch
- Worktree: $resolved_worktree_path
- Result: $overall_result

| Surface | Result | Observed | Evidence |
| --- | --- | --- | --- |
EOF

printf '%s\n' "${rows[@]}"
printf '\n'

if [ "$failure_count" -eq 0 ]; then
  exit 0
fi

exit 1
