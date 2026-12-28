#!/usr/bin/env bash

set -euo pipefail

# The review doctrine's maximum size, in bytes as `wc -c` measures them.
# AC-12: one source of truth, read by both the linter and the reviewer.
if declare -p REVIEW_DOCTRINE_MAX_BYTES >/dev/null 2>&1; then
  case "$(declare -p REVIEW_DOCTRINE_MAX_BYTES 2>/dev/null || true)" in
    *"-r"*)
      if [ "${REVIEW_DOCTRINE_MAX_BYTES}" != "12000" ]; then
        echo "ERROR: REVIEW_DOCTRINE_MAX_BYTES has an invalid readonly value; AC-12 requires 12000." >&2
        return 1
      fi
      ;;
    *)
      unset REVIEW_DOCTRINE_MAX_BYTES
      readonly REVIEW_DOCTRINE_MAX_BYTES=12000
      ;;
  esac
else
  readonly REVIEW_DOCTRINE_MAX_BYTES=12000
fi

# zsh does not set BASH_SOURCE, so record this file's directory while it is
# being sourced; %x is the file zsh is reading (#1860). Without it every
# config lookup misses .ai-dev-workflow.yaml when the library is sourced from
# zsh, and tracker updates are skipped for lack of a project number.
if [ -z "${BASH_SOURCE[0]:-}" ] && [ -n "${ZSH_VERSION:-}" ]; then
  eval '_WORKFLOW_LIB_ZSH_SOURCE=${(%):-%x}'
  # shellcheck disable=SC2154 # assigned by the zsh-only eval above
  _WORKFLOW_LIB_DIR="$(CDPATH='' cd -- "$(dirname -- "$_WORKFLOW_LIB_ZSH_SOURCE")" && pwd)"
  unset _WORKFLOW_LIB_ZSH_SOURCE
fi

workflow_script_dir() {
  if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd
    return
  fi
  if [[ -n "${_WORKFLOW_LIB_DIR:-}" ]]; then
    printf '%s\n' "$_WORKFLOW_LIB_DIR"
    return 0
  fi
  printf 'ERROR: cannot locate workflow-lib.sh (BASH_SOURCE[0] is unset) — source it from Bash or zsh, or via:\n  bash -c "source scripts/development-workflow/workflow-lib.sh"\n' >&2
  return 1
}

workflow_repo_root() {
  CDPATH='' cd -- "$(workflow_script_dir)/../.." && pwd
}

# workflow_classify_deferral_comments <repo> <pr> <pages_file>
# A finding deferral (#2344) is a decision about a review, not evidence for
# one. Prints {"<comment id>": class} for the well-formed deferrals of a
# comments read (pages of comments), for any head:
#   excluded  - nothing after the marker line, or its author has write access
#               now, so the text after it belongs to the deferral;
#   text_only - text after the marker line from an author without write access:
#               that text is an ordinary comment, the marker line is not.
# Every other comment is absent and stays whole evidence. Returns 1 when a
# permission it needs cannot be read (an HTTP 404 means "no write access").
workflow_classify_deferral_comments() {
  local repo="$1" pr="$2" pages="$3" candidates wellformed with_text login permission rc
  local writers=""
  candidates="$(workflow_human_marker_parse reviewer-finding-deferral:v1 first-line-only <"$pages")" || return 1
  if [ -z "$candidates" ]; then printf '{}\n'; return 0; fi
  wellformed="$(printf '%s\n' "$candidates" |
    python3 "$(workflow_script_dir)/local-finding-deferral.py" forms --repo "$repo" --pr "$pr")" || return 1
  with_text="$(jq -c --argjson deferrals "$wellformed" '
      [.[][] | . as $c | select(any($deferrals[]; .comment_id == $c.id))
        | select(.body | sub("\\A[^\\n]*"; "") | test("\\S")) | {id, by: .user.login}]' "$pages")" || return 1
  while IFS= read -r login; do
    [ -n "$login" ] || continue
    rc=0
    permission="$(workflow_human_marker_author_permission "$repo" "$login" fail-closed-except-404)" || rc=$?
    [ "$rc" -le 1 ] || return 1
    case "$rc:$permission" in
      0:admin|0:maintain|0:write) writers="${writers}${login}"$'\n' ;;
    esac
  done < <(printf '%s' "$with_text" | jq -r 'map(.by) | unique | .[]')
  printf '%s' "$wellformed" | jq -c --argjson text "$with_text" --arg writers "$writers" '
    ($writers | split("\n") | map(select(length > 0))) as $writers
    | map(. as $d
        | {key: ($d.comment_id | tostring),
           value: (if any($text[]; . as $t | $t.id == $d.comment_id
                          and ($writers | index($t.by)) == null)
                   then "text_only" else "excluded" end)})
    | from_entries'
}

# Complete, file-based evidence transport. An unavailable snapshot is explicit
# and must never serve as verification; ordinary code review may still report it.
workflow_collect_review_evidence() {
  local evidence_repo="$1" evidence_pr="$2" evidence_head="$3" evidence_output="$4"
  local evidence_tmp evidence_helper evidence_available=true
  evidence_helper="$(workflow_script_dir)/review-evidence-context.py"
  evidence_tmp="$(mktemp -d)" || return 2
  if ! gh pr view "$evidence_pr" --repo "$evidence_repo" --json headRefOid,body \
      >"$evidence_tmp/pr.json" 2>/dev/null; then
    evidence_available=false
  fi
  if ! gh api --paginate --slurp "repos/$evidence_repo/issues/$evidence_pr/comments?per_page=100" \
      >"$evidence_tmp/pages.json" 2>/dev/null; then
    evidence_available=false
  fi
  if ! jq -e --arg head "$evidence_head" \
      '.headRefOid == $head and (.body | type == "string")' "$evidence_tmp/pr.json" >/dev/null 2>&1 \
      || ! jq -e 'type == "array" and all(.[]; type == "array")' "$evidence_tmp/pages.json" >/dev/null 2>&1; then
    evidence_available=false
  fi
  if [ "$evidence_available" = true ] && ! workflow_classify_deferral_comments \
      "$evidence_repo" "$evidence_pr" "$evidence_tmp/pages.json" >"$evidence_tmp/deferrals.json"; then
    evidence_available=false
  fi
  if [ "$evidence_available" = true ]; then
    if ! jq -n --arg repo "$evidence_repo" --argjson pr "$evidence_pr" --arg head "$evidence_head" \
        --slurpfile pr_data "$evidence_tmp/pr.json" --slurpfile pages "$evidence_tmp/pages.json" \
        --slurpfile deferrals "$evidence_tmp/deferrals.json" \
        '{repository:$repo,pr_number:$pr,head_sha:$head,body:$pr_data[0].body,
          comments:[$pages[0][][]
            | ($deferrals[0][(.id | tostring)] // null) as $class
            | if $class then . + {finding_deferral:$class} else . end],
          available:true}' >"$evidence_tmp/raw.json" \
        || ! python3 "$evidence_helper" snapshot --input "$evidence_tmp/raw.json" >"$evidence_output"; then
      evidence_available=false
    fi
  fi
  if [ "$evidence_available" != true ]; then
    jq -n --arg repo "$evidence_repo" --argjson pr "$evidence_pr" --arg head "$evidence_head" \
      '{repository:$repo,pr_number:$pr,head_sha:$head,available:false}' >"$evidence_tmp/raw.json" || {
        rm -rf "$evidence_tmp"; return 2;
      }
    if ! python3 "$evidence_helper" snapshot --input "$evidence_tmp/raw.json" >"$evidence_output"; then
      rm -rf "$evidence_tmp"
      return 2
    fi
    printf '%s\n' 'review evidence: complete PR/comment context unavailable' >&2
  fi
  rm -rf "$evidence_tmp"
  [ "$evidence_available" = true ]
}

# Anchor an explicit relative source at invocation CWD before any entry changes
# directory or hands it to a child. This is path metadata only: no private read.
workflow_anchor_local_override_root() {
  case "${WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT:-}" in
    ''|/*) return 0 ;;
  esac
  local entry_cwd
  entry_cwd="$(pwd -P)" || return 2
  WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT="$entry_cwd/$WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT"
  export WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT
}
workflow_anchor_local_override_root

# Bash arrays cannot be inherited through the environment. Discard a same-name
# inherited scalar, while preserving an entry's binding if this library is sourced
# again in the same process. This is state, not another configuration override.
case "$(declare -p _WORKFLOW_LOCAL_CONFIG_ROOT 2>/dev/null || true)" in
  'declare -a '*) ;;
  *) unset _WORKFLOW_LOCAL_CONFIG_ROOT; declare -a _WORKFLOW_LOCAL_CONFIG_ROOT=() ;;
esac

workflow_local_config_root() {
  if [ -n "${_WORKFLOW_LOCAL_CONFIG_ROOT[0]:-}" ]; then
    printf '%s\n' "${_WORKFLOW_LOCAL_CONFIG_ROOT[0]}"
  else
    workflow_repo_root
  fi
}

workflow_bind_local_config_root() {
  local root="${1:-}" selected_file
  [ -n "$root" ] || return 2
  if ! root="$( { CDPATH='' cd -- "$root" && pwd -P; } 2>/dev/null)"; then
    printf 'ERROR: local-source unreadable directory\n' >&2
    return 2
  fi
  selected_file="$(workflow_local_config_file "$root")" || return 2
  if [ -n "${WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT:-}" ]; then
    WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT="$(dirname -- "$selected_file")" || return 2
    export WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT
  fi
  _WORKFLOW_LOCAL_CONFIG_ROOT=("$root")
}

workflow_config_file() {
  if [ -n "${WORKFLOW_MERGE_BUDGET_SESSION:-}" ] && [ -n "${WORKFLOW_MERGE_BUDGET_OWNER_ROOT:-}" ]; then
    printf '%s/.ai-dev-workflow.yaml\n' "$WORKFLOW_MERGE_BUDGET_OWNER_ROOT"
    return 0
  fi
  printf '%s/.ai-dev-workflow.yaml\n' "$(workflow_repo_root)"
}

# workflow_effective_config_file
# Honors AI_DEV_WORKFLOW_CONFIG_FILE when it points to an existing file;
# otherwise falls back to the repository default .ai-dev-workflow.yaml when present.
workflow_effective_config_file() {
  local default
  if [ -n "${AI_DEV_WORKFLOW_CONFIG_FILE:-}" ] && [ -f "${AI_DEV_WORKFLOW_CONFIG_FILE}" ]; then
    printf '%s\n' "${AI_DEV_WORKFLOW_CONFIG_FILE}"
    return 0
  fi
  default="$(workflow_config_file)"
  if [ -f "$default" ]; then
    printf '%s\n' "$default"
    return 0
  fi
  return 1
}

# workflow_target_config_file <repo_root>
#
# The [config_file] argument for the tracker reads of a script that accepts
# --repo-root (#1806): <repo_root>/.ai-dev-workflow.yaml when <repo_root> is not
# the checkout holding this script, and nothing when it is, so a default run
# keeps its sources. Physical directories are compared: a symlink to this
# checkout is this checkout. The printed file may not exist; the reads then
# behave as when no tracker is configured. Names only the versioned shared file,
# never a private local one. Always returns 0. A new script that reads the
# tracker of its --repo-root must pass this to every such read.
workflow_target_config_file() {
  local repo_root="$1"
  [ "$repo_root" -ef "$(workflow_repo_root)" ] || printf '%s/.ai-dev-workflow.yaml\n' "$repo_root"
}

# Source resolution never discovers another checkout. Status 2 means failure.
workflow_local_config_file() {
  local root
  if [ "$#" -gt 0 ]; then
    [ -n "$1" ] || return 2
    root="$1"
  else
    root="$(workflow_local_config_root 2>/dev/null)" || return 2
  fi
  workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" local-source --repo-root "$root"
}

workflow_local_review_override_root() {
  local file
  file="$(workflow_local_config_file)" || return 2
  dirname -- "$file"
}

workflow_is_default_config_file() {
  local config_file="$1"
  [ "$config_file" = "$(workflow_config_file)" ] || [ "${WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES:-}" = "1" ]
}

workflow_config_resolver_script() {
  printf '%s/workflow-config-resolver.py\n' "$(workflow_script_dir)"
}

# Diagnostic-only stdin boundary. Never send functional config/auth payloads here.
_workflow_redact_stdin() {
  local sanitized
  sanitized="$( { python3 "$(workflow_config_resolver_script)" redact-text "$@"; } 2>/dev/null)" || {
    printf 'ERROR: diagnostic sanitization failed\n' >&2
    return 2
  }
  printf '%s\n' "$sanitized"
}

workflow_redact_text() { _workflow_redact_stdin; }
workflow_redact_json() { _workflow_redact_stdin --json; }

# Group the input open so Bash cannot print a source path before sanitization.
# Preserve a failed open (1) separately from a failed sanitizer (2).
workflow_redact_file() {
  local diagnostic_file="$1" diagnostic_status=0
  shift
  { _workflow_redact_stdin "$@" <"$diagnostic_file"; } 2>/dev/null || diagnostic_status=$?
  if [ "$diagnostic_status" -ne 0 ]; then
    printf 'ERROR: diagnostic sanitization failed\n' >&2
  fi
  return "$diagnostic_status"
}

# Keep cleanup's original status/errexit context, without replaying rm's stderr.
workflow_remove_diagnostic_file() {
  local diagnostic_status=0
  rm -f "$1" 2>/dev/null || diagnostic_status=$?
  if [ "$diagnostic_status" -ne 0 ]; then
    printf 'ERROR: diagnostic cleanup failed\n' >&2
  fi
  return "$diagnostic_status"
}

# Fixed report keys and whole values, framed before any redaction/serialization.
# One resolver process per report; this never reads or caches configuration.
workflow_diagnostic_kvs() {
  if [ "$#" -eq 0 ] || [ "$(( $# % 2 ))" -ne 0 ]; then
    printf 'ERROR: diagnostic sanitization failed\n' >&2
    return 2
  fi
  printf '%s\0' "$@" | _workflow_redact_stdin --kv
}


# Sanitize complete values before escaping for the line-oriented report contract.
workflow_diagnostic_kv_escaped() {
  printf '%s\0' "$1" "$2" | _workflow_redact_stdin --kv-escaped
}

# External-command boundary: keep stdout functional, sanitize stderr after the
# command exits, and preserve its status. No background filters or lost waits.
workflow_command_with_safe_stderr() {
  local diagnostic_file command_status=0 capture_opened=0
  diagnostic_file="$(mktemp 2>/dev/null)" || { printf 'ERROR: diagnostic capture failed\n' >&2; return 2; }
  { { capture_opened=1; "$@"; } 2>"$diagnostic_file"; } 2>/dev/null || command_status=$?
  if [ "$capture_opened" -eq 0 ]; then
    printf 'ERROR: diagnostic capture failed\n' >&2
  elif [ -s "$diagnostic_file" ]; then
    workflow_redact_file "$diagnostic_file" >&2 || { workflow_remove_diagnostic_file "$diagnostic_file"; return 2; }
  fi
  workflow_remove_diagnostic_file "$diagnostic_file"
  return "$command_status"
}

workflow_diagnostic_printf() {
  # Caller-supplied formats are fixed code; values remain separate arguments.
  # shellcheck disable=SC2059
  printf "$@" | workflow_redact_text
}

workflow_diagnostic() {
  printf '%s\n' "$*" | workflow_redact_text
}

# Report values are diagnostics regardless of their key suffix. Keep functional
# print_kv separate: configuration/auth/control payloads are not diagnostic logs.
workflow_diagnostic_kv() {
  case "$1" in
    COMMENT_COUNT|BLOCKING_COUNT|SUGGESTION_COUNT|PR_NUMBER|TOTAL_CHECK_COUNT|FAILING_CHECK_COUNT|PENDING_CHECK_COUNT|REVIEWER_CHECK_COUNT)
      case "$2" in
        ''|*[!0-9]*) ;;
        *) printf '%s=%s\n' "$1" "$2"; return 0 ;;
      esac ;;
    RESULT)
      case "$2" in
        clean|needs_fixes|escalate|skipped|waiting_on_reviewer|green|red|timeout)
          printf '%s=%s\n' "$1" "$2"; return 0 ;;
      esac ;;
    HEAD_SHA|REVIEWED_HEAD)
      if [[ "$2" =~ ^[0-9a-fA-F]{40}$ ]]; then
        printf '%s=%s\n' "$1" "$2"; return 0
      fi ;;
  esac
  printf '%s\0' "$1" "$2" | _workflow_redact_stdin --kv-pair
}

workflow_config_exists() {
  [ -f "$(workflow_config_file)" ]
}

cd_workflow_repo_root() {
  cd -- "$(workflow_repo_root)"
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

gh_available() {
  have_cmd gh && gh auth status >/dev/null 2>&1
}

require_gh() {
  if ! gh_available; then
    echo "GitHub CLI authentication is required for this script." >&2
    exit 2
  fi
}

repo_slug() {
  if [ -n "${WORKFLOW_TARGET_GITHUB_REPO:-}" ]; then
    if ! workflow_is_valid_github_repo_slug "$WORKFLOW_TARGET_GITHUB_REPO"; then
      echo "ERROR: WORKFLOW_TARGET_GITHUB_REPO must be an owner/repo GitHub repository slug." >&2
      return 1
    fi
    printf '%s\n' "$WORKFLOW_TARGET_GITHUB_REPO"
    return 0
  fi
  gh repo view --json nameWithOwner --jq '.nameWithOwner'
}

gh_api_timeout_seconds() {
  local value="${WORKFLOW_GH_API_TIMEOUT_SECONDS:-30}"
  if ! [[ "$value" =~ ^[1-9][0-9]*$ ]]; then
    value=30
  fi
  printf '%s\n' "$value"
}

gh_api_bounded() {
  local timeout_seconds
  timeout_seconds="$(gh_api_timeout_seconds)"
  if command -v timeout >/dev/null 2>&1 && grep -q -- '--kill-after' <<<"$(timeout --help 2>&1)"; then
    local status
    status=0
    timeout --kill-after=1 "$timeout_seconds" gh api "$@" || status=$?
    if [ "$status" -eq 137 ]; then
      return 124
    fi
    return "$status"
  fi

  local output_file pid elapsed status process_group
  output_file="$(mktemp)" || return 1
  process_group=0
  if command -v setsid >/dev/null 2>&1; then
    setsid gh api "$@" >"$output_file" &
    process_group=1
  else
    gh api "$@" >"$output_file" &
  fi
  pid=$!
  elapsed=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$elapsed" -ge "$timeout_seconds" ]; then
      if [ "$process_group" -eq 1 ]; then
        kill -TERM "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
      else
        kill "$pid" 2>/dev/null || true
      fi
      sleep 1
      if kill -0 "$pid" 2>/dev/null; then
        if [ "$process_group" -eq 1 ]; then
          kill -KILL "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
        else
          kill -KILL "$pid" 2>/dev/null || true
        fi
      fi
      wait "$pid" 2>/dev/null || true
      rm -f "$output_file"
      return 124
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done
  status=0
  wait "$pid" || status=$?
  cat "$output_file"
  rm -f "$output_file"
  if ! [[ "$status" =~ ^[0-9]+$ ]]; then
    status=1
  fi
  return "$status"
}

workflow_context_value() {
  local key="$1"
  local context="${2:-}"

  printf '%s\n' "$context" | awk -F= -v key="$key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }'
}

workflow_github_repo_from_git_url() {
  local git_url="$1"
  local remote_path=""

  case "$git_url" in
    https://github.com/*)
      remote_path="${git_url#https://github.com/}"
      ;;
    https://*@github.com/*)
      remote_path="${git_url#https://*@github.com/}"
      ;;
    git@github.com:*)
      remote_path="${git_url#git@github.com:}"
      ;;
    ssh://git@github.com/*)
      remote_path="${git_url#ssh://git@github.com/}"
      ;;
  esac

  remote_path="${remote_path%.git}"
  if [ -n "$remote_path" ] && workflow_remote_path_has_single_repo "$remote_path"; then
    printf '%s\n' "$remote_path"
  fi
}

workflow_github_repo_from_context() {
  local context="$1"
  local github_repo
  local git_url

  github_repo="$(workflow_context_value TARGET_GITHUB_REPO "$context")"
  if [ -n "$github_repo" ]; then
    printf '%s\n' "$github_repo"
    return 0
  fi

  git_url="$(workflow_context_value TARGET_GIT_URL "$context")"
  if [ -n "$git_url" ]; then
    workflow_github_repo_from_git_url "$git_url"
  fi
}

workflow_product_repo_name_for_github_slug() {
  local root="${1:-}"
  local slug="$2"
  local name context github names mode_json mode

  if [ -z "$root" ] || [ -z "$slug" ]; then
    return 1
  fi
  workflow_local_config_file "$root" >/dev/null || return 2
  mode_json="$(workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" mode --repo-root "$root" --json)" || return 2
  mode="$(printf '%s\n' "$mode_json" | jq -r '.WORKFLOW_MODE // ""')" || return 2
  [ "$mode" = workflow_hub ] || return 1

  names="$(workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" list-product-repos --repo-root "$root")" || return 2
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    context="$(workflow_command_with_safe_stderr workflow_repository_context "$name" "$root")" || return 2
    github="$(workflow_github_repo_from_context "$context")"
    if [ "$github" = "$slug" ]; then
      printf '%s\n' "$name"
      return 0
    fi
  done <<< "$names"

  return 1
}

# Compatibility API: a hub is usable only when it is already the selected root.
# A hub locator or a neighboring public manifest never authorizes private reads.
workflow_hub_root_for_ci_policy() {
  local root="${1:-}"
  local mode_json mode
  [ -n "$root" ] || return 1
  workflow_local_config_file "$root" >/dev/null || return 2
  mode_json="$(workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" mode --repo-root "$root" --json)" || return 2
  mode="$(printf '%s\n' "$mode_json" | jq -r '.WORKFLOW_MODE // ""')" || return 2
  [ "$mode" = workflow_hub ] || return 1
  printf '%s\n' "$root"
}

workflow_merge_ci_policy_into_json() {
  local json="$1"
  local root="${2:-}"
  local repo_name="${3:-}"
  local trust_repo_name=0

  if [ -z "$root" ]; then
    printf '%s\n' "$json"
    return 0
  fi
  workflow_local_config_file "$root" >/dev/null || return 2

  if [ -n "$(printf '%s\n' "$json" | jq -r '.ciPolicy // .ci_policy // ""' 2>/dev/null)" ]; then
    printf '%s\n' "$json"
    return 0
  fi

  if [ -n "$repo_name" ]; then
    trust_repo_name=1
  else
    repo_name="$(printf '%s\n' "$json" | jq -r '
      .productRepo.name //
      .productRepoName //
      .repository.productRepoName //
      .repository.product_repo //
      ""
    ' 2>/dev/null)"
    if [ -n "$repo_name" ]; then
      trust_repo_name=1
    fi
  fi

  local github_slug context ci_policy mode_json mode
  github_slug="$(printf '%s\n' "$json" | jq -r '.github_repo // ""' 2>/dev/null)"

  # CI policy belongs to the selected checkout. Do not discover a hub via
  # siblings or inherited locators, then re-root later context/private reads.
  mode_json="$(workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" mode --repo-root "$root" --json)" || return 2
  mode="$(printf '%s\n' "$mode_json" | jq -r '.WORKFLOW_MODE // ""')" || return 2
  if [ "$mode" = workflow_hub ] && [ -z "$repo_name" ] && [ -n "$github_slug" ]; then
    repo_name="$(workflow_product_repo_name_for_github_slug "$root" "$github_slug")" || {
      local lookup_status=$?
      [ "$lookup_status" -eq 1 ] || return 2
    }
  fi

  if [ "$mode" = workflow_hub ] && [ -n "$github_slug" ] && [ -z "$repo_name" ]; then
    printf '%s\n' "$json"
    return 0
  fi

  context="$(workflow_command_with_safe_stderr workflow_repository_context "$repo_name" "$root")" || return 2

  local resolved_github
  resolved_github="$(workflow_github_repo_from_context "$context")"
  if [ "$trust_repo_name" != 1 ] && [ -n "$github_slug" ] && [ -n "$resolved_github" ] && [ "$github_slug" != "$resolved_github" ]; then
    printf '%s\n' "$json"
    return 0
  fi

  if [ -z "$github_slug" ]; then
    github_slug="$resolved_github"
  fi

  ci_policy="$(workflow_context_value TARGET_CI_POLICY "$context")"
  if [ -z "$ci_policy" ]; then
    printf '%s\n' "$json"
    return 0
  fi

  printf '%s\n' "$json" | jq --arg ci_policy "$ci_policy" '
    if ((.ciPolicy // .ci_policy // "") | length) > 0 then .
    else . + {ciPolicy: $ci_policy}
    end
  ' 2>/dev/null || printf '%s\n' "$json"
}

branch_prefix() {
  case "$1" in
    spec/*) printf 'spec\n' ;;
    implementation-plan/*) printf 'implementation-plan\n' ;;
    # feat/* is an alias of feature/* (#1401): one token keeps every consumer
    # `case` (cleanup, reviewer, next-action) correct without per-site edits.
    feature/*|feat/*) printf 'feature\n' ;;
    refactor/*) printf 'refactor\n' ;;
    fix/*) printf 'fix\n' ;;
    hotfix/*) printf 'hotfix\n' ;;
    release/*) printf 'release\n' ;;
    # backport/* is its own class with implementation-branch behavior (#2158,
    # Option A): consumers list `backport` beside feature|refactor|fix|hotfix.
    # A bare `backport/` (empty remainder) stays unknown.
    backport/?*) printf 'backport\n' ;;
    *) printf 'unknown\n' ;;
  esac
}

reviewer_for_branch() {
  case "$(branch_prefix "$1")" in
    spec) printf 'spec-reviewer\n' ;;
    implementation-plan) printf 'implementation-plan-reviewer\n' ;;
    feature|refactor|fix|hotfix|backport) printf 'code-reviewer\n' ;;
    *) printf 'none\n' ;;
  esac
}

# workflow_branch_is_implementation <branch>
#
# Returns 0 when <branch> belongs to an implementation branch class according
# to branch_prefix(): feature (including the feat/ alias, #1401), fix,
# refactor, hotfix, and backport (including backport/hotfix/*, #2158). A bare
# `backport/` is `unknown` and returns 1, as do spec, plan, release and any
# other branch. This is the single source of truth for reviewer-gated
# implementation-ness (#2183): readiness labels, the Step 7b regression-label
# checks and the local reviewer's checklist tier read it instead of keeping
# their own glob lists.
#
# Deliberately not routed through this helper (#2183 review):
#   - workflow_tracker_stage_for_branch: backport/* never owns an item's
#     tracker Status (a backport carries already-merged work), so only the
#     feat/ alias is added there.
#   - run-item-scope-resolver.sh / run-work-router.sh target-token parsing and
#     run-nested-artifact-guard.sh issue matching: they resolve which work item
#     a branch belongs to, not whether it is reviewer-gated.
workflow_branch_is_implementation() {
  case "$(branch_prefix "${1:-}")" in
    feature|fix|refactor|hotfix|backport) return 0 ;;
    *) return 1 ;;
  esac
}

print_kv() {
  printf '%s=%s\n' "$1" "$2"
}

# configured_reviewer_check_names_json [config_file]
#
# Returns a JSON array of GitHub check-run names owned by configured review
# platforms (haystack → Haystack / Review, bugbot → Cursor Bugbot, ronda →
# Ronda review, pr-agent → PR-Agent review). Shared by
# pr-ci-loop.sh (to exclude reviewer checks from the baseline CI set) and
# pr-review-loop.sh (expensive-reviewer gate baseline-check classification),
# and apply-readiness-labels.sh (release-only CI exclusions).
# Relocated from pr-ci-loop.sh (#1649) with no behavior change.
configured_reviewer_check_names_json() {
  local config_file="${1:-}"
  local platform=""
  local -a names=()

  if [ -z "$config_file" ]; then
    config_file="$(workflow_effective_config_file 2>/dev/null || workflow_config_file)"
  fi

  local platforms
  if [ "$config_file" = "$(workflow_config_file)" ]; then
    platforms="$(WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 workflow_config_review_platforms "$config_file")" || return 2
  else
    platforms="$(workflow_config_review_platforms "$config_file")" || return 2
  fi
    while IFS= read -r platform; do
      platform="$(printf '%s' "$platform" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
      [ -z "$platform" ] && continue
      case "$platform" in
        haystack)
          names+=("${HAYSTACK_CHECK_NAME:-Haystack / Review}")
          ;;
        bugbot)
          names+=("${BUGBOT_CHECK_NAME:-Cursor Bugbot}")
          ;;
        pr-agent)
          names+=("PR-Agent review")
          ;;
        ronda)
          names+=("${RONDA_CHECK_NAME:-Ronda review}")
          ;;
      esac
    done <<< "$platforms"

  if [ "${#names[@]}" -eq 0 ]; then
    printf '[]\n'
    return 0
  fi

  printf '%s\n' "${names[@]}" | jq -R . | jq -s .
}

# Safe reviewer exclusion policy. Unknown or contradictory evidence remains CI;
# this does not change the ordinary CI verdict policy of any caller.
# shellcheck disable=SC2034,SC2016 # Shared jq definitions consumed by callers.
CONFIGURED_REVIEWER_CHECK_JQ='
def configured_reviewer_check($names):
  . as $check
  | (.__typename == "CheckRun")
    and ((.name | type) == "string")
    and ((.status | type) == "string")
    and (.state == null or .state == "")
    and (($names | index($check.name)) != null)
    and (
      ((["QUEUED", "IN_PROGRESS", "WAITING", "REQUESTED", "PENDING", "EXPECTED"]
        | index($check.status)) != null
        and ($check.conclusion == null or $check.conclusion == ""))
      or ($check.status == "COMPLETED"
        and (($check.conclusion | type) == "string")
        and ((["SUCCESS", "FAILURE", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED",
                "STARTUP_FAILURE", "NEUTRAL", "SKIPPED"]
          | index($check.conclusion)) != null))
    );
'

# STATUS_CHECK_ROLLUP_DEDUPE_JQ — the single statusCheckRollup deduplication
#
# GitHub's `statusCheckRollup` keeps EVERY check run and status for a head SHA,
# including superseded ones: a check that failed and then passed on re-run
# appears twice, once `FAILURE` and once `SUCCESS` (issue #1559, observed on PR
# #1547). Counting non-green entries over the raw rollup therefore reports a
# failure that is no longer true, so "0 non-green checks" is only meaningful
# AFTER this deduplication.
#
# This jq definition is the one place that collapses the rollup. It defines
# `dedupe_status_check_rollup`, which takes a rollup ARRAY and returns it with
# one entry per check key — the most recent run:
#
#   - key: `.context` for status contexts; `.workflowName`/`.name` for check
#     runs (so same-named jobs in two workflows stay distinct); else `.name`.
#     An entry with none of those is never merged with another entry — two
#     unidentifiable entries are not evidence that one supersedes the other.
#   - recency: the first present of `.startedAt`, `.completedAt`,
#     `.createdAt` (GraphQL) or `.started_at`, `.completed_at`, `.created_at`
#     (REST and hand-assembled evidence), then `.updatedAt`/`.updated_at`
#     (a commit status is immutable, so it equals `created_at`). An entry
#     with no timestamp (or GitHub's zero time) in a recognized pending state
#     (status QUEUED/IN_PROGRESS/WAITING/REQUESTED/PENDING/EXPECTED, or state
#     PENDING/EXPECTED) — a queued re-run has not started yet — counts as the
#     NEWEST entry, so a pending re-run is never hidden behind the result it
#     supersedes. An empty or unrecognized status is not treated as pending.
#   - winner: when every entry for a check has a recency value, the newest
#     wins. Ties (timestamps have one-second resolution) go to the higher
#     numeric `.id`/`.databaseId` — REST check-run and status ids increase
#     with creation, and REST lists newest-first, so input order alone would
#     keep the OLDER run — and only then to input order. When any entry
#     lacks a recency value, order is unknown: an undated non-terminal entry
#     (a queued re-run) still wins, so an unsettled check never reads as
#     settled; otherwise the highest id wins, then the LAST input entry.
#
# Shell callers use normalize_status_check_rollup below. Callers that must
# stay inside one jq program (a `gh pr list` array, a projection) prepend this
# definition to their filter: `jq "$STATUS_CHECK_ROLLUP_DEDUPE_JQ ..."`. Do not
# re-implement the grouping in a caller; test-status-check-rollup-dedupe.sh
# fails when a copy appears outside this file.
# shellcheck disable=SC2016  # jq program text, not a shell expansion.
STATUS_CHECK_ROLLUP_DEDUPE_JQ='
def dedupe_status_check_rollup:
  (. // [])
  | to_entries
  | map(
      .key as $idx
      | .value
      | . + {
        __check_key: (
          if (.context // "") != "" then
            "status:" + .context
          elif (.workflowName // "") != "" and (.name // "") != "" then
            "check:" + .workflowName + "/" + .name
          elif (.name // "") != "" then
            "check:" + .name
          else
            "unnamed:" + ($idx | tostring)
          end
        ),
        __check_idx: $idx,
        __check_seq: ((.id // .databaseId) | if type == "number" then . else null end),
        __check_ts: (
          ([.startedAt, .completedAt, .createdAt,
            .started_at, .completed_at, .created_at,
            .updatedAt, .updated_at]
            | map(select(type == "string" and . != ""
                         and (startswith("0001-01-01") | not)))
            | first) as $ts
          | if $ts != null then $ts
            elif ((.status // "") | ascii_upcase
                  | IN("QUEUED", "IN_PROGRESS", "WAITING", "REQUESTED", "PENDING", "EXPECTED"))
                 or ((.state // "") | ascii_upcase | IN("PENDING", "EXPECTED"))
            then "9999-12-31T23:59:59Z"
            else ""
            end
        )
      }
    )
  | group_by(.__check_key)
  | map(
      (if all(.[]; .__check_ts != "")
       then sort_by(.__check_ts, .__check_seq, .__check_idx)
       elif any(.[]; .__check_ts == "9999-12-31T23:59:59Z")
       then map(select(.__check_ts == "9999-12-31T23:59:59Z")) | sort_by(.__check_seq, .__check_idx)
       else sort_by(.__check_seq, .__check_idx)
       end)
      | last
      | del(.__check_key, .__check_idx, .__check_seq, .__check_ts)
    );
'

# normalize_status_check_rollup
#
# Reads a `gh pr view --json statusCheckRollup` payload on stdin and prints one
# JSON array with superseded runs collapsed to the latest entry per check (see
# STATUS_CHECK_ROLLUP_DEDUPE_JQ above). Every single-PR rollup consumer calls
# this instead of scanning `.statusCheckRollup` directly (issues #1408, #1559).
normalize_status_check_rollup() {
  jq "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
    .statusCheckRollup | dedupe_status_check_rollup
  '
}

# latest_check_runs_for_sha <owner/repo> <sha>
#
# Prints one JSON array: the latest REST check run per check for <sha>, every
# page read. Returns non-zero when either read fails, so a caller can fail
# closed rather than judge CI on a partial read.
#
# REST `commits/<sha>/check-runs` keeps superseded runs as well (its default
# filter=latest is per check SUITE, and another run of a workflow reports in a
# new suite), and — unlike the GraphQL rollup — carries no workflow name. Keying
# on the job name alone would merge same-named jobs of two different
# workflows, hiding one workflow's failure behind the other's later success.
# So each run first gets its workflow identity: the workflow file path of the
# Actions run that owns its check suite (from `actions/runs?head_sha=`), or the
# app slug for checks posted by a non-Actions app. An Actions (or app-less) run
# whose suite has no listed workflow run gets its own suite as identity, so it
# is never merged with another suite's run: that can only keep a stale result
# visible (blocking), never hide a current one. Then the shared
# dedupe_status_check_rollup keeps the latest run per workflow + job.
latest_check_runs_for_sha() {
  local repo="$1" sha="$2" check_pages="" workflow_pages=""
  [ -n "$repo" ] && [ -n "$sha" ] || return 2
  check_pages="$(gh api "repos/$repo/commits/$sha/check-runs?per_page=100" --paginate --slurp 2>/dev/null)" || return 1
  workflow_pages="$(gh api "repos/$repo/actions/runs?head_sha=$sha&per_page=100" --paginate --slurp 2>/dev/null)" || return 1
  [ -n "$check_pages" ] && [ -n "$workflow_pages" ] || return 1
  { printf '%s\n' "$check_pages"; printf '%s\n' "$workflow_pages"; } \
    | jq -s "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
        .[0] as $check_pages | .[1] as $workflow_pages
        | ([$workflow_pages[].workflow_runs[]?
            | select(.check_suite_id != null)
            | {key: (.check_suite_id | tostring), value: (.path // .name // "")}]
           | from_entries) as $workflow_by_suite
        | [$check_pages[].check_runs[]?
           | ((.check_suite.id // "") | tostring) as $suite
           | . + {workflowName: (
               $workflow_by_suite[$suite]
               // (if (.app.slug // "") != "" and .app.slug != "github-actions"
                   then .app.slug
                   else "unmapped-suite:" + (if $suite != "" then $suite else ((.id // "") | tostring) end)
                   end))}]
        | dedupe_status_check_rollup
      '
}

# bot_login_for_platform <platform>
#
# Prints the GitHub login a review platform posts as, or nothing for a platform
# that has no GitHub review surface (haystack). Kept here so readiness-label
# gating and the completion self-check resolve the same logins from one place.
bot_login_for_platform() {
  case "$1" in
    coderabbit) printf 'coderabbitai\n' ;;
    coderabbit-cli) printf '\n' ;;
    local-ai-reviewer) printf '\n' ;;
    devin) printf 'devin-ai-integration\n' ;;
    greptile) printf 'greptile-apps\n' ;;
    pr-agent) printf '%s\n' "${PR_AGENT_BOT_LOGIN:-github-actions[bot]}" ;;
    haystack) printf '\n' ;;
    codex-github) printf '%s\n' "${CODEX_GITHUB_BOT_LOGIN:-chatgpt-codex-connector[bot]}" ;;
    claude-code-action) printf '%s\n' "${CLAUDE_CODE_ACTION_BOT_LOGIN:-claude[bot]}" ;;
    copilot) printf '%s\n' "${COPILOT_BOT_LOGIN:-copilot-pull-request-reviewer[bot]}" ;;
    bugbot) printf '%s\n' "${BUGBOT_BOT_LOGIN:-cursor[bot]}" ;;
    ronda) printf '%s\n' "${RONDA_BOT_LOGIN:-ronda[bot]}" ;;
    *) printf '\n' ;;
  esac
}

# Escape one bounded chunk into _WORKFLOW_KV_ESCAPED_CHUNK. Callers set
# LC_ALL=C (dynamic scope) so every expansion below is byte-oriented.
_workflow_kv_escape_chunk() {
  local value="$1" control escaped code octal
  value="${value//\\/\\\\}"
  value="${value//$'\r'/\\r}"
  value="${value//$'\n'/\\n}"
  value="${value//$'\t'/\\t}"
  # Bash values cannot contain NUL. Escape the other C0/DEL and UTF-8 C1
  # controls so decoded YAML escapes cannot issue terminal commands. Keep the
  # common printable path cheap and retain the existing CR/LF/tab spellings.
  if [[ "$value" == *[$'\001'-$'\037'$'\177']* ]]; then
    for ((code=1; code<=127; code++)); do
      [ "$code" -le 31 ] || [ "$code" -eq 127 ] || continue
      printf -v octal '\\%03o' "$code"
      printf -v control '%b' "$octal"
      printf -v escaped '\\x%02x' "$code"
      value="${value//$control/$escaped}"
    done
  fi
  if [[ "$value" == *$'\302'[$'\200'-$'\237']* ]]; then
    for ((code=128; code<=159; code++)); do
      printf -v octal '\\302\\%03o' "$code"
      printf -v control '%b' "$octal"
      printf -v escaped '\\u%04x' "$code"
      value="${value//$control/$escaped}"
    done
  fi
  _WORKFLOW_KV_ESCAPED_CHUNK="$value"
}

# Bash 3.2's ${var//pattern/replacement} is quadratic in the string length
# (issue #1539: 58 KB took 18 s). A value longer than one chunk is therefore
# streamed: read 512 bytes at a time, escape each chunk and print it at once.
# Slicing or accumulating the whole string would copy it once per chunk and
# stay quadratic. Every escape maps one byte, or one UTF-8 C1 pair (\302
# followed by \200-\237), to a fixed spelling, so escaping chunks
# independently is byte-identical to escaping the whole value as long as no
# chunk splits such a pair: a chunk-final \302 is carried into the next chunk.
print_kv_escaped() {
  local value="$2" chunk="" carry="" status=0
  local LC_ALL=C
  if [ "${#value}" -le 512 ]; then
    _workflow_kv_escape_chunk "$value"
    printf '%s=%s\n' "$1" "$_WORKFLOW_KV_ESCAPED_CHUNK"
    return
  fi
  printf '%s=' "$1" || status=$?
  while IFS= read -r -d '' -n 512 chunk || [ -n "$chunk" ]; do
    chunk="$carry$chunk"
    carry=""
    if [ "${chunk: -1}" = $'\302' ]; then
      carry=$'\302'
      chunk="${chunk%?}"
    fi
    _workflow_kv_escape_chunk "$chunk"
    printf '%s' "$_WORKFLOW_KV_ESCAPED_CHUNK" || status=$?
    chunk=""
  done < <(printf '%s' "$value")
  # A lone trailing \302 is not a C1 pair and is printed unchanged.
  printf '%s\n' "$carry" || status=$?
  return "$status"
}

soft_suggestion_prefixes() {
  cat <<'EOF'
Consider
You might
An alternative
Optionally
It could be cleaner to
Perhaps
Maybe
You could
One option is
Alternatively
EOF
}

is_soft_suggestion() {
  local body="$1"
  local line
  local prefix
  local normalized_line
  local saw_content=0
  local matched=0
  local in_code_block=0

  while IFS= read -r line; do
    normalized_line="${line%$'\r'}"
    normalized_line="${normalized_line#"${normalized_line%%[![:space:]]*}"}"
    normalized_line="${normalized_line#'**'}"
    normalized_line="${normalized_line%'**'}"
    [ -z "$normalized_line" ] && continue
    case "$normalized_line" in
      '```'*)
        in_code_block=$((1 - in_code_block))
        continue
        ;;
    esac
    [ "$in_code_block" -eq 1 ] && continue
    saw_content=1

    matched=0
    while IFS= read -r prefix; do
      [ -z "$prefix" ] && continue
      case "$normalized_line" in
        "$prefix"*) matched=1; break ;;
      esac
    done < <(soft_suggestion_prefixes)

    [ "$matched" -eq 0 ] && return 1
  done <<< "$body"

  [ "$saw_content" -eq 1 ]
}

bugbot_summary_finding_count() {
  # Parses a Bugbot check-run `output.summary` (or a Bugbot review body) for its
  # verdict line and prints the number of findings it reports.
  #
  # Prints "0" for an affirmative no-issues verdict and "N" for a
  # "... found N potential issues." verdict. Exits 1, printing nothing, when the
  # text carries no recognisable verdict — callers must treat that as unknown
  # and blocking, never as clean (issue #1390: Cursor concludes the check run
  # `neutral` both for a review that found nothing and for a review that found
  # blocking issues, so the conclusion alone is not a verdict).
  if [ "$#" -ne 1 ]; then
    echo "ERROR: bugbot_summary_finding_count requires exactly 1 argument." >&2
    return 1
  fi

  local summary="$1"
  local line
  local lower

  # Pass 1: an explicit finding count wins over anything else in the text.
  while IFS= read -r line; do
    lower="$(printf '%s' "${line%$'\r'}" | tr '[:upper:]' '[:lower:]')"
    if [[ "$lower" =~ found[[:space:]]+([0-9]+)[[:space:]]+potential[[:space:]]+issue ]]; then
      printf '%s\n' "${BASH_REMATCH[1]}"
      return 0
    fi
  done <<< "$summary"

  # Pass 2: affirmative no-issues phrasings.
  while IFS= read -r line; do
    lower="$(printf '%s' "${line%$'\r'}" | tr '[:upper:]' '[:lower:]')"
    case "$lower" in
      *"no issues found"*|*"found no issues"*|*"found no new issues"*|*"no new issues"*|*"no potential issues"*)
        printf '0\n'
        return 0
        ;;
    esac
  done <<< "$summary"

  return 1
}

is_bugbot_clean_review() {
  local body="$1"
  local line
  local normalized_line
  local reviewed_commit
  local review_footer_prefix='<sup>Reviewed by [Cursor Bugbot](https://cursor.com/bugbot) for commit '
  local review_footer_suffix='. Configure [here](https://www.cursor.com/dashboard/bugbot).</sup>'
  local saw_clean_phrase=0
  local _bb_body_count=""

  case "$body" in
    *BUGBOT_BUG_ID*|*"LOCATIONS START"*|*"DESCRIPTION START"*|*"Triggered by project rule"*|*'**High Severity**'*|*'**Medium Severity**'*|*'**Low Severity**'*)
      return 1
      ;;
  esac
  # Any positive finding count, not just the 1–5 the first adapter enumerated
  # (issue #1390) — a Bugbot body reporting 6+ findings is not a clean review.
  if _bb_body_count="$(bugbot_summary_finding_count "$body")"; then
    case "$_bb_body_count" in
      ''|*[!0-9]*) : ;;
      *)
        if [ "$_bb_body_count" -gt 0 ]; then
          return 1
        fi
        ;;
    esac
  fi
  while IFS= read -r line; do
    normalized_line="${line%$'\r'}"
    normalized_line="${normalized_line#"${normalized_line%%[![:space:]]*}"}"
    normalized_line="${normalized_line%"${normalized_line##*[![:space:]]}"}"
    [ -z "$normalized_line" ] && continue
    case "$normalized_line" in
      "Cursor Bugbot found no new issues in this pull request."|"Cursor Bugbot found no potential issues in this pull request."|"Cursor Bugbot found no issues in this pull request."|"✅ Bugbot reviewed your changes and found no new issues!")
        [ "$saw_clean_phrase" -eq 0 ] || return 1
        saw_clean_phrase=1
        continue
        ;;
      '<!-- BUGBOT_REVIEW -->'|'_Comment `@cursor review` or `bugbot run` to trigger another review on this PR_')
        continue
        ;;
    esac
    case "$normalized_line" in
      "$review_footer_prefix"*"$review_footer_suffix")
        reviewed_commit="${normalized_line#"$review_footer_prefix"}"
        reviewed_commit="${reviewed_commit%"$review_footer_suffix"}"
        if [[ "$reviewed_commit" =~ ^[0-9a-f]{40}$ ]]; then
          continue
        fi
        ;;
    esac
    return 1
  done <<< "$body"
  [ "$saw_clean_phrase" -eq 1 ]
}

is_bugbot_disabled_message() {
  local body="$1"

  case "$body" in
    *"Bugbot is disabled"*|*"Bugbot has not been enabled"*|*"Bugbot isn't enabled"*)
      return 0
      ;;
  esac
  return 1
}

is_bugbot_explicit_skip_message() {
  if [ "$#" -ne 1 ]; then
    echo "ERROR: is_bugbot_explicit_skip_message requires exactly 1 argument." >&2
    return 1
  fi

  local body="$1"

  case "$body" in
    *"Skipping Bugbot:"*|*"Bugbot skipped"*|*"Bugbot was skipped"*)
      return 0
      ;;
  esac
  return 1
}

is_bugbot_usage_limit_message() {
  local body="$1"

  # Here-string, not `printf | grep -q`: under `set -o pipefail` grep -q exits
  # on the first match, the producer gets SIGPIPE on large bodies (>64 KB) and
  # the pipeline returns 141, a false "no match" (#2144, same class as #1877).
  grep -Eiq 'usage or spend limit|usage[/-]spend[ -]?limit|usage[ -]?limit|spend[ -]?limit' <<<"$body"
}

open_pr_number_for_branch() {
  require_gh
  gh pr list --head "$1" --state open --limit 100 --json number --jq '.[0].number // empty'
}

workflow_config_review_nested_list() {
  local config_file="$1"
  local phase="$2"
  local bucket="$3"

  [ -f "$config_file" ] || return 0

  awk -v phase="$phase" -v bucket="$bucket" '
    function trim(value) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
      gsub(/^["'"'"']|["'"'"']$/, "", value)
      return value
    }

    function emit_inline(value, count, idx, entries) {
      gsub(/[[:space:]]+#.*$/, "", value)
      gsub(/^[^[]*\[/, "", value)
      gsub(/\].*$/, "", value)
      count = split(value, entries, ",")
      for (idx = 1; idx <= count; idx++) {
        entries[idx] = trim(entries[idx])
        if (entries[idx] != "") print entries[idx]
      }
    }

    /^review:[[:space:]]*(#.*)?$/ {
      in_review = 1
      in_phase = 0
      in_bucket = 0
      next
    }

    in_review && /^[^[:space:]#].*:[[:space:]]*/ {
      in_review = 0
      in_phase = 0
      in_bucket = 0
    }

    in_review && $0 ~ ("^[[:space:]][[:space:]]" phase ":[[:space:]]*(#.*)?$") {
      in_phase = 1
      in_bucket = 0
      next
    }

    in_review && in_phase && /^[[:space:]][[:space:]][A-Za-z0-9_-]+:[[:space:]]*/ {
      if ($0 !~ ("^[[:space:]][[:space:]]" phase ":")) {
        in_phase = 0
        in_bucket = 0
      }
    }

    in_review && in_phase && $0 ~ ("^[[:space:]][[:space:]][[:space:]][[:space:]]" bucket ":[[:space:]]*\\[") {
      line = $0
      emit_inline(line)
      in_bucket = 0
      next
    }

    in_review && in_phase && $0 ~ ("^[[:space:]][[:space:]][[:space:]][[:space:]]" bucket ":[[:space:]]*(#.*)?$") {
      in_bucket = 1
      next
    }

    in_review && in_phase && in_bucket && /^[[:space:]][[:space:]][[:space:]][[:space:]][A-Za-z0-9_-]+:[[:space:]]*/ {
      in_bucket = 0
    }

    in_review && in_phase && in_bucket && /^[[:space:]][[:space:]][[:space:]][[:space:]][[:space:]][[:space:]]-[[:space:]]*/ {
      line = $0
      sub(/^[[:space:]]*-[[:space:]]*/, "", line)
      sub(/[[:space:]]+#.*$/, "", line)
      print trim(line)
      next
    }

    in_review && in_phase && in_bucket && !/^[[:space:]][[:space:]][[:space:]][[:space:]][[:space:]][[:space:]]-[[:space:]]*/ && !/^[[:space:]]*#/ && !/^[[:space:]]*$/ {
      in_bucket = 0
    }
  ' "$config_file"
}

