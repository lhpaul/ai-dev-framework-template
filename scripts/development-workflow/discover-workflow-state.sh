#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

usage() {
  cat <<'EOF'
Usage: ./scripts/development-workflow/discover-workflow-state.sh [--repo <name>] [--repo-root <path>]

Discovers workflow state. In workflow_hub mode, --repo selects the product
repository used for implementation branch and PR inspection. --repo-root also
selects the tracker config.
EOF
}

target_repo=""
repo_root="$REPO_ROOT"

require_option_value() {
  local option="$1"
  if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
    echo "$option requires a value." >&2
    usage >&2
    exit 64
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo)
      require_option_value "$@"
      target_repo="$2"
      shift 2
      ;;
    --repo-root)
      require_option_value "$@"
      repo_root="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 64
      ;;
  esac
done

print_filtered_refs() {
  local refs="$1"
  local pattern="$2"
  local matches=""
  local grep_status=0

  set +e
  matches="$(printf '%s\n' "$refs" | grep -E "$pattern")"
  grep_status=$?
  set -e

  case "$grep_status" in
    0) printf '%s\n' "$matches" ;;
    1) echo "(none)" ;;
    *) return "$grep_status" ;;
  esac
}

repo_root="$( { CDPATH='' cd -- "$repo_root" && pwd -P; } 2>/dev/null)" || { printf 'configuration: checkout access error\n' >&2; exit 2; }
workflow_command_with_safe_stderr cd "$repo_root"

mode_context="$(workflow_repository_mode "$repo_root")"
workflow_mode="$(workflow_context_value WORKFLOW_MODE "$mode_context")"
repo_context=""
target_github_repo=""
target_local_path=""
target_repo_name=""
target_default_branch=""

if [ "$workflow_mode" = "workflow_hub" ]; then
  # Optional selection is distinct from a selected context failing validation.
  configured_repos="$(workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" list-product-repos --repo-root "$repo_root")" || exit 2
  selected_for_context="$target_repo"
  if [ -z "$selected_for_context" ]; then
    selected_for_context="$(printf '%s\n' "$configured_repos" | awk 'NF { name=$0; count++ } END { if (count == 1) print name }')"
  fi
  if [ -n "$selected_for_context" ] && grep -Fxq -- "$selected_for_context" <<< "$configured_repos"; then
    repo_context="$(workflow_command_with_safe_stderr workflow_repository_context "$selected_for_context" "$repo_root")" || exit 2
    target_github_repo="$(workflow_github_repo_from_context "$repo_context")"
    target_local_path="$(workflow_context_value TARGET_LOCAL_PATH "$repo_context")"
    target_repo_name="$(workflow_context_value TARGET_REPO_NAME "$repo_context")"
    target_default_branch="$(workflow_context_value TARGET_DEFAULT_BRANCH "$repo_context")"
  fi
else
  repo_context="$(workflow_repository_context "" "$repo_root")"
  target_github_repo="$(workflow_github_repo_from_context "$repo_context")"
  target_local_path="$(workflow_context_value TARGET_LOCAL_PATH "$repo_context")"
  target_repo_name="$(workflow_context_value TARGET_REPO_NAME "$repo_context")"
  target_default_branch="$(workflow_context_value TARGET_DEFAULT_BRANCH "$repo_context")"
fi

echo "== repository context =="
print_kv WORKFLOW_MODE "$workflow_mode"
if [ "$workflow_mode" = "workflow_hub" ]; then
  if [ -n "$repo_context" ]; then
    print_kv ACTION_REPOSITORY_KIND "product_repo_owned"
    print_kv ACTION_REPOSITORY "$target_repo_name"
    print_kv ACTION_GITHUB_REPO "$target_github_repo"
    print_kv TARGET_GITHUB_REPO "$target_github_repo"
    print_kv TARGET_LOCAL_PATH "$target_local_path"
    print_kv TARGET_DEFAULT_BRANCH "$target_default_branch"
  else
    print_kv ACTION_REPOSITORY_KIND "selection_missing"
    print_kv ACTION_REPOSITORY ""
    print_kv ACTION_GITHUB_REPO ""
    echo "NOTE: product repository selection is required for product-owned implementation branch and PR inspection."
  fi
