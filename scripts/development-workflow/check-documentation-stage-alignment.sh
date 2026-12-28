#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

COMMENT_MARKER="<!-- documentation-stage-alignment -->"
MISMATCH_EXIT=8
INFRASTRUCTURE_EXIT=10
# GitHub rejects comments above 65536 characters, so the warning comment lists
# at most this many unexpected files, each cut to this many characters. The
# command output always lists every file in full.
WARNING_FILE_LIMIT=200
WARNING_NAME_LIMIT=250

usage() {
  cat <<'EOF'
Usage:
  ./scripts/development-workflow/check-documentation-stage-alignment.sh --pr <number> [--json]
  ./scripts/development-workflow/check-documentation-stage-alignment.sh --input <file> [--json]

Checks whether spec/* and implementation-plan/* PRs contain only the expected
documentation-stage artifacts before ready-for-human-review is applied.
A spec PR may also carry design assets under <dev-folder>/assets/ when the
same PR changes that development folder's 1_*_specs.md document.
In a repository opted in to the HTML Mockup Framework with the Knowledge
repository home (the design block of .ai-dev-workflow.yaml at the PR head), a
spec PR that changes a spec document may also carry design tree files: the
design README, the token file and files under the mockups folder of the
design root (#2209, BR12).
EOF
}

pr_number=""
input_file=""
json_output=0

error_exit() {
  echo "ERROR: $*" >&2
  exit 1
}

infrastructure_exit() {
  echo "ERROR: $*" >&2
  exit "$INFRASTRUCTURE_EXIT"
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
  local repo pr_json file_pages files_json file_count

  if ! gh_available; then
    infrastructure_exit "GitHub CLI authentication is required for this script"
  fi
  if ! repo="$(repo_slug)"; then
    infrastructure_exit "failed to determine GitHub repository"
  fi

  if ! pr_json="$(gh pr view "$number" --repo "$repo" --json number,headRefName,baseRefName,title,headRefOid 2>/dev/null)"; then
    infrastructure_exit "failed to read PR #$number"
  fi
  if [ -z "$pr_json" ]; then
    infrastructure_exit "empty PR response for #$number"
  fi
  # The PR diff endpoint (gh pr diff) answers HTTP 406 above 300 files, so read
  # the paginated files API (#2370). It lists at most 3000 files, above the
  # 1000-file limit below, so a truncated list never passes as complete. A
  # renamed file counts under its new path only, as in git diff --name-only.
  if ! file_pages="$(gh api "repos/${repo}/pulls/${number}/files?per_page=100" --paginate --jq '[.[].filename]' 2>/dev/null)"; then
    infrastructure_exit "failed to read changed files for PR #$number"
  fi
  if ! files_json="$(printf '%s\n' "$file_pages" |
    jq -s -c 'add // [] | map(if type == "string" and length > 0 then . else error("invalid filename") end)' 2>/dev/null)"; then
    infrastructure_exit "failed to normalize changed files for PR #$number"
  fi
  if ! file_count="$(printf '%s\n' "$files_json" | jq 'length')"; then
    infrastructure_exit "failed to normalize changed files for PR #$number"
  fi
  if [ "$file_count" -gt 1000 ]; then
    infrastructure_exit "changed file list exceeds documentation-stage alignment limit of 1000 files"
  fi

  # File lists go through stdin: Linux caps one argument at 128 KiB, which a
  # long list passed with --argjson can exceed.
  if ! printf '%s\n%s\n' "$pr_json" "$files_json" | jq -s --arg repo "$repo" '.[1] as $files | .[0] | {
    pr_number: .number,
    title: (.title // ""),
    head: .headRefName,
    base: .baseRefName,
    changed_files: $files,
    head_sha: (.headRefOid // ""),
    repo: $repo,
    live: true
  }'; then
    infrastructure_exit "failed to normalize PR metadata for #$number"
  fi
}

stage_for_head() {
  case "$1" in
    spec/*) echo "spec" ;;
    implementation-plan/*) echo "plan" ;;
    *) echo "not_applicable" ;;
  esac
}

path_allowed_for_stage() {
  local stage="$1"
  local path="$2"

  case "$stage" in
    spec)
      [[ "$path" =~ ^docs/specs/developments/.+/1_.+_specs(\.doc)?\.md$ ]]
      ;;
    plan)
      workflow_is_plan_document_path "$path" ||
        [[ "$path" =~ ^docs/testing/.+\.smoke-test\.md$ ]]
      ;;
    *)
      return 1
      ;;
  esac
}

path_has_unsafe_segment() {
  case "/$1/" in
    */./*|*/../*|*//*) return 0 ;;
  esac
  return 1
}

spec_document_folder() {
  local path="$1"

  if path_has_unsafe_segment "$path"; then
    return 1
  fi
  # The caller keeps folders in a newline-separated list, where a folder name
  # with a line break would read as two folders and allow an unrelated one.
  case "$path" in
    *$'\n'*) return 1 ;;
  esac
  if [[ "$path" =~ ^(docs/specs/developments/.+)/1_[^/]+_specs(\.doc)?\.md$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi
  return 1
}

# Protocol 01 copies confirmed design assets into <dev-folder>/assets/ in the
# spec PR. Allow them only when the same PR changes that folder's
# 1_*_specs.md document (#1994).
spec_design_asset_allowed() {
  local path="$1"
  local spec_folders="$2"
  local folder

  if path_has_unsafe_segment "$path"; then
    return 1
  fi
  while IFS= read -r folder; do
    [ -z "$folder" ] && continue
    case "$path" in
      "$folder"/assets/?*) return 0 ;;
    esac
  done <<< "$spec_folders"
  return 1
}

# design_tree_file <prefix> <path> — true when <path> is a design tree file
# under the design root whose repository-relative prefix is <prefix>
# (workflow_design_root_prefix): the design README, the token file, or a file
# under the mockups folder (#2209, BR12). Paths with a ".", ".." or empty
# segment never match.
design_tree_file() {
  local prefix="$1"
  local path="$2"

  path_has_unsafe_segment "$path" && return 1
  case "$path" in
    "${prefix}README.md" | "${prefix}tokens.json") return 0 ;;
    "${prefix}mockups/"?*) return 0 ;;
  esac
  return 1
}

# head_config_to_folder <state_json> <folder> — writes the PR head's
# .ai-dev-workflow.yaml into <folder> when the head has one. Returns 1 when
# the read failed (P9 step 3), 0 otherwise (no file is a successful read).
# --input fixtures carry the text in head_config (string, or null/absent for
# no file) and head_config_error: true for a failed read; live mode reads the
# head tree and blob through the GitHub REST API.
head_config_to_folder() {
  local state_json="$1"
  local folder="$2"
  local repo head_sha tree entry blob_sha mode blob encoding

  if [ "$(printf '%s\n' "$state_json" | jq -r '.live // false')" != "true" ]; then
    if [ "$(printf '%s\n' "$state_json" | jq -r '.head_config_error // false')" = "true" ]; then
      return 1
    fi
    if [ "$(printf '%s\n' "$state_json" | jq -r '.head_config | type')" = "string" ]; then
      printf '%s\n' "$state_json" | jq -j '.head_config' > "$folder/.ai-dev-workflow.yaml" || return 1
    fi
    return 0
  fi

  repo="$(printf '%s\n' "$state_json" | jq -r '.repo // ""')"
  head_sha="$(printf '%s\n' "$state_json" | jq -r '.head_sha // ""')"
  [ -n "$repo" ] || return 1
  [[ "$head_sha" =~ ^[0-9a-f]{40}$ ]] || return 1
  if ! tree="$(gh api "repos/${repo}/git/trees/${head_sha}" 2>/dev/null)" || [ -z "$tree" ]; then
    return 1
  fi
  if ! entry="$(printf '%s\n' "$tree" |
    jq -c '[.tree[]? | select(.path == ".ai-dev-workflow.yaml" and .type == "blob")][0] // empty')"; then
    return 1
  fi
  [ -n "$entry" ] || return 0
  mode="$(printf '%s\n' "$entry" | jq -r '.mode // ""')"
  blob_sha="$(printf '%s\n' "$entry" | jq -r '.sha // ""')"
  [ "$mode" != "120000" ] || return 1
  [[ "$blob_sha" =~ ^[0-9a-f]{40}$ ]] || return 1
  if ! blob="$(gh api "repos/${repo}/git/blobs/${blob_sha}" 2>/dev/null)" || [ -z "$blob" ]; then
    return 1
  fi
  encoding="$(printf '%s\n' "$blob" | jq -r '.encoding // ""')" || return 1
  [ "$encoding" = "base64" ] || return 1
  printf '%s\n' "$blob" | jq -r '.content // ""' | tr -d '\n' | base64_decode > "$folder/.ai-dev-workflow.yaml" ||
    return 1
  return 0
}

base64_decode() {
  if grep -q -- '--decode' <<<"$(base64 --help 2>&1)"; then
    base64 --decode
  else
    base64 -D
  fi
}

classify_state() {
  local state_json="$1"
  local head stage changed_count unexpected_json result aligned reason
  local design_opt_in="" design_home=""

  if [ "$(printf '%s\n' "$state_json" | jq -r '.diff_error // false')" = "true" ]; then
    infrastructure_exit "fixture indicates changed-file read failure"
  fi

  head="$(printf '%s\n' "$state_json" | jq -r '.head // .headRefName // ""')"
  stage="$(stage_for_head "$head")"

  if [ "$stage" = "not_applicable" ]; then
    jq -n \
      --arg stage "$stage" \
      --arg head "$head" \
      --arg result "not_applicable" \
      --arg marker "$COMMENT_MARKER" \
      '{stage: $stage, head: $head, result: $result, aligned: true, unexpected_files: [], warning_marker: $marker}'
    return 0
  fi

  if [ "$(printf '%s\n' "$state_json" | jq -r '.head_config | type')" != "string" ] &&
    [ "$(printf '%s\n' "$state_json" | jq -r '.head_config | type')" != "null" ]; then
    error_exit "fixture head_config must be a string or null"
  fi

  changed_count="$(printf '%s\n' "$state_json" | jq '[.changed_files[]?, .files[]?.path?] | length')"
  unexpected_json='[]'

  if [ "$changed_count" -eq 0 ]; then
    aligned=false
    result="mismatch"
    reason="no stage artifact changed"
  else
    local encoded path folder spec_folders=""
    local -a paths=()
    local -a unexpected_paths=()
    while IFS= read -r encoded; do
      [ -z "$encoded" ] && continue
      path="$(printf '%s' "$encoded" | base64_decode)"
      paths+=("$path")
      if [ "$stage" = "spec" ] && folder="$(spec_document_folder "$path")"; then
        spec_folders="${spec_folders}${folder}"$'\n'
      fi
    done <<EOF
$(printf '%s\n' "$state_json" | jq -r '[.changed_files[]?, .files[]?.path?] | .[] | @base64')
EOF
    for path in ${paths[@]+"${paths[@]}"}; do
      if path_allowed_for_stage "$stage" "$path"; then
        continue
      fi
      if [ "$stage" = "spec" ] && spec_design_asset_allowed "$path" "$spec_folders"; then
        continue
      fi
      unexpected_paths+=("$path")
    done

    # BR12 (#2209): consult the design opt-in at the PR head only for a spec
    # PR that changes a spec document and still has unexpected paths, so
    # every other PR is checked exactly as before.
    local config_read=ok config_dir optin_out prefix design_root line
    local -a still_unexpected=()
    if [ "$stage" = "spec" ] && [ -n "$spec_folders" ] && [ "${#unexpected_paths[@]}" -gt 0 ]; then
      config_dir="$(mktemp -d)" || infrastructure_exit "failed to create a temporary folder"
      # classify_state runs in a command substitution, so this EXIT trap
      # removes the folder when the subshell exits.
      # shellcheck disable=SC2064
      trap "rm -rf '$config_dir'" EXIT
      if head_config_to_folder "$state_json" "$config_dir"; then
        if ! optin_out="$(workflow_design_opt_in "$config_dir")" || [ -z "$optin_out" ]; then
          config_read=failed
        fi
      else
        config_read=failed
      fi
      if [ "$config_read" = "failed" ]; then
        design_opt_in="unreadable"
      else
        design_root=""
        while IFS= read -r line; do
          case "$line" in
            DESIGN_OPT_IN=*) design_opt_in="${line#DESIGN_OPT_IN=}" ;;
            DESIGN_HOME=*) design_home="${line#DESIGN_HOME=}" ;;
            DESIGN_ROOT=*) design_root="${line#DESIGN_ROOT=}" ;;
          esac
        done <<EOF
$optin_out
EOF
        if [ "$design_opt_in" = "not_opted_in" ]; then
          design_opt_in=""
        elif [ "$design_opt_in" != "opted_in" ]; then
          design_home=""
        fi
        if [ "$design_opt_in" = "opted_in" ] && [ "$design_home" = "knowledge" ] &&
          prefix="$(workflow_design_root_prefix "$design_root")"; then
          for path in ${unexpected_paths[@]+"${unexpected_paths[@]}"}; do
            if ! design_tree_file "$prefix" "$path"; then
              still_unexpected+=("$path")
            fi
          done
          unexpected_paths=(${still_unexpected[@]+"${still_unexpected[@]}"})
        fi
      fi
    fi

    for path in ${unexpected_paths[@]+"${unexpected_paths[@]}"}; do
      unexpected_json="$(printf '%s\n' "$unexpected_json" | jq --arg path "$path" '. + [$path]')"
    done
    if [ "$(printf '%s\n' "$unexpected_json" | jq 'length')" -gt 0 ]; then
      aligned=false
      result="mismatch"
      reason="unexpected implementation or non-stage files changed"
      if [ "$config_read" = "failed" ]; then
        reason="${reason}; the design opt-in at the PR head could not be read, so design tree files were checked as today"
      fi
    else
      aligned=true
      result="aligned"
      reason="all changed files match the documentation-stage allowlist"
    fi
  fi

  printf '%s\n' "$unexpected_json" | jq \
    --arg stage "$stage" \
    --arg head "$head" \
    --arg result "$result" \
    --arg reason "$reason" \
    --arg marker "$COMMENT_MARKER" \
    --argjson aligned "$aligned" \
    --arg design_opt_in "$design_opt_in" \
    --arg design_home "$design_home" \
    '. as $unexpected
      | {stage: $stage, head: $head, result: $result, aligned: $aligned, reason: $reason, unexpected_files: $unexpected, warning_marker: $marker}
      + (if $design_opt_in != "" then {design_opt_in: $design_opt_in} else {} end)
      + (if $design_home != "" then {design_home: $design_home} else {} end)'
}

warning_body() {
  local result_json="$1"

  printf '%s\n' "$result_json" | jq -r --arg marker "$COMMENT_MARKER" --argjson limit "$WARNING_FILE_LIMIT" \
    --argjson name_limit "$WARNING_NAME_LIMIT" '
    $marker + "\n" +
    "### Documentation-stage alignment mismatch\n\n" +
    "This PR is on " + .head + ", so Protocol 91 Step 8a blocks ready-for-human-review until the diff contains only expected " + .stage + "-stage artifacts or the mismatch is escalated.\n\n" +
    "**Reason:** " + .reason + "\n\n" +
    (if (.unexpected_files | length) > 0 then
      "**Unexpected files:**\n" + (.unexpected_files[:$limit] |
        map("- " + (gsub("[\\r\\n]"; " ") | if length > $name_limit then .[:$name_limit] + "..." else . end)) | join("\n")) + "\n" +
      (if (.unexpected_files | length) > $limit then
        "- ... and \((.unexpected_files | length) - $limit) more; run the check with --pr to list them all.\n"
      else "" end)
    else
      "**Unexpected files:** none; no stage artifact was found in the PR diff.\n"
    end) +
    "\n_Posted automatically by check-documentation-stage-alignment.sh._"
  '
}

post_or_update_warning() {
  local number="$1"
  local result_json="$2"
  local repo comments existing_id body

  body="$(warning_body "$result_json")"
  if ! repo="$(repo_slug)"; then
    echo "ERROR: failed to determine GitHub repository" >&2
    return "$INFRASTRUCTURE_EXIT"
  fi
  if ! comments="$(gh api "repos/${repo}/issues/${number}/comments" --paginate --slurp 2>/dev/null)"; then
    echo "ERROR: failed to read PR comments for #$number" >&2
    return "$INFRASTRUCTURE_EXIT"
  fi
  if ! existing_id="$(printf '%s\n' "$comments" |
    jq -r --arg marker "$COMMENT_MARKER" '[.[][] | select((.body // "") | contains($marker))][-1].id // ""')"; then
    echo "ERROR: failed to parse PR comments for #$number" >&2
    return "$INFRASTRUCTURE_EXIT"
  fi

  if [ -n "$existing_id" ]; then
    if ! gh api -X PATCH "repos/${repo}/issues/comments/${existing_id}" -f body="$body" >/dev/null; then
      echo "ERROR: failed to update documentation-stage warning comment for PR #$number" >&2
      return "$INFRASTRUCTURE_EXIT"
    fi
  else
    if ! gh pr comment "$number" --repo "$repo" --body "$body" >/dev/null; then
      echo "ERROR: failed to post documentation-stage warning comment for PR #$number" >&2
      return "$INFRASTRUCTURE_EXIT"
    fi
  fi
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
    --json)
      json_output=1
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

if [ -n "$pr_number" ] && [ -n "$input_file" ]; then
  echo "Pass --pr or --input, not both." >&2
  exit 64
fi
if [ -z "$pr_number" ] && [ -z "$input_file" ]; then
  echo "Pass exactly one of --pr or --input." >&2
  exit 64
fi
if [ -n "$pr_number" ] && ! is_positive_int "$pr_number"; then
  echo "--pr must be a positive integer." >&2
  exit 64
fi

state_json=""
if [ -n "$input_file" ]; then
  set +e
  state_json="$(normalize_fixture "$input_file")"
  state_status=$?
  set -e
else
  set +e
  state_json="$(live_pr_state "$pr_number")"
  state_status=$?
  set -e
fi
if [ "$state_status" -ne 0 ]; then
  exit "$state_status"
fi

set +e
result_json="$(classify_state "$state_json")"
result_status=$?
set -e
if [ "$result_status" -ne 0 ]; then
  exit "$result_status"
fi

if [ "$(printf '%s\n' "$result_json" | jq -r '.result')" = "mismatch" ] && [ -n "$pr_number" ]; then
  if ! post_or_update_warning "$pr_number" "$result_json"; then
    echo "WARNING: documentation-stage mismatch detected, but the warning comment could not be posted or updated. Readiness remains blocked with exit $MISMATCH_EXIT." >&2
  fi
fi

if [ "$json_output" -eq 1 ]; then
  printf '%s\n' "$result_json"
else
  printf 'DOCUMENTATION_STAGE_ALIGNMENT=%s\n' "$(printf '%s\n' "$result_json" | jq -r '.result')"
  printf 'STAGE=%s\n' "$(printf '%s\n' "$result_json" | jq -r '.stage')"
  printf 'REASON=%s\n' "$(printf '%s\n' "$result_json" | jq -r '.reason // ""')"
  printf '%s\n' "$result_json" | jq -r '.design_opt_in // empty | "DESIGN_OPT_IN=" + .'
  printf '%s\n' "$result_json" | jq -r '.unexpected_files[]? | "UNEXPECTED_FILE=" + .'
fi

if [ "$(printf '%s\n' "$result_json" | jq -r '.result')" = "mismatch" ]; then
  exit "$MISMATCH_EXIT"
fi