workflow_config_review_legacy_list() {
  local config_file="$1"
  local key="$2"

  [ -f "$config_file" ] || return 0

  awk -v key="$key" '
    function trim(value) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
      gsub(/^["'"'"']|["'"'"']$/, "", value)
      return value
    }

    function emit_inline(value, count, idx, entries) {
      gsub(/[[:space:]]+#.*$/, "", value)
      gsub(/^[^[]*\[/, "", value)
      gsub(/\].*$/, "", value)
      count = split(value, entries, ",")
      for (idx = 1; idx <= count; idx++) {
        entries[idx] = trim(entries[idx])
        if (entries[idx] != "") print entries[idx]
      }
    }

    /^review:[[:space:]]*(#.*)?$/ {
      in_review = 1
      in_list = 0
      next
    }

    in_review && /^[^[:space:]#].*:[[:space:]]*/ {
      in_review = 0
      in_list = 0
    }

    in_review && $0 ~ ("^[[:space:]][[:space:]]" key ":[[:space:]]*\\[") {
      line = $0
      emit_inline(line)
      in_list = 0
      next
    }

    in_review && $0 ~ ("^[[:space:]][[:space:]]" key ":[[:space:]]*(#.*)?$") {
      in_list = 1
      next
    }

    in_review && in_list && /^[[:space:]][[:space:]][A-Za-z0-9_-]+:[[:space:]]*/ {
      in_list = 0
    }

    in_review && in_list && /^[[:space:]][[:space:]][[:space:]][[:space:]]-[[:space:]]*/ {
      line = $0
      sub(/^[[:space:]]*-[[:space:]]*/, "", line)
      sub(/[[:space:]]+#.*$/, "", line)
      print trim(line)
      next
    }

    in_review && in_list && !/^[[:space:]][[:space:]][[:space:]][[:space:]]-[[:space:]]*/ && !/^[[:space:]]*#/ && !/^[[:space:]]*$/ {
      in_list = 0
    }
  ' "$config_file"
}

workflow_config_review_nested_list_declared() {
  local config_file="$1"
  local phase="$2"
  local key="$3"

  [ -f "$config_file" ] || return 1

  awk -v phase="$phase" -v key="$key" '
    BEGIN { found = 0 }

    /^review:[[:space:]]*(#.*)?$/ {
      in_review = 1
      in_phase = 0
      in_list = 0
      next
    }

    in_review && /^[^[:space:]#].*:[[:space:]]*/ {
      in_review = 0
      in_phase = 0
      in_list = 0
    }

    in_review && $0 ~ ("^[[:space:]][[:space:]]" phase ":[[:space:]]*(#.*)?$") {
      in_phase = 1
      in_list = 0
      next
    }

    in_phase && /^[[:space:]][[:space:]][A-Za-z0-9_-]+:[[:space:]]*/ && $0 !~ ("^[[:space:]][[:space:]]" phase ":[[:space:]]*") {
      in_phase = 0
      in_list = 0
    }

    in_phase && $0 ~ ("^[[:space:]][[:space:]][[:space:]][[:space:]]" key ":[[:space:]]*\\[") {
      found = 1
      exit
    }

    in_phase && $0 ~ ("^[[:space:]][[:space:]][[:space:]][[:space:]]" key ":[[:space:]]*(#.*)?$") {
      in_list = 1
      next
    }

    in_list && /^[[:space:]][[:space:]][[:space:]][[:space:]][A-Za-z0-9_-]+:[[:space:]]*/ {
      in_list = 0
    }

    in_list && /^[[:space:]][[:space:]][[:space:]][[:space:]][[:space:]][[:space:]]-[[:space:]]*/ {
      found = 1
      exit
    }

    END { exit found ? 0 : 1 }
  ' "$config_file"
}

# 0 = declaration (including []), 1 = absent, 2 = source/schema failure.
workflow_config_review_local_list_if_declared() {
  local config_file="$1" phase="$2" key="$3" status=0 review_root
  workflow_is_default_config_file "$config_file" || return 1
  review_root="$(workflow_local_config_root 2>/dev/null)" || return 2
  workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" review-local-list \
    --repo-root "$review_root" --phase "$phase" --key "$key" || status=$?
  return "$status"
}

# Decode/validate selected names before newline transport. One invocation retains
# local declared-empty precedence and shared legacy fallback without AWK splitting.
workflow_config_review_list() {
  local config_file="$1" phase="$2" key="$3" review_root
  review_root="$(workflow_local_config_root 2>/dev/null)" || return 2
  local args=(review-list --repo-root "$review_root" --shared-file "$config_file" --phase "$phase" --key "$key")
  if workflow_is_default_config_file "$config_file" 2>/dev/null; then
    args+=(--apply-local)
  fi
  workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" ${args[@]+"${args[@]}"}
}

workflow_config_review_on_draft_runner() {
  workflow_config_review_list "${1:-$(workflow_config_file)}" on_draft runner
}

workflow_config_review_on_draft_github() {
  workflow_config_review_list "${1:-$(workflow_config_file)}" on_draft github
}

workflow_config_review_on_ready_github() {
  workflow_config_review_list "${1:-$(workflow_config_file)}" on_ready github
}

workflow_config_review_platforms() {
  local config_file="${1:-$(workflow_config_file)}" draft ready
  draft="$(workflow_config_review_on_draft_github "$config_file")" || return 2
  ready="$(workflow_config_review_on_ready_github "$config_file")" || return 2
  [ -z "$draft" ] || printf '%s\n' "$draft"
  [ -z "$ready" ] || printf '%s\n' "$ready"
  return 0
}

# workflow_config_review_github_reviewer_configured <platform> [config_file]
#
# Exit 0 when <platform> appears in the effective Step 7 GitHub reviewer lists
# (on_draft.github or on_ready.github, including the legacy fallbacks those
# helpers already resolve), non-zero otherwise.
#
# Test suites use this to skip assertions about a reviewer's companion workflow
# file in repositories that do not run that reviewer. The template ships
# `pr-agent` enabled; a downstream consumer that drops it from
# `.ai-dev-workflow.yaml` must not fail on assertions about `pr-agent.yml`.
workflow_config_review_github_reviewer_configured() {
  local platform="$1"
  local config_file="${2:-$(workflow_config_file)}"
  local platforms

  [ -n "$platform" ] || return 1

  # No pipe into `grep -q`: this library runs under `set -euo pipefail`, where
  # grep closing the pipe early kills the producer with SIGPIPE and aborts the
  # caller with 141. Capture first, match against a here-string.
  if ! platforms="$(workflow_config_review_platforms "$config_file")"; then
    return 2
  fi

  grep -Fxq -- "$platform" <<<"$platforms"
}

# workflow_template_is_template [config_file]
#
# Print `true` when the repository declares `template.is_template: true`,
# `false` otherwise (including when the key or the config file is absent).
#
# This is the template-vs-consumer switch. Assertions that encode this
# repository's own shipped defaults — placeholder `deploy.yml` /
# `e2e-regression.yml`, the presence of `pr-policy.yml`, the placeholder E2E
# check name — are only meaningful in the template itself. Downstream
# consumers legitimately replace those files, so those suites must skip there
# rather than report a red required check on a successful sync (#1631).
#
# "Framework mode" in specs/protocols (#1583) means exactly this: this helper
# returns `true`. There is no second detector or alias — callers that need a
# shorter name may wrap this function, but must delegate to it rather than
# re-parsing `template.is_template` themselves.
workflow_template_is_template() {
  local config_file="${1:-$(workflow_config_file)}"
  local value

  value="$(workflow_config_field template is_template "$config_file")"

  case "$value" in
    true | True | TRUE | yes | Yes | YES) printf 'true\n' ;;
    *) printf 'false\n' ;;
  esac
}

# workflow_design_opt_in [repo_root]
#
# Reports whether the repository opted in to the HTML Mockup Framework
# (#2211; spec docs/specs/developments/20261125124423_2211-mockup-framework-layout/,
# contract docs/workflow/development-workflow/mockup-framework.md). The
# top-level `design` block of the versioned configuration is the only opt-in
# record; stages gate on this helper, never on prose or on a design folder.
#
# Source rule: reads only <repo_root>/.ai-dev-workflow.yaml (repo_root
# defaults to workflow_repo_root), freshly on every call. It never reads
# .ai-dev-workflow.local.* and ignores AI_DEV_WORKFLOW_CONFIG_FILE and
# WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT: machine-local configuration cannot opt
# a repository in or out. Parsing reuses the resolver's strict reader
# (capture_config_text, validate_selected_yaml); -B keeps Python from writing
# a bytecode cache, so the call changes no file.
#
# Output contract (stdout, exit 0 for every outcome; one KEY=value per line,
# values escaped like print_kv_escaped):
#   DESIGN_OPT_IN=not_opted_in|opted_in|invalid
#   DESIGN_OPT_IN_LABEL=Not opted in|Opted in|Invalid configuration
#   opted_in only:  DESIGN_ROOT, DESIGN_ROOT_SOURCE=configured|default,
#                   DESIGN_HOME, DESIGN_HOME_LABEL, DESIGN_KIND, DESIGN_KIND_LABEL
#   invalid only:   DESIGN_PROBLEM_COUNT, then one DESIGN_PROBLEM=<field>: <detail>
#                   per problem; <field> is configuration, design, design.home,
#                   design.kind or design.root (home, kind, root in that order)
# Exit 2 with no stdout means a caller or environment error: a repo_root
# argument that is empty or not a directory, or, with no argument, a
# workflow_repo_root failure. If python3 or the reader cannot run, the helper
# fails closed: Not opted in when no file exists, otherwise Invalid
# configuration with a problem saying the check could not run.
workflow_design_opt_in() {
  local repo_root config out
  local program='
import importlib.util
import os
import posixpath
import re
import sys
from pathlib import Path

HOMES = {"knowledge": "Knowledge repository", "product": "Product repository"}
KINDS = {"design-intent": "Design intent", "reproduction": "Reproduction"}
ROOT_RULE = ("expected a non-empty relative path that stays inside the repository, "
             "or omit root to use the default design/")
CONFIG_RULE = "it must be readable UTF-8 YAML whose top level is a mapping"


def escape(text):
    out = []
    for char in text:
        code = ord(char)
        if char == "\\":
            out.append("\\\\")
        elif char == "\r":
            out.append("\\r")
        elif char == "\n":
            out.append("\\n")
        elif char == "\t":
            out.append("\\t")
        elif code < 32 or code == 127:
            out.append("\\x%02x" % code)
        elif 128 <= code <= 159:
            out.append("\\u%04x" % code)
        else:
            out.append(char)
    return "".join(out)


def emit(pairs):
    data = "".join("%s=%s\n" % (key, escape(value)) for key, value in pairs)
    sys.stdout.buffer.write(data.encode("utf-8", "replace"))
    sys.stdout.buffer.flush()


def describe(value):
    if value is None:
        return "null (no value)"
    if isinstance(value, bool):
        return "a boolean (%s)" % ("true" if value else "false")
    if isinstance(value, (int, float)):
        return "a number (%r)" % value
    if isinstance(value, str):
        if value == "":
            return "an empty string"
        if len(value) > 80:
            value = value[:80] + "…"
        return "\"%s\"" % value
    if isinstance(value, list):
        return "a list" if value else "an empty list"
    if isinstance(value, dict):
        return "a mapping" if value else "an empty mapping"
    return "an unsupported value"


def accepted(values):
    return ", ".join("%s (%s)" % item for item in values.items())


def not_opted_in():
    emit([("DESIGN_OPT_IN", "not_opted_in"), ("DESIGN_OPT_IN_LABEL", "Not opted in")])


def invalid(problems):
    pairs = [("DESIGN_OPT_IN", "invalid"), ("DESIGN_OPT_IN_LABEL", "Invalid configuration"),
             ("DESIGN_PROBLEM_COUNT", str(len(problems)))]
    emit(pairs + [("DESIGN_PROBLEM", problem) for problem in problems])


def unreadable(reason):
    invalid(["configuration: .ai-dev-workflow.yaml exists but could not be read or parsed (%s); %s"
             % (reason, CONFIG_RULE)])


def enum_problem(block, field, values):
    if field not in block:
        found = "absent"
    elif isinstance(block[field], str) and block[field] in values:
        return None
    else:
        found = "found " + describe(block[field])
    return "design.%s: %s; accepted values: %s" % (field, found, accepted(values))


def root_problem(root):
    if not isinstance(root, str):
        reason = "found %s, which is not a string" % describe(root)
    elif root == "":
        reason = "found an empty string"
    else:
        slashed = root.replace("\\", "/")
        normal = posixpath.normpath(slashed)
        if slashed.startswith("/") or re.match(r"[A-Za-z]:", root):
            reason = "found %s, which is an absolute path" % describe(root)
        elif normal == ".." or normal.startswith("../"):
            reason = "found %s, which leaves the repository" % describe(root)
        else:
            return None
    return "design.root: %s; %s" % (reason, ROOT_RULE)


def main():
    loader = importlib.util.spec_from_file_location("workflow_config_resolver", sys.argv[1])
    resolver = importlib.util.module_from_spec(loader)
    loader.loader.exec_module(resolver)
    config = sys.argv[2]
    if not os.path.lexists(config):
        return not_opted_in()
    path = Path(config)
    try:
        text = resolver.capture_config_text(path)
    except UnicodeDecodeError:
        return unreadable("not valid UTF-8")
    except (resolver.ConfigError, OSError):
        return unreadable("not a readable regular file")
    if text is None:
        return not_opted_in()
    try:
        data = resolver.validate_selected_yaml(text, path)
    except (resolver.ConfigError, ValueError, RecursionError) as exc:
        reason = getattr(exc, "error_type", "") or "invalid YAML"
        line = getattr(exc, "line", None)
        if isinstance(line, int):
            reason += ", line %d" % line
        return unreadable(reason)
    if not isinstance(data, dict):
        return unreadable("selected source must be a mapping")
    if "design" not in data:
        return not_opted_in()
    block = data["design"]
    if not isinstance(block, dict) or not block:
        return invalid(["design: found %s; expected a mapping with the fields home, kind "
                        "and optional root" % describe(block)])
    problems = [problem for problem in (
        enum_problem(block, "home", HOMES),
        enum_problem(block, "kind", KINDS),
        root_problem(block["root"]) if "root" in block else None,
    ) if problem]
    if problems:
        return invalid(problems)
    configured = "root" in block
    emit([
        ("DESIGN_OPT_IN", "opted_in"), ("DESIGN_OPT_IN_LABEL", "Opted in"),
        ("DESIGN_ROOT", block["root"] if configured else "design/"),
        ("DESIGN_ROOT_SOURCE", "configured" if configured else "default"),
        ("DESIGN_HOME", block["home"]), ("DESIGN_HOME_LABEL", HOMES[block["home"]]),
        ("DESIGN_KIND", block["kind"]), ("DESIGN_KIND_LABEL", KINDS[block["kind"]]),
    ])


main()
'

  if [ "$#" -gt 0 ]; then
    [ -n "$1" ] && [ -d "$1" ] || return 2
    repo_root="$1"
  else
    repo_root="$(workflow_repo_root)" || return 2
    [ -n "$repo_root" ] || return 2
  fi
  config="$repo_root/.ai-dev-workflow.yaml"

  # Print nothing until the program has produced a complete outcome.
  if have_cmd python3 &&
    out="$(python3 -I -B -c "$program" "$(workflow_config_resolver_script)" "$config" 2>/dev/null)" &&
    [ "${out%%=*}" = "DESIGN_OPT_IN" ]; then
    printf '%s\n' "$out"
  elif [ -e "$config" ] || [ -L "$config" ]; then
    printf '%s\n' 'DESIGN_OPT_IN=invalid' 'DESIGN_OPT_IN_LABEL=Invalid configuration' \
      'DESIGN_PROBLEM_COUNT=1' \
      'DESIGN_PROBLEM=configuration: the opt-in check could not run (python3 or the configuration reader failed); the file may be valid'
  else
    printf '%s\n' 'DESIGN_OPT_IN=not_opted_in' 'DESIGN_OPT_IN_LABEL=Not opted in'
  fi
}