else
  print_kv ACTION_REPOSITORY_KIND "single_repo_context"
  print_kv ACTION_REPOSITORY "$target_repo_name"
  print_kv ACTION_GITHUB_REPO "$target_github_repo"
  print_kv TARGET_GITHUB_REPO "$target_github_repo"
fi
echo

# Check if an issue tracker is configured and remind the caller
tracker_provider="$(workflow_issue_tracker_provider_raw "$(workflow_target_config_file "$repo_root")")"
if [ -n "$tracker_provider" ] && [ "$tracker_provider" != "none" ]; then
  echo "== issue tracker =="
  echo "Provider: $tracker_provider (query the tracker for authoritative item status)"
  echo "NOTE: Development folders and VCS state below are supplementary — the tracker is the primary source of truth."
  echo
fi

echo "== git status =="
git status --short --branch

echo
echo "== workflow branches =="
branch_refs="$(git for-each-ref --format='%(refname:short)' refs/heads refs/remotes)"
if [ -n "$branch_refs" ]; then
  print_filtered_refs "$branch_refs" '(^|/)(spec|implementation-plan|feature|feat|refactor|fix|hotfix|release)/'
else
  echo "(none)"
fi
if [ "$workflow_mode" = "workflow_hub" ] && [ -n "$target_local_path" ] && [ -d "$target_local_path/.git" ]; then
  echo
  echo "== product workflow branches =="
  product_branch_refs="$(git -C "$target_local_path" for-each-ref --format='%(refname:short)' refs/heads refs/remotes)"
  if [ -n "$product_branch_refs" ]; then
    print_filtered_refs "$product_branch_refs" '(^|/)(feature|feat|refactor|fix|hotfix)/'
  else
    echo "(none)"
  fi
fi

echo
echo "== worktrees =="
git worktree list
if [ "$workflow_mode" = "workflow_hub" ] && [ -n "$target_local_path" ] && [ -d "$target_local_path/.git" ]; then
  echo
  echo "== product worktrees =="
  git -C "$target_local_path" worktree list
fi

echo
echo "== development folders =="
if [ -d "docs/specs/developments" ]; then
  while IFS= read -r folder; do
    workflow_inherited_development_folder "$folder" || printf '%s\n' "$folder"
  done < <(find "docs/specs/developments" -mindepth 1 -maxdepth 1 -type d | sort)
else
  echo "(none)"
fi

echo
echo "== open pull requests =="
if gh_available; then
  echo "-- hub repository --"
  gh pr list --state open --limit 100 --json number,title,headRefName,baseRefName,labels,statusCheckRollup \
    --jq "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
      if length == 0 then
        "(none)"
      else
        .[]
        | [
            ("#" + (.number | tostring)),
            .headRefName,
            ("base=" + .baseRefName),
            ("labels=" + ([.labels[].name] | join(","))),
            ("checks=" + (
              [.statusCheckRollup | dedupe_status_check_rollup | .[] | ([.conclusion, .state, .status] | map(select(type == "string" and . != "")) | first // "unknown")]
              | join(",")
            )),
            .title
          ]
        | @tsv
      end
    '
  if [ "$workflow_mode" = "workflow_hub" ] && [ -n "$target_github_repo" ]; then
    echo "-- product repository: $target_github_repo --"
    gh pr list --repo "$target_github_repo" --state open --limit 100 --json number,title,headRefName,baseRefName,labels,statusCheckRollup \
      --jq "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
        if length == 0 then
          "(none)"
        else
          .[]
          | [
              ("#" + (.number | tostring)),
              .headRefName,
              ("base=" + .baseRefName),
              ("labels=" + ([.labels[].name] | join(","))),
              ("checks=" + (
                [.statusCheckRollup | dedupe_status_check_rollup | .[] | ([.conclusion, .state, .status] | map(select(type == "string" and . != "")) | first // "unknown")]
                | join(",")
              )),
              .title
            ]
          | @tsv
        end
      '
  fi
else
  echo "(gh unavailable)"
fi