# workflow_design_root_prefix <design_root>
#
# Prints the repository-relative path prefix of a design root that
# workflow_design_opt_in reported as DESIGN_ROOT (#2209, plan P10), so every
# caller normalizes the root in one place. It applies the normalization the
# opt-in check uses when it validates a root: backslashes become "/", then
# posixpath.normpath. The repository root (".", "./", "a/..") prints an empty
# line; any other root prints the normalized root followed by "/" (so the
# default "design/" prints "design/"). The argument is not re-validated: pass
# only a DESIGN_ROOT from an Opted in outcome.
#
# Exit 0 on success; exit 2 with no stdout for an empty argument or when
# python3 is missing or fails.
workflow_design_root_prefix() {
  local root="${1:-}"
  local out

  [ -n "$root" ] || return 2
  have_cmd python3 || return 2
  # The trailing "x" keeps command substitution from stripping a meaningful
  # empty result; it is removed below.
  if ! out="$(python3 -I -B -c '
import posixpath
import sys

normal = posixpath.normpath(sys.argv[1].replace("\\", "/"))
sys.stdout.write("x" if normal == "." else normal + "/x")
' "$root" 2>/dev/null)"; then
    return 2
  fi
  case "$out" in
    *x) ;;
    *) return 2 ;;
  esac
  printf '%s\n' "${out%x}"
}

# _workflow_config_review_scalar <config_file> <key>
#
# Internal helper shared by workflow_config_review_max_cycles and
# workflow_config_review_max_total_cycles (and any future direct scalar
# under the top-level `review:` section): reads review.<key> and prints the
# raw string value found, or empty when the file, section, or key is
# absent. Not intended to be called directly by other scripts — use one of
# the named wrappers below so call sites stay self-documenting.
_workflow_config_review_scalar() {
  local config_file="$1"
  local key="$2"

  [ -f "$config_file" ] || return 0

  awk -v key="$key" '
    function trim(value) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
      gsub(/^["'"'"']|["'"'"']$/, "", value)
      return value
    }

    /^review:[[:space:]]*(#.*)?$/ {
      in_review = 1
      next
    }

    in_review && /^[^[:space:]#]/ {
      in_review = 0
    }

    in_review && $0 ~ ("^[[:space:]][[:space:]]" key ":[[:space:]]*") {
      line = $0
      sub(/^[[:space:]]*[^[:space:]]*:[[:space:]]*/, "", line)
      sub(/[[:space:]]+#.*$/, "", line)
      print trim(line)
      exit
    }
  ' "$config_file"
}

# workflow_config_review_max_cycles [config_file]
#
# Reads review.max_cycles — a direct scalar key under the top-level `review:`
# section in .ai-dev-workflow.yaml, sibling to on_draft/on_ready — and prints
# the raw string value found, or empty when the file, section, or key is
# absent. Callers must validate the value is a positive integer and apply
# their own default; this reader does not know callers' defaults.
#
# Consumed by scripts/development-workflow/pr-review-loop.sh
# (reviewer_loop_resolve_max_cycles) to configure Protocol 93's documented
# PER-RUN reviewer-loop cycle cap (default: 10; see issue #1502).
workflow_config_review_max_cycles() {
  local config_file="${1:-$(workflow_config_file)}"

  _workflow_config_review_scalar "$config_file" max_cycles
}

# workflow_config_review_max_total_cycles [config_file]
#
# Reads review.max_total_cycles — a direct scalar key under the top-level
# `review:` section, sibling to max_cycles — and prints the raw string value
# found, or empty when the file, section, or key is absent. Callers must
# validate the value is a positive integer and apply their own default.
#
# Consumed by scripts/development-workflow/pr-review-loop.sh
# (reviewer_loop_resolve_max_total_cycles) to configure the reviewer-loop
# LIFETIME cycle ceiling (default: 25) — a separate, never-reset cap on top
# of max_cycles' per-orchestration-run cap; see issue #1502 (dual-cap
# follow-up per operator decision on PR #1507's review).
workflow_config_review_max_total_cycles() {
  local config_file="${1:-$(workflow_config_file)}"

  _workflow_config_review_scalar "$config_file" max_total_cycles
}

# Internal helper shared by workflow_config_review_wait_budget and
# workflow_config_review_wait_budget_keys (#1789). Scans the block mapping
# review.wait_budgets in .ai-dev-workflow.yaml:
#
#   review:
#     wait_budgets:
#       bugbot: 2700
#       local-ai-reviewer: 1500
#
# Scope rules:
#   - only the top-level `review:` section is read; any other top-level key
#     ends it;
#   - `wait_budgets:` must sit at the indentation of review's direct children
#     (the first non-comment line under `review:` fixes that indentation), so
#     a `wait_budgets:` nested under review.on_ready or a top-level one is
#     ignored;
#   - the keys are the lines one level deeper than `wait_budgets:` (the first
#     non-comment child fixes that indentation); the scope ends at the first
#     non-comment line indented at or above `wait_budgets:`;
#   - blank and comment-only lines are skipped everywhere, so `# bugbot: 1800`
#     never matches;
#   - the first `wait_budgets:` block and the first occurrence of a key win.
#
# mode=value prints the trimmed raw value of key <platform> (surrounding
# quotes and a trailing `# comment` removed) and exits, or prints nothing.
# mode=keys prints every key once, in file order.
# In both modes a `wait_budgets:` line that itself carries a non-comment value
# (for example a flow mapping `{bugbot: 1800}`) prints the literal `__flow__`
# and nothing else. Values are never validated here; callers do that.
_workflow_config_review_wait_budgets_scan() {
  local config_file="$1"
  local mode="$2"
  local want="${3:-}"

  [ -f "$config_file" ] || return 0

  awk -v mode="$mode" -v want="$want" '
    function indent_of(s) {
      match(s, /^ */)
      return RLENGTH
    }
    function clean(v) {
      sub(/^[[:space:]]+/, "", v)
      if (v ~ /^#/) return ""
      sub(/[[:space:]]+#.*$/, "", v)
      sub(/[[:space:]]+$/, "", v)
      if (length(v) >= 2 && (v ~ /^".*"$/ || v ~ /^'"'"'.*'"'"'$/)) {
        v = substr(v, 2, length(v) - 2)
      }
      return v
    }

    { sub(/\r$/, "") }
    /^[[:space:]]*$/ { next }
    /^[[:space:]]*#/ { next }

    /^review:[[:space:]]*(#.*)?$/ {
      in_review = 1
      child_ind = -1
      next
    }
    /^[^ ]/ {
      in_review = 0
      in_wb = 0
      next
    }
    !in_review { next }

    {
      ind = indent_of($0)
      if (in_wb) {
        if (ind <= wb_ind) {
          in_wb = 0
          wb_done = 1
        } else {
          if (key_ind < 0) key_ind = ind
          if (ind == key_ind && $0 ~ /^ +[A-Za-z0-9_.-]+:([[:space:]]|$)/) {
            line = $0
            sub(/^ +/, "", line)
            key = line
            sub(/:.*$/, "", key)
            rest = line
            sub(/^[^:]*:/, "", rest)
            if (mode == "keys") {
              if (!(key in seen)) {
                seen[key] = 1
                print key
              }
            } else if (key == want) {
              print clean(rest)
              exit
            }
          }
          next
        }
      }
      if (child_ind < 0) child_ind = ind
      if (!wb_done && ind == child_ind && $0 ~ /^ +wait_budgets:([[:space:]]|$)/) {
        rest = $0
        sub(/^ +wait_budgets:/, "", rest)
        if (clean(rest) != "") {
          print "__flow__"
          exit
        }
        in_wb = 1
        wb_ind = ind
        key_ind = -1
      }
    }
  ' "$config_file"
}

# workflow_config_review_wait_budget <platform> [config_file]
#
# Reads review.wait_budgets.<platform> (#1789, plan D6) and prints the raw
# value (trimmed, quotes and trailing comment removed), `__flow__` when
# `wait_budgets:` is not a block mapping, or nothing when the file, section,
# block, or key is absent. Callers validate the value
# (pr-review-loop.sh reviewer_wait_budget_configured).
workflow_config_review_wait_budget() {
  local platform="${1:-}"
  local config_file="${2:-$(workflow_config_file)}"

  [ -n "$platform" ] || return 0
  _workflow_config_review_wait_budgets_scan "$config_file" value "$platform"
}

# workflow_config_review_wait_budget_keys [config_file]
#
# Prints every key under review.wait_budgets, one per line in file order (or
# `__flow__` when `wait_budgets:` is not a block mapping). Used for the
# unsupported-key warning (#1789, plan D6) and to tell a key that is present
# with an empty value from a missing key.
workflow_config_review_wait_budget_keys() {
  local config_file="${1:-$(workflow_config_file)}"

  _workflow_config_review_wait_budgets_scan "$config_file" keys
}

workflow_config_review_phase_after_clean_platforms() {
  local config_file="${1:-$(workflow_config_file)}"

  workflow_config_review_on_ready_github "$config_file"
}

workflow_repository_mode() {
  local repo_root
  if [ "$#" -gt 0 ]; then
    [ -n "$1" ] || return 2
    repo_root="$1"
  else
    repo_root="$(workflow_local_config_root 2>/dev/null)" || return 2
  fi

  python3 "$(workflow_config_resolver_script)" mode --repo-root "$repo_root"
}

workflow_repository_context() {
  local target_repo="${1:-}"
  local repo_root
  if [ "$#" -ge 2 ]; then
    [ -n "$2" ] || return 2
    repo_root="$2"
  else
    repo_root="$(workflow_local_config_root 2>/dev/null)" || return 2
  fi
  local args=(resolve --repo-root "$repo_root")

  if [ -n "$target_repo" ]; then
    args+=(--repo "$target_repo")
  fi

  python3 "$(workflow_config_resolver_script)" "${args[@]}"
}

workflow_validate_repository_context() {
  local target_repo="${1:-}"
  local repo_root
  if [ "$#" -ge 2 ]; then
    [ -n "$2" ] || return 2
    repo_root="$2"
  else
    repo_root="$(workflow_local_config_root 2>/dev/null)" || return 2
  fi
  local require_local="${3:-}"
  local args=(validate --repo-root "$repo_root")

  if [ -n "$target_repo" ]; then
    args+=(--repo "$target_repo")
  fi
  if [ "$require_local" = "--require-local" ] || [ "$require_local" = "require-local" ]; then
    args+=(--require-local)
  fi

  python3 "$(workflow_config_resolver_script)" "${args[@]}"
}

workflow_review_override_context() {
  local repo_root
  if [ "$#" -gt 0 ]; then
    [ -n "$1" ] || return 2
    repo_root="$1"
  else
    repo_root="$(workflow_local_config_root 2>/dev/null)" || return 2
  fi

  python3 "$(workflow_config_resolver_script)" review-overrides --repo-root "$repo_root"
}

workflow_config_provider() {
  local section="$1"
  local config_file="${2:-$(workflow_config_file)}"

  [ -f "$config_file" ] || return 0

  awk -v section="$section" '
    function trim(value) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
      gsub(/^["'"'"']|["'"'"']$/, "", value)
      return value
    }

    $0 ~ ("^" section ":[[:space:]]*$") {
      in_section = 1
      next
    }

    in_section && /^[^[:space:]#].*:[[:space:]]*$/ {
      exit
    }

    in_section && /^[[:space:]][[:space:]]provider:[[:space:]]*/ {
      line = $0
      sub(/^[[:space:]]*provider:[[:space:]]*/, "", line)
      sub(/[[:space:]]+#.*$/, "", line)
      print trim(line)
      exit
    }
  ' "$config_file"
}

workflow_config_field() {
  local section="$1"
  local field="$2"
  local config_file="${3:-$(workflow_config_file)}"

  [ -f "$config_file" ] || return 0

  awk -v section="$section" -v field="$field" '
    function trim(value) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
      gsub(/^["'"'"']|["'"'"']$/, "", value)
      return value
    }

    # A trailing comment on the section header is valid YAML
    # ("template: # framework settings"), and issue_tracker parsing below
    # already accepts one. Requiring a bare header here made
    # workflow_template_is_template report false for such a file, silently
    # downgrading a template repository to consumer handling and skipping the
    # template-only assertions that guard it (#1631).
    $0 ~ ("^" section ":[[:space:]]*(#.*)?$") {
      in_section = 1
      next
    }

    in_section && /^[^[:space:]#].*:[[:space:]]*/ {
      exit
    }

    in_section {
      # Match "  <field>: <value>" — two-space indent, exact field name, optional comment
      pattern = "^[[:space:]][[:space:]]" field ":[[:space:]]*"
      if ($0 ~ pattern) {
        line = $0
        sub(/^[[:space:]]*[^[:space:]]*:[[:space:]]*/, "", line)
        sub(/[[:space:]]+#.*$/, "", line)
        print trim(line)
        exit
      }
    }
  ' "$config_file"
}

# workflow_issue_tracker_project_number [config_file]
#
# Prints issue_tracker.project_number from [config_file], or from
# workflow_config_file() when it is omitted or empty.
workflow_issue_tracker_project_number() {
  workflow_config_field issue_tracker project_number "${1:-}"
}

# workflow_resolve_github_project_owner
#
# Resolves the GitHub project owner through a tiered fallback chain.
# Prints the resolved owner name, or an empty string when all tiers fail.
# Returns 0 in all cases (non-blocking).
#
# Resolution order:
#   1. GITHUB_PROJECT_OWNER env var (fastest; always preferred)
#   2. gh repo view API call
#   3. Parse owner from git remote get-url origin (SSH or HTTPS format)
#
# Rationale for Tier 3: when workflow-lib.sh is sourced directly in a
# subagent shell (not invoked via a wrapper script), GITHUB_TOKEN may be
# absent and gh repo view fails silently. The git remote URL is available
# in any cloned repository regardless of gh authentication state.
#
# Emits a warning to stderr only when all three tiers fail, so callers can
# surface the failure visibly rather than silently skipping tracker updates.
workflow_resolve_github_project_owner() {
  # Tier 1: explicit env var
  if [ -n "${GITHUB_PROJECT_OWNER:-}" ]; then
    printf '%s' "$GITHUB_PROJECT_OWNER"
    return 0
  fi

  # Tier 2: gh repo view API
  local owner
  owner="$(gh repo view --json owner --jq '.owner.login' 2>/dev/null || true)"
  if [ -n "$owner" ]; then
    printf '%s' "$owner"
    return 0
  fi

  # Tier 3: parse owner from git remote URL
  # Supports common GitHub remote URL formats:
  #   HTTPS:             https://github.com/owner/repo.git
  #   Credentialed HTTPS: https://user@github.com/owner/repo.git
  #   SCP-style SSH:     git@github.com:owner/repo.git
  #   SSH URL:           ssh://git@github.com/owner/repo.git
  local remote_url
  remote_url="$(git remote get-url origin 2>/dev/null || true)"
  if [ -n "$remote_url" ]; then
    case "$remote_url" in
      https://*github.com/*)
        # Strip protocol and optional user@ prefix, then extract owner segment
        owner="${remote_url#https://}"
        owner="${owner#*@}"          # remove optional user@ for credentialed HTTPS
        owner="${owner#github.com/}" # remove host
        owner="${owner%%/*}"
        ;;
      git@github.com:*)
        owner="${remote_url#git@github.com:}"
        owner="${owner%%/*}"
        ;;
      ssh://git@github.com/*)
        owner="${remote_url#ssh://git@github.com/}"
        owner="${owner%%/*}"
        ;;
    esac
    if [ -n "$owner" ]; then
      printf '%s' "$owner"
      return 0
    fi
  fi

  # All tiers failed — emit a visible warning so the caller knows why the
  # tracker update was skipped, rather than silently swallowing the failure.
  echo "Warning: could not resolve GITHUB_PROJECT_OWNER from env var, 'gh repo view', or git remote URL. Set GITHUB_PROJECT_OWNER to enable tracker status updates." >&2
  printf ''
  return 0
}

workflow_resolve_github_repo_owner() {
  local owner
  if ! owner="$(gh repo view --json owner --jq '.owner.login' 2>/dev/null)"; then
    owner=""
  fi
  if [ -n "$owner" ]; then
    printf '%s' "$owner"
    return 0
  fi

  local remote_url
  if ! remote_url="$(git remote get-url origin 2>/dev/null)"; then
    remote_url=""
  fi
  if [ -n "$remote_url" ]; then
    local remote_path
    remote_path=""
    case "$remote_url" in
      https://github.com/*)
        remote_path="${remote_url#https://github.com/}"
        ;;
      https://*@github.com/*)
        remote_path="${remote_url#https://*@github.com/}"
        ;;
      git@github.com:*)
        remote_path="${remote_url#git@github.com:}"
        ;;
      ssh://git@github.com/*)
        remote_path="${remote_url#ssh://git@github.com/}"
        ;;
    esac
    owner="${remote_path%%/*}"
    if workflow_is_valid_github_owner "$owner" && workflow_remote_path_has_single_repo "$remote_path"; then
      printf '%s' "$owner"
      return 0
    fi
  fi

  echo "Warning: could not resolve GitHub repository owner from 'gh repo view' or git remote URL." >&2
  printf ''
  return 0
}

workflow_resolve_github_repo_name() {
  local repo_name
  if ! repo_name="$(gh repo view --json name --jq '.name' 2>/dev/null)"; then
    repo_name=""
  fi
  if [ -n "$repo_name" ]; then
    printf '%s' "$repo_name"
    return 0
  fi

  local remote_url
  if ! remote_url="$(git remote get-url origin 2>/dev/null)"; then
    remote_url=""
  fi
  if [ -n "$remote_url" ]; then
    local remote_path path_remainder
    remote_path=""
    case "$remote_url" in
      https://github.com/*)
        remote_path="${remote_url#https://github.com/}"
        ;;
      https://*@github.com/*)
        remote_path="${remote_url#https://*@github.com/}"
        ;;
      git@github.com:*)
        remote_path="${remote_url#git@github.com:}"
        ;;
      ssh://git@github.com/*)
        remote_path="${remote_url#ssh://git@github.com/}"
        ;;
    esac
    path_remainder="${remote_path#*/}"
    repo_name="${path_remainder%.git}"
    if workflow_remote_path_has_single_repo "$remote_path" && workflow_is_valid_github_repo_name "$repo_name"; then
      printf '%s' "$repo_name"
      return 0
    fi
  fi

  echo "Warning: could not resolve GitHub repository name from 'gh repo view' or git remote URL." >&2
  printf ''
  return 0
}

workflow_remote_path_has_single_repo() {
  local remote_path="$1"
  local path_remainder

  case "$remote_path" in
    ''|*'?'*|*'#'*)
      return 1
      ;;
  esac
  case "$remote_path" in
    */*)
      ;;
    *)
      return 1
      ;;
  esac

  path_remainder="${remote_path#*/}"
  case "$path_remainder" in
    ''|*/*)
      return 1
      ;;
  esac

  return 0
}

workflow_is_valid_github_owner() {
  local owner="$1"
  case "$owner" in
    ''|-*|*-|*[!A-Za-z0-9-]*)
      return 1
      ;;
  esac
  return 0
}

workflow_is_valid_github_repo_name() {
  local repo_name="$1"
  case "$repo_name" in
    ''|'.'|'..'|*[!A-Za-z0-9._-]*)
      return 1
      ;;
  esac
  return 0
}

workflow_is_valid_github_repo_slug() {
  local repo_slug="$1"
  local owner="${repo_slug%%/*}"
  local repo_name="${repo_slug#*/}"

  [ "$owner/$repo_name" = "$repo_slug" ] || return 1
  workflow_is_valid_github_owner "$owner" || return 1
  workflow_is_valid_github_repo_name "$repo_name" || return 1
  return 0
}

# workflow_issue_tracker_custom_field <key> [config_file]
#
# Reads issue_tracker.custom_fields.<key> from .ai-dev-workflow.yaml.
# Prints the value, or empty string when:
#   - The config file is absent
#   - The custom_fields subsection is absent
#   - The key is absent within custom_fields
# Returns 0 in all cases (non-blocking).
workflow_issue_tracker_custom_field() {
  local key="$1"
  local config_file="${2:-$(workflow_config_file)}"

  [ -f "$config_file" ] || return 0

  awk -v key="$key" '
    function trim(value) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
      gsub(/^["'"'"']|["'"'"']$/, "", value)
      return value
    }

    /^issue_tracker:[[:space:]]*(#.*)?$/ {
      in_section = 1
      in_custom = 0
      next
    }

    in_section && /^[^[:space:]#]/ {
      in_section = 0
      in_custom = 0
    }

    in_section && /^[[:space:]][[:space:]]custom_fields:[[:space:]]*(#.*)?$/ {
      in_custom = 1
      next
    }

    in_section && in_custom && /^[[:space:]][[:space:]][A-Za-z0-9_-]/ {
      if ($0 !~ /^[[:space:]][[:space:]][[:space:]][[:space:]]/) {
        in_custom = 0
      }
    }

    in_section && in_custom && /^[[:space:]][[:space:]][[:space:]][[:space:]]/ {
      pattern = "^[[:space:]][[:space:]][[:space:]][[:space:]]" key ":[[:space:]]*"
      if ($0 ~ pattern) {
        line = $0
        sub(/^[[:space:]]*[^[:space:]]*:[[:space:]]*/, "", line)
        sub(/[[:space:]]+#.*$/, "", line)
        print trim(line)
        exit
      }
    }
  ' "$config_file"
}

# workflow_issue_tracker_provider_raw [config_file]
#
# Prints issue_tracker.provider from [config_file], or from
# workflow_config_file() when it is omitted or empty.
workflow_issue_tracker_provider_raw() {
  workflow_config_provider issue_tracker "${1:-}"
}

workflow_normalize_issue_tracker_provider() {
  local raw="$1"
  printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | tr '-' '_'
}

# emit_linear_deferred_action <action_type> <issue_id> [key=value]
#
# Prints a structured TRACKER_ACTION_REQUIRED= line to stdout so the orchestrator
# can collect and apply the deferred Linear action via MCP.
#
# Used for set_status and read_status actions only. The create_item action is
# emitted directly by add-backlog-item.sh with "title=<title>" instead of
# "issue=<id>", because for new items there is no issue ID yet.
#
# The third argument must be a single "key=value" pair. When the value portion
# contains spaces, it is single-quoted in the output so that parsers can
# unambiguously extract the value (e.g. `target_status='Plan in Review'`).
# Linear status names do not contain single quotes, so this quoting is safe for
# all controlled-vocabulary values produced by the workflow.
#
# Examples:
#   emit_linear_deferred_action set_status ENG-123 "target_status=Plan in Review"
#   emit_linear_deferred_action read_status ENG-123
#
# Output format: TRACKER_ACTION_REQUIRED=<action_type> issue=<issue_id>[ key='value']
emit_linear_deferred_action() {
  local action_type="$1"
  local issue_id="$2"
  local extra="${3:-}"
  if [ -z "$extra" ]; then
    printf 'TRACKER_ACTION_REQUIRED=%s issue=%s\n' "$action_type" "$issue_id"
    return 0
  fi
  # Split at the first '=' to separate the key from the value.
  local _ela_key _ela_val
  _ela_key="${extra%%=*}"
  _ela_val="${extra#*=}"
  # Single-quote values that contain spaces so downstream parsers can
  # unambiguously extract the value without splitting on internal whitespace.
  case "$_ela_val" in
    *' '*)
      printf "TRACKER_ACTION_REQUIRED=%s issue=%s %s='%s'\n" \
        "$action_type" "$issue_id" "$_ela_key" "$_ela_val"
      ;;
    *)
      printf 'TRACKER_ACTION_REQUIRED=%s issue=%s %s=%s\n' \
        "$action_type" "$issue_id" "$_ela_key" "$_ela_val"
      ;;
  esac
}

# workflow_emit_deferred_tracker_action — public alias for emit_linear_deferred_action
workflow_emit_deferred_tracker_action() {
  emit_linear_deferred_action "$@"
}

# Prints a coarse destination bucket for backlog creation: github | linear | other | none
# none: missing provider, none, or empty string
workflow_backlog_destination_kind() {
  local raw normalized
  raw="$(workflow_issue_tracker_provider_raw)"
  normalized="$(workflow_normalize_issue_tracker_provider "$raw")"
  if [ -z "$normalized" ] && [ -z "$raw" ]; then
    printf 'none\n'
    return 0
  fi
  case "$normalized" in
    ''|'none')
      printf 'none\n'
      ;;
    linear)
      printf 'linear\n'
      ;;
    github_issues|github-issues|github_projects|github-projects)
      printf 'github\n'
      ;;
    *)
      printf 'other\n'
      ;;
  esac
}

workflow_status_order() {
  case "$1" in
    Backlog) printf '0\n' ;;
    "Writing Spec") printf '1\n' ;;
    "Spec in Review") printf '2\n' ;;
    "Spec Ready") printf '3\n' ;;
    "Writing Plan") printf '4\n' ;;
    "Plan in Review") printf '5\n' ;;
    "Plan Ready") printf '6\n' ;;
    "In Development") printf '7\n' ;;
    "Development in Review") printf '8\n' ;;
    Merged) printf '9\n' ;;
    Released) printf '10\n' ;;
    *) printf -- '-1\n' ;;
  esac
}

# is_terminal_tracker_status <status>
#
# Returns 0 (true) if the status is a terminal state that means no further
# workflow work is needed: Released, Merged, or Cancelled.
# Returns 1 (false) for any other status (including empty/unknown).
is_terminal_tracker_status() {
  local status="$1"
  case "$status" in
    Released|Merged|Cancelled) return 0 ;;
    *) return 1 ;;
  esac
}

# --- Canonical tracker status vocabulary and signal mapping (issue #1564) ---
#
# These three functions are the single machine-readable definition behind
# docs/workflow/development-workflow/tracker-status-mapping.md. Protocols and
# runners resolve a target Status through them (or through the
# tracker-status-for.sh CLI wrapper) instead of re-deriving it from prose, so
# two runners given the same instruction set the same Status.

# workflow_canonical_tracker_statuses
#
# Prints the canonical Status vocabulary, one value per line: the workflow
# progression in order (matching workflow_status_order), then the out-of-band
# Cancelled status.
workflow_canonical_tracker_statuses() {
  printf '%s\n' \
    "Backlog" \
    "Writing Spec" \
    "Spec in Review" \
    "Spec Ready" \
    "Writing Plan" \
    "Plan in Review" \
    "Plan Ready" \
    "In Development" \
    "Development in Review" \
    "Merged" \
    "Released" \
    "Cancelled"
}

# workflow_tracker_stage_for_branch <branch>
#
# Prints the workflow stage (spec | plan | implementation) that owns a workflow
# branch. feat/* is the feature/* alias (#1401) and owns the implementation
# stage like feature/* (#2183). Returns 1 with no output for any other branch
# (release/*, backport/*, develop-<slug>, ...), which never drives an item's
# Status here: a backport carries work whose item Status was already driven by
# its original implementation branch, so it stays out even though
# workflow_branch_is_implementation() counts it as reviewer-gated.
workflow_tracker_stage_for_branch() {
  case "$1" in
    spec/?*) printf 'spec\n' ;;
    implementation-plan/?*) printf 'plan\n' ;;
    feature/?*|feat/?*|fix/?*|refactor/?*|hotfix/?*) printf 'implementation\n' ;;
    *) return 1 ;;
  esac
}

# workflow_tracker_status_for_event <event> <stage>
#
# Prints the canonical target Status for a workflow event on a stage.
#   event: dispatch | ready-for-human-review | merged | released, or one of the
#          readiness labels that deliberately leave Status unchanged
#          (needs-fixes, ready-for-regression, needs-setup,
#          human-checkpoint-required) — those print nothing and return 0.
#   stage: spec | plan | implementation
# Returns 2 with an "Error:" line on stderr that names the valid values when
# the event or stage is unknown, or the event does not apply to the stage.
workflow_tracker_status_for_event() {
  local event="${1:-}"
  local stage="${2:-}"

  case "$stage" in
    spec|plan|implementation) ;;
    *)
      echo "Error: unknown workflow stage '${stage}'. Valid stages: spec, plan, implementation." >&2
      return 2
      ;;
  esac

  case "$event" in
    dispatch)
      case "$stage" in
        spec) printf 'Writing Spec\n' ;;
        plan) printf 'Writing Plan\n' ;;
        implementation) printf 'In Development\n' ;;
      esac
      ;;
    ready-for-human-review)
      case "$stage" in
        spec) printf 'Spec in Review\n' ;;
        plan) printf 'Plan in Review\n' ;;
        implementation) printf 'Development in Review\n' ;;
      esac
      ;;
    merged)
      case "$stage" in
        spec) printf 'Spec Ready\n' ;;
        plan) printf 'Plan Ready\n' ;;
        implementation) printf 'Merged\n' ;;
      esac
      ;;
    released)
      if [ "$stage" != "implementation" ]; then
        echo "Error: event 'released' applies only to the implementation stage, not '${stage}'." >&2
        return 2
      fi
      printf 'Released\n'
      ;;
    needs-fixes|ready-for-regression|needs-setup|human-checkpoint-required)
      return 0
      ;;
    *)
      echo "Error: unknown tracker event '${event}'. Valid events: dispatch, ready-for-human-review, merged, released (Status-changing); needs-fixes, ready-for-regression, needs-setup, human-checkpoint-required (no Status change)." >&2
      return 2
      ;;
  esac
}

# workflow_tracker_status_strict_enabled
#
# True when WORKFLOW_TRACKER_STATUS_STRICT is set to 1/true/yes. Orchestrated
# runs enable it (tracker-status-for.sh --apply does) so that a requested
# Status the board does not offer is a non-zero failure instead of silent
# drift. Unset keeps update_tracker_status_best_effort fully best-effort.
workflow_tracker_status_strict_enabled() {
  case "${WORKFLOW_TRACKER_STATUS_STRICT:-}" in
    1|true|TRUE|True|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

# Script-level cache for GitHub Projects Status field metadata.
__workflow_github_project_id_cache_owner=""
__workflow_github_project_id_cache_number=""
__workflow_github_project_id_cache_id=""
__workflow_project_status_field_cache_project_id=""
__workflow_project_status_field_cache_json=""
__workflow_project_type_field_cache_project_id=""
__workflow_project_type_field_cache_preferred=""
__workflow_project_type_field_cache_json=""
# Cache for named single-select fields (Priority, Size, etc.) — indexed by
# "<project_id>:<field_name>" stored in parallel arrays.
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
__workflow_last_gh_stdout=""
__workflow_last_gh_stderr=""

workflow_run_gh_capture_stderr() {
  local stderr_file
  __workflow_last_gh_stdout=""
  __workflow_last_gh_stderr=""

  if ! stderr_file="$(mktemp "${TMPDIR:-/tmp}/workflow-gh-stderr.XXXXXX")"; then
    if __workflow_last_gh_stdout="$(gh "$@")"; then
      return 0
    fi
    return 1
  fi

  if __workflow_last_gh_stdout="$(gh "$@" 2>"$stderr_file")"; then
    rm -f "$stderr_file"
    return 0
  fi

  if [ -f "$stderr_file" ]; then
    if ! __workflow_last_gh_stderr="$(cat "$stderr_file")"; then
      __workflow_last_gh_stderr="could not read captured gh stderr file '${stderr_file}'"
    fi
  else
    __workflow_last_gh_stderr="captured gh stderr file '${stderr_file}' is missing"
  fi
  rm -f "$stderr_file"
  return 1
}

workflow_print_captured_gh_stderr() {
  if [ -n "$__workflow_last_gh_stderr" ]; then
    printf '%s\n' "$__workflow_last_gh_stderr" | workflow_redact_text | sed 's/^/  gh: /' >&2
  fi
}

workflow_github_project_id() {
  local project_owner="$1"
  local project_number="$2"
  local response project_id user_lookup_stderr org_lookup_stderr

  if [ -z "$project_owner" ] || [ -z "$project_number" ]; then
    printf ''
    return 0
  fi

  if [ "$__workflow_github_project_id_cache_owner" != "$project_owner" ] || \
     [ "$__workflow_github_project_id_cache_number" != "$project_number" ] || \
     [ -z "$__workflow_github_project_id_cache_id" ]; then
    # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
    if workflow_run_gh_capture_stderr api graphql \
      -f owner="$project_owner" \
      -F projectNumber="$project_number" \
      -f query='
        query($owner: String!, $projectNumber: Int!) {
          user(login: $owner) { projectV2(number: $projectNumber) { id } }
        }
      '; then
      response="$__workflow_last_gh_stdout"
    else
      user_lookup_stderr="$__workflow_last_gh_stderr"
      response=""
    fi

    project_id="$(printf '%s' "$response" | python3 -c "
import json, sys
try:
    data = json.loads(sys.stdin.read(), strict=False)
except Exception:
    sys.exit(0)
project = ((data.get('data') or {}).get('user') or {}).get('projectV2') or {}
print(project.get('id') or '', end='')
" 2>/dev/null || true)"

    if [ -z "$project_id" ]; then
      # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
      if workflow_run_gh_capture_stderr api graphql \
        -f owner="$project_owner" \
        -F projectNumber="$project_number" \
        -f query='
          query($owner: String!, $projectNumber: Int!) {
            organization(login: $owner) { projectV2(number: $projectNumber) { id } }
          }
        '; then
        response="$__workflow_last_gh_stdout"
      else
        org_lookup_stderr="$__workflow_last_gh_stderr"
        response=""
      fi

      project_id="$(printf '%s' "$response" | python3 -c "
import json, sys
try:
    data = json.loads(sys.stdin.read(), strict=False)
except Exception:
    sys.exit(0)
project = ((data.get('data') or {}).get('organization') or {}).get('projectV2') or {}
print(project.get('id') or '', end='')
" 2>/dev/null || true)"
    fi

    if [ -z "$project_id" ] && { [ -n "${user_lookup_stderr:-}" ] || [ -n "${org_lookup_stderr:-}" ]; }; then
      echo "Warning: GraphQL project ID lookup failed for project owner '${project_owner}' and project #${project_number}." >&2
      if [ -n "${user_lookup_stderr:-}" ]; then
        printf '%s\n' "$user_lookup_stderr" | sed 's/^/  gh user: /' >&2
      fi
      if [ -n "${org_lookup_stderr:-}" ]; then
        printf '%s\n' "$org_lookup_stderr" | sed 's/^/  gh org: /' >&2
      fi
    fi

    __workflow_github_project_id_cache_owner="$project_owner"
    __workflow_github_project_id_cache_number="$project_number"
    __workflow_github_project_id_cache_id="$project_id"
  fi

  printf '%s' "$__workflow_github_project_id_cache_id"
}

# workflow_github_project_item_for_issue <issue_number> <project_number> [config_file]
#
# Prints compact JSON with project item details for one issue in one project:
#   {"item_id":"...","project_id":"...","status":"...","type":"...","priority":"...","size":"..."}
#
# priority/size are read from the board's "Priority"/"Size" single-select
# fields by exact display name (no custom-name override — see
# workflow_github_project_named_field_json for the write path, which
# resolves the same literal names). Used by add-backlog-item.sh's
# post-creation field verification (issue #1778) as well as status/type reads.
#
# The primary lookup is repository.issue(...).projectItems, not
# `gh project item-list`, so single-item status reads/updates do not paginate
# the entire board and drain the GraphQL budget (issue #824).
#
# That connection can be empty although the card exists: an organization
# project whose cards were added with `gh project item-add` for issues in a
# personal repository (which cannot be linked to the org project) is not
# reported through issue.projectItems. When the GraphQL read succeeds but finds
# no item for the configured project, this falls back once to the board's
# filtered candidate result, shared per target through a short-lived file
# cache (see workflow_github_project_item_from_item_list, issue #1801). Set
# WORKFLOW_GH_ITEM_LIST_FALLBACK=0 to disable the fallback.
#
# The Type field name comes from [config_file] only, or from
# workflow_effective_config_file() when it is omitted or empty (#1806).
workflow_github_project_item_for_issue() {
  local issue_number="$1"
  local project_number="$2"
  local config_file="${3:-}"
  local project_owner project_id repo_owner repo_name response
  local cursor page_state item_json has_next end_cursor page_count line missing_fields type_field_name
  local seen_cursors="|"
  local graphql_exhausted="false"
  local -a graphql_args

  case "$issue_number" in
    ''|*[!0-9]*)
      echo "Warning: issue number '${issue_number}' is not numeric; tracker status not read." >&2
      printf ''
      return 0
      ;;
  esac
  case "$project_number" in
    ''|*[!0-9]*)
      echo "Warning: project number '${project_number}' is not numeric; tracker status not read." >&2
      printf ''
      return 0
      ;;
  esac

  project_owner="$(workflow_resolve_github_project_owner)"
  project_id="$(workflow_github_project_id "$project_owner" "$project_number")"
  repo_owner="$(workflow_resolve_github_repo_owner)"
  repo_name="$(workflow_resolve_github_repo_name)"
  if [ -z "$project_id" ] || [ -z "$repo_owner" ] || [ -z "$repo_name" ]; then
    printf ''
    return 0
  fi
  type_field_name="$(workflow_issue_tracker_custom_field type_field "${config_file:-$(workflow_effective_config_file || true)}")"

  cursor=""
  page_count=0
  while :; do
    graphql_args=(
      api graphql
      -f owner="$repo_owner"
      -f repo="$repo_name"
      -F issueNumber="$issue_number"
      -f typeFieldName="$type_field_name"
    )
    if [ -n "$cursor" ]; then
      graphql_args+=(-f after="$cursor")
    fi
    # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
    graphql_args+=(
      -f query='
        query($owner: String!, $repo: String!, $issueNumber: Int!, $typeFieldName: String!, $after: String) {
          repository(owner: $owner, name: $repo) {
            issue(number: $issueNumber) {
              projectItems(first: 100, after: $after, includeArchived: true) {
                nodes {
                  id
                  project { id number }
                  content {
                    ... on Issue { issueType { name } }
                  }
                  status: fieldValueByName(name: "Status") {
                    ... on ProjectV2ItemFieldSingleSelectValue { name }
                  }
                  configuredType: fieldValueByName(name: $typeFieldName) {
                    ... on ProjectV2ItemFieldSingleSelectValue { name }
                  }
                  customType: fieldValueByName(name: "Custom Type") {
                    ... on ProjectV2ItemFieldSingleSelectValue { name }
                  }
                  compactCustomType: fieldValueByName(name: "CustomType") {
                    ... on ProjectV2ItemFieldSingleSelectValue { name }
                  }
                  type: fieldValueByName(name: "Type") {
                    ... on ProjectV2ItemFieldSingleSelectValue { name }
                  }
                  priority: fieldValueByName(name: "Priority") {
                    ... on ProjectV2ItemFieldSingleSelectValue { name }
                  }
                  size: fieldValueByName(name: "Size") {
                    ... on ProjectV2ItemFieldSingleSelectValue { name }
                  }
                }
                pageInfo { hasNextPage endCursor }
              }
            }
          }
        }
      '
    )

    if ! workflow_run_gh_capture_stderr "${graphql_args[@]}"; then
      echo "Warning: GraphQL project item lookup failed for issue #${issue_number}; tracker status not read." >&2
      workflow_print_captured_gh_stderr
      printf ''
      return 0
    fi
    response="$__workflow_last_gh_stdout"

    if ! page_state="$(printf '%s' "$response" | python3 -c "
import json, sys
project_id = sys.argv[1]
preferred = sys.argv[2]
try:
    data = json.loads(sys.stdin.read(), strict=False)
except Exception:
    sys.exit(2)
if data.get('errors'):
    sys.exit(2)
issue = (((data.get('data') or {}).get('repository') or {}).get('issue') or {})
project_items = issue.get('projectItems') or {}
if not isinstance(project_items, dict) or not isinstance(project_items.get('nodes'), list):
    sys.exit(2)
if not isinstance(project_items.get('pageInfo'), dict) or type(project_items['pageInfo'].get('hasNextPage')) is not bool:
    sys.exit(2)
if any(not isinstance(item, dict) for item in project_items['nodes']):
    sys.exit(2)
if project_items['pageInfo']['hasNextPage'] and not project_items['pageInfo'].get('endCursor'):
    sys.exit(2)
project_matches = [item for item in project_items['nodes'] if isinstance(item.get('project'), dict) and item['project'].get('id') == project_id]
if len(project_matches) > 1 and any(item != project_matches[0] for item in project_matches[1:]):
    sys.exit(2)
match = ''
missing_fields = ''
for item in project_items.get('nodes') or []:
    project = item.get('project') or {}
    if not isinstance(project, dict):
        sys.exit(2)
    if project.get('id') == project_id:
        status_value = item.get('status') or item.get('fieldValueByName') or {}
        content = item.get('content') or {}
        native_type = content.get('issueType') if isinstance(content, dict) else None
        type_candidates = []
        if preferred:
            type_candidates.append(item.get('configuredType') or {})
        type_candidates.extend([
            native_type or {},
            item.get('customType') or {},
            item.get('compactCustomType') or {},
            item.get('type') or {},
        ])
        type_value = {}
        for candidate in type_candidates:
            if candidate.get('name'):
                type_value = candidate
                break
        missing = []
        if not status_value.get('name'):
            missing.append('Status')
        if not type_value.get('name'):
            missing.append('Type')
        missing_fields = ','.join(missing)
        priority_value = item.get('priority') or {}
        size_value = item.get('size') or {}
        match = json.dumps({
            'item_id': item.get('id') or '',
            'project_id': project.get('id') or '',
            'status': status_value.get('name') or '',
            'type': type_value.get('name') or '',
            'priority': priority_value.get('name') or '',
            'size': size_value.get('name') or '',
        }, separators=(',', ':'))
        break
page_info = project_items.get('pageInfo') or {}
has_next = 'true' if page_info.get('hasNextPage') else 'false'
end_cursor = page_info.get('endCursor') or ''
print('ITEM=' + match)
print('MISSING_FIELDS=' + missing_fields)
print('HAS_NEXT=' + has_next)
print('END_CURSOR=' + end_cursor)
" "$project_id" "$type_field_name" 2>/dev/null)"; then
      echo "Warning: could not parse GraphQL project item response for issue #${issue_number}; tracker status not read." >&2
      printf ''
      return 0
    fi

    item_json=""
    has_next="false"
    end_cursor=""
    missing_fields=""
    while IFS= read -r line; do
      case "$line" in
        ITEM=*) item_json="${line#ITEM=}" ;;
        MISSING_FIELDS=*) missing_fields="${line#MISSING_FIELDS=}" ;;
        HAS_NEXT=*) has_next="${line#HAS_NEXT=}" ;;
        END_CURSOR=*) end_cursor="${line#END_CURSOR=}" ;;
      esac
    done <<EOF
$page_state
EOF
    if [ -n "$item_json" ]; then
      case ",$missing_fields," in
        *",Status,"*)
          echo "Warning: project item for issue #${issue_number} has no Status value. The workflow expects a single-select field named exactly 'Status'." >&2
          ;;
      esac
      case ",$missing_fields," in
        *",Type,"*)
          # issue #1778: honour custom_fields.type_field instead of always
          # naming the literal 'Type' field — a board configured with
          # custom_fields.type_field: 'Work type' (or any other name) never
          # has a field literally named 'Type', so hardcoding it here made
          # this warning fire on every correctly configured board.
          if [ -n "$type_field_name" ]; then
            echo "Warning: project item for issue #${issue_number} has no Type value. The workflow expects a single-select field named exactly '${type_field_name}' (issue_tracker.custom_fields.type_field), falling back to 'Custom Type', 'CustomType', or 'Type'." >&2
          else
            echo "Warning: project item for issue #${issue_number} has no Type value. The workflow expects a single-select field named exactly 'Custom Type', 'CustomType', or 'Type'." >&2
          fi
          ;;
      esac
      printf '%s' "$item_json"
      return 0
    fi
    if [ "$has_next" != "true" ] || [ -z "$end_cursor" ]; then
      graphql_exhausted="true"
      break
    fi
    page_count=$((page_count + 1))
    if [ "$page_count" -ge 20 ]; then
      echo "Warning: project item lookup exceeded pagination limit for issue #${issue_number}; tracker status not read." >&2
      break
    fi
    case "$seen_cursors" in
      *"|${end_cursor}|"*)
        echo "Warning: repeated project membership cursor for issue #${issue_number}; tracker status not read." >&2
        break
        ;;
    esac
    seen_cursors="${seen_cursors}${end_cursor}|"
    cursor="$end_cursor"
  done

  # issue #1801: the GraphQL read completed without an item for the configured
  # project. That is not proof the card is absent (org project + unlinked
  # personal repository), so consult the board itself before reporting "not
  # on board".
  if [ "$graphql_exhausted" = "true" ] && [ "${WORKFLOW_GH_ITEM_LIST_FALLBACK:-1}" != "0" ]; then
    workflow_github_project_item_from_item_list \
      "$issue_number" "$project_number" "$project_owner" "$project_id" \
      "${repo_owner}/${repo_name}" "$type_field_name"
    return 0
  fi

  printf ''
}

# workflow_github_project_item_list_cache_file <project_owner> <project_number>
#
# Prints the per-process cache file path for one board's
# `gh project item-list` result, creating the private cache directory when
# needed. Prints nothing (caching disabled, never an error) when the
# directory cannot be created or is not a real directory owned by this user.
#
# The file name carries $$, which bash keeps equal to the top-level script's
# PID inside command substitutions, so `status="$(get_tracker_status_for_issue
# N)"` callers — whose in-memory globals are discarded with the subshell —
# still share one board scan per process. Directory override:
# WORKFLOW_GH_ITEM_LIST_CACHE_DIR (default ${TMPDIR:-/tmp}/workflow-gh-item-list-<uid>).
workflow_github_project_item_list_cache_file() {
  local project_owner="$1"
  local project_number="$2"
  local cache_dir safe_owner

  cache_dir="$(_workflow_github_project_item_list_cache_dir)"
  if [ -z "$cache_dir" ]; then
    return 0
  fi
  safe_owner="$(printf '%s' "$project_owner" | tr -c 'A-Za-z0-9-' '_')"
  printf '%s/%s-%s-%s.json' "$cache_dir" "$$" "$safe_owner" "$project_number"
}

# _workflow_github_project_item_list_cache_dir
#
# Prints the private item-list cache directory, creating it when needed, or
# nothing when it cannot be created or is not a real directory owned by this
# user (caching is then disabled).
_workflow_github_project_item_list_cache_dir() {
  local cache_dir
  cache_dir="${WORKFLOW_GH_ITEM_LIST_CACHE_DIR:-${TMPDIR:-/tmp}/workflow-gh-item-list-$(id -u 2>/dev/null || echo user)}"
  cache_dir="${cache_dir%/}"
  if [ ! -d "$cache_dir" ]; then
    (umask 077 && mkdir -p "$cache_dir") 2>/dev/null || return 0
  fi
  if [ -L "$cache_dir" ] || [ ! -d "$cache_dir" ] || [ ! -O "$cache_dir" ]; then
    return 0
  fi
  printf '%s' "$cache_dir"
}

# workflow_github_project_item_list_cache_invalidate
#
# Drops every target/project candidate result cached by this process. Called after a successful
# `gh project item-add` (so the next lookup sees the new card) and after every
# successful project field mutation (Status, Type, Priority, Size), so a
# fallback read never reports a value this process has just overwritten.
workflow_github_project_item_list_cache_invalidate() {
  local cache_dir
  cache_dir="$(_workflow_github_project_item_list_cache_dir)"
  if [ -n "$cache_dir" ]; then
    rm -f "$cache_dir/$$-"*.json 2>/dev/null || true
  fi
  return 0
}

# workflow_github_project_item_from_item_list <issue_number> <project_number> <project_owner> <project_id> <owner/repo> <type_field_name>
#
# Fallback for workflow_github_project_item_for_issue (issue #1801). Reads the
# project with one filtered GraphQL page per target/project/selector, cached
# within WORKFLOW_GH_ITEM_LIST_CACHE_TTL_MINUTES (default 5), and prints the
# same compact JSON shape for the card whose content is <owner/repo>#<issue>.
# The join is by (repository, number), never by number alone, using
# WORKFLOW_PROJECT_ITEM_REPO_JQ_DEFS (#1804): an org board can hold another
# repository's issue with the same number. Proven absence returns compact JSON
# with membership=absent; unreadable/capped reads print nothing.
#
# Cache files older than an hour are swept on every write, so files left by
# exited processes do not accumulate; no EXIT trap is needed.
workflow_github_project_item_from_item_list() {
  local issue_number="$1"
  local project_number="$2"
  local project_owner="$3"
  local project_id="$4"
  local repo_slug="$5"
  local type_field_name="$6"
  local cache_dir ttl
  cache_dir="$(_workflow_github_project_item_list_cache_dir)"
  ttl="${WORKFLOW_GH_ITEM_LIST_CACHE_TTL_MINUTES:-5}"
  case "$ttl" in ''|*[!0-9]*) ttl=5 ;; esac
  # A failed bounded lookup is unknown; preserve existing empty-read warnings.
  if ! python3 "$(workflow_script_dir)/workflow-project-reader.py" --fallback \
    --number "$issue_number" --project-id "$project_id" --repo "$repo_slug" \
    --type-field "$type_field_name" --cache-dir "$cache_dir" --cache-pid "$$" --ttl "$ttl"; then
    printf ''
  fi
  return 0
}

workflow_github_project_status_field_json() {
  local project_id="$1"
  local response cursor page_state field_json has_next end_cursor page_count line
  local -a graphql_args

  if [ -z "$project_id" ]; then
    printf ''
    return 0
  fi

  if [ "$__workflow_project_status_field_cache_project_id" != "$project_id" ] || \
     [ -z "$__workflow_project_status_field_cache_json" ]; then
    __workflow_project_status_field_cache_json=""
    cursor=""
    page_count=0
    while :; do
      graphql_args=(
        api graphql
        -f projectId="$project_id"
      )
      if [ -n "$cursor" ]; then
        graphql_args+=(-f after="$cursor")
      fi
      # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
      graphql_args+=(
        -f query='
          query($projectId: ID!, $after: String) {
            node(id: $projectId) {
              ... on ProjectV2 {
                fields(first: 100, after: $after) {
                  nodes {
                    ... on ProjectV2SingleSelectField {
                      id
                      name
                      options { id name }
                    }
                  }
                  pageInfo { hasNextPage endCursor }
                }
              }
            }
          }
        '
      )

      if ! workflow_run_gh_capture_stderr "${graphql_args[@]}"; then
        echo "Warning: GraphQL project Status field lookup failed for project '${project_id}'." >&2
        workflow_print_captured_gh_stderr
        printf ''
        return 0
      fi
      response="$__workflow_last_gh_stdout"

      if ! page_state="$(printf '%s' "$response" | python3 -c "
import json, sys
try:
    data = json.loads(sys.stdin.read(), strict=False)
except Exception:
    sys.exit(2)
field_connection = (((data.get('data') or {}).get('node') or {}).get('fields') or {})
fields = field_connection.get('nodes') or []
field_json = ''
for field in fields:
    if field.get('name') == 'Status':
        field_json = json.dumps({
            'field_id': field.get('id') or '',
            'options': {option.get('name') or '': option.get('id') or '' for option in field.get('options') or []},
        }, separators=(',', ':'))
        break
page_info = field_connection.get('pageInfo') or {}
has_next = 'true' if page_info.get('hasNextPage') else 'false'
end_cursor = page_info.get('endCursor') or ''
fields_present = 'true' if isinstance(((data.get('data') or {}).get('node') or {}).get('fields'), dict) else 'false'
print('FIELD_JSON=' + field_json)
print('HAS_NEXT=' + has_next)
print('END_CURSOR=' + end_cursor)
print('FIELDS_PRESENT=' + fields_present)
" 2>/dev/null)"; then
        echo "Warning: could not parse GraphQL project Status field response for project '${project_id}'." >&2
        printf ''
        return 0
      fi

      field_json=""
      has_next="false"
      end_cursor=""
      fields_present="false"
      while IFS= read -r line; do
        case "$line" in
          FIELD_JSON=*) field_json="${line#FIELD_JSON=}" ;;
          HAS_NEXT=*) has_next="${line#HAS_NEXT=}" ;;
          END_CURSOR=*) end_cursor="${line#END_CURSOR=}" ;;
          FIELDS_PRESENT=*) fields_present="${line#FIELDS_PRESENT=}" ;;
        esac
      done <<EOF
$page_state
EOF
      if [ -n "$field_json" ]; then
        __workflow_project_status_field_cache_json="$field_json"
        break
      fi
      if [ "$has_next" != "true" ] && [ "$fields_present" = "true" ]; then
        # Every page was read and none has a field named "Status": a
        # permanent board-configuration error, not a failed lookup (#1564).
        __workflow_project_status_field_cache_json='{"field_id":"","options":{},"status_field_missing":true}'
        break
      fi
      if [ "$has_next" != "true" ] || [ -z "$end_cursor" ]; then
        break
      fi
      page_count=$((page_count + 1))
      if [ "$page_count" -ge 20 ]; then
        echo "Warning: project Status field lookup exceeded pagination limit for project '${project_id}'." >&2
        break
      fi
      cursor="$end_cursor"
    done
    __workflow_project_status_field_cache_project_id="$project_id"
  fi

  printf '%s' "$__workflow_project_status_field_cache_json"
}

# workflow_github_project_type_field_json <project_id>
#
# Prints compact JSON for the GitHub Projects Type field metadata. Returns
# non-zero when the project ID is missing, the GraphQL fetch fails, the response
# cannot be parsed, pagination exceeds the guard limit, or the Type field is
# absent. Callers must treat those cases as explicit lookup failures.
workflow_github_project_type_field_json() {
  local project_id="$1"
  local preferred_field response cursor page_state field_json field_rank best_field_json best_field_rank has_next end_cursor page_count line
  local -a graphql_args

  preferred_field="$(workflow_issue_tracker_custom_field type_field "$(workflow_effective_config_file || true)")"

  if [ -z "$project_id" ]; then
    echo "Warning: project ID is empty; project Type field lookup cannot run." >&2
    printf ''
    return 1
  fi

  if [ "$__workflow_project_type_field_cache_project_id" != "$project_id" ] || \
     [ "$__workflow_project_type_field_cache_preferred" != "$preferred_field" ] || \
     [ -z "$__workflow_project_type_field_cache_json" ]; then
    __workflow_project_type_field_cache_json=""
    best_field_json=""
    best_field_rank=999
    cursor=""
    page_count=0
    while :; do
      graphql_args=(
        api graphql
        -f projectId="$project_id"
      )
      if [ -n "$cursor" ]; then
        graphql_args+=(-f after="$cursor")
      fi
      # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
      graphql_args+=(
        -f query='
          query($projectId: ID!, $after: String) {
            node(id: $projectId) {
              ... on ProjectV2 {
                fields(first: 100, after: $after) {
                  nodes {
                    ... on ProjectV2SingleSelectField {
                      id
                      name
                      options { id name }
                    }
                  }
                  pageInfo { hasNextPage endCursor }
                }
              }
            }
          }
        '
      )

      if ! workflow_run_gh_capture_stderr "${graphql_args[@]}"; then
        echo "Warning: GraphQL project Type field lookup failed for project '${project_id}'." >&2
        workflow_print_captured_gh_stderr
        printf ''
        return 1
      fi
      response="$__workflow_last_gh_stdout"

      if ! page_state="$(printf '%s' "$response" | python3 -c "
import json, sys
preferred = sys.argv[1]
try:
    data = json.loads(sys.stdin.read(), strict=False)
except Exception:
    sys.exit(2)
field_connection = (((data.get('data') or {}).get('node') or {}).get('fields') or {})
fields = field_connection.get('nodes') or []
field_json = ''
field_rank = 999
fields_by_name = {}
for field in fields:
    name = field.get('name') or ''
    if name:
        fields_by_name[name] = field
for rank, candidate in enumerate([preferred, 'Custom Type', 'CustomType', 'Type'], start=1):
    if not candidate:
        continue
    field = fields_by_name.get(candidate)
    if field:
        field_rank = rank
        field_json = json.dumps({
            'field_id': field.get('id') or '',
            'field_name': field.get('name') or '',
            'options': {option.get('name') or '': option.get('id') or '' for option in field.get('options') or []},
        }, separators=(',', ':'))
        break
page_info = field_connection.get('pageInfo') or {}
has_next = 'true' if page_info.get('hasNextPage') else 'false'
end_cursor = page_info.get('endCursor') or ''
print('FIELD_JSON=' + field_json)
print('FIELD_RANK=' + str(field_rank))
print('HAS_NEXT=' + has_next)
print('END_CURSOR=' + end_cursor)
" "$preferred_field" 2>/dev/null)"; then
        echo "Warning: could not parse GraphQL project Type field response for project '${project_id}'." >&2
        printf ''
        return 1
      fi

      field_json=""
      field_rank=999
      has_next="false"
      end_cursor=""
      while IFS= read -r line; do
        case "$line" in
          FIELD_JSON=*) field_json="${line#FIELD_JSON=}" ;;
          FIELD_RANK=*) field_rank="${line#FIELD_RANK=}" ;;
          HAS_NEXT=*) has_next="${line#HAS_NEXT=}" ;;
          END_CURSOR=*) end_cursor="${line#END_CURSOR=}" ;;
        esac
      done <<EOF
$page_state
EOF
      if [ -n "$field_json" ]; then
        if [ "$field_rank" -lt "$best_field_rank" ]; then
          best_field_json="$field_json"
          best_field_rank="$field_rank"
        fi
        if [ "$best_field_rank" -eq 1 ] || { [ -z "$preferred_field" ] && [ "$best_field_rank" -eq 2 ]; }; then
          break
        fi
      fi
      if [ "$has_next" != "true" ] || [ -z "$end_cursor" ]; then
        break
      fi
      page_count=$((page_count + 1))
      if [ "$page_count" -ge 20 ]; then
        echo "Warning: project Type field lookup exceeded pagination limit for project '${project_id}'." >&2
        printf ''
        return 1
      fi
      cursor="$end_cursor"
    done
    __workflow_project_type_field_cache_json="$best_field_json"
    if [ -z "$__workflow_project_type_field_cache_json" ]; then
      echo "Warning: project Type field not found for project '${project_id}'." >&2
      printf ''
      return 1
    fi
    __workflow_project_type_field_cache_project_id="$project_id"
    __workflow_project_type_field_cache_preferred="$preferred_field"
  fi

  printf '%s' "$__workflow_project_type_field_cache_json"
}

# get_tracker_status_for_issue <issue_number> [config_file]
#
# Queries the configured issue tracker for the current Status of the given issue.
# Prints the status string (e.g. "Merged", "Released", "In Development").
# Prints an empty string when:
#   - provider is 'linear' (Linear status reads require MCP/API; not available in shell)
#   - project_number is unset in both GITHUB_PROJECT_NUMBER and .ai-dev-workflow.yaml
#   - The issue is not found in the project
#   - Any API call fails
# Returns 0 in all cases (non-blocking).
# Repository owner/name are resolved from `gh repo view` with a git-remote
# fallback; project ownership is not needed for the targeted item lookup.
# project_number falls back to issue_tracker.project_number in .ai-dev-workflow.yaml.
# [config_file] (#1806) makes that file the only source of provider,
# project_number and Type field name; GITHUB_PROJECT_NUMBER still wins. A script
# with --repo-root passes workflow_target_config_file.
get_tracker_status_for_issue() {
  local issue_number="$1"
  local config_file="${2:-}"
  local project_number item_json current_status

  # Provider routing: Linear status reads require MCP/API and cannot be
  # performed by this shell function. Emit a structured
  # TRACKER_ACTION_REQUIRED=read_status line so the orchestrator knows the
  # read was deferred (not silently empty). Callers that assign this function's
  # output to a variable must filter lines beginning with TRACKER_ACTION_REQUIRED=
  # to avoid treating the signal as a status string.
  local _gts_provider
  _gts_provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw "$config_file")")"
  if [ "$_gts_provider" = "linear" ]; then
    emit_linear_deferred_action "read_status" "$issue_number"
    return 0
  fi

  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number "$config_file")}"
  if [ -z "$project_number" ]; then
    printf ''
    return 0
  fi

  item_json="$(workflow_github_project_item_for_issue "$issue_number" "$project_number" "$config_file")"
  if [ -z "$item_json" ]; then
    printf ''
    return 0
  fi

  current_status=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('status') or '', end='')
" 2>/dev/null || true)
  printf '%s' "${current_status:-}"
}

# get_tracker_type_for_issue <issue_number> [config_file]
#
# Queries the configured GitHub Projects tracker for the current Type of the
# given issue. Prints an empty string for unsupported providers, missing project
# configuration, or a missing project item. Returns non-zero when project item
# JSON exists but cannot be parsed. [config_file] selects the config source as in
# get_tracker_status_for_issue.
get_tracker_type_for_issue() {
  local issue_number="$1"
  local config_file="${2:-}"
  local project_number item_json current_type

  local _gtt_provider
  _gtt_provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw "$config_file")")"
  if [ "$_gtt_provider" != "github_projects" ]; then
    printf ''
    return 0
  fi

  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number "$config_file")}"
  if [ -z "$project_number" ]; then
    printf ''
    return 0
  fi

  item_json="$(workflow_github_project_item_for_issue "$issue_number" "$project_number" "$config_file")"
  if [ -z "$item_json" ]; then
    printf ''
    return 0
  fi

  if ! current_type=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('type') or '', end='')
"); then
    echo "Warning: could not parse project item Type for issue #${issue_number}." >&2
    printf ''
    return 1
  fi
  printf '%s' "${current_type:-}"
}

# ensure_on_project_board <issue_number> <initial_status>
#
# Idempotently ensures a GitHub issue is registered on the configured project board.
# - If the issue is already on the board, logs "already present" and returns 0.
# - If the issue is not on the board, adds it and sets its status to <initial_status>.
# - On any API or permissions failure, logs a warning and returns 0 (fail-open).
# - Must be called before update_tracker_status_best_effort in each agent completion
#   sequence so that the issue is board-registered before a status update is attempted.
ensure_on_project_board() {
  local issue_number="$1"
  local initial_status="$2"
  local owner project_number item_json repo_owner repo_name repo_url

  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number)}"
  if [ -z "$project_number" ]; then
    echo "Warning: GITHUB_PROJECT_NUMBER not set and no project_number in .ai-dev-workflow.yaml; skipping board-membership check for issue #${issue_number}."
    return 0
  fi
  item_json="$(workflow_github_project_item_for_issue "$issue_number" "$project_number")"
  if [ -n "$item_json" ] && [ "$(printf '%s' "$item_json" | jq -r '.item_id // empty')" != "" ]; then
    echo "Board membership check: issue #${issue_number} already on project board."
    return 0
  fi

  if [ -z "$item_json" ] || [ "$(printf '%s' "$item_json" | jq -r '.membership // empty')" != "absent" ]; then
    echo "Warning: issue #${issue_number} board membership is unknown; skipping board-add."
    return 0
  fi

  # Proven absent on the configured board — use the existing add path.
  repo_owner="$(workflow_resolve_github_repo_owner)"
  repo_name="$(workflow_resolve_github_repo_name)"
  if [ -z "$repo_owner" ] || [ -z "$repo_name" ]; then
    echo "Warning: could not resolve repo URL; skipping board-add for issue #${issue_number}."
    return 0
  fi
  repo_url="https://github.com/${repo_owner}/${repo_name}"
  owner="$(workflow_resolve_github_project_owner)"
  if [ -z "$owner" ]; then
    owner="$repo_owner"
  fi

  if ! gh project item-add "$project_number" --owner "$owner" \
    --url "${repo_url}/issues/${issue_number}" 2>/dev/null; then
    echo "Warning: gh project item-add failed for issue #${issue_number}; continuing."
    return 0
  fi

  echo "Board membership check: issue #${issue_number} added to project board."

  # The membership read above may have cached a target read that predates this
  # card (issue #1801); drop it so the status update below can find the item.
  workflow_github_project_item_list_cache_invalidate

  # Set initial status for the newly added item.
  update_tracker_status_best_effort "$issue_number" "$initial_status"
}

# update_tracker_status_best_effort <issue_number> <status_label> [required_current_status] [allow-backward]
#
# Best-effort update for the configured issue tracker's Status field.
# Supports GitHub Projects (provider: github_projects) and emits actionable
# guidance for Linear (provider: linear), which requires MCP/API access.
# - Returns 0 in all warning/failure cases to avoid blocking caller flows,
#   except the vocabulary errors: when WORKFLOW_TRACKER_STATUS_STRICT is
#   enabled and the board has no Status field (reason=status_field_missing) or
#   its Status field has no option named <status_label>
#   (reason=unknown_status_option), it returns 2 (issue #1564).
# - When the field or option cannot be resolved it prints a
#   "TRACKER_STATUS_UNRESOLVED issue=... requested='...' reason=...
#   valid_options='...'" line; for an unknown option the warning names the
#   board's valid options.
# - Machine-readable outcome markers (the contract tracker-status-for.sh keys
#   on): "TRACKER_STATUS_APPLIED issue=... status='...'" after a successful
#   write, "TRACKER_STATUS_UPDATE_FAILED ... reason=mutation_failed" when the
#   write fails, and TRACKER_STATUS_UNRESOLVED above. Any other return means
#   the update was skipped (not on the board, rollback guard, source-status
#   mismatch) or deferred (Linear TRACKER_ACTION_REQUIRED).
# - Resolve <status_label> from workflow_tracker_status_for_event (or
#   tracker-status-for.sh) rather than typing it; see
#   docs/workflow/development-workflow/tracker-status-mapping.md.
# - Respects status progression ordering and never rolls status backward
#   unless the caller passes allow-backward (GitHub Projects path only;
#   ordering is not enforced for Linear). For the stale "In Development"
#   correction use workflow_correct_stale_in_development_status instead of
#   passing allow-backward by hand (issue #1811).
# - Owner is resolved via workflow_resolve_github_project_owner (see that function
#   for the tiered fallback chain: env var → gh repo view → git remote URL).
# - project_number falls back to issue_tracker.project_number in .ai-dev-workflow.yaml.
_workflow_update_tracker_status_best_effort_impl() {
  local issue_number="$1"
  local status_label="$2"
  local required_current_status="${3:-}"
  local allow_backward="${4:-false}"
  local project_number project_id field_json field_id option_id item_json item_id current_status
  local target_order current_order

  # Provider routing: Linear status updates require MCP/API and cannot be
  # performed automatically by this shell function. Emit a structured
  # TRACKER_ACTION_REQUIRED= deferred-action line so the orchestrator can
  # apply this transition via MCP.
  local _utsbe_provider
  _utsbe_provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
  if [ "$_utsbe_provider" = "linear" ]; then
    emit_linear_deferred_action "set_status" "$issue_number" \
      "target_status=${status_label}"
    return 0
  fi

  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number)}"
  if [ -z "$project_number" ]; then
    echo "Warning: GITHUB_PROJECT_NUMBER not set and no project_number in .ai-dev-workflow.yaml; skipping tracker status update."
    # Repeat on stderr so a caller that captures stdout still shows the skip
    # (#1860), naming the file that was read.
    echo "WARNING: tracker status for issue #${issue_number} not set to '${status_label}': no GitHub project number (GITHUB_PROJECT_NUMBER unset; issue_tracker.project_number not found in $(workflow_config_file 2>/dev/null || echo '<unresolved config path>'))." >&2
    return 0
  fi

  item_json="$(workflow_github_project_item_for_issue "$issue_number" "$project_number")"
  item_id=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('item_id') or '', end='')
" 2>/dev/null || true)
  project_id=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('project_id') or '', end='')
" 2>/dev/null || true)
  if [ -z "$item_id" ]; then
    echo "Warning: issue #${issue_number} not found in project #${project_number}; skipping tracker status update."
    return 0
  fi
  if [ -z "$project_id" ]; then
    echo "Warning: could not resolve project ID for issue #${issue_number}; skipping tracker status update."
    return 0
  fi

  field_json="$(workflow_github_project_status_field_json "$project_id")"
  field_id=$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print(data.get('field_id') or '', end='')
" 2>/dev/null || true)
  option_id=$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print((data.get('options') or {}).get(sys.argv[1]) or '', end='')
" "$status_label" 2>/dev/null || true)
  if [ -z "$field_id" ]; then
    local status_field_missing
    status_field_missing=$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print('true' if data.get('status_field_missing') is True else 'false', end='')
" 2>/dev/null || true)
    if [ "$status_field_missing" = "true" ]; then
      # Every field page was read and the board has no field named "Status":
      # a permanent configuration error, like an unknown option, so it fails
      # in strict (orchestrated) mode.
      echo "Warning: project #${project_number} has no field named 'Status'; cannot set '${status_label}'. Add a single-select 'Status' field with the canonical options (docs/workflow/development-workflow/tracker-status-mapping.md). Skipping tracker status update."
      echo "TRACKER_STATUS_UNRESOLVED issue=${issue_number} requested='${status_label}' reason=status_field_missing valid_options=''"
      if workflow_tracker_status_strict_enabled; then
        return 2
      fi
      return 0
    fi
    # The Status field could not be read (lookup failure, unparsable
    # response, or pagination limit). This can be transient, so it stays
    # best-effort even in strict mode.
    echo "Warning: could not read the Status field of project #${project_number}; cannot set '${status_label}'. Skipping tracker status update."
    echo "TRACKER_STATUS_UNRESOLVED issue=${issue_number} requested='${status_label}' reason=status_field_unavailable valid_options=''"
    return 0
  fi
  if [ -z "$option_id" ]; then
    # The field resolved but has no option with this exact name: a vocabulary
    # error, never transient. Name the board's real options so the caller can
    # self-correct (issue #1564), and fail in strict (orchestrated) mode.
    local valid_options
    valid_options=$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print(', '.join(name for name in (data.get('options') or {}) if name), end='')
" 2>/dev/null || true)
    echo "Warning: '${status_label}' is not an option of the Status field of project #${project_number}. Valid options: ${valid_options:-<none>}. Canonical mapping: docs/workflow/development-workflow/tracker-status-mapping.md. Skipping tracker status update."
    echo "TRACKER_STATUS_UNRESOLVED issue=${issue_number} requested='${status_label}' reason=unknown_status_option valid_options='${valid_options}'"
    if workflow_tracker_status_strict_enabled; then
      return 2
    fi
    return 0
  fi

  current_status=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('status') or '', end='')
" 2>/dev/null || true)
  if [ -n "$required_current_status" ] && [ "$current_status" != "$required_current_status" ]; then
    echo "Issue #${issue_number} current status '${current_status:-unknown}' does not match required source status '${required_current_status}'; skipping update."
    return 0
  fi
  target_order="$(workflow_status_order "$status_label")"
  current_order="$(workflow_status_order "$current_status")"
  if [ -n "$current_status" ] && [ "$current_order" -eq -1 ] && [ -z "$required_current_status" ]; then
    echo "Warning: Issue #${issue_number} current status '${current_status}' is unrecognized; skipping update to '${status_label}' to avoid silent state corruption. Provide required_current_status to proceed anyway."
    return 0
  fi
  if [ "$target_order" -ge 0 ] && [ "$current_order" -gt "$target_order" ] && [ "$allow_backward" != "allow-backward" ]; then
    echo "Issue #${issue_number} is already at status '${current_status}' (more advanced than '${status_label}'); skipping rollback."
    return 0
  fi

  echo "Updating tracker status for issue #${issue_number} to '${status_label}'..."
  # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
  if workflow_run_gh_capture_stderr api graphql \
    -f projectId="$project_id" \
    -f itemId="$item_id" \
    -f fieldId="$field_id" \
    -f optionId="$option_id" \
    -f query='
      mutation($projectId: ID!, $itemId: ID!, $fieldId: ID!, $optionId: String!) {
        updateProjectV2ItemFieldValue(input: {
          projectId: $projectId
          itemId: $itemId
          fieldId: $fieldId
          value: { singleSelectOptionId: $optionId }
        }) {
          projectV2Item { id }
        }
      }
    '; then
    workflow_github_project_item_list_cache_invalidate
    printf '%s' "$__workflow_last_gh_stdout"
    printf '\nTRACKER_STATUS_APPLIED issue=%s status=%s\n' "$issue_number" "'${status_label}'"
  else
    echo "Warning: GraphQL mutation failed for issue #${issue_number}; tracker status not updated."
    workflow_print_captured_gh_stderr
    echo "TRACKER_STATUS_UPDATE_FAILED issue=${issue_number} requested='${status_label}' reason=mutation_failed"
  fi
}

# Session hooks preserve the legacy best-effort adapter exit contract. The
# durable journal, inspected by the composed caller, owns completion evidence.
workflow_merge_budget_helper() {
  local helper_dir
  helper_dir="$(workflow_script_dir)"
  python3 "$helper_dir/workflow-merge-budget.py" "$@"
}

workflow_merge_budget_before() {
  local phase="$1" step="$2" evidence token
  shift 2
  evidence="$(workflow_merge_budget_helper before-step --session "$WORKFLOW_MERGE_BUDGET_SESSION" \
    --repo "$WORKFLOW_MERGE_BUDGET_REPO" --pr "$WORKFLOW_MERGE_BUDGET_PR" \
    --phase "$phase" --step "$step" --executor-pid "$$" "$@")" || return 1
  token="$(printf '%s' "$evidence" | jq -er '.token')" || return 1
  export WORKFLOW_MERGE_BUDGET_TOKEN="$token"
}

workflow_merge_budget_after() {
  local phase="$1" step="$2" exit_code="$3"
  shift 3
  local retain=()
  case "$phase" in local_merge|base_push) retain+=(--retain-executor) ;; esac
  workflow_merge_budget_helper after-step ${retain[@]+"${retain[@]}"} --session "$WORKFLOW_MERGE_BUDGET_SESSION" \
    --repo "$WORKFLOW_MERGE_BUDGET_REPO" --pr "$WORKFLOW_MERGE_BUDGET_PR" \
    --phase "$phase" --step "$step" --exit-code "$exit_code" "$@"
}

update_tracker_status_best_effort() {
  if [ -z "${WORKFLOW_MERGE_BUDGET_SESSION:-}" ]; then
    _workflow_update_tracker_status_best_effort_impl "$@"
    return $?
  fi
  local binding step provider
  provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
  case "$provider" in github_projects|linear) ;; *) return 0 ;; esac
  binding="$(workflow_merge_budget_helper check --session "$WORKFLOW_MERGE_BUDGET_SESSION" \
    --repo "${WORKFLOW_MERGE_BUDGET_REPO:-}" --pr "${WORKFLOW_MERGE_BUDGET_PR:-0}" \
    --phase tracker --issue "$1" --executor-pid "$$")" || return 0
  step="$(printf '%s' "$binding" | jq -er '.stepId')" || return 0
  if [ "$(printf '%s' "$binding" | jq -r '.nestedExecutionAuthorized')" = true ]; then
    _workflow_update_tracker_status_best_effort_impl "$@"
    return $?
  fi
  local helper_dir
  helper_dir="$(workflow_script_dir)"
  workflow_merge_budget_helper run-step --session "$WORKFLOW_MERGE_BUDGET_SESSION" \
    --repo "$WORKFLOW_MERGE_BUDGET_REPO" --pr "$WORKFLOW_MERGE_BUDGET_PR" \
    --phase tracker --step "$step" --issue "$1" --status "$2" -- \
    bash -c 'source "$1/workflow-lib.sh"; shift; _workflow_update_tracker_status_best_effort_impl "$@"' \
      budget-tracker "$helper_dir" "$@" || return 0
  return 0
}

# workflow_correct_stale_in_development_status <issue_number>
#
# The stale-tracker-status correction of Protocol 90 ("Stale `In Development`
# correction") and Protocol 91 (its BATCH_CONTEXT equivalent), issue #1811.
#
# update_tracker_status_best_effort refuses every backward move unless the
# caller passes allow-backward, so a plain "Plan Ready" call against an item at
# "In Development" is always skipped as a rollback. This helper is the one
# sanctioned backward move for that step, and it is bounded on both ends:
# - the target is fixed to "Plan Ready"; callers cannot choose another status;
# - the source must be exactly "In Development" (required_current_status), so
#   an item at any other Status, including one further along such as
#   "Development in Review", "Merged" or "Released", is skipped with no write.
# Only that one pair receives allow-backward; every other caller keeps the
# default rollback guard.
#
# The caller still owns the stale evidence (no implementation branch and no
# open PR for the item) and must establish it before calling. Output and exit
# status are those of update_tracker_status_best_effort: the reset happened
# only when the output carries a TRACKER_STATUS_APPLIED line.
workflow_correct_stale_in_development_status() {
  local issue_number="${1:-}"
  if [ -z "$issue_number" ]; then
    echo "Warning: no issue number given; skipping stale 'In Development' correction."
    return 0
  fi
  update_tracker_status_best_effort "$issue_number" "Plan Ready" "In Development" "allow-backward"
}

# workflow_github_milestone_number <version>
#
# Prints the GitHub milestone number whose title exactly matches <version>, or
# empty when absent/unreadable.
workflow_github_milestone_number() {
  local version="$1"
  local repo_owner repo_name milestones

  repo_owner="$(workflow_resolve_github_repo_owner)"
  repo_name="$(workflow_resolve_github_repo_name)"
  if [ -z "$repo_owner" ] || [ -z "$repo_name" ]; then
    return 1
  fi

  if ! workflow_run_gh_capture_stderr api --paginate --slurp "repos/${repo_owner}/${repo_name}/milestones?state=all&per_page=100"; then
    echo "Warning: could not list GitHub milestones for release '${version}'." >&2
    workflow_print_captured_gh_stderr
    return 1
  fi
  milestones="$__workflow_last_gh_stdout"

  printf '%s' "$milestones" | python3 -c '
import json
import sys

version = sys.argv[1]
raw = sys.stdin.read()
try:
    pages = json.loads(raw)
except Exception:
    pages = []

if isinstance(pages, dict):
    pages = [pages]
if pages and all(isinstance(item, dict) for item in pages):
    items = pages
else:
    items = []
    for page in pages if isinstance(pages, list) else []:
        if isinstance(page, list):
            items.extend(item for item in page if isinstance(item, dict))

for item in items:
    if item.get("title") == version:
        print(item.get("number") or "", end="")
        break
' "$version"
}

# workflow_ensure_github_release_milestone <version>
#
# Creates the release milestone when absent and prints its number when known.
workflow_ensure_github_release_milestone() {
  local version="$1"
  local repo_owner repo_name milestone_number created_number

  if ! milestone_number="$(workflow_github_milestone_number "$version")"; then
    return 1
  fi
  if [ -n "$milestone_number" ]; then
    printf '%s' "$milestone_number"
    return 0
  fi

  repo_owner="$(workflow_resolve_github_repo_owner)"
  repo_name="$(workflow_resolve_github_repo_name)"
  if [ -z "$repo_owner" ] || [ -z "$repo_name" ]; then
    echo "Warning: could not resolve GitHub repository for release milestone '${version}'." >&2
    return 1
  fi

  if ! workflow_run_gh_capture_stderr api -X POST "repos/${repo_owner}/${repo_name}/milestones" \
    -f title="$version" \
    -f description="Release ${version}"; then
    echo "Warning: could not create GitHub release milestone '${version}'." >&2
    workflow_print_captured_gh_stderr
    return 1
  fi

  created_number=$(printf '%s' "$__workflow_last_gh_stdout" | python3 -c '
import json
import sys

try:
    data = json.loads(sys.stdin.read())
except Exception:
    data = {}
print(data.get("number") or "", end="")
'
)
  if [ -z "$created_number" ]; then
    echo "Warning: GitHub milestone create response did not include a milestone number for '${version}'." >&2
    return 1
  fi
  printf '%s' "$created_number"
}

# record_release_for_issue_best_effort <issue> <version>
#
# Provider-routed, fail-soft release stamp. Emits exactly one stable result line:
#   RELEASE_STAMPED issue=<issue> version=<version> provider=<provider>
#   RELEASE_STAMP_SKIPPED issue=<issue> version=<version> provider=<provider> reason=<reason>
#   RELEASE_STAMP_FAILED issue=<issue> version=<version> provider=<provider> reason=<reason>
record_release_for_issue_best_effort() {
  local issue="$1"
  local version="$2"
  local provider milestone_number repo_owner repo_name

  provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
  case "$provider" in
    github_projects|github-projects|github_issues|github-issues)
      milestone_number="$(workflow_ensure_github_release_milestone "$version")"
      if [ -z "$milestone_number" ]; then
        echo "RELEASE_STAMP_FAILED issue=${issue} version=${version} provider=${provider} reason=milestone_unavailable"
        return 0
      fi
      repo_owner="$(workflow_resolve_github_repo_owner)"
      repo_name="$(workflow_resolve_github_repo_name)"
      if [ -z "$repo_owner" ] || [ -z "$repo_name" ]; then
        echo "Warning: could not resolve GitHub repository for milestone stamping of issue '${issue}'." >&2
        echo "RELEASE_STAMP_FAILED issue=${issue} version=${version} provider=${provider} reason=repo_unresolvable"
        return 0
      fi
      # Use the GitHub Issues REST API with the resolved milestone number. This works for
      # both open and closed milestones; 'gh issue edit --milestone <title>' fails when the
      # milestone is already closed (e.g. after a previous release).
      if workflow_run_gh_capture_stderr api -X PATCH \
          "repos/${repo_owner}/${repo_name}/issues/${issue}" \
          -F milestone="$milestone_number"; then
        echo "RELEASE_STAMPED issue=${issue} version=${version} provider=${provider}"
      else
        echo "Warning: could not assign GitHub milestone '${version}' to issue '${issue}'." >&2
        workflow_print_captured_gh_stderr
        echo "RELEASE_STAMP_FAILED issue=${issue} version=${version} provider=${provider} reason=assignment_failed"
      fi
      ;;
    ''|none)
      echo "RELEASE_STAMP_SKIPPED issue=${issue} version=${version} provider=${provider:-none} reason=provider_none"
      ;;
    linear)
      local release_field release_label_prefix
      release_field="$(workflow_issue_tracker_custom_field release_field)"
      release_label_prefix="$(workflow_issue_tracker_custom_field release_label_prefix)"
      release_label_prefix="${release_label_prefix:-release/}"
      if [ -n "$release_field" ]; then
        echo "RELEASE_STAMP_SKIPPED issue=${issue} version=${version} provider=linear reason=mcp_required release_field=${release_field}"
      else
        echo "RELEASE_STAMP_SKIPPED issue=${issue} version=${version} provider=linear reason=mcp_required release_label=${release_label_prefix}${version}"
      fi
      ;;
    *)
      echo "RELEASE_STAMP_SKIPPED issue=${issue} version=${version} provider=${provider} reason=unsupported_provider"
      ;;
  esac
  return 0
}

# finalize_release_marker_best_effort <version>
#
# Lifecycle finalizer. GitHub providers must close the release milestone
# successfully; other providers currently no-op.
finalize_release_marker_best_effort() {
  local version="$1"
  local provider repo_owner repo_name milestone_number

  provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
  case "$provider" in
    github_projects|github-projects|github_issues|github-issues)
      if ! milestone_number="$(workflow_github_milestone_number "$version")"; then
        echo "Warning: could not read release milestone '${version}'; skipping finalization."
        return 1
      fi
      if [ -z "$milestone_number" ]; then
        echo "Warning: release milestone '${version}' not found; skipping finalization."
        return 1
      fi
      repo_owner="$(workflow_resolve_github_repo_owner)"
      repo_name="$(workflow_resolve_github_repo_name)"
      if [ -z "$repo_owner" ] || [ -z "$repo_name" ]; then
        echo "Warning: could not resolve GitHub repository for release marker finalization."
        return 1
      fi
      if workflow_run_gh_capture_stderr api -X PATCH "repos/${repo_owner}/${repo_name}/milestones/${milestone_number}" -f state=closed; then
        echo "Release marker finalized: ${version}"
      else
        echo "Warning: could not close GitHub release milestone '${version}'."
        workflow_print_captured_gh_stderr
        return 1
      fi
      ;;
    *)
      echo "Release marker finalization skipped for provider '${provider:-none}'."
      ;;
  esac
  return 0
}

# update_tracker_type_best_effort <issue_number> <type_label> [required]
#
# Update for the GitHub Projects Type field. This intentionally mirrors
# update_tracker_status_best_effort while avoiding status-order logic, and
# keeps its own field-resolution path (workflow_github_project_type_field_json)
# rather than delegating to update_tracker_named_field_best_effort, because
# Type resolution honours a preference chain (custom_fields.type_field, then
# 'Custom Type', 'CustomType', 'Type' — see issue #1191) that the generic
# named-field helper does not implement.
#
# When [required] is the literal string "required" (issue #1778: add-backlog-item.sh
# always passes this so an explicitly-requested Type that fails to resolve or
# write is a hard, non-zero failure rather than a silent "Warning:" line),
# every failure below that is not a genuine provider/project mismatch becomes
# an "Error:" message and a non-zero return. When [required] is omitted, all
# failure branches remain best-effort (return 0), matching the pre-existing
# behavior for callers that do not depend on this field landing.
update_tracker_type_best_effort() {
  local issue_number="$1"
  local type_label="$2"
  local required="${3:-}"
  local project_number project_id field_json field_id option_id item_json item_id

  local _uttbe_provider
  _uttbe_provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
  if [ "$_uttbe_provider" != "github_projects" ]; then
    echo "Warning: issue tracker provider '${_uttbe_provider:-unknown}' does not support GitHub Projects Type updates via this helper."
    return 0
  fi

  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number)}"
  if [ -z "$project_number" ]; then
    echo "Warning: GITHUB_PROJECT_NUMBER not set and no project_number in .ai-dev-workflow.yaml; skipping tracker Type update."
    return 0
  fi

  item_json="$(workflow_github_project_item_for_issue "$issue_number" "$project_number")"
  if ! item_id=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('item_id') or '', end='')
"); then
    if [ "$required" = "required" ]; then
      echo "Error: could not parse project item ID for issue #${issue_number}; tracker Type not updated." >&2
      return 1
    fi
    echo "Warning: could not parse project item ID for issue #${issue_number}; skipping tracker Type update."
    return 0
  fi
  if ! project_id=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('project_id') or '', end='')
"); then
    if [ "$required" = "required" ]; then
      echo "Error: could not parse project ID for issue #${issue_number}; tracker Type not updated." >&2
      return 1
    fi
    echo "Warning: could not parse project ID for issue #${issue_number}; skipping tracker Type update."
    return 0
  fi
  if [ -z "$item_id" ]; then
    if [ "$required" = "required" ]; then
      echo "Error: issue #${issue_number} not found in project #${project_number}; tracker Type not updated." >&2
      return 1
    fi
    echo "Warning: issue #${issue_number} not found in project #${project_number}; skipping tracker Type update."
    return 0
  fi
  if [ -z "$project_id" ]; then
    if [ "$required" = "required" ]; then
      echo "Error: could not resolve project ID for issue #${issue_number}; tracker Type not updated." >&2
      return 1
    fi
    echo "Warning: could not resolve project ID for issue #${issue_number}; skipping tracker Type update."
    return 0
  fi

  if ! field_json="$(workflow_github_project_type_field_json "$project_id")"; then
    if [ "$required" = "required" ]; then
      echo "Error: could not read project Type field metadata; tracker Type not updated." >&2
      return 1
    fi
    echo "Warning: could not read project Type field metadata; skipping tracker Type update."
    return 0
  fi
  if ! field_id=$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print(data.get('field_id') or '', end='')
"); then
    if [ "$required" = "required" ]; then
      echo "Error: could not parse Type field metadata; tracker Type not updated." >&2
      return 1
    fi
    echo "Warning: could not parse Type field metadata; skipping tracker Type update."
    return 0
  fi
  if ! option_id=$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print((data.get('options') or {}).get(sys.argv[1]) or '', end='')
" "$type_label"); then
    if [ "$required" = "required" ]; then
      echo "Error: could not parse Type option '${type_label}'; tracker Type not updated." >&2
      return 1
    fi
    echo "Warning: could not parse Type option '${type_label}'; skipping tracker Type update."
    return 0
  fi
  if [ -z "$field_id" ] || [ -z "$option_id" ]; then
    if [ "$required" = "required" ]; then
      echo "Error: could not resolve Type field or option '${type_label}'; tracker Type not updated." >&2
      return 1
    fi
    echo "Warning: could not resolve Type field or option '${type_label}'; skipping tracker Type update."
    return 0
  fi

  echo "Updating tracker Type for issue #${issue_number} to '${type_label}'..."
  # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
  if workflow_run_gh_capture_stderr api graphql \
    -f projectId="$project_id" \
    -f itemId="$item_id" \
    -f fieldId="$field_id" \
    -f optionId="$option_id" \
    -f query='
      mutation($projectId: ID!, $itemId: ID!, $fieldId: ID!, $optionId: String!) {
        updateProjectV2ItemFieldValue(input: {
          projectId: $projectId
          itemId: $itemId
          fieldId: $fieldId
          value: { singleSelectOptionId: $optionId }
        }) {
          projectV2Item { id }
        }
      }
    '; then
    workflow_github_project_item_list_cache_invalidate
    printf '%s' "$__workflow_last_gh_stdout"
  else
    if [ "$required" = "required" ]; then
      echo "Error: GraphQL mutation failed for issue #${issue_number}; tracker Type not updated." >&2
      workflow_print_captured_gh_stderr
      return 1
    fi
    echo "Warning: GraphQL mutation failed for issue #${issue_number}; tracker Type not updated."
    workflow_print_captured_gh_stderr
  fi
}

# workflow_github_project_named_field_json <project_id> <field_name>
#
# Prints compact JSON {"field_id":"...","options":{"Name":"optionId",...}} for
# any single-select field whose name matches <field_name> exactly (case-sensitive).
# Uses an in-process parallel-array cache keyed by "<project_id>:<field_name>".
# Returns non-zero when the project ID is empty, the GraphQL fetch fails, or the
# named field is not found. Callers must treat those cases as lookup failures.
workflow_github_project_named_field_json() {
  local project_id="$1"
  local field_name="$2"
  local cache_key response cursor page_state field_json has_next end_cursor page_count line
  local -a graphql_args
  local _i _found_val

  if [ -z "$project_id" ]; then
    echo "Warning: project ID is empty; '${field_name}' field lookup cannot run." >&2
    printf ''
    return 1
  fi
  if [ -z "$field_name" ]; then
    echo "Warning: field_name is empty; named field lookup cannot run." >&2
    printf ''
    return 1
  fi

  cache_key="${project_id}:${field_name}"
  _found_val=""
  for _i in "${!__workflow_project_named_field_cache_keys[@]}"; do
    if [ "${__workflow_project_named_field_cache_keys[$_i]}" = "$cache_key" ]; then
      _found_val="${__workflow_project_named_field_cache_vals[$_i]}"
      break
    fi
  done
  if [ -n "$_found_val" ]; then
    printf '%s' "$_found_val"
    return 0
  fi

  cursor=""
  page_count=0
  field_json=""
  while :; do
    graphql_args=(
      api graphql
      -f projectId="$project_id"
    )
    if [ -n "$cursor" ]; then
      graphql_args+=(-f after="$cursor")
    fi
    # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
    graphql_args+=(
      -f query='
        query($projectId: ID!, $after: String) {
          node(id: $projectId) {
            ... on ProjectV2 {
              fields(first: 100, after: $after) {
                nodes {
                  ... on ProjectV2SingleSelectField {
                    id
                    name
                    options { id name }
                  }
                }
                pageInfo { hasNextPage endCursor }
              }
            }
          }
        }
      '
    )

    if ! workflow_run_gh_capture_stderr "${graphql_args[@]}"; then
      echo "Warning: GraphQL project '${field_name}' field lookup failed for project '${project_id}'." >&2
      workflow_print_captured_gh_stderr
      printf ''
      return 1
    fi
    response="$__workflow_last_gh_stdout"

    if ! page_state="$(printf '%s' "$response" | python3 -c "
import json, sys
try:
    data = json.loads(sys.stdin.read(), strict=False)
except Exception:
    sys.exit(2)
target = sys.argv[1]
field_connection = (((data.get('data') or {}).get('node') or {}).get('fields') or {})
fields = field_connection.get('nodes') or []
field_json = ''
for field in fields:
    if field.get('name') == target:
        field_json = json.dumps({
            'field_id': field.get('id') or '',
            'options': {option.get('name') or '': option.get('id') or '' for option in field.get('options') or []},
        }, separators=(',', ':'))
        break
page_info = field_connection.get('pageInfo') or {}
has_next = 'true' if page_info.get('hasNextPage') else 'false'
end_cursor = page_info.get('endCursor') or ''
print('FIELD_JSON=' + field_json)
print('HAS_NEXT=' + has_next)
print('END_CURSOR=' + end_cursor)
" "$field_name" 2>/dev/null)"; then
      echo "Warning: could not parse GraphQL '${field_name}' field response for project '${project_id}'." >&2
      printf ''
      return 1
    fi

    has_next="false"
    end_cursor=""
    while IFS= read -r line; do
      case "$line" in
        FIELD_JSON=*) field_json="${line#FIELD_JSON=}" ;;
        HAS_NEXT=*)   has_next="${line#HAS_NEXT=}" ;;
        END_CURSOR=*) end_cursor="${line#END_CURSOR=}" ;;
      esac
    done <<EOF
$page_state
EOF
    if [ -n "$field_json" ]; then
      break
    fi
    if [ "$has_next" != "true" ] || [ -z "$end_cursor" ]; then
      break
    fi
    page_count=$((page_count + 1))
    if [ "$page_count" -ge 20 ]; then
      echo "Warning: project '${field_name}' field lookup exceeded pagination limit for project '${project_id}'." >&2
      printf ''
      return 1
    fi
    cursor="$end_cursor"
  done

  if [ -z "$field_json" ]; then
    echo "Warning: project '${field_name}' field not found for project '${project_id}'." >&2
    printf ''
    return 1
  fi

  __workflow_project_named_field_cache_keys+=("$cache_key")
  __workflow_project_named_field_cache_vals+=("$field_json")
  printf '%s' "$field_json"
}

# _workflow_tracker_priority_field_json
#
# Internal helper shared by workflow_tracker_priority_resolvable and
# workflow_tracker_default_priority_value. Resolves and prints the
# project's Priority field JSON (id + options map, see
# workflow_github_project_named_field_json) when the tracker provider is
# github_projects, a project is configured, and the field was successfully
# read. Performs no issue-specific lookups and triggers no mutation, so it
# is safe to call before an issue exists. Prints nothing and returns 1 in
# every other case — provider mismatch, no project configured, or the
# lookup itself failed — which both callers treat uniformly as "nothing to
# validate/adapt against" (the same "genuinely does not apply" / "uncertain"
# carve-out update_tracker_named_field_best_effort always treats
# permissively).
_workflow_tracker_priority_field_json() {
  local _wtpfj_provider project_owner project_number project_id field_json

  _wtpfj_provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
  if [ "$_wtpfj_provider" != "github_projects" ]; then
    return 1
  fi

  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number)}"
  if [ -z "$project_number" ]; then
    return 1
  fi

  project_owner="$(workflow_resolve_github_project_owner)"
  if [ -z "$project_owner" ]; then
    project_owner="$(workflow_resolve_github_repo_owner)"
  fi
  if [ -z "$project_owner" ]; then
    return 1
  fi

  project_id="$(workflow_github_project_id "$project_owner" "$project_number" 2>/dev/null)"
  if [ -z "$project_id" ]; then
    return 1
  fi

  if ! field_json="$(workflow_github_project_named_field_json "$project_id" "Priority" 2>/dev/null)"; then
    return 1
  fi

  printf '%s' "$field_json"
}

# workflow_tracker_priority_resolvable <priority_value>
#
# Pre-flight check: does <priority_value> resolve against the project's
# actual Priority field options? Unlike update_tracker_priority_best_effort,
# this triggers no mutation, so it is safe to call before an issue exists —
# e.g. before `gh issue create` — to avoid the partial-success window where
# an issue is created but a required follow-up Priority write then fails
# (see issue #1501 code review: a caller that retries on non-zero exit
# without inspecting stdout could otherwise create a duplicate issue).
#
# Returns 0 (resolvable / not blocking) whenever
# _workflow_tracker_priority_field_json cannot produce a confirmed field
# reading (provider mismatch, no project configured, or an inconclusive
# lookup) — this pre-check must not block issue creation on an
# environmental failure the authoritative post-creation required check will
# re-attempt anyway. Returns 1 only when the Priority field was
# successfully read from a configured project and <priority_value> does not
# match any of its options — a confirmed, actionable bad value.
workflow_tracker_priority_resolvable() {
  local priority_value="$1"
  local field_json option_id

  if ! field_json="$(_workflow_tracker_priority_field_json)"; then
    return 0
  fi

  option_id="$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print((data.get('options') or {}).get(sys.argv[1]) or '', end='')
" "$priority_value" 2>/dev/null)"

  [ -n "$option_id" ]
}

# workflow_tracker_default_priority_value
#
# Resolves the runtime default Priority value used when --priority is
# omitted, adapting to what the configured board actually supports instead
# of assuming a single universal literal (issue #1501 code review, P1
# finding "Preserve compatibility with Normal-priority boards"): prefers
# "Medium" (this repo's own board), falls back to "Normal" for boards still
# configured per the framework's pre-#1501 setup docs.
#
# When _workflow_tracker_priority_field_json cannot produce a confirmed
# field reading (provider mismatch, no project configured, or an
# inconclusive lookup), prints "Medium" unchanged — matching the
# pre-existing best-effort behavior for those cases; there is nothing more
# specific to fall back to, and the post-creation update remains a
# best-effort no-op for a provider that does not support it.
#
# Only prints nothing (empty) when the Priority field was successfully read
# from a configured project and CONFIRMED to contain neither "Medium" nor
# "Normal". At that point, forcing a hard default would make every routine
# backlog-item creation on that board fail until manually migrated, so the
# caller should leave Priority unset instead — the same way an omitted
# --size or --type is left unset.
workflow_tracker_default_priority_value() {
  local field_json resolved

  if ! field_json="$(_workflow_tracker_priority_field_json)"; then
    printf 'Medium'
    return 0
  fi

  resolved="$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
options = data.get('options') or {}
for candidate in ('Medium', 'Normal'):
    if options.get(candidate):
        print(candidate, end='')
        break
" 2>/dev/null)"

  printf '%s' "$resolved"
}

# update_tracker_named_field_best_effort <issue_number> <field_name> <option_value> [required]
#
# Update for any single-select GitHub Projects field by name. Resolves
# <option_value> against the project's actual field options (see
# workflow_github_project_named_field_json) rather than a hardcoded list.
# Supports github_projects provider only; emits warnings for all other
# providers.
#
# When the tracker provider is not github_projects, or no GitHub Project is
# configured, the field genuinely does not apply — there is nothing to
# resolve <option_value> against — so those two cases always return 0
# regardless of the [required] argument.
#
# For every other failure (item not found on the board, field/option not
# found, GraphQL read or write failure, etc.): when [required] is the
# literal string "required", the failure is a hard error (non-zero return,
# message prefixed "Error:") so an explicitly-requested value that cannot be
# applied to a configured board does not fail silently. When [required] is
# omitted (the default), those failures remain best-effort (return 0,
# message prefixed "Warning:") to avoid blocking caller flows for fields the
# caller does not depend on.
update_tracker_named_field_best_effort() {
  local issue_number="$1"
  local field_name="$2"
  local option_value="$3"
  local required="${4:-}"
  local project_number project_id field_json field_id option_id item_json item_id

  local _utnfbe_provider
  _utnfbe_provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
  if [ "$_utnfbe_provider" != "github_projects" ]; then
    echo "Warning: issue tracker provider '${_utnfbe_provider:-unknown}' does not support GitHub Projects '${field_name}' updates via this helper."
    return 0
  fi

  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number)}"
  if [ -z "$project_number" ]; then
    echo "Warning: GITHUB_PROJECT_NUMBER not set and no project_number in .ai-dev-workflow.yaml; skipping tracker '${field_name}' update."
    return 0
  fi

  item_json="$(workflow_github_project_item_for_issue "$issue_number" "$project_number")"
  if ! item_id=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('item_id') or '', end='')
"); then
    if [ "$required" = "required" ]; then
      echo "Error: could not parse project item ID for issue #${issue_number}; tracker '${field_name}' not updated." >&2
      return 1
    fi
    echo "Warning: could not parse project item ID for issue #${issue_number}; skipping tracker '${field_name}' update."
    return 0
  fi
  if ! project_id=$(printf '%s' "$item_json" | python3 -c "
import json, sys
item = json.loads(sys.stdin.read(), strict=False)
print(item.get('project_id') or '', end='')
"); then
    if [ "$required" = "required" ]; then
      echo "Error: could not parse project ID for issue #${issue_number}; tracker '${field_name}' not updated." >&2
      return 1
    fi
    echo "Warning: could not parse project ID for issue #${issue_number}; skipping tracker '${field_name}' update."
    return 0
  fi
  if [ -z "$item_id" ]; then
    if [ "$required" = "required" ]; then
      echo "Error: issue #${issue_number} not found in project #${project_number}; tracker '${field_name}' not updated." >&2
      return 1
    fi
    echo "Warning: issue #${issue_number} not found in project #${project_number}; skipping tracker '${field_name}' update."
    return 0
  fi
  if [ -z "$project_id" ]; then
    if [ "$required" = "required" ]; then
      echo "Error: could not resolve project ID for issue #${issue_number}; tracker '${field_name}' not updated." >&2
      return 1
    fi
    echo "Warning: could not resolve project ID for issue #${issue_number}; skipping tracker '${field_name}' update."
    return 0
  fi

  if ! field_json="$(workflow_github_project_named_field_json "$project_id" "$field_name")"; then
    if [ "$required" = "required" ]; then
      echo "Error: could not read project '${field_name}' field metadata; tracker '${field_name}' not updated." >&2
      return 1
    fi
    echo "Warning: could not read project '${field_name}' field metadata; skipping tracker '${field_name}' update."
    return 0
  fi
  if ! field_id=$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print(data.get('field_id') or '', end='')
"); then
    if [ "$required" = "required" ]; then
      echo "Error: could not parse '${field_name}' field metadata; tracker '${field_name}' not updated." >&2
      return 1
    fi
    echo "Warning: could not parse '${field_name}' field metadata; skipping tracker '${field_name}' update."
    return 0
  fi
  if ! option_id=$(printf '%s' "$field_json" | python3 -c "
import json, sys
data = json.loads(sys.stdin.read(), strict=False)
print((data.get('options') or {}).get(sys.argv[1]) or '', end='')
" "$option_value"); then
    if [ "$required" = "required" ]; then
      echo "Error: could not parse '${field_name}' option '${option_value}'; tracker '${field_name}' not updated." >&2
      return 1
    fi
    echo "Warning: could not parse '${field_name}' option '${option_value}'; skipping tracker '${field_name}' update."
    return 0
  fi
  if [ -z "$field_id" ] || [ -z "$option_id" ]; then
    if [ "$required" = "required" ]; then
      echo "Error: could not resolve '${field_name}' field or option '${option_value}'; tracker '${field_name}' not updated." >&2
      return 1
    fi
    echo "Warning: could not resolve '${field_name}' field or option '${option_value}'; skipping tracker '${field_name}' update."
    return 0
  fi

  echo "Updating tracker '${field_name}' for issue #${issue_number} to '${option_value}'..."
  # shellcheck disable=SC2016 # GraphQL variables are expanded by GitHub, not by Bash.
  if workflow_run_gh_capture_stderr api graphql \
    -f projectId="$project_id" \
    -f itemId="$item_id" \
    -f fieldId="$field_id" \
    -f optionId="$option_id" \
    -f query='
      mutation($projectId: ID!, $itemId: ID!, $fieldId: ID!, $optionId: String!) {
        updateProjectV2ItemFieldValue(input: {
          projectId: $projectId
          itemId: $itemId
          fieldId: $fieldId
          value: { singleSelectOptionId: $optionId }
        }) {
          projectV2Item { id }
        }
      }
    '; then
    workflow_github_project_item_list_cache_invalidate
    printf '%s' "$__workflow_last_gh_stdout"
  else
    if [ "$required" = "required" ]; then
      echo "Error: GraphQL mutation failed for issue #${issue_number}; tracker '${field_name}' not updated." >&2
      workflow_print_captured_gh_stderr
      return 1
    fi
    echo "Warning: GraphQL mutation failed for issue #${issue_number}; tracker '${field_name}' not updated."
    workflow_print_captured_gh_stderr
  fi
}

# update_tracker_priority_best_effort <issue_number> <priority_value>
#
# Update for the GitHub Projects Priority field. Resolves <priority_value>
# against the project's actual Priority field options (see
# workflow_github_project_named_field_json) — there is no hardcoded alias
# table. Priority is always explicitly set by add-backlog-item.sh (either
# user-supplied via --priority, or defaulted), so an unresolvable value is a
# hard error (non-zero return) whenever the tracker provider and project are
# configured — see update_tracker_named_field_best_effort's "required" mode.
# When the provider/project genuinely does not apply, this remains
# best-effort (returns 0), matching update_tracker_named_field_best_effort.
update_tracker_priority_best_effort() {
  local issue_number="$1"
  local priority_value="$2"
  update_tracker_named_field_best_effort "$issue_number" "Priority" "$priority_value" "required"
}

# update_tracker_size_best_effort <issue_number> <size_value>
#
# Update for the GitHub Projects Size field. Valid values: XS, S, M, L, XL.
# Size is always explicitly requested by add-backlog-item.sh (only called
# when --size was passed), so — matching update_tracker_priority_best_effort's
# rationale — an unresolvable value or failed write is a hard error (non-zero
# return) whenever the tracker provider and project are configured (issue
# #1778: this previously always returned 0, so a dropped Size write was
# indistinguishable from success). When the provider/project genuinely does
# not apply, this remains best-effort (returns 0), matching
# update_tracker_named_field_best_effort.
update_tracker_size_best_effort() {
  local issue_number="$1"
  local size_value="$2"
  update_tracker_named_field_best_effort "$issue_number" "Size" "$size_value" "required"
}

# --- Exhaustive open-issue / project-item reads (#1804) ---------------------
#
# `gh issue list --limit N` and `gh project item-list --limit N` are fetch
# caps, not exhaustive queries: gh paginates internally only up to N records
# and silently drops the rest. The two helpers below re-issue the read with a
# larger cap until the result is provably complete, up to a deliberately
# chosen hard bound (WORKFLOW_GH_LIST_MAX_RECORDS). Past that bound they
# refuse to return a partial list (exit 3) rather than silently truncating.
#
# The first request always uses the historical 1000-record cap, so a
# repository or board below that size still costs exactly one request.
WORKFLOW_GH_LIST_INITIAL_RECORDS=1000
WORKFLOW_GH_LIST_MAX_RECORDS=64000

# _workflow_gh_list_next_limit <current-limit> [<reported-total>]
#
# Prints the next fetch cap: double the current cap, or the reported total
# when that is known and larger — always clamped to
# WORKFLOW_GH_LIST_MAX_RECORDS.
_workflow_gh_list_next_limit() {
  local current="$1" total="${2:-}" next
  next=$((current * 2))
  case "$total" in
    ''|*[!0-9]*) ;;
    *) [ "$total" -gt "$next" ] && next="$total" ;;
  esac
  [ "$next" -gt "$WORKFLOW_GH_LIST_MAX_RECORDS" ] && next="$WORKFLOW_GH_LIST_MAX_RECORDS"
  printf '%s\n' "$next"
}

# workflow_gh_list_open_issues_exhaustive <owner/repo>
#
# Prints every open issue of <owner/repo> as the JSON array produced by
# `gh issue list --json number,title,labels,createdAt,url`.
#
# Completeness rule: a response shorter than the requested cap is complete
# (gh stopped because the repository ran out of open issues). A response
# exactly as long as the cap may be truncated, so the read is repeated with a
# doubled cap.
#
# Exit codes:
#   0 — complete; stdout is gh's response (may be blank — callers that must
#       distinguish blank from "no open issues" validate it themselves)
#   1 — gh failed
#   2 — the response is not blank and not a JSON array
#   3 — still possibly truncated at WORKFLOW_GH_LIST_MAX_RECORDS; nothing printed
workflow_gh_list_open_issues_exhaustive() {
  local repo_slug="$1"
  local limit="$WORKFLOW_GH_LIST_INITIAL_RECORDS" out count

  while :; do
    if ! out="$(gh issue list --repo "$repo_slug" --state open --limit "$limit" --json number,title,labels,createdAt,url 2>/dev/null)"; then
      return 1
    fi
    if [ -z "$out" ]; then
      return 0
    fi
    if ! count="$(printf '%s' "$out" | jq -er 'if type == "array" then length else error("not an array") end' 2>/dev/null)"; then
      return 2
    fi
    if [ "$count" -lt "$limit" ]; then
      printf '%s\n' "$out"
      return 0
    fi
    if [ "$limit" -ge "$WORKFLOW_GH_LIST_MAX_RECORDS" ]; then
      return 3
    fi
    limit="$(_workflow_gh_list_next_limit "$limit")"
  done
}

# workflow_gh_project_items_exhaustive <project-number> <owner> [<query>]
#
# Prints every item of a GitHub Project as the JSON object produced by
# `gh project item-list --format json` (optionally filtered by <query>).
#
# Completeness rule: gh reports the (query-filtered) board size as the
# top-level `totalCount` — verified against a live
# `gh project item-list --format json` call for #1804 (a full fetch returned
# exactly totalCount items, filtered and unfiltered). When totalCount is
# present it alone decides completeness: the response is complete once it
# holds totalCount items, and a response shorter than both the cap and
# totalCount is incomplete (exit 3), never accepted. Only when totalCount is
# absent does the issue read's shorter-than-cap rule apply.
#
# Exit codes:
#   0 — complete; stdout is gh's response
#   1 — gh failed
#   2 — the response is not a JSON object with an `items` array
#   3 — incomplete: still truncated at WORKFLOW_GH_LIST_MAX_RECORDS, or gh
#       returned fewer items than its own totalCount; nothing printed
workflow_gh_project_items_exhaustive() {
  local project_number="$1" owner="$2" query="${3:-}"
  local limit="$WORKFLOW_GH_LIST_INITIAL_RECORDS" out counts count total
  local -a query_args=()

  if [ -n "$query" ]; then
    query_args=(--query "$query")
  fi

  while :; do
    if ! out="$(gh project item-list "$project_number" --owner "$owner" --limit "$limit" --format json ${query_args[@]+"${query_args[@]}"} 2>/dev/null)"; then
      return 1
    fi
    if ! counts="$(printf '%s' "$out" | jq -er 'if type == "object" and (.items | type) == "array" then "\(.items | length) \(.totalCount // "")" else error("not an item list") end' 2>/dev/null)"; then
      return 2
    fi
    count="${counts%% *}"
    total="${counts#* }"
    case "$total" in
      ''|*[!0-9]*) total="" ;;
    esac
    if [ -n "$total" ]; then
      # gh reported the board size: that alone decides completeness.
      if [ "$count" -ge "$total" ]; then
        printf '%s\n' "$out"
        return 0
      fi
      # gh stopped short of its own reported total although the cap
      # allowed more — a larger cap cannot help; refuse the partial list.
      if [ "$count" -lt "$limit" ]; then
        return 3
      fi
    elif [ "$count" -lt "$limit" ]; then
      printf '%s\n' "$out"
      return 0
    fi
    if [ "$limit" -ge "$WORKFLOW_GH_LIST_MAX_RECORDS" ]; then
      return 3
    fi
    limit="$(_workflow_gh_list_next_limit "$limit" "$total")"
  done
}

# jq definitions shared by every project-item -> open-issue join (#1804).
#
# Issue numbers are unique only within one repository; an organization-owned
# project can span several repositories, so a join by .content.number alone
# can attach a foreign repository's board item to this repository's open
# issue of the same number. item_repo_slug($item) resolves the item's own
# repository from the live `gh project item-list --format json` content
# schema — `content.repository` is "owner/repo" (verified live for #1804) —
# falling back to the owner/repo segment of `content.url`, and lowercases it
# (GitHub owner/repo names are case-insensitive). A legacy URL-form
# `content.repository` is also accepted. It yields "" when neither field
# identifies a repository (for example a draft issue); callers must treat ""
# as NOT this repository — the join fails closed.
# shellcheck disable=SC2016  # jq program text, not shell expansion
WORKFLOW_PROJECT_ITEM_REPO_JQ_DEFS='
  def item_repo_slug($item):
    ( ($item.content.repository // "") | if type == "string" then . else "" end
      | sub("^https?://[^/]+/"; "") | sub("/+$"; "") ) as $repo
    | ( ($item.content.url // "") | if type == "string" then . else "" end ) as $url
    | ( if $repo != "" then $repo
        else (( $url | capture("^https?://[^/]+/(?<slug>[^/]+/[^/]+)/") | .slug ) // "")
        end )
    | ascii_downcase;

  def same_repo_item($item; $repoSlug):
    item_repo_slug($item) as $slug
    | $slug != "" and $slug == ($repoSlug | ascii_downcase);

  # Open issues keyed by number, so the join is one lookup per board item
  # rather than a scan of every open issue.
  def issue_index:
    map(select(.number != null) | {key: (.number | tostring), value: .})
    | from_entries;
'

# workflow_json_to_tmpfile <json> — writes <json> to a new temp file and
# prints its path. Large JSON (tens of thousands of open issues) must reach
# jq through a file (--slurpfile), never as a single --argjson argument:
# one argument that large exceeds the OS argument-size limit and jq fails
# with "Argument list too long" (#1804). printf is a shell builtin, so it
# is not subject to that limit. The caller removes the file.
workflow_json_to_tmpfile() {
  local json="$1" tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/workflow-json.XXXXXX")" || return 1
  if ! printf '%s' "$json" > "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  printf '%s\n' "$tmp"
}

# list_open_workflow_type_issues [config_file]
#
# Prints a JSON array of open GitHub issues whose project Type is Workflow.
# Discovery is intentionally open-issues-first, then one project item-list
# cross-reference, so callers avoid per-item full-board scans.
#
# `gh project item-list --format json` derives each item's field keys from
# the field's display name, lowercasing only the first character (for
# example "Custom Type" -> "custom Type", "Type" -> "type"). Because "Type"
# is a reserved GitHub Projects field name, no conforming board can actually
# name its classification field "Type" — so this resolves the same lookup
# order as workflow_github_project_type_field_json:
# issue_tracker.custom_fields.type_field, then "Custom Type", "CustomType",
# then "Type", each converted to its gh item-list key.
#
# When none of those keys appear anywhere in the item-list payload, an
# empty result is indistinguishable from "nothing open" versus "the Type
# field could not be read" — this prints a distinct stderr warning for that
# case so callers (and humans reading release-gate output) are not silently
# fooled by a false-green `[]`.
#
# [config_file] selects the config source as in get_tracker_status_for_issue.
list_open_workflow_type_issues() {
  local config_file="${1:-}"
  local project_number owner open_issues project_items repo_owner repo_name repo_slug
  local _lowti_preferred_field _lowti_candidate_keys_json _lowti_result_json
  local _lowti_matched_keys _lowti_results _lowti_item_keys_display _lowti_candidate_display
  local _lowti_item_count

  local _lowti_provider
  _lowti_provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw "$config_file")")"
  if [ "$_lowti_provider" != "github_projects" ]; then
    printf '[]\n'
    return 0
  fi

  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number "$config_file")}"
  if [ -z "$project_number" ]; then
    echo "Warning: GITHUB_PROJECT_NUMBER not set and no project_number in .ai-dev-workflow.yaml; cannot discover Workflow Type issues." >&2
    printf '[]\n'
    return 0
  fi
  case "$project_number" in
    *[!0-9]*)
      echo "Warning: project number '${project_number}' is not numeric; cannot discover Workflow Type issues." >&2
      printf '[]\n'
      return 0
      ;;
  esac

  owner="$(workflow_resolve_github_project_owner)"
  if [ -z "$owner" ]; then
    owner="$(workflow_resolve_github_repo_owner)"
  fi
  if [ -z "$owner" ]; then
    echo "Warning: could not resolve GitHub Project owner; cannot discover Workflow Type issues." >&2
    printf '[]\n'
    return 0
  fi

  repo_owner="$(workflow_resolve_github_repo_owner)"
  repo_name="$(workflow_resolve_github_repo_name)"
  if [ -z "$repo_owner" ] || [ -z "$repo_name" ]; then
    echo "Warning: could not resolve GitHub repository; cannot discover Workflow Type issues." >&2
    printf '[]\n'
    return 0
  fi
  repo_slug="${repo_owner}/${repo_name}"

  local _lowti_read_rc=0
  open_issues="$(workflow_gh_list_open_issues_exhaustive "$repo_slug")" || _lowti_read_rc=$?
  case "$_lowti_read_rc" in
    0) ;;
    3)
      echo "Warning: more than ${WORKFLOW_GH_LIST_MAX_RECORDS} open GitHub issues; refusing a truncated list, cannot discover Workflow Type issues." >&2
      printf '[]\n'
      return 0
      ;;
    *)
      echo "Warning: failed to list open GitHub issues; cannot discover Workflow Type issues." >&2
      printf '[]\n'
      return 0
      ;;
  esac
  if [ -z "$open_issues" ]; then
    printf '[]\n'
    return 0
  fi

  _lowti_read_rc=0
  project_items="$(workflow_gh_project_items_exhaustive "$project_number" "$owner")" || _lowti_read_rc=$?
  case "$_lowti_read_rc" in
    0) ;;
    2)
      echo "Warning: failed to parse GitHub Project items while discovering Workflow Type issues." >&2
      printf '[]\n'
      return 0
      ;;
    3)
      echo "Warning: GitHub Project ${project_number} item list is incomplete (more than ${WORKFLOW_GH_LIST_MAX_RECORDS} items, or fewer items than its reported totalCount); refusing a truncated list, cannot discover Workflow Type issues." >&2
      printf '[]\n'
      return 0
      ;;
    *)
      echo "Warning: failed to list GitHub Project items; cannot discover Workflow Type issues." >&2
      printf '[]\n'
      return 0
      ;;
  esac

  _lowti_preferred_field="$(workflow_issue_tracker_custom_field type_field "${config_file:-$(workflow_effective_config_file || true)}")"
  _lowti_candidate_keys_json="$(_workflow_lowti_candidate_keys_json "$_lowti_preferred_field")"

  # Open issues reach jq through a file, never one --argjson argument, which
  # would exceed the OS argument-size limit for large repositories (#1804).
  local _lowti_open_file _lowti_join_rc=0
  if ! _lowti_open_file="$(workflow_json_to_tmpfile "$open_issues")"; then
    echo "Warning: could not stage open GitHub issues for the project join; cannot discover Workflow Type issues." >&2
    printf '[]\n'
    return 0
  fi

  # Join by (repository, number), never by number alone — see
  # WORKFLOW_PROJECT_ITEM_REPO_JQ_DEFS (#1804).
  _lowti_result_json="$(printf '%s' "$project_items" | jq --slurpfile openDocs "$_lowti_open_file" --argjson candidate_keys "$_lowti_candidate_keys_json" --arg repoSlug "$repo_slug" "$WORKFLOW_PROJECT_ITEM_REPO_JQ_DEFS"'
    def terminal($status):
      ($status // "") as $s
      | ($s == "Done" or $s == "Merged" or $s == "Released" or $s == "Cancelled");

    def item_type($item):
      ( [ $candidate_keys[] as $k | ($item[$k] // "") ] | map(select(. != "")) | first ) // "";

    ($openDocs[0] | issue_index) as $openByNumber
    | ( [ .items[] | keys[] ] | unique ) as $item_keys
    | ( [ $candidate_keys[] | select(. as $k | $item_keys | index($k) != null) ] ) as $matched_keys
    | {
        matched_keys: $matched_keys,
        item_keys: $item_keys,
        item_count: (.items | length),
        results: [ .items[]
          | select(item_type(.) == "Workflow")
          | . as $item
          | select(same_repo_item($item; $repoSlug))
          | ($openByNumber[($item.content.number | tostring)] // empty) as $issue
          | select(terminal($item.status) | not)
          | {
              number: $issue.number,
              title: $issue.title,
              url: $issue.url,
              createdAt: $issue.createdAt,
              status: ($item.status // ""),
              priority: ($item.priority // ""),
              type: (item_type($item))
            }
        ]
      }
  ' 2>/dev/null)" || _lowti_join_rc=$?
  rm -f "$_lowti_open_file"
  if [ "$_lowti_join_rc" -ne 0 ]; then
    echo "Warning: failed to parse GitHub Project items while discovering Workflow Type issues." >&2
    printf '[]\n'
    return 0
  fi

  _lowti_matched_keys="$(printf '%s' "$_lowti_result_json" | jq -c '.matched_keys' 2>/dev/null)"
  _lowti_results="$(printf '%s' "$_lowti_result_json" | jq -c '.results' 2>/dev/null)"
  _lowti_item_count="$(printf '%s' "$_lowti_result_json" | jq -r '.item_count' 2>/dev/null)"

  if [ "$_lowti_matched_keys" = "[]" ] && [ "${_lowti_item_count:-0}" -gt 0 ] 2>/dev/null; then
    _lowti_item_keys_display="$(printf '%s' "$_lowti_result_json" | jq -r '.item_keys | join(", ")' 2>/dev/null)"
    _lowti_candidate_display="$(printf '%s' "$_lowti_candidate_keys_json" | jq -r 'join(", ")' 2>/dev/null)"
    echo "Warning: none of the expected Type field keys (${_lowti_candidate_display}) were found on gh project item-list items (keys present: ${_lowti_item_keys_display}). Cannot distinguish 'no open Workflow items' from 'Type field unreadable' — verify issue_tracker.custom_fields.type_field or the project's Custom Type / Type field name." >&2
  fi

  printf '%s\n' "${_lowti_results:-[]}"
}

# _workflow_lowti_candidate_keys_json <preferred_field_name>
#
# Builds the ordered, de-duplicated JSON array of gh project item-list keys
# to check for the Type field value, honoring the same lookup order as
# workflow_github_project_type_field_json: preferred field name (from
# issue_tracker.custom_fields.type_field), then "Custom Type", "CustomType",
# then "Type". Each field display name is converted to its gh item-list key
# by lowercasing only the first character.
_workflow_lowti_candidate_keys_json() {
  local preferred_field="$1"
  local -a names=("$preferred_field" "Custom Type" "CustomType" "Type")
  local -a keys=()
  local name key first rest existing dup

  for name in "${names[@]}"; do
    [ -z "$name" ] && continue
    first="$(printf '%s' "${name:0:1}" | tr '[:upper:]' '[:lower:]')"
    rest="${name:1}"
    key="${first}${rest}"
    dup=0
    for existing in ${keys[@]+"${keys[@]}"}; do
      if [ "$existing" = "$key" ]; then
        dup=1
        break
      fi
    done
    [ "$dup" -eq 0 ] && keys+=("$key")
  done

  if [ "${#keys[@]}" -eq 0 ]; then
    printf '[]'
    return 0
  fi
  printf '%s\n' "${keys[@]}" | jq -R . | jq -sc .
}

# workflow_repo_is_framework_template <directory>
#
# True when the origin remote of the repository holding <directory> is the
# framework template itself. template.is_template is not used: a repository
# created from the template inherits it. The host must be GitHub, or an SSH
# alias that `ssh -G` (a local configuration read) resolves to GitHub, so a
# same-named mirror elsewhere is not mistaken for the template.
workflow_repo_is_framework_template() {
  local remote host path ssh_form=false
  remote="$(git -C "$1" config --get remote.origin.url 2>/dev/null)" || return 1
  remote="${remote%/}"
  remote="${remote%.git}"
  case "$remote" in
    *://*)
      case "$remote" in ssh://* | git+ssh://*) ssh_form=true ;; esac
      host="${remote#*://}"
      host="${host%%/*}"
      path="${remote#*://*/}"
      ;;
    *:*)
      ssh_form=true
      host="${remote%%:*}"
      path="${remote#*:}"
      ;;
    *) return 1 ;;
  esac
  host="${host##*@}"
  host="${host%%:*}"
  [ "$(printf '%s' "$path" | tr '[:upper:]' '[:lower:]')" = "lhpaul/ai-dev-framework-template" ] || return 1
  case "$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')" in
    github.com | ssh.github.com) return 0 ;;
    "") return 1 ;;
  esac
  [ "$ssh_form" = true ] || return 1
  case "$(ssh -G -- "$host" 2>/dev/null | sed -n 's/^hostname //p')" in
    github.com | ssh.github.com) return 0 ;;
    *) return 1 ;;
  esac
}

# workflow_inherited_development_folder <development-folder-path>
#
# True when the folder is one of the template's own development folders seen
# from any other repository (#2308). Its issue numbers belong to the template,
# so it is evidence for nothing there.
workflow_inherited_development_folder() {
  local path="${1%/}" list line
  list="$(workflow_script_dir)/template-development-folders.txt"
  [ -f "$list" ] && [ -d "$path" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$line" = "${path##*/}" ]; then
      if workflow_repo_is_framework_template "$path"; then
        return 1
      fi
      return 0
    fi
  done < "$list"
  return 1
}

# extract_github_issue_number <development-folder-path>
#
# Extracts the GitHub issue number from the spec or plan markdown files in a
# development folder.  Looks for lines matching:
#   **Issue**: #NNN
#   **Issue**: [#NNN](...)
# and also tries the folder slug prefix pattern (e.g. "291-some-slug" -> 291).
#
# Prints the bare numeric issue number, or an empty string when not found, or
# when the folder was inherited from the template (#2308).
#
# Relocated verbatim from workflow-batch-plan.sh (#1583) so
# framework-mode-backlog-type-gate.sh's single-item folder resolution can
# reuse the same mapping without a second convention.
extract_github_issue_number() {
  local dev_path="$1"
  local doc_files=() issue_number="" line f slug
  local issue_pattern='^\*\*Issue\*\*:[[:space:]]*\[?#([0-9]+)'

  if workflow_inherited_development_folder "$dev_path"; then
    printf '\n'
    return 0
  fi

  while IFS= read -r f; do
    doc_files+=("$f")
  done < <(find "$dev_path" -maxdepth 1 -name '*.md' | sort)

  # Keep sorted-document/first-complete-line precedence. Bash's ERE matcher
  # avoids launching grep (and a pipeline) for every line of every document.
  # ${arr[@]+"${arr[@]}"}: an empty array under `set -u` is an unbound-variable
  # error in bash 3.2 (macOS /bin/bash); bash 4.4+ treats it as empty.
  for f in ${doc_files[@]+"${doc_files[@]}"}; do
    while IFS= read -r line; do
      if [[ "$line" =~ $issue_pattern ]]; then
        issue_number="${BASH_REMATCH[1]}"
        break 2
      fi
    done < "$f"
  done

  if [ -z "$issue_number" ]; then
    slug="$(basename "$dev_path")"
    if [[ "$slug" =~ ^[0-9]{14}_(.*)$ ]]; then
      slug="${BASH_REMATCH[1]}"
    fi
    if [[ "$slug" =~ ^([0-9]+)- ]]; then
      issue_number="${BASH_REMATCH[1]}"
    fi
  fi

  printf '%s' "${issue_number:-}"
}

# _workflow_ere_escape <string>
#
# Escape a string for use in an extended regular expression. Shared by the
# branch/PR evidence helpers below.
_workflow_ere_escape() {
  printf '%s\n' "$1" | sed 's/[]\.^$*+?{}()|[\]/\\&/g'
}

# workflow_branch_ref_evidence <issue_number>
#
# Probes LOCAL (refs/heads/) and REMOTE (refs/remotes/origin/) refs for a
# live spec/implementation-plan/feature/fix/refactor/hotfix branch keyed to
# <issue_number>, using the existing branch-name convention
# (workflow-next-action.sh:102 — ^(feature|fix|refactor|hotfix)/([A-Za-z]{2,8}-)?([0-9]+)($|-))
# widened two ways (codex-github findings, #1583):
#   1. To the canonical alphanumeric team-prefix grammar
#      (validate-workflow-branch-name.sh:30 — [A-Za-z][A-Za-z0-9]{0,7}-, e.g.
#      "AB2-"), which workflow-next-action.sh's own letters-only regex does
#      not accept even though the branch guard does.
#   2. To include spec/ and implementation-plan/ prefixes, so a Workflow-
#      typed item whose spec or plan is still an open PR (not yet merged,
#      so no local development folder exists) is not read as "no evidence"
#      and incorrectly stopped/held. run-epic-scope-resolver.sh's own PR
#      selection regex (:397, :411) already matches these two prefixes.
# A single `git show-ref` invocation already lists both namespaces, so
# covering both costs nothing (#1583) — unlike workflow-next-action.sh's
# origin-only probe, which misses a branch that has been cut but not pushed.
# Prints one of: present | none | unavailable.
workflow_branch_ref_evidence() {
  local issue_number="$1"
  local show_ref_output prefix ref status

  if show_ref_output="$(git show-ref 2>/dev/null)"; then
    :
  else
    status=$?
    if [ "$status" -eq 1 ]; then
      printf 'none\n'
      return 0
    fi
    printf 'unavailable\n'
    return 0
  fi

  for prefix in spec implementation-plan feature feat fix refactor hotfix; do
    while IFS= read -r ref; do
      [ -z "$ref" ] && continue
      if grep -qE "^([A-Za-z][A-Za-z0-9]{0,7}-)?${issue_number}(-|\$)" <<<"$ref"; then
        printf 'present\n'
        return 0
      fi
    done < <(printf '%s\n' "$show_ref_output" | sed -n "s|.*refs/heads/${prefix}/||p; s|.*refs/remotes/origin/${prefix}/||p")
  done
  printf 'none\n'
}

# workflow_branch_pr_evidence_from_json <issue_number> <pull_requests_json>
#
# Given a `{open: [...], merged: [...]}` object (the shape
# run-epic-scope-resolver.sh already emits per item), reports whether any PR
# headRefName matches an implementation branch for <issue_number>. Used by
# the single-item caller, which already holds this JSON in its resolved
# scope and should not make an extra `gh` call for it. Prints one of:
# present | none | unavailable.
workflow_branch_pr_evidence_from_json() {
  local issue_number="$1" prs_json="$2" count
  if [ -z "$prs_json" ] || [ "$prs_json" = "null" ]; then
    printf 'unavailable\n'
    return 0
  fi
  if ! count="$(printf '%s\n' "$prs_json" | jq -r --arg issue "$issue_number" '
    ((.open // []) + (.merged // []))
    | map(.headRefName // "")
    | map(select(test("^(spec|implementation-plan|feature|feat|fix|refactor|hotfix)/([A-Za-z][A-Za-z0-9]{0,7}-)?" + $issue + "(-|$)")))
    | length
  ' 2>/dev/null)"; then
    printf 'unavailable\n'
    return 0
  fi
  if [ "${count:-0}" -gt 0 ] 2>/dev/null; then
    printf 'present\n'
  else
    printf 'none\n'
  fi
}

# workflow_gh_pr_evidence <issue_number> <state: open|merged> [github_repo]
#
# Runs `gh pr list --state <state>` and reports whether any PR head matches
# an implementation branch for <issue_number>. Used by the scan caller,
# which retains only tracker status (not a pre-fetched PR list) per item.
#
# Bounded, not exhaustive: `--limit` caps the number of most-recent PRs
# fetched (`gh pr list --help`: "Maximum number of items to fetch" — it does
# not search beyond the cap), so a `merged` PR older than the cap is
# invisible to this probe and reads as `none` (codex-github finding, #1583).
# 1000 matches this codebase's other bounded tracker reads
# (list_open_workflow_type_issues's `issue list --limit 1000`) and is not a
# full fix — a genuinely exhaustive search would need a head-ref-scoped
# GitHub search query, which is a larger change out of this item's scope.
# Prints one of: present | none | unavailable.
workflow_gh_pr_evidence() {
  local issue_number="$1" state="$2" github_repo="${3:-}"
  local prs_json count

  if ! gh_available; then
    printf 'unavailable\n'
    return 0
  fi
  if [ -n "$github_repo" ]; then
    if ! prs_json="$(gh pr list --repo "$github_repo" --state "$state" --limit 1000 --json headRefName 2>/dev/null)"; then
      printf 'unavailable\n'
      return 0
    fi
  else
    if ! prs_json="$(gh pr list --state "$state" --limit 1000 --json headRefName 2>/dev/null)"; then
      printf 'unavailable\n'
      return 0
    fi
  fi
  if ! count="$(printf '%s\n' "$prs_json" | jq -r --arg issue "$issue_number" '
    [ .[] | (.headRefName // "") | select(test("^(spec|implementation-plan|feature|feat|fix|refactor|hotfix)/([A-Za-z][A-Za-z0-9]{0,7}-)?" + $issue + "(-|$)")) ] | length
  ' 2>/dev/null)"; then
    printf 'unavailable\n'
    return 0
  fi
  if [ "${count:-0}" -gt 0 ] 2>/dev/null; then
    printf 'present\n'
  else
    printf 'none\n'
  fi
}

# workflow_branch_pr_evidence <issue_number> [github_repo]
#
# Scan-path combiner: live branch (both ref namespaces) + open PR + merged
# PR. `present` outranks `unavailable`, which outranks `none` — finding work
# is conclusive, and a probe that could not run must not silently read as
# "no work" (#1583). Prints one of: present | none | unavailable.
workflow_branch_pr_evidence() {
  local issue_number="$1" github_repo="${2:-}"
  local ref_evidence open_evidence merged_evidence any_unavailable=0

  ref_evidence="$(workflow_branch_ref_evidence "$issue_number")"
  if [ "$ref_evidence" = "present" ]; then
    printf 'present\n'
    return 0
  fi
  [ "$ref_evidence" = "unavailable" ] && any_unavailable=1

  open_evidence="$(workflow_gh_pr_evidence "$issue_number" "open" "$github_repo")"
  if [ "$open_evidence" = "present" ]; then
    printf 'present\n'
    return 0
  fi
  [ "$open_evidence" = "unavailable" ] && any_unavailable=1

  merged_evidence="$(workflow_gh_pr_evidence "$issue_number" "merged" "$github_repo")"
  if [ "$merged_evidence" = "present" ]; then
    printf 'present\n'
    return 0
  fi
  [ "$merged_evidence" = "unavailable" ] && any_unavailable=1

  if [ "$any_unavailable" -eq 1 ]; then
    printf 'unavailable\n'
  else
    printf 'none\n'
  fi
}

# workflow_branch_pr_evidence_single_item <issue_number> <tracker_read_deferred> <pull_requests_json> [pr_evidence_unavailable]
#
# Single-item-path combiner: live branch (both ref namespaces, local `git
# show-ref`, no API call) + the PR evidence already carried in the resolved
# scope JSON. Costs no extra tracker/API call, per #1583's tracker-read-cost
# accounting. A deferred (Linear placeholder) scope is always `unavailable`.
# <pr_evidence_unavailable> is the scope item's `prEvidenceUnavailable` value
# (#1805): when `true`, the resolver's PR lookup could not complete, so an
# empty PR list reads as `unavailable` rather than `none`. A matching PR still
# reads as `present`. Omitted or any other value keeps the prior behavior.
# Prints one of: present | none | unavailable.
workflow_branch_pr_evidence_single_item() {
  local issue_number="$1" tracker_read_deferred="$2" prs_json="$3"
  local pr_evidence_unavailable="${4:-false}"
  local ref_evidence json_evidence

  if [ "$tracker_read_deferred" = "true" ]; then
    printf 'unavailable\n'
    return 0
  fi

  ref_evidence="$(workflow_branch_ref_evidence "$issue_number")"
  if [ "$ref_evidence" = "present" ]; then
    printf 'present\n'
    return 0
  fi

  json_evidence="$(workflow_branch_pr_evidence_from_json "$issue_number" "$prs_json")"
  if [ "$json_evidence" = "present" ]; then
    printf 'present\n'
    return 0
  fi
  if [ "$pr_evidence_unavailable" = "true" ]; then
    json_evidence="unavailable"
  fi

  if [ "$ref_evidence" = "unavailable" ] || [ "$json_evidence" = "unavailable" ]; then
    printf 'unavailable\n'
  else
    printf 'none\n'
  fi
}

# Branch-name patterns shared by run-epic-scope-resolver.sh and the /run-item
# expected-risk evidence step (#1449). Moved here unchanged from the resolver
# so both use one definition.
#
# Optional team prefix between kind and issue id, matching
# run-nested-artifact-guard.sh branch_matches_issue (e.g. ENG-, AB12-, lh-).
# Kept as a jq/ERE fragment so head-search and base-scan filters stay aligned.
# shellcheck disable=SC2034 # consumed by scripts that source this library
HEAD_REF_TEAM_PREFIX_RE='(([A-Z][A-Z0-9]{1,7}|[a-z][a-z0-9])-)?'

# Implementation branch kinds. feat/ is the feature/ alias (#1401), mirroring
# branch_prefix(); a jq/ERE fragment because the resolver's filters run inside
# jq and cannot call the shell helper (#2223). This is the implementation
# subset that counts as a merged implementation.
# shellcheck disable=SC2034 # consumed by scripts that source this library
HEAD_REF_IMPL_KIND_RE='(feature|feat|fix|refactor|hotfix)'

# workflow_is_plan_document_path <path>
#
# True when path is an implementation-plan document under docs/specs/developments/.
# Shared by check-documentation-stage-alignment.sh and local-ai-reviewer.sh (#1655).
workflow_is_plan_document_path() {
  local path="$1"
  [[ "$path" =~ ^docs/specs/developments/.+/2_.+_implementation-plan(\.doc)?\.md$ ]]
}

# ---------------------------------------------------------------------------
# /run-item expected merge risk evidence (#1449)
# ---------------------------------------------------------------------------

# workflow_expected_risk_call [--stdin-file <file>] <deadline> <output-file> <argv>...
#
# Runs one external command of the expected-risk evidence step with a hard
# deadline (absolute epoch seconds). The command is an ordinary child of this
# shell: same process group, no new session, so the bounded prelude's
# supervisor still reaches it. Its stdout goes to <output-file> (a regular
# file, never a pipe), its stderr is discarded and its stdin is /dev/null or
# the --stdin-file. Returns the command's status, except: 124 only when the
# deadline expired (the command and its descendants are SIGKILLed first), 1 for
# a command's own 124 or death by signal, 127 when it cannot start.
#
# Timeout cleanup (#2359) signals single pids, never the process group, which
# also holds the prelude, and kills only pids proven to descend from the
# command. Each process listing shows the whole tree, which is frozen at once;
# listings repeat until one shows nothing new. A child of a process that was
# already frozen is safe to kill: that parent can neither fork nor reap, so the
# pid cannot be reused. Any other descendant is killed only after a later
# listing shows it again while frozen, when it can no longer exit; otherwise it
# is resumed and left alone. A descendant whose own parent already exited is
# recognized by a random id that the command gets in its environment and every
# descendant inherits. It is missed when it cleared its environment or when ps
# hides it (macOS system binaries). The cleanup is bounded to about 4 seconds:
# with a `ps` that is unusable or too slow for two listings in 3 seconds, only
# what was proven by then is killed. SIGTERM or SIGINT during the cleanup still
# kills that, if the supervisor's grace period leaves time.
workflow_expected_risk_call() {
  local stdin_file="" deadline out src status
  if [ "${1:-}" = "--stdin-file" ]; then
    stdin_file="${2:?workflow_expected_risk_call: --stdin-file requires a file}"
    shift 2
  fi
  deadline="${1:?workflow_expected_risk_call: deadline required}"
  out="${2:?workflow_expected_risk_call: output file required}"
  shift 2
  [ "$#" -gt 0 ] || return 2
  IFS= read -r -d '' src <<'PY_EXPECTED_RISK_CALL' || true
import os
import signal
import subprocess
import sys
import time
import uuid


def send(pid, sig):
    try:
        os.kill(pid, sig)
        return True
    except OSError:
        return False


def processes(mark, timeout):
    # {pid: (ppid, carries the mark)}; empty when ps is unusable. The listing
    # holds environments: only the mark is looked up and nothing is printed.
    try:
        listing = subprocess.run(["ps", "axeww", "-o", "pid=,ppid=,command="],
                                 stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                 stderr=subprocess.DEVNULL, timeout=timeout, check=True).stdout
    except (OSError, subprocess.SubprocessError):
        return {}
    rows = {}
    for line in listing.splitlines():
        try:
            pid, ppid = map(int, line.split(None, 2)[:2])
        except ValueError:
            continue
        rows[pid] = (ppid, mark.encode() in line)
    return rows


def freeze_tree(tree, unproven, mark):
    # tree: pids that are safe to kill. unproven: frozen pids that a later
    # listing still has to show again.
    limit = time.monotonic() + 3
    while time.monotonic() < limit:
        # Every pass repeats the freeze, in case something sent a SIGCONT.
        for pid in tree + unproven:
            send(pid, signal.SIGSTOP)
        frozen = set(tree + unproven)
        rows = processes(mark, max(0.1, limit - time.monotonic()))
        if not rows:
            break
        found = True
        while found:
            found = [pid for pid, (ppid, marked) in rows.items() if pid not in tree
                     and (ppid in tree and ppid in frozen or marked and pid in unproven)]
            tree += found
        for pid in unproven:
            if pid not in tree:  # It exited: the pid may be someone else's now.
                send(pid, signal.SIGCONT)
        unproven.clear()
        found = True
        while found:
            found = [pid for pid, (ppid, marked) in rows.items()
                     if pid not in tree and pid not in unproven
                     and (marked or ppid in tree or ppid in unproven)]
            unproven += found
        # Now, not after the next check of the limit.
        for pid in tree + unproven:
            send(pid, signal.SIGSTOP)
        if not unproven and frozen.issuperset(tree):
            break


def stop_tree(root, mark):
    tree, unproven = [root], []
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda signum, _frame: sys.exit(128 + signum))
    try:
        freeze_tree(tree, unproven, mark)
    finally:
        try:
            for sig in (signal.SIGTERM, signal.SIGINT):
                signal.signal(sig, signal.SIG_IGN)
        finally:  # Also when a signal arrives before it is ignored.
            # Children before parents: each parent still holds its child's pid.
            for pid in reversed(tree):
                send(pid, signal.SIGKILL)
            for pid in unproven:  # Never confirmed: do not leave it frozen.
                send(pid, signal.SIGCONT)
    return tree[1:]


deadline, out, stdin_file, argv = float(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]
mark = str(uuid.uuid4())
if deadline - time.time() <= 0:
    sys.exit(124)
try:
    stdin = open(stdin_file, "rb") if stdin_file else subprocess.DEVNULL
except OSError:
    sys.exit(127)
with open(out, "wb") as output:
    try:
        proc = subprocess.Popen(argv, stdin=stdin, stdout=output,
                                stderr=subprocess.DEVNULL, start_new_session=False,
                                env=dict(os.environ, WORKFLOW_RISK_CALL_ID=mark))
    except OSError:
        sys.exit(127)
    try:
        status = proc.wait(timeout=max(0, deadline - time.time()))
    except subprocess.TimeoutExpired:
        descendants = stop_tree(proc.pid, mark)  # Our own unreaped child.
        proc.wait()
        # Descendants are reaped by init, not here: wait until they are gone.
        limit = time.monotonic() + 1
        while time.monotonic() < limit and any(send(pid, 0) for pid in descendants):
            time.sleep(0.02)
        sys.exit(124)
sys.exit(1 if status < 0 or status == 124 else status)
PY_EXPECTED_RISK_CALL
  status=0
  python3 -I -c "$src" "$deadline" "$out" "$stdin_file" "$@" </dev/null >/dev/null 2>&1 || status=$?
  return "$status"
}

# Characters a path or ref may hold before it is placed in a GitHub API path.
# Stricter than workflow_is_plan_document_path on purpose (#1449): a plan path
# outside this set (for example one holding ? & # % or a space, which could
# change the request) is never sent; the step reports the plan as unreadable.
workflow_expected_risk_safe_api_path() {
  [[ "$1" =~ ^[A-Za-z0-9._/-]+$ ]] && [[ "$1" != *..* ]]
}

# Internal helpers of workflow_expected_risk_evidence. They use the caller's
# er_* locals through bash dynamic scoping and are not a public API.
_workflow_er_emit() {
  # <status> <reasonCode> <reasonDetail> <moved> <source-json> <paths-json> <classification-json>
  jq -nc --arg status "$1" --arg code "$2" --arg detail "$3" --argjson moved "$4" \
    --argjson source "$5" --argjson paths "$6" --argjson classification "$7" '
    {evidence: {status: $status,
                reasonCode: (if $code == "" then null else $code end),
                reasonDetail: (if $detail == "" then null else $detail end),
                moved: $moved, source: $source, paths: $paths},
     classification: $classification}'
}

_workflow_er_none_source() {
  printf '%s\n' '{"kind":"none","number":null,"sha":null,"name":null,"path":null,"location":null}'
}

_workflow_er_unknown() {
  # <reasonCode> [<reasonDetail>] [<moved>]
  _workflow_er_emit unknown "$1" "${2:-}" "${3:-false}" "$(_workflow_er_none_source)" '[]' null
}

_workflow_er_next_out() {
  er_seq=$((er_seq + 1))
  er_out="$(printf '%s/call-%02d.out' "$er_work" "$er_seq")"
}

_workflow_er_run() {
  # [--stdin-file <file>] <output-file> <argv>...
  if [ "${1:-}" = "--stdin-file" ]; then
    local stdin_file="$2"
    shift 2
    workflow_expected_risk_call --stdin-file "$stdin_file" "$er_deadline" "$@"
    return
  fi
  workflow_expected_risk_call "$er_deadline" "$@"
}

_workflow_er_fail_on() {
  # <status> <reasonDetail>: prints the Unknown result and returns 1 on failure.
  case "$1" in
    0) return 0 ;;
    124) _workflow_er_unknown evidence_timeout ;;
    *) _workflow_er_unknown evidence_unavailable "$2" ;;
  esac
  return 1
}

_workflow_er_need_slug() {
  # Sets er_slug once. Returns 0, 124 (timeout) or 1 (unresolved).
  local st=0
  [ -n "$er_slug" ] && return 0
  if [ -n "${WORKFLOW_TARGET_GITHUB_REPO:-}" ] && workflow_is_valid_github_repo_slug "$WORKFLOW_TARGET_GITHUB_REPO"; then
    er_slug="$WORKFLOW_TARGET_GITHUB_REPO"
    return 0
  fi
  _workflow_er_next_out
  _workflow_er_run "$er_out" gh repo view --json nameWithOwner || st=$?
  [ "$st" -eq 0 ] || return "$st"
  er_slug="$(jq -r '.nameWithOwner // empty' "$er_out" 2>/dev/null)" || er_slug=""
  if [ -z "$er_slug" ] || ! workflow_is_valid_github_repo_slug "$er_slug"; then
    er_slug=""
    return 1
  fi
  return 0
}

_workflow_er_is_oid() {
  [[ "$1" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]]
}

_workflow_er_pr_head() {
  # <pr-number>: sets er_head to the PR's headRefOid. Returns the call status
  # (1 when the answer is not a commit id).
  local st=0
  _workflow_er_next_out
  _workflow_er_run "$er_out" gh pr view "$1" -R "$er_slug" --json headRefOid || st=$?
  [ "$st" -eq 0 ] || return "$st"
  er_head="$(jq -r '.headRefOid // empty' "$er_out" 2>/dev/null)" || er_head=""
  _workflow_er_is_oid "$er_head" || return 1
  return 0
}

_workflow_er_pr_snapshot() {
  # <pr-number> <detail>: head A, changed paths, head B (BR10). On success sets
  # er_head (A) and er_files_file (one path per line) and returns 0. Otherwise
  # prints the Unknown result and returns 1.
  local number="$1" detail="$2" st=0 head_a
  _workflow_er_need_slug || st=$?
  _workflow_er_fail_on "$st" "$detail" || return 1
  _workflow_er_pr_head "$number" || st=$?
  _workflow_er_fail_on "$st" "$detail" || return 1
  head_a="$er_head"
  _workflow_er_next_out
  er_files_file="$er_out"
  _workflow_er_run "$er_files_file" gh pr diff "$number" -R "$er_slug" --name-only || st=$?
  _workflow_er_fail_on "$st" "$detail" || return 1
  _workflow_er_pr_head "$number" || st=$?
  _workflow_er_fail_on "$st" "$detail" || return 1
  if [ "$er_head" != "$head_a" ]; then
    # The unpinnable diff may belong to either revision; no retry.
    _workflow_er_unknown evidence_unavailable "$detail" true
    return 1
  fi
  er_head="$head_a"
  return 0
}

_workflow_er_classify() {
  # <source-json> <paths-json>: classify with the merge gate's own path rules.
  local source_json="$1" paths_json="$2" st=0 input classification
  input="$er_work/classify-input.json"
  if ! jq -nc --argjson paths "$paths_json" '{changed_files: $paths}' > "$input" 2>/dev/null; then
    _workflow_er_unknown evidence_unavailable internal
    return 0
  fi
  _workflow_er_next_out
  _workflow_er_run "$er_out" "$er_dir/run-epic-risk-classifier.sh" --paths-only \
    --input "$input" --repo-root "$er_root" --json || st=$?
  _workflow_er_fail_on "$st" internal || return 0
  if ! classification="$(jq -ce '{risk, files} | select((.risk | type) == "string" and (.files | type) == "array")' "$er_out" 2>/dev/null)"; then
    _workflow_er_unknown evidence_unavailable internal
    return 0
  fi
  _workflow_er_emit selected "" "" false "$source_json" "$paths_json" "$classification"
}

_workflow_er_lines_to_json() {
  # <file>: newline-separated paths to a JSON array (blank lines dropped).
  jq -R -s -c 'split("\n") | map(sub("\r$"; "")) | map(select(length > 0))' "$1"
}

# workflow_expected_risk_evidence <scope-file> <base> <repo-root> <deadline> <work-dir>
#
# Read-only evidence step of the /run-item expected merge risk (#1449, plan
# D4/D6). Applies the evidence order (hub mode, map validity, PR evidence
# availability, open implementation PR, merged implementation PRs, candidate
# branches, already merged, plan), makes only the lookups the next step
# needs, and prints one JSON object {evidence, classification}. Every external
# command runs through workflow_expected_risk_call with the shared deadline;
# the first expiry reports evidence_timeout. It never fetches, never writes
# repository or tracker state, and always exits 0 with a result.
workflow_expected_risk_evidence() {
  local er_scope="$1" er_base="$2" er_root="$3" er_deadline="$4" er_work="$5"
  local er_seq=0 er_out="" er_slug="" er_head="" er_files_file="" er_dir
  local er_branch_source="" er_branch_paths=""
  local st=0 mode issue deferred unavailable open_impl merged_impl count number
  local merge_sha="" merged_heads='[]' impl_re paths_json source_json

  er_dir="$(workflow_script_dir)" || { _workflow_er_unknown evidence_unavailable internal; return 0; }
  if [ ! -d "$er_work" ] || [ ! -d "$er_root" ] || [ ! -f "$er_scope" ]; then
    _workflow_er_unknown evidence_unavailable internal
    return 0
  fi
  cd "$er_root" 2>/dev/null || { _workflow_er_unknown evidence_unavailable internal; return 0; }

  # Step 1: repository mode. workflow_hub never resolves a product here (C1).
  _workflow_er_next_out
  _workflow_er_run "$er_out" python3 "$er_dir/workflow-config-resolver.py" mode --repo-root "$er_root" || st=$?
  _workflow_er_fail_on "$st" internal || return 0
  mode="$(workflow_context_value WORKFLOW_MODE "$(cat "$er_out" 2>/dev/null)")" || mode=""
  if [ -z "$mode" ]; then
    _workflow_er_unknown evidence_unavailable internal
    return 0
  fi
  if [ "$mode" = "workflow_hub" ]; then
    _workflow_er_unknown product_repo_unresolved
    return 0
  fi

  # Step 2: the path risk map must be readable (stdin from a file, never a pipe).
  if ! printf '%s\n' '{"changed_files": []}' > "$er_work/map-check.json"; then
    _workflow_er_unknown evidence_unavailable internal
    return 0
  fi
  _workflow_er_next_out
  _workflow_er_run --stdin-file "$er_work/map-check.json" "$er_out" \
    python3 "$er_dir/workflow-risk-paths.py" --repo-root "$er_root" || st=$?
  case "$st" in
    0) ;;
    124) _workflow_er_unknown evidence_timeout; return 0 ;;
    *) _workflow_er_unknown risk_map_invalid; return 0 ;;
  esac

  # Step 3: pull request evidence must be available.
  issue="$(jq -r '.resolvedIssueNumber | if type == "number" and . > 0 and . == floor then tostring else empty end' "$er_scope" 2>/dev/null)" || issue=""
  deferred="$(jq -r '.trackerReadDeferred == true' "$er_scope" 2>/dev/null)" || deferred="true"
  unavailable="$(jq -r '.items[0].prEvidenceUnavailable == true' "$er_scope" 2>/dev/null)" || unavailable="true"
  if [ -z "$issue" ] || [ "$deferred" = "true" ] || [ "$unavailable" = "true" ]; then
    _workflow_er_unknown evidence_unavailable pull_request
    return 0
  fi

  impl_re="^${HEAD_REF_IMPL_KIND_RE}/"
  # Step 4: open implementation pull requests.
  if ! open_impl="$(jq -c --arg re "$impl_re" '[.items[0].pullRequests.open[]? | select((.headRefName // "") | test($re))]' "$er_scope" 2>/dev/null)"; then
    _workflow_er_unknown evidence_unavailable pull_request
    return 0
  fi
  count="$(jq -r 'length' <<<"$open_impl")"
  if [ "$count" -gt 1 ]; then
    _workflow_er_unknown multiple_open_prs
    return 0
  fi
  if [ "$count" -eq 1 ]; then
    number="$(jq -r '.[0].number | if type == "number" then tostring else empty end' <<<"$open_impl")"
    if [ -z "$number" ]; then
      _workflow_er_unknown evidence_unavailable pull_request
      return 0
    fi
    _workflow_er_pr_snapshot "$number" pull_request || return 0
    paths_json="$(_workflow_er_lines_to_json "$er_files_file")" || paths_json=""
    if [ -z "$paths_json" ]; then
      _workflow_er_unknown evidence_unavailable pull_request
      return 0
    fi
    if [ "$(jq -r 'length' <<<"$paths_json")" -eq 0 ]; then
      _workflow_er_unknown empty_change
      return 0
    fi
    source_json="$(jq -nc --argjson n "$number" --arg sha "$er_head" \
      '{kind: "pull_request", number: $n, sha: $sha, name: null, path: null, location: "pull_request"}')"
    _workflow_er_classify "$source_json" "$paths_json"
    return 0
  fi

  # Step 5: merged implementation pull requests (C2: exclude all their heads;
  # the merge point is the merge commit of the latest merge).
  if ! merged_impl="$(jq -c --arg re "$impl_re" '[.items[0].pullRequests.merged[]? | select((.headRefName // "") | test($re))]' "$er_scope" 2>/dev/null)"; then
    _workflow_er_unknown evidence_unavailable pull_request
    return 0
  fi
  if [ "$(jq -r 'length' <<<"$merged_impl")" -gt 0 ]; then
    merged_heads="$(jq -c '[.[].headRefName]' <<<"$merged_impl")"
    number="$(jq -r 'max_by(.mergedAt // "") | .number | if type == "number" then tostring else empty end' <<<"$merged_impl")"
    if [ -z "$number" ]; then
      _workflow_er_unknown evidence_unavailable pull_request
      return 0
    fi
    _workflow_er_need_slug || st=$?
    _workflow_er_fail_on "$st" pull_request || return 0
    _workflow_er_next_out
    _workflow_er_run "$er_out" gh pr view "$number" -R "$er_slug" --json mergeCommit || st=$?
    _workflow_er_fail_on "$st" pull_request || return 0
    merge_sha="$(jq -r '.mergeCommit.oid // empty' "$er_out" 2>/dev/null)" || merge_sha=""
    if ! _workflow_er_is_oid "$merge_sha"; then
      _workflow_er_unknown evidence_unavailable pull_request
      return 0
    fi
  fi

  # Step 6: candidate implementation branches.
  _workflow_er_branches "$issue" "$merge_sha" "$merged_heads" || return 0
  if [ -n "$er_branch_source" ]; then
    _workflow_er_classify "$er_branch_source" "$er_branch_paths"
    return 0
  fi

  # Step 7: merged, and no follow-up branch.
  if [ -n "$merge_sha" ]; then
    _workflow_er_emit already_merged already_merged "" false "$(_workflow_er_none_source)" '[]' null
    return 0
  fi

  # Step 8: the implementation plan (a prediction).
  _workflow_er_plan "$issue"
  return 0
}

_workflow_er_branches() {
  # <issue> <merge-sha or ""> <merged-heads-json>. Sets er_branch_source and
  # er_branch_paths for a single selected candidate (both empty when none).
  # Returns 1 after printing an Unknown result.
  local issue="$1" merge_sha="$2" merged_heads="$3" st=0 query cursor="" page
  local remote='[]' name_re local_list candidates entry kind name oid point
  local ahead files_out base_sha="" count selected='[]'
  er_branch_source=""
  er_branch_paths=""
  name_re="^${HEAD_REF_IMPL_KIND_RE}/${HEAD_REF_TEAM_PREFIX_RE}${issue}(-|\$)"

  _workflow_er_need_slug || st=$?
  _workflow_er_fail_on "$st" branch || return 1
  # The query is passed inline (-f query=...), never through --input or a file.
  query='query($owner: String!, $name: String!, $q: String!, $cursor: String) { repository(owner: $owner, name: $name) { refs(refPrefix: "refs/heads/", query: $q, first: 100, after: $cursor) { pageInfo { hasNextPage endCursor } nodes { name target { oid } } } } }'
  while :; do
    _workflow_er_next_out
    if [ -n "$cursor" ]; then
      _workflow_er_run "$er_out" gh api graphql -f query="$query" -f owner="${er_slug%%/*}" \
        -f name="${er_slug#*/}" -f q="$issue" -f cursor="$cursor" || st=$?
    else
      _workflow_er_run "$er_out" gh api graphql -f query="$query" -f owner="${er_slug%%/*}" \
        -f name="${er_slug#*/}" -f q="$issue" || st=$?
    fi
    _workflow_er_fail_on "$st" branch || return 1
    if ! page="$(jq -ce '.data.repository.refs | select(type == "object" and (.pageInfo | type) == "object" and (.nodes | type) == "array")' "$er_out" 2>/dev/null)"; then
      _workflow_er_unknown evidence_unavailable branch
      return 1
    fi
    remote="$(jq -c --argjson acc "$remote" '$acc + [.nodes[] | {name: (.name // ""), oid: (.target.oid // "")}]' <<<"$page")"
    if [ "$(jq -r '.pageInfo.hasNextPage == true' <<<"$page")" != "true" ]; then
      break
    fi
    cursor="$(jq -r '.pageInfo.endCursor // empty' <<<"$page")"
    if [ -z "$cursor" ]; then
      _workflow_er_unknown evidence_unavailable branch
      return 1
    fi
  done

  _workflow_er_next_out
  _workflow_er_run "$er_out" git -C "$er_root" for-each-ref '--format=%(refname) %(objectname)' refs/heads/ || st=$?
  _workflow_er_fail_on "$st" branch || return 1
  local_list="$(jq -R -s -c '
      split("\n") | map(select(length > 0) | capture("^refs/heads/(?<name>.+) (?<oid>[0-9a-f]+)$"))' "$er_out" 2>/dev/null)" || local_list=""
  if [ -z "$local_list" ]; then
    _workflow_er_unknown evidence_unavailable branch
    return 1
  fi

  if ! candidates="$(jq -nc --argjson remote "$remote" --argjson local "$local_list" \
      --argjson merged "$merged_heads" --arg re "$name_re" '
      ($remote | map(.name)) as $remote_names
      | ([$remote[] | . + {kind: "remote"}]
         + [$local[] | select(.name as $n | $remote_names | index($n) | not) | . + {kind: "local"}])
      | map(select(.name | test($re)) | select(.name as $n | $merged | index($n) | not))')"; then
    _workflow_er_unknown evidence_unavailable branch
    return 1
  fi

  # Candidacy: commits ahead of the comparison point.
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    kind="$(jq -r '.kind' <<<"$entry")"
    name="$(jq -r '.name' <<<"$entry")"
    oid="$(jq -r '.oid' <<<"$entry")"
    if ! _workflow_er_is_oid "$oid"; then
      _workflow_er_unknown evidence_unavailable branch
      return 1
    fi
    if [ "$kind" = "remote" ]; then
      if [ -n "$merge_sha" ]; then
        point="$merge_sha"
      else
        point="$er_base"
        if [ -z "$point" ] || ! workflow_expected_risk_safe_api_path "$point"; then
          _workflow_er_unknown evidence_unavailable branch
          return 1
        fi
      fi
      # Pinned to the page's oid, never the branch name.
      _workflow_er_next_out
      _workflow_er_run "$er_out" gh api "repos/$er_slug/compare/$point...$oid" || st=$?
      _workflow_er_fail_on "$st" branch || return 1
      ahead="$(jq -r '.ahead_by | if type == "number" then tostring else empty end' "$er_out" 2>/dev/null)" || ahead=""
      if [ -z "$ahead" ]; then
        _workflow_er_unknown evidence_unavailable branch
        return 1
      fi
      files_out=""
      [ -z "$merge_sha" ] && files_out="$er_out"
    else
      if [ -n "$merge_sha" ]; then
        _workflow_er_next_out
        _workflow_er_run "$er_out" git -C "$er_root" cat-file -e "$merge_sha^{commit}" || st=$?
        _workflow_er_fail_on "$st" branch || return 1
        point="$merge_sha"
      else
        if [ -z "$base_sha" ]; then
          _workflow_er_local_base || return 1
        fi
        point="$base_sha"
      fi
      _workflow_er_next_out
      _workflow_er_run "$er_out" git -C "$er_root" rev-list --count "$point..$oid" || st=$?
      _workflow_er_fail_on "$st" branch || return 1
      ahead="$(tr -d '[:space:]' < "$er_out")"
      case "$ahead" in ''|*[!0-9]*) _workflow_er_unknown evidence_unavailable branch; return 1 ;; esac
      files_out=""
    fi
    if [ "$ahead" -gt 0 ]; then
      selected="$(jq -c --argjson e "$entry" --arg files "$files_out" '. + [$e + {filesOut: $files}]' <<<"$selected")"
    fi
  done < <(jq -c '.[]' <<<"$candidates")

  count="$(jq -r 'length' <<<"$selected")"
  if [ "$count" -gt 1 ]; then
    _workflow_er_unknown multiple_branches
    return 1
  fi
  [ "$count" -eq 1 ] || return 0

  kind="$(jq -r '.[0].kind' <<<"$selected")"
  name="$(jq -r '.[0].name' <<<"$selected")"
  oid="$(jq -r '.[0].oid' <<<"$selected")"
  files_out="$(jq -r '.[0].filesOut' <<<"$selected")"
  if [ "$kind" = "remote" ]; then
    if [ -z "$files_out" ]; then
      # Merge-point candidacy: one base compare for the files, pinned to the oid.
      if [ -z "$er_base" ] || ! workflow_expected_risk_safe_api_path "$er_base"; then
        _workflow_er_unknown evidence_unavailable branch
        return 1
      fi
      _workflow_er_next_out
      _workflow_er_run "$er_out" gh api "repos/$er_slug/compare/$er_base...$oid" || st=$?
      _workflow_er_fail_on "$st" branch || return 1
      files_out="$er_out"
    fi
    # The compare API lists at most 300 files and does not page them.
    if ! er_branch_paths="$(jq -ce '
        if (.files | type) == "array" then
          if (.files | length) >= 300 then error("truncated") else [.files[].filename | select(type == "string")] end
        elif (.ahead_by // 0) > 0 then error("missing")
        else [] end' "$files_out" 2>/dev/null)"; then
      er_branch_paths=""
      _workflow_er_unknown evidence_unavailable branch
      return 1
    fi
  else
    if [ -z "$base_sha" ]; then
      _workflow_er_local_base || return 1
    fi
    _workflow_er_next_out
    _workflow_er_run "$er_out" git -C "$er_root" diff --name-only "$base_sha...$oid" || st=$?
    _workflow_er_fail_on "$st" branch || return 1
    er_branch_paths="$(_workflow_er_lines_to_json "$er_out")" || er_branch_paths=""
    if [ -z "$er_branch_paths" ]; then
      _workflow_er_unknown evidence_unavailable branch
      return 1
    fi
  fi
  if [ "$(jq -r 'length' <<<"$er_branch_paths")" -eq 0 ]; then
    er_branch_paths=""
    _workflow_er_unknown empty_change
    return 1
  fi
  er_branch_source="$(jq -nc --arg name "$name" --arg sha "$oid" --arg location "$kind" \
    '{kind: "branch", number: null, sha: $sha, name: $name, path: null, location: $location}')"
  return 0
}

_workflow_er_local_base() {
  # Resolves the effective base once to a SHA (origin tracking ref, then local
  # branch). Sets base_sha in the caller; prints Unknown and returns 1 on failure.
  local st ref candidate
  if [ -z "$er_base" ] || ! workflow_expected_risk_safe_api_path "$er_base"; then
    _workflow_er_unknown evidence_unavailable branch
    return 1
  fi
  for ref in "refs/remotes/origin/$er_base" "refs/heads/$er_base"; do
    st=0
    _workflow_er_next_out
    _workflow_er_run "$er_out" git -C "$er_root" rev-parse --verify --quiet "$ref^{commit}" || st=$?
    if [ "$st" -eq 124 ]; then
      _workflow_er_unknown evidence_timeout
      return 1
    fi
    if [ "$st" -eq 0 ]; then
      candidate="$(tr -d '[:space:]' < "$er_out")"
      if _workflow_er_is_oid "$candidate"; then
        base_sha="$candidate"
        return 0
      fi
    fi
  done
  _workflow_er_unknown evidence_unavailable branch
  return 1
}

_workflow_er_plan() {
  # <issue>: D6 step 8. Prints the final result.
  local issue="$1" st=0 open_plan count number="" plan_rel="" plan_file="" location
  local folder candidate merged_plan paths_json source_json sha_json="null"
  local -a folders=() plans=()
  if ! open_plan="$(jq -c '[.items[0].pullRequests.open[]? | select((.headRefName // "") | startswith("implementation-plan/"))]' "$er_scope" 2>/dev/null)"; then
    _workflow_er_unknown evidence_unavailable plan
    return 0
  fi
  count="$(jq -r 'length' <<<"$open_plan")"
  if [ "$count" -gt 1 ]; then
    _workflow_er_unknown evidence_unavailable plan
    return 0
  fi
  if [ "$count" -eq 1 ]; then
    number="$(jq -r '.[0].number | if type == "number" then tostring else empty end' <<<"$open_plan")"
    if [ -z "$number" ]; then
      _workflow_er_unknown evidence_unavailable plan
      return 0
    fi
    _workflow_er_pr_snapshot "$number" plan || return 0
    # Every changed plan document is selected first, so the count is exact;
    # the single selected path must then pass the API character check. A
    # rejected path is an explicit "implementation plan cannot be read", and
    # no contents request is made.
    while IFS= read -r candidate; do
      candidate="${candidate%$'\r'}"
      [ -n "$candidate" ] || continue
      if workflow_is_plan_document_path "$candidate"; then
        plans+=("$candidate")
      fi
    done < "$er_files_file"
    if [ "${#plans[@]}" -ne 1 ] || ! workflow_expected_risk_safe_api_path "${plans[0]}"; then
      _workflow_er_unknown evidence_unavailable plan
      return 0
    fi
    plan_rel="${plans[0]}"
    _workflow_er_run "$er_work/plan.b64" gh api "repos/$er_slug/contents/$plan_rel?ref=$er_head" \
      --jq 'if .encoding == "base64" then .content else error("encoding") end' || st=$?
    _workflow_er_fail_on "$st" plan || return 0
    _workflow_er_run "$er_work/plan.md" python3 -I -c \
      'import base64, sys; sys.stdout.buffer.write(base64.b64decode(open(sys.argv[1], "rb").read()))' \
      "$er_work/plan.b64" || st=$?
    _workflow_er_fail_on "$st" plan || return 0
    plan_file="$er_work/plan.md"
    location="pull_request"
    sha_json="$(jq -nc --arg sha "$er_head" '$sha')"
  else
    if [ -d "$er_root/docs/specs/developments" ]; then
      for folder in "$er_root"/docs/specs/developments/*/; do
        [ -d "$folder" ] || continue
        folder="${folder%/}"
        if [ "$(extract_github_issue_number "$folder")" = "$issue" ]; then
          folders+=("$folder")
        fi
      done
    fi
    if [ "${#folders[@]}" -gt 1 ]; then
      _workflow_er_unknown evidence_unavailable plan
      return 0
    fi
    if [ "${#folders[@]}" -eq 1 ]; then
      for candidate in "${folders[0]}"/2_*_implementation-plan.md; do
        [ -f "$candidate" ] && plans+=("$candidate")
      done
      if [ "${#plans[@]}" -gt 1 ]; then
        _workflow_er_unknown evidence_unavailable plan
        return 0
      fi
    fi
    if [ "${#plans[@]}" -eq 0 ]; then
      merged_plan="$(jq -r '[.items[0].pullRequests.merged[]? | select((.headRefName // "") | startswith("implementation-plan/"))] | length' "$er_scope" 2>/dev/null)" || merged_plan=1
      if [ "$merged_plan" != "0" ]; then
        # A merged plan with no local plan file: a stale checkout, not "no plan".
        _workflow_er_unknown evidence_unavailable plan
      else
        _workflow_er_unknown no_evidence
      fi
      return 0
    fi
    plan_file="${plans[0]}"
    plan_rel="${plan_file#"$er_root"/}"
    location="local"
  fi

  _workflow_er_run "$er_work/plan-paths.json" python3 "$er_dir/workflow-risk-paths.py" --plan-paths \
    --repo-root "$er_root" --plan-file "$plan_file" --plan-path "$plan_rel" || st=$?
  _workflow_er_fail_on "$st" plan || return 0
  if ! paths_json="$(jq -ce '.paths | select(type == "array" and all(.[]; type == "string"))' "$er_work/plan-paths.json" 2>/dev/null)"; then
    _workflow_er_unknown evidence_unavailable plan
    return 0
  fi
  if [ "$(jq -r 'length' <<<"$paths_json")" -eq 0 ]; then
    _workflow_er_unknown plan_names_no_files
    return 0
  fi
  source_json="$(jq -nc --arg path "$plan_rel" --arg location "$location" --argjson sha "$sha_json" \
    --arg number "$number" \
    '{kind: "plan", number: (if $number == "" then null else ($number | tonumber) end), sha: $sha, name: null, path: $path, location: $location}')"
  _workflow_er_classify "$source_json" "$paths_json"
  return 0
}

# ---------------------------------------------------------------------------
# Reviewer-loop history comment format (#1657 — shared producer/reader)
# ---------------------------------------------------------------------------

# Shared with pr-review-loop.sh and reviewer-effectiveness-report.sh (#1657).
# shellcheck disable=SC2034
REVIEWER_LOOP_HISTORY_SCHEMA="reviewer_loop_history.v1"
REVIEWER_LOOP_HISTORY_MARKER="<!-- reviewer-loop-history:v1 -->"

reviewer_loop_history_extract_latest_json() {
  awk -v marker="$REVIEWER_LOOP_HISTORY_MARKER" '
    index($0, marker) > 0 {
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

reviewer_loop_history_select_latest_summary_record() {
  python3 "$(workflow_script_dir)/reviewer-loop-history.py"
}

# Append exactly once. An uncertain POST or failed independent readback is
# unavailable, never a reason to retry a write or edit previous evidence.
# Arguments: repository, PR, file containing the complete new comment body.
reviewer_loop_history_publish() {
  local repo="$1" pr="$2" body_file="$3" tmp id result=1
  tmp="$(mktemp -d)" || return 1
  if jq -n --rawfile body "$body_file" '{body:$body}' >"$tmp/payload" &&
      gh api --method POST "repos/$repo/issues/$pr/comments" --input "$tmp/payload" >"$tmp/response" 2>/dev/null &&
      id="$(jq -er '.id | select(type == "number" and . > 0 and . == floor)' "$tmp/response" 2>/dev/null)" &&
      gh api "repos/$repo/issues/comments/$id" >"$tmp/readback" 2>/dev/null &&
      jq -e --argjson id "$id" --rawfile expected "$body_file" \
        '.id == $id and .body == $expected' "$tmp/readback" >/dev/null 2>&1; then
    result=0
  fi
  rm -rf "$tmp"
  return "$result"
}

# Current proof uses the existing summary trust domain: this token login or
# a live admin/maintain/write collaborator. Markers alone grant no authority.
workflow_review_evidence_ledger_proof() {
  local repo="$1" pr="$2" head="$3" request="$4" context="$5"
  local invoker candidates candidate login permission summary="" body payload tmp
  invoker="$(gh api user --jq '.login // ""' 2>/dev/null)" || invoker=""
  candidates="$(set -o pipefail; gh api "repos/$repo/issues/$pr/comments" --paginate --slurp 2>/dev/null |
    jq -c '[.[]?[] | select((.body // "" | startswith("### Automated Reviewer Loop Summary")) and
      (.body // "" | contains("*Posted automatically by `pr-review-loop.sh`.*")))] |
      sort_by(.created_at) | reverse | .[]')" || return 1
  while IFS= read -r candidate; do
    [ -n "$candidate" ] || continue
    login="$(printf '%s' "$candidate" | jq -r '.user.login // ""')" || continue
    [ -n "$login" ] || continue
    if [ "$login" = "$invoker" ]; then summary="$candidate"; break; fi
    permission="$(gh api "repos/$repo/collaborators/$login/permission" --jq '.permission // ""' 2>/dev/null)" || continue
    case "$permission" in admin|maintain|write) summary="$candidate"; break ;; esac
  done <<<"$candidates"
  [ -n "$summary" ] || return 1
  body="$(printf '%s' "$summary" | jq -r '.body')" || return 1
  payload="$(printf '%s' "$body" | reviewer_loop_history_extract_latest_json)" || return 1
  tmp="$(mktemp)" || return 1
  # Reconciled historical objects are accounting evidence, not new review
  # authority. Only this trusted snapshot's newly appended entry can prove
  # verification; copying an older/foreign claim must never promote its trust.
  if ! printf '%s' "$payload" | jq -ce --arg head "$head" '
    select(.schema == "reviewer_loop_history.v1" and (.history_status // "available") == "available") |
    [.entries[-1] | . as $entry | .platform_results[]? | select(.platform == "pr-agent") |
      {result:.result, evidence_verifier:.evidence_verifier, evidence_verification:.evidence_verification,
       reviewed_head:([$entry.reviewed_heads[]? | select(.platform == "pr-agent") | .reviewed_head] | last)}] |
    last | select(.result == "clean" and .evidence_verifier == "local-ai-reviewer" and .reviewed_head == $head)' >"$tmp"; then
    rm -f "$tmp"; return 1
  fi
  local verified
  verified="$(python3 "$(workflow_script_dir)/review-evidence-context.py" verify \
    --context "$context" --result "$tmp" --request-id "$request" 2>/dev/null)" || verified='{}'
  rm -f "$tmp"
  printf '%s' "$verified" | jq -e '.verified == true' >/dev/null 2>&1 || return 1
  printf '%s' "$verified"
}

# Shared rules for human PR-comment markers (#2116 override, #2276 waiver;
# #2264 can reuse helpers 1 and 2 for its readiness-check exception). A marker
# is a PR conversation comment whose first line is
#
#   <!-- <name>:v<N> {json payload} -->
#
# and these helpers own every rule the markers share, so each marker keeps
# only its own platform filter and output shape:
#   - head binding: payload.head must equal the CURRENT PR head passed in;
#   - reason: a string that is non-empty after trimming, sanitized for echo
#     (flattened to one line, "<" / ">" become "‹" / "›", backticks become
#     quotes, cut to 500 characters);
#   - author: a GitHub User (not a Bot/App) with a non-empty login, and an
#     optional payload.by must equal that login;
#   - live permission: admin, maintain or write at read time.
# Two mode parameters keep each marker's own outcome:
#   - first_line_mode: allow-leading-blank-lines (the #2116 override; spaces,
#     tabs and blank lines may precede the marker) or first-line-only (only
#     spaces or tabs may precede it);
#   - permission_failure_mode: skip-author (the #2116 override; a failed
#     permission read only skips that author) or fail-closed-except-404 (an
#     HTTP 404 "not a collaborator" read drops that author, any other failed
#     read fails the whole lookup closed).
# Agents never post these markers; they are human decisions.

# workflow_human_marker_parse <marker> <first_line_mode> [head]
# Reads a comments response (pages of comments) on stdin and prints one compact
# JSON object per marker comment that passes the shared payload, head, reason
# and author-type rules, newest first: {head, by, reason, comment_id,
# comment_url, created_at, payload}. Without a head, any full SHA is accepted.
# No permission is read here. Returns 1 on invalid input or an unparseable
# response (printing nothing); an empty read prints nothing and returns 0.
workflow_human_marker_parse() {
  local marker="${1:-}" mode="${2:-}" head="${3:-}"
  local lead out
  [ "$#" -lt 3 ] || [[ "$head" =~ ^[0-9a-f]{40}$ ]] || return 1
  [[ "$marker" =~ ^[a-z][a-z0-9-]*:v[1-9][0-9]*$ ]] || return 1
  case "$mode" in
    allow-leading-blank-lines) lead='[ \t\r\n]*' ;;
    first-line-only) lead='[ \t]*' ;;
    *) return 1 ;;
  esac
  out="$(jq -c --arg head "$head" --arg re "\\A${lead}<!-- ${marker} (?<json>\\{[^\\n]*\\}) -->[ \\t]*(?:\\r?\\n|\\z)" '
      def trim: gsub("^\\s+|\\s+$"; "");
      [.[]? | if type == "array" then .[] else . end | select(type == "object")
        | . as $c
        | (($c.body // "") | capture($re)?) as $m
        | select($m != null)
        | ($m.json | try fromjson catch null) as $o
        | select(($o | type) == "object")
        | select(if $head != "" then ($o.head // "") == $head
                 else (($o.head | type) == "string" and ($o.head | test("\\A[0-9a-f]{40}\\z"))) end)
        | select((($o.reason // null) | type) == "string" and ($o.reason | trim | length) > 0)
        | select(($c.user.type // "") == "User" and (($c.user.login // "") | length) > 0)
        | select((($o.by // $c.user.login) | tostring) == $c.user.login)
        | {head: $o.head, by: $c.user.login,
           reason: ($o.reason | trim | gsub("[\\r\\n\\t]+"; " ") | gsub("<"; "‹") | gsub(">"; "›") | gsub("`"; "\u0027") | .[0:500]),
           comment_id: ($c.id // null), comment_url: ($c.html_url // ""),
           created_at: ($c.created_at // ""), payload: $o}]
      | sort_by(.created_at) | reverse | .[]')" || return 1
  [ -z "$out" ] || printf '%s\n' "$out"
  return 0
}

# workflow_human_marker_candidates <repo> <pr> <head> <marker> <first_line_mode>
# Reads the PR comments and prints the workflow_human_marker_parse candidates
# for this head. Returns 1 on invalid input or a failed or unparseable comment
# read (printing nothing).
workflow_human_marker_candidates() {
  local repo="${1:-}" pr="${2:-}" head="${3:-}" marker="${4:-}" mode="${5:-}"
  local out
  [ -n "$repo" ] && [[ "$pr" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || return 1
  out="$(set -o pipefail; gh api "repos/$repo/issues/$pr/comments" --paginate --slurp 2>/dev/null |
    workflow_human_marker_parse "$marker" "$mode" "$head")" || return 1
  [ -z "$out" ] || printf '%s\n' "$out"
  return 0
}

# workflow_human_marker_author_permission <repo> <login> <permission_failure_mode>
# Reads the author's live repository permission. Returns 0 and prints it;
# returns 1 when this author is dropped; returns 2 when the caller must fail
# closed (fail-closed-except-404 only: any failed read whose stderr lacks
# "HTTP 404", or a failed mktemp).
workflow_human_marker_author_permission() {
  local repo="${1:-}" login="${2:-}" mode="${3:-}" permission perm_err
  [ -n "$repo" ] && [ -n "$login" ] || return 1
  case "$mode" in
    skip-author)
      permission="$(gh api "repos/$repo/collaborators/$login/permission" --jq '.permission // ""' 2>/dev/null </dev/null)" || return 1
      ;;
    fail-closed-except-404)
      perm_err="$(mktemp)" || return 2
      if ! permission="$(gh api "repos/$repo/collaborators/$login/permission" --jq '.permission // ""' 2>"$perm_err" </dev/null)"; then
        if grep -q 'HTTP 404' "$perm_err" 2>/dev/null; then
          rm -f "$perm_err"
          return 1
        fi
        rm -f "$perm_err"
        return 2
      fi
      rm -f "$perm_err"
      ;;
    *) return 2 ;;
  esac
  printf '%s\n' "$permission"
  return 0
}

# workflow_human_marker_newest_authorized <repo> <permission_failure_mode>
# Reads candidate lines (newest first) on stdin and prints the first whose
# author's live permission is admin, maintain or write, then returns 0.
# Returns 1 when none qualifies, when a permission read must fail closed, or
# (fail-closed-except-404 only) when a candidate's author cannot be read.
workflow_human_marker_newest_authorized() {
  local repo="${1:-}" mode="${2:-}" candidate login permission rc
  case "$mode" in skip-author|fail-closed-except-404) ;; *) return 1 ;; esac
  while IFS= read -r candidate; do
    [ -n "$candidate" ] || continue
    if ! login="$(printf '%s' "$candidate" | jq -r '.by // ""' 2>/dev/null)"; then
      [ "$mode" = skip-author ] && continue
      return 1
    fi
    [ -n "$login" ] || continue
    rc=0
    permission="$(workflow_human_marker_author_permission "$repo" "$login" "$mode")" || rc=$?
    case "$rc" in
      0) ;;
      1) continue ;;
      *) return 1 ;;
    esac
    case "$permission" in
      admin|maintain|write) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

# Human override of a local-ai-reviewer verdict (#2116). A human records the
# decision as a PR conversation comment whose FIRST line is exactly:
#
#   <!-- reviewer-loop-human-override:v1 {"platform":"local-ai-reviewer","head":"<40-hex sha>","reason":"<why>"} -->
#
# The override is valid only when all of these hold at read time:
#   - platform is local-ai-reviewer (the only platform this override covers);
#   - head equals the CURRENT PR head passed by the caller (a push re-arms
#     the reviewer, because the old marker names another head);
#   - reason is a non-empty string, and an optional "by" equals the author;
#   - the author is a GitHub User (not a Bot/App) whose live repository
#     permission is admin, maintain or write.
# The marker must open the comment, so a summary or doc quoting it does not
# count. Agents never post this marker; it is a human decision. The reason is
# flattened to one line, "<" / ">" become "‹" / "›" and backticks become
# quotes, so it cannot open an HTML comment, a ledger marker or a code fence
# where it is echoed.
# Prints one JSON object {platform, head, by, reason, comment_id, comment_url,
# created_at} for the newest valid override and returns 0; returns 1 when
# there is none or anything cannot be read (fail closed).
workflow_reviewer_human_override_json() {
  local repo="${1:-}" pr="${2:-}" head="${3:-}" platform="${4:-}"
  local candidates matched
  [ -n "$repo" ] && [[ "$pr" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || return 1
  [ "$platform" = local-ai-reviewer ] || return 1
  candidates="$(workflow_human_marker_candidates "$repo" "$pr" "$head" \
    reviewer-loop-human-override:v1 allow-leading-blank-lines)" || return 1
  matched="$(printf '%s\n' "$candidates" | jq -c --arg platform "$platform" '
      select((.payload.platform // "") == $platform)
      | {platform: $platform, head, by, reason, comment_id, comment_url, created_at}')" || return 1
  workflow_human_marker_newest_authorized "$repo" skip-author <<<"$matched"
}

# Human waiver of a codex-github reviewer that never ran (#2276). A
# machine-local `.ai-dev-workflow.local.yaml` can narrow the reviewers that
# run on a machine, while the base policy still expects codex-github, so
# readiness refuses reviewer-check-absent. A human records the waiver for ONE
# head with a PR conversation comment whose FIRST line is exactly:
#
#   <!-- reviewer-waiver:v1 {"platform":"codex-github","head":"<40-hex sha>","reason":"<why>"} -->
#
# The waiver is valid only when all of these hold at read time:
#   - platform is codex-github (the only platform this waiver covers);
#   - head equals the CURRENT PR head passed by the caller (a push voids it,
#     because the old marker names another head);
#   - reason is a non-empty string, and an optional "by" equals the author;
#   - the author is a GitHub User (not a Bot/App) whose live repository
#     permission is admin, maintain or write. A 404 permission read (not a
#     collaborator) only drops that author; any other failed read returns 1.
# The marker must be on the comment's first line (only spaces or tabs before
# it, no leading blank lines). These are the shared marker rules of the
# #2116 override (workflow_human_marker_*), with the two stricter waiver
# modes: first-line-only and fail-closed-except-404. Agents never post this
# marker; it is a human decision. The reason is sanitized like the override's.
# Prints one JSON object {platform, head, by, reason, comment_id, comment_url,
# created_at} for the newest valid waiver and returns 0; returns 1 when there
# is none or anything cannot be read (fail closed).
workflow_reviewer_waiver_json() {
  local repo="${1:-}" pr="${2:-}" head="${3:-}" platform="${4:-}"
  local candidates matched
  [ -n "$repo" ] && [[ "$pr" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || return 1
  [ "$platform" = codex-github ] || return 1
  candidates="$(workflow_human_marker_candidates "$repo" "$pr" "$head" \
    reviewer-waiver:v1 first-line-only)" || return 1
  matched="$(printf '%s\n' "$candidates" | jq -c --arg platform "$platform" '
      select((.payload.platform // "") == $platform)
      | {platform: $platform, head, by, reason, comment_id, comment_url, created_at}')" || return 1
  workflow_human_marker_newest_authorized "$repo" fail-closed-except-404 <<<"$matched"
}

# workflow_pr_head_occupancy_json <repo> <pr> <head>
# Prints {"b": bool, "c": [issue-comment ids], "r": [review ids]}: the database
# ids GitHub recorded AFTER <head> last became the PR head. The boundary is the
# LAST PullRequestCommit for the head oid or HeadRefForcePushedEvent whose
# afterCommit is the head oid; `b` is false, with empty sets, when there is
# none. Returns 1 when the read fails or is empty and 2 when it cannot be
# parsed: GraphQL errors, no pull request, timeline nodes that are not a list,
# no pages, or an IssueComment / PullRequestReview node after the boundary
# without a databaseId. An unreadable timeline is never read as an empty one.
workflow_pr_head_occupancy_json() {
  local repo="${1:-}" pr="${2:-}" head="${3:-}" timeline
  if ! timeline="$(gh api graphql --paginate --slurp \
        -f query='query($owner:String!,$repo:String!,$pr:Int!,$endCursor:String){repository(owner:$owner,name:$repo){pullRequest(number:$pr){timelineItems(first:100,after:$endCursor){pageInfo{hasNextPage endCursor} nodes{__typename ...on PullRequestCommit{commit{oid}} ...on HeadRefForcePushedEvent{afterCommit{oid}} ...on IssueComment{databaseId} ...on PullRequestReview{databaseId}}}}}}' \
        -f owner="${repo%%/*}" -f repo="${repo#*/}" -F pr="$pr" 2>/dev/null)" \
      || [ -z "$timeline" ]; then
    return 1
  fi
  printf '%s\n' "$timeline" | jq -c --arg sha "$head" '
        . as $pages
        | if ($pages | length) == 0
             or ([ $pages[]? | select(((.errors // null) != null) or (((.data.repository.pullRequest.timelineItems.nodes) | type) != "array")) ] | length) > 0
          then error("occupancy timeline unreadable") else . end
        | [ .[]?.data.repository.pullRequest.timelineItems.nodes[]? ] as $n
        | ([ $n | to_entries[]
             | select(
                 (.value.__typename == "PullRequestCommit" and ((.value.commit.oid // "" | ascii_downcase) == ($sha | ascii_downcase)))
                 or (.value.__typename == "HeadRefForcePushedEvent" and ((.value.afterCommit.oid // "" | ascii_downcase) == ($sha | ascii_downcase)))
               )
             | .key
           ] | last) as $b
        | if $b == null then {b: false, c: [], r: []}
          else {
            b: true,
            c: [ $n[($b + 1):][] | select(.__typename == "IssueComment") | (.databaseId // error("occupancy timeline node without databaseId")) ],
            r: [ $n[($b + 1):][] | select(.__typename == "PullRequestReview") | (.databaseId // error("occupancy timeline node without databaseId")) ]
          }
          end
      ' 2>/dev/null || return 2
}

# Human deferral of one local-ai-reviewer finding (#2344). A human records the
# decision as a PR conversation comment whose FIRST line is exactly:
#
#   <!-- reviewer-finding-deferral:v1 {"platform":"local-ai-reviewer","head":"<40-hex sha>","finding":"lf-<16 hex>","follow_up":"#123","reason":"<why>"} -->
#
# A deferral is valid only when all of these hold at read time:
#   - the shared marker rules above, with the two stricter waiver modes:
#     first-line-only and fail-closed-except-404;
#   - platform is local-ai-reviewer, finding is the identifier the loop
#     summary shows, and follow_up is an issue (#N, owner/repo#N or its URL)
#     or a tracker identifier (ENG-123), never the pull request itself;
#   - the comment was posted after the head last became the PR head
#     (workflow_pr_head_occupancy_json), so a deferral does not come back when
#     a commit is pushed away and later restored.
# Agents never post or edit this marker; it is a human decision.
#
# workflow_finding_deferrals_json <repo> <pr> <head>
# Prints a JSON array with the newest valid deferral per finding:
# {finding, by, reason, follow_up, comment_id, comment_url, created_at}.
# Returns 0 with [] when there is none, and 1 when anything needed cannot be
# read (fail closed).
workflow_finding_deferrals_json() {
  local repo="${1:-}" pr="${2:-}" head="${3:-}"
  local candidates occupancy login permission rc writers=""
  candidates="$(workflow_human_marker_candidates "$repo" "$pr" "$head" \
    reviewer-finding-deferral:v1 first-line-only)" || return 1
  if [ -n "$candidates" ]; then
    candidates="$(printf '%s\n' "$candidates" |
      python3 "$(workflow_script_dir)/local-finding-deferral.py" forms --repo "$repo" --pr "$pr")" || return 1
  fi
  if [ -z "$candidates" ] || [ "$candidates" = '[]' ]; then
    printf '[]\n'
    return 0
  fi
  occupancy="$(workflow_pr_head_occupancy_json "$repo" "$pr" "$head")" || return 1
  candidates="$(printf '%s' "$candidates" | jq -c --argjson occupancy "$occupancy" '
    map(select(.comment_id as $id | $occupancy.b == true and ($occupancy.c | index($id)) != null))')" || return 1
  while IFS= read -r login; do
    [ -n "$login" ] || continue
    rc=0
    permission="$(workflow_human_marker_author_permission "$repo" "$login" fail-closed-except-404)" || rc=$?
    [ "$rc" -le 1 ] || return 1
    case "$rc:$permission" in
      0:admin|0:maintain|0:write) writers="${writers}${login}"$'\n' ;;
    esac
  done < <(printf '%s' "$candidates" | jq -r 'map(.by) | unique | .[]')
  # Redaction comes first: once published, the values are encoded and a secret
  # would no longer match the patterns.
  candidates="$(printf '%s' "$candidates" | jq -c --arg writers "$writers" '
      ($writers | split("\n") | map(select(length > 0))) as $writers
      | map(select(.by as $by | ($writers | index($by)) != null))
      | reduce .[] as $d ([]; if any(.[]; .finding == $d.finding) then . else . + [$d] end)' |
    workflow_redact_json)" || return 1
  printf '%s' "$candidates" | jq -ce 'select(type == "array")' || return 1
}

# workflow_trusted_loop_history_json <repo> <pr>
# Prints the reviewer_loop_history.v1 ledger of the newest loop summary written
# by the current login or by an author with admin, maintain or write permission.
# Returns 3 when the PR has no loop summary, and 1 when comments or a needed
# permission cannot be read, no summary has a trusted author, or the ledger is
# missing, malformed or marked unavailable.
workflow_trusted_loop_history_json() {
  local repo="${1:-}" pr="${2:-}"
  local summaries summary login invoker permission rc body="" payload
  [ -n "$repo" ] && [[ "$pr" =~ ^[1-9][0-9]*$ ]] || return 1
  summaries="$(set -o pipefail
    gh_api_bounded --paginate --slurp "repos/$repo/issues/$pr/comments?per_page=100" 2>/dev/null | jq -ce '
      if type == "array" and all(.[]; type == "array") then . else error("comments unreadable") end
      | [.[][] | select((.body // "")
          | startswith("### Automated Reviewer Loop Summary\n")
            and contains("*Posted automatically by `pr-review-loop.sh`.*"))
          | {login: (.user.login // ""), created_at: (.created_at // ""), body}]
      | sort_by(.created_at) | reverse' 2>/dev/null)" || return 1
  [ "$summaries" != '[]' ] || return 3
  invoker="$(gh api user --jq '.login // ""' 2>/dev/null </dev/null)" || invoker=""
  while IFS= read -r summary; do
    login="$(printf '%s' "$summary" | jq -r .login)" || return 1
    [ -n "$login" ] || continue
    if [ "$login" != "$invoker" ]; then
      rc=0
      permission="$(workflow_human_marker_author_permission "$repo" "$login" fail-closed-except-404)" || rc=$?
      [ "$rc" -le 1 ] || return 1
      case "$rc:$permission" in 0:admin|0:maintain|0:write) ;; *) continue ;; esac
    fi
    body="$(printf '%s' "$summary" | jq -r .body)" || return 1
    break
  done < <(printf '%s' "$summaries" | jq -c '.[]')
  [ -n "$body" ] || return 1
  payload="$(printf '%s\n' "$body" | reviewer_loop_history_extract_latest_json)" || return 1
  printf '%s' "$payload" | jq -ce '
    select(.schema == "reviewer_loop_history.v1" and (.entries | type) == "array"
           and (.history_status // "available") == "available")' 2>/dev/null || return 1
}

# workflow_local_verdict_deferral_state <repo> <pr> <head> <ledger_payload>
# Whether the local-ai-reviewer verdict the ledger records for <head> depends
# on human deferrals (#2344), and whether they are valid now. The record is the
# newer of the latest completed verdict (clean or needs_fixes) and the latest
# human override; a later attempt without a verdict cannot hide it. Prints
# {"state", "deferrals"}, always with status 0:
#   independent - no such record, an override, or a verdict without deferrals
#   covered     - every deferral the record depends on is valid now
#   uncovered   - at least one is not
#   unreadable  - the record is malformed or the deferrals cannot be read
# `covered` never replaces the caller's own check of the recorded result.
# `deferrals` holds the deferrals the record says were applied.
workflow_local_verdict_deferral_state() {
  local repo="${1:-}" pr="${2:-}" head="${3:-}" payload="${4:-}"
  local record helper resolved deferrals state
  helper="$(workflow_script_dir)/local-finding-deferral.py"
  if ! [[ "$head" =~ ^[0-9a-f]{40}$ ]] ||
      ! record="$(printf '%s' "$payload" | jq -ce --arg head "$head" '
        if (.schema // "reviewer_loop_history.v1") == "reviewer_loop_history.v1" and (.entries | type) == "array"
        then . else error("ledger") end
        | [.entries[] | . as $entry | (.platform_results // [])[]
            | select(.platform == "local-ai-reviewer")
            | select(.result == "clean" or .result == "needs_fixes"
                     or (.result == "skipped" and .raw_reason == "human_override"))
            | select((($entry.reviewed_heads // []) | map(select(.platform == "local-ai-reviewer"))
                      | last | .reviewed_head // "") == $head)
            | {iteration: ($entry.iteration // 0), record: .}]
        | {record: (sort_by(.iteration) | last | .record // null)}' 2>/dev/null)"; then
    printf '{"state":"unreadable","deferrals":[]}\n'
    return 0
  fi
  if printf '%s' "$record" | jq -e '.record == null or .record.result == "skipped"' >/dev/null; then
    printf '{"state":"independent","deferrals":[]}\n'
    return 0
  fi
  resolved="$(printf '%s' "$record" | jq -c '. + {deferrals: null}' | python3 "$helper" resolve)" || resolved='{}'
  case "$(printf '%s' "$resolved" | jq -r '.dependence // "unreadable"')" in
    independent) printf '{"state":"independent","deferrals":[]}\n'; return 0 ;;
    dependent) ;;
    *) printf '{"state":"unreadable","deferrals":[]}\n'; return 0 ;;
  esac
  state=unreadable
  if deferrals="$(workflow_finding_deferrals_json "$repo" "$pr" "$head")" &&
      resolved="$(printf '%s' "$record" | jq -c --argjson live "$deferrals" '. + {deferrals: $live}' |
        python3 "$helper" resolve)"; then
    case "$(printf '%s' "$resolved" | jq -r .required_covered)" in
      true) state=covered ;;
      false) state=uncovered ;;
    esac
  fi
  printf '%s' "$record" | jq -c --arg state "$state" '{state: $state, deferrals: .record.finding_deferrals}'
}

# Shared loop/readiness decision. The caller authenticates the request and
# binds it to this head using the existing PR-Agent selector before calling.
workflow_pr_agent_evidence_verdict() {
  local repo="$1" pr="$2" head="$3" request="$4" body="$5"
  local inspection verdict tmp
  inspection="$(printf '%s' "$body" | bash "$(workflow_script_dir)/apply-readiness-labels.sh" --inspect-pr-agent)" || {
    printf 'escalate'; return;
  }
  verdict="$(printf '%s' "$inspection" | jq -r .verdict)"
  if [ "$(printf '%s' "$inspection" | jq -r .verification_only)" != true ]; then
    printf '%s' "$verdict"; return
  fi
  tmp="$(mktemp)" || { printf escalate; return; }
  if workflow_collect_review_evidence "$repo" "$pr" "$head" "$tmp" &&
      workflow_review_evidence_ledger_proof "$repo" "$pr" "$head" "$request" "$tmp" >/dev/null; then
    verdict=clean
  else verdict=verification_pending; fi
  rm -f "$tmp"
  printf '%s' "$verdict"
}
