#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/development-workflow/workflow-next-action.sh --branch <branch> [--repo <name>] [--repo-root <path>]
  ./scripts/development-workflow/workflow-next-action.sh --pr <number> [--repo <name>] [--repo-root <path>]
  ./scripts/development-workflow/workflow-next-action.sh --development <path> [--repo <name>] [--repo-root <path>]

Classifies the next deterministic workflow action and prints stable key=value lines.
--repo-root also selects the tracker config.

Any target accepts --scan-snapshot <invocation-file>. That mode requires
WORKFLOW_SCAN_INVOCATION_ID and matching repository/effective project owner and
number. It uses one complete current record, makes no live tracker/PR reads or
fetch, and refuses stale/incomplete snapshots without a live-read fallback.
Outside snapshot mode, --development runs 'git fetch --prune origin' unless
WORKFLOW_SKIP_FETCH is set (e.g. one fetch before looping over development folders).
EOF
}

# Escape string for use in extended regular expression (grep -E). POSIX sed: ] first in
# bracket expression makes it literal; prefix each ERE metacharacter with backslash.
ere_escape() {
  printf '%s\n' "$1" | sed 's/[]\.^$*+?{}()|[\]/\\&/g'
}

branch_name=""
pr_number=""
development_path=""
scan_snapshot=""
target_repo=""
repo_root="$(workflow_repo_root)"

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
    --scan-snapshot)
      require_option_value "$@"
      scan_snapshot="$2"
      shift 2
      ;;
    --branch)
      require_option_value "$@"
      branch_name="$2"
      shift 2
      ;;
    --pr)
      require_option_value "$@"
      pr_number="$2"
      shift 2
      ;;
    --development)
      require_option_value "$@"
      development_path="$2"
      shift 2
      ;;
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

targets=0
[ -n "$branch_name" ] && targets=$((targets + 1))
[ -n "$pr_number" ] && targets=$((targets + 1))
[ -n "$development_path" ] && targets=$((targets + 1))

if [ "$targets" -ne 1 ]; then
  usage >&2
  exit 64
fi

repo_root="$( { CDPATH='' cd -- "$repo_root" && pwd -P; } 2>/dev/null)" || { printf 'configuration: checkout access error\n' >&2; exit 2; }
workflow_command_with_safe_stderr cd "$repo_root"
if [ -n "$scan_snapshot" ]; then
  snapshot_args=(--repo-root "$repo_root" --scan-snapshot "$scan_snapshot" --mode next)
  [ -n "$target_repo" ] && snapshot_args+=(--repo "$target_repo")
  [ -n "$development_path" ] && snapshot_args+=(--development "$development_path")
  [ -n "$branch_name" ] && snapshot_args+=(--branch "$branch_name")
  [ -n "$pr_number" ] && snapshot_args+=(--pr "$pr_number")
  exec python3 "$SCRIPT_DIR/workflow-portfolio-scan.py" "${snapshot_args[@]}"
fi

mode_context="$(workflow_repository_mode "$repo_root")"
workflow_mode="$(workflow_context_value WORKFLOW_MODE "$mode_context")"

implementation_issue_number() {
  local source="${branch_name:-}"
  local slug=""

  if [ -n "$source" ]; then
    if [[ "$source" =~ ^(feature|feat|fix|refactor|hotfix)/([A-Za-z]{2,8}-)?([0-9]+)($|-) ]]; then
      printf '%s\n' "${BASH_REMATCH[3]}"
      return 0
    fi
  fi

  if [ -n "$development_path" ]; then
    slug="$(basename "$development_path" | sed 's/^[0-9]\{14\}_//')"
    if [[ "$slug" =~ ^([0-9]+)- ]]; then
      printf '%s\n' "${BASH_REMATCH[1]}"
      return 0
    fi
  fi

  return 1
}

repo_root_tracker_provider() {
  local config_file="$repo_root/.ai-dev-workflow.yaml"
  local raw_provider=""

  if [ -f "$config_file" ]; then
    if ! raw_provider="$(workflow_config_provider issue_tracker "$config_file" 2>/dev/null)"; then
      printf 'configuration: configuration validation error; key=issue_tracker.provider\n' >&2
      return 2
    fi
  fi
  workflow_normalize_issue_tracker_provider "$raw_provider"
}

implementation_item_is_hub_only() {
  local issue_number=""
  local tracker_provider=""
  local tracker_type=""

  issue_number="$(implementation_issue_number 2>/dev/null)" || return 1
  if ! tracker_provider="$(repo_root_tracker_provider)"; then
    return 2
  fi
  if [ "$tracker_provider" != "github_projects" ]; then
    return 1
  fi
  if ! tracker_type="$(get_tracker_type_for_issue "$issue_number" "$(workflow_target_config_file "$repo_root")")"; then
    return 2
  fi
  [ "$tracker_type" = "Workflow" ]
}

_implementation_hub_only_cache=""
_implementation_hub_only_cache_key=""

implementation_item_identity_key() {
  printf '%s|%s|%s|%s\n' "$repo_root" "${branch_name:-}" "${development_path:-}" "${pr_number:-}"
}

implementation_item_is_hub_only_cached() {
  local cache_key=""
  local hub_only_status=0

  cache_key="$(implementation_item_identity_key)"
  if [ "$_implementation_hub_only_cache_key" != "$cache_key" ]; then
    _implementation_hub_only_cache=""
    _implementation_hub_only_cache_key="$cache_key"
  fi

  if [ -z "$_implementation_hub_only_cache" ]; then
    if implementation_item_is_hub_only; then
      _implementation_hub_only_cache="true"
    else
      hub_only_status=$?
      case "$hub_only_status" in
        2) _implementation_hub_only_cache="error" ;;
        *) _implementation_hub_only_cache="false" ;;
      esac
    fi
  fi
  case "$_implementation_hub_only_cache" in
    true) return 0 ;;
    error) return 2 ;;
    *) return 1 ;;
  esac
}

repository_context_for_action() {
  local action_kind="$1"
  local context=""
  local action_repository_kind="single_repo_context"
  local action_repository=""
  local action_github_repo=""
  local action_local_path=""
  local routing_json=""
  local routing_outcome=""
  local routing_continue=""
  local routing_status=0
  local routing_args=()

  if [ "$workflow_mode" = "workflow_hub" ]; then
    case "$action_kind" in
      implementation)
        routing_args=(
          python3 "$SCRIPT_DIR/work-item-repository-routing.py"
          --repo-root "$repo_root"
          --repository-mode "$workflow_mode"
          --stage implementation
          --item-identifier "${branch_name:-${development_path:-${pr_number:-implementation}}}"
          --json
        )
        if [ -n "$target_repo" ]; then
          routing_args+=(--selected-product-repo-key "$target_repo")
        fi
        set +e
        implementation_item_is_hub_only_cached
        hub_only_status=$?
        set -e
        case "$hub_only_status" in
          0) routing_args+=(--hub-only) ;;
          2) return 3 ;;
        esac
        routing_json="$( ${routing_args[@]+"${routing_args[@]}"} 2>&1)" || routing_status=$?
        if [ "$routing_status" -ne 0 ]; then
          # Every classifier execution failure is fatal. Selection-required is
          # a well-formed status0 JSON decision, never a failed child process.
          # Captured output can mix functional data and diagnostics, so do not
          # publish it on failure, even when the child failed unexpectedly.
          printf 'configuration: configuration validation error\n' >&2
          return 3
        fi
        if ! printf '%s\n' "$routing_json" | jq -e '
          .schema_version == "work_item_repository_routing.v1"
          and (.outcome_code | type == "string" and length > 0)
          and (.display_label | type == "string" and length > 0)
          and (.continue_allowed | type == "boolean")
          and (.artifact_owner | type == "string" and length > 0)
          and (.selected_product_repo_key == null or (.selected_product_repo_key | type == "string"))
          and (.stop_reason == null or (.stop_reason | type == "string"))
          and (.required_human_action == null or (.required_human_action | type == "string"))
          and (.configured_product_repo_keys | type == "array")
          and (.selected_product_repo_keys | type == "array")
          and (.fingerprint | type == "string" and test("^sha256:[0-9a-f]{64}$"))
        ' >/dev/null 2>&1; then
          printf 'configuration: configuration validation error\n' >&2
          return 3
        fi
        routing_outcome="$(printf '%s\n' "$routing_json" | jq -r '.outcome_code')"
        routing_continue="$(printf '%s\n' "$routing_json" | jq -r '.continue_allowed')"
        # Routing fields are functional data. Resolve the entire selected context
        # before publishing them so a late schema error cannot leave a partial
        # payload for a caller to re-emit as a diagnostic. Rejections remain
        # complete functional payloads with their existing internal status2.
        if [ "$routing_continue" = "true" ] && [ "$routing_outcome" != "hub_only" ]; then
          if ! context="$(workflow_repository_context "$target_repo" "$repo_root")"; then
            return 3 # internal validation failure; callers normalize to CLI status 2
          fi
          action_repository_kind="product_repo_owned"
          action_repository="$(workflow_context_value TARGET_REPO_NAME "$context")"
          action_github_repo="$(workflow_github_repo_from_context "$context")"
          action_local_path="$(workflow_context_value TARGET_LOCAL_PATH "$context")"
        fi
        print_kv ROUTING_OUTCOME_CODE "$routing_outcome"
        print_kv ROUTING_DISPLAY_LABEL "$(printf '%s\n' "$routing_json" | jq -r '.display_label')"
        print_kv ROUTING_CONTINUE_ALLOWED "$(printf '%s\n' "$routing_json" | jq -r '.continue_allowed')"
        print_kv ROUTING_ARTIFACT_OWNER "$(printf '%s\n' "$routing_json" | jq -r '.artifact_owner')"
        print_kv ROUTING_SELECTED_PRODUCT_REPO_KEY "$(printf '%s\n' "$routing_json" | jq -r '.selected_product_repo_key // ""')"
        print_kv ROUTING_STOP_REASON "$(printf '%s\n' "$routing_json" | jq -r '.stop_reason // ""')"
        print_kv ROUTING_REQUIRED_HUMAN_ACTION "$(printf '%s\n' "$routing_json" | jq -r '.required_human_action // ""')"
        print_kv ROUTING_FINGERPRINT "$(printf '%s\n' "$routing_json" | jq -r '.fingerprint')"
        if [ "$routing_continue" != "true" ]; then
          return 2
        fi
        if [ "$routing_outcome" = "hub_only" ]; then
          action_repository_kind="hub_owned"
          action_repository="$(basename "$repo_root")"
        fi
        ;;
      *)
        action_repository_kind="hub_owned"
        action_repository="$(basename "$repo_root")"
        ;;
    esac
  else
    context="$(workflow_repository_context "" "$repo_root")" || return 3
    action_repository="$(workflow_context_value TARGET_REPO_NAME "$context")"
    action_github_repo="$(workflow_github_repo_from_context "$context")"
    action_local_path="$(workflow_context_value TARGET_LOCAL_PATH "$context")"
  fi

  print_kv WORKFLOW_MODE "$workflow_mode"
  print_kv ACTION_REPOSITORY_KIND "$action_repository_kind"
  print_kv ACTION_REPOSITORY "$action_repository"
  [ -n "$action_github_repo" ] && print_kv ACTION_GITHUB_REPO "$action_github_repo"
  [ -n "$action_local_path" ] && print_kv ACTION_LOCAL_PATH "$action_local_path"
  return 0
}

github_repo_args_for_action() {
  local action_kind="$1"
  local context=""
  local action_github_repo=""
  local hub_only_status=0

  if [ "$workflow_mode" = "workflow_hub" ] && [ "$action_kind" = "implementation" ]; then
    set +e
    implementation_item_is_hub_only_cached
    hub_only_status=$?
    set -e
    if [ "$hub_only_status" -eq 0 ]; then
      return 0
    fi
    if [ "$hub_only_status" -eq 2 ]; then
      return 1
    fi
    context="$(workflow_repository_context "$target_repo" "$repo_root")" || return 2
    action_github_repo="$(workflow_github_repo_from_context "$context")"
    if [ -n "$action_github_repo" ]; then
      printf '%s\n%s\n' "--repo" "$action_github_repo"
    fi
  fi
  return 0
}

if [ -n "$pr_number" ]; then
  require_gh
  pr_hub_probe_json=""
  pr_probe_needs_implementation_routing=true
  if [ "$workflow_mode" = "workflow_hub" ] && [ -z "$target_repo" ]; then
    # Opportunistically read the PR from the current (hub) checkout before
    # routing classification runs. Routing needs branch_name to derive the
    # tracker issue number and recognize a hub-only item
    # (implementation_issue_number()/implementation_item_is_hub_only()), but
    # branch_name was previously only populated by the gh pr view call below,
    # which itself ran after routing -- so every hub-only spec, plan, and
    # hub-owned implementation PR (all of which live in the hub repository
    # and are already readable here with no --repo args) was misclassified
    # as needing product-repository selection. A genuine product-repo PR
    # lives in a different repository's PR-number namespace and is expected
    # to fail this read; that failure is discarded and routing proceeds
    # exactly as it did before this probe was added.
    if pr_hub_probe_json="$(gh pr view "$pr_number" --json headRefName,labels,isDraft,comments 2>/dev/null)"; then
      branch_name="$(printf '%s\n' "$pr_hub_probe_json" | jq -er '.headRefName | strings | select(length > 0)' 2>/dev/null)" || branch_name=""
      # implementation_issue_number()/implementation_item_is_hub_only() (and
      # thus this implementation-only preflight) only recognize
      # feature|fix|refactor|hotfix branches. Once the probe tells us the
      # branch is some other kind (spec/*, implementation-plan/*, etc.),
      # skip the implementation preflight entirely -- it requires no product
      # repository selection and is classified correctly by the branch-kind
      # switch further below. When the probe fails (a genuine product-repo
      # PR, branch_name still unknown), keep requiring implementation
      # routing as before, since that is the common case this preflight
      # exists for.
      if [ -n "$branch_name" ]; then
        case "$(branch_prefix "$branch_name")" in
          feature|refactor|fix|hotfix|backport) pr_probe_needs_implementation_routing=true ;;
          *) pr_probe_needs_implementation_routing=false ;;
        esac
      fi
    fi
  fi
  if [ "$workflow_mode" = "workflow_hub" ] && [ -z "$target_repo" ] && [ "$pr_probe_needs_implementation_routing" = "true" ]; then
    set +e
    pr_action_context="$(repository_context_for_action implementation 2>&1)"
    pr_action_status=$?
    set -e
    if [ "$pr_action_status" -ne 0 ]; then
      if [ "$pr_action_status" -ne 2 ]; then
        printf 'configuration: configuration validation error\n' >&2
        [ "$pr_action_status" -ne 3 ] || exit 2
        exit "$pr_action_status"
      fi
      print_kv WORKFLOW_MODE "$workflow_mode"
      print_kv ACTION_REPOSITORY_KIND "repository_selection_required"
      print_kv ACTION_REPOSITORY ""
      print_kv TARGET "pr:$pr_number"
      print_kv PR_NUMBER "$pr_number"
      print_kv REVIEW_AGENT "none"
      print_kv NEXT_ACTION "resolve-repository-selection"
      print_kv_escaped ERROR "$pr_action_context"
      exit 0
    fi
  fi
  pr_view_args=()
  if [ "$workflow_mode" = "workflow_hub" ]; then
    pr_target_args="$(github_repo_args_for_action implementation)" || exit 2
    while IFS= read -r arg; do
      [ -n "$arg" ] && pr_view_args+=("$arg")
    done <<< "$pr_target_args"
  fi
  if [ "${#pr_view_args[@]}" -eq 0 ] && [ -n "$pr_hub_probe_json" ]; then
    # Routing resolved to the current (hub) checkout -- the probe above
    # already read the right repository's PR, so reuse it instead of making
    # a second, identical gh pr view call.
    pr_json="$pr_hub_probe_json"
  elif [ "${#pr_view_args[@]}" -gt 0 ]; then
    if ! pr_json="$(gh pr view "$pr_number" "${pr_view_args[@]}" --json headRefName,labels,isDraft,comments)"; then
      echo "ERROR: could not read PR #$pr_number from the selected GitHub repository." >&2
      exit 1
    fi
  else
    if ! pr_json="$(gh pr view "$pr_number" --json headRefName,labels,isDraft,comments)"; then
      echo "ERROR: could not read PR #$pr_number." >&2
      exit 1
    fi
  fi
  if ! branch_name="$(printf '%s\n' "$pr_json" | jq -er '.headRefName | strings | select(length > 0)')"; then
    echo "ERROR: PR #${pr_number} has no non-empty headRefName." >&2
    exit 1
  fi
  labels="$(printf '%s\n' "$pr_json" | jq -r '[.labels[].name] | join(",")')"
  case "$(branch_prefix "$branch_name")" in
    feature|refactor|fix|hotfix|backport) pr_action_kind="implementation" ;;
    *) pr_action_kind="hub" ;;
  esac
  set +e
  pr_action_context="$(repository_context_for_action "$pr_action_kind" 2>&1)"
  pr_action_status=$?
  set -e
  if [ "$pr_action_status" -ne 0 ]; then
    if [ "$pr_action_status" -ne 2 ]; then
      printf 'configuration: configuration validation error\n' >&2
      [ "$pr_action_status" -ne 3 ] || exit 2
      exit "$pr_action_status"
    fi
    printf '%s\n' "$pr_action_context"
    print_kv TARGET "pr:$pr_number"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv NEXT_ACTION "resolve-repository-selection"
    exit 0
  fi
  printf '%s\n' "$pr_action_context"

  print_kv TARGET "pr:$pr_number"
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv REVIEW_AGENT "$(reviewer_for_branch "$branch_name")"

  case ",$labels," in
    *,ready-for-human-review,*)
      print_kv NEXT_ACTION wait-human-review
      exit 0
      ;;
    *,needs-fixes,*)
      print_kv NEXT_ACTION resume-fix-loop
      exit 0
      ;;
    *)
      # Detect pre-label orphaned run: non-draft PR with no readiness labels (neither
      # ready-for-regression nor ready-for-human-review) and no reviewer loop summary
      # comment — the agent timed out before post-review steps ran.
      # PRs with ready-for-regression but no ready-for-human-review are an "incomplete
      # run (post-regression)" — distinct from the pre-label orphaned case.
      is_draft="$(printf '%s\n' "$pr_json" | jq -r '.isDraft')"
      has_review_summary="$(printf '%s\n' "$pr_json" | jq -r '[.comments[].body] | any(test("Automated Reviewer Loop Summary|Reviewer Loop Summary|No blocking PR feedback")) | tostring')"
      if [ "$is_draft" = "false" ] && [ "$has_review_summary" = "false" ]; then
        case ",$labels," in
          *,ready-for-regression,*) ;;  # Not orphaned — incomplete run (post-regression, pre-Step-7)
          *) print_kv ORPHANED_PR true ;;
        esac
      fi
      print_kv NEXT_ACTION resolve-pr-readiness
      exit 0
      ;;
  esac
fi

if [ -n "$branch_name" ]; then
  case "$(branch_prefix "$branch_name")" in
    feature|refactor|fix|hotfix|backport) action_kind="implementation" ;;
    *) action_kind="hub" ;;
  esac
  set +e
  action_context_output="$(repository_context_for_action "$action_kind" 2>&1)"
  action_context_status=$?
  set -e
  if [ "$action_context_status" -ne 0 ]; then
    if [ "$action_context_status" -ne 2 ]; then
      printf 'configuration: configuration validation error\n' >&2
      [ "$action_context_status" -ne 3 ] || exit 2
      exit "$action_context_status"
    fi
    print_kv WORKFLOW_MODE "$workflow_mode"
    print_kv ACTION_REPOSITORY_KIND "repository_resolution_failed"
    print_kv ACTION_REPOSITORY ""
    print_kv TARGET "branch:$branch_name"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv NEXT_ACTION "resolve-repository-selection"
    print_kv_escaped ERROR "$action_context_output"
    exit 0
  fi
  pr_list_args=()
  pr_view_args=()
  if [ "$action_kind" = "implementation" ]; then
    branch_target_args="$(github_repo_args_for_action implementation)" || exit 2
    while IFS= read -r arg; do
      [ -n "$arg" ] && pr_list_args+=("$arg")
      [ -n "$arg" ] && pr_view_args+=("$arg")
    done <<< "$branch_target_args"
  fi
  if gh_available; then
    if [ "${#pr_list_args[@]}" -gt 0 ]; then
      pr_number="$(gh pr list "${pr_list_args[@]}" --head "$branch_name" --state open --limit 100 --json number --jq '.[0].number // empty')"
    else
      pr_number="$(open_pr_number_for_branch "$branch_name")"
    fi
  else
    pr_number=""
  fi

  printf '%s\n' "$action_context_output"
  print_kv TARGET "branch:$branch_name"
  print_kv BRANCH "$branch_name"
  print_kv REVIEW_AGENT "$(reviewer_for_branch "$branch_name")"

  if [ -n "$pr_number" ]; then
    if [ "${#pr_view_args[@]}" -gt 0 ]; then
      if ! pr_json="$(gh pr view "$pr_number" "${pr_view_args[@]}" --json labels,isDraft,comments)"; then
        echo "ERROR: could not read PR #$pr_number from the selected GitHub repository." >&2
        exit 1
      fi
    else
      if ! pr_json="$(gh pr view "$pr_number" --json labels,isDraft,comments)"; then
        echo "ERROR: could not read PR #$pr_number." >&2
        exit 1
      fi
    fi
    labels="$(printf '%s\n' "$pr_json" | jq -r '[.labels[].name] | join(",")')"
    print_kv PR_NUMBER "$pr_number"
    case ",$labels," in
      *,ready-for-human-review,*)
        print_kv NEXT_ACTION wait-human-review
        exit 0
        ;;
      *,needs-fixes,*)
        print_kv NEXT_ACTION resume-fix-loop
        exit 0
        ;;
      *)
        # Detect pre-label orphaned run: non-draft PR with no readiness labels (neither
        # ready-for-regression nor ready-for-human-review) and no reviewer loop summary
        # comment — the agent timed out before post-review steps ran.
        # PRs with ready-for-regression but no ready-for-human-review are an "incomplete
        # run (post-regression)" — distinct from the pre-label orphaned case.
        is_draft="$(printf '%s\n' "$pr_json" | jq -r '.isDraft')"
        has_review_summary="$(printf '%s\n' "$pr_json" | jq -r '[.comments[].body] | any(test("Automated Reviewer Loop Summary|Reviewer Loop Summary|No blocking PR feedback")) | tostring')"
        if [ "$is_draft" = "false" ] && [ "$has_review_summary" = "false" ]; then
          case ",$labels," in
            *,ready-for-regression,*) ;;  # Not orphaned — incomplete run (post-regression, pre-Step-7)
            *) print_kv ORPHANED_PR true ;;
          esac
        fi
        print_kv NEXT_ACTION resolve-pr-readiness
        exit 0
        ;;
    esac
  fi

  case "$(branch_prefix "$branch_name")" in
    spec)
      print_kv NEXT_ACTION run-spec-review-and-open-pr
      ;;
    implementation-plan)
      print_kv NEXT_ACTION run-plan-review-and-open-pr
      ;;
    feature|refactor|fix|hotfix|backport)
      print_kv NEXT_ACTION run-code-review-and-open-pr
      ;;
    *)
      print_kv NEXT_ACTION unknown
      ;;
  esac
  exit 0
fi

if [ ! -d "$development_path" ]; then
  echo "Development path does not exist: $development_path" >&2
  exit 66
fi

if workflow_inherited_development_folder "$development_path"; then
  echo "Development path was inherited from the framework template and is not work in this repository: $development_path" >&2
  exit 66
fi

spec_file=""
for f in "$development_path"/1_*_specs.md "$development_path"/1_*_specs.doc.md; do
  [ -f "$f" ] && spec_file="$f" && break
done

# Derive workflow status from repo state so issue tracker remains source of truth (no Status line in spec required)
slug="$(basename "$development_path" | sed 's/^[0-9]\{14\}_//')"
plan_file=""
for f in "$development_path"/2_*_implementation-plan.md "$development_path"/2_*_implementation-plan.doc.md; do
  [ -f "$f" ] && plan_file="$f" && break
done

# A development folder must contain at least a spec or a plan file.
# Spec-only (Full Pipeline not yet at plan stage) and plan-only (Refactor path) are both valid.
if [ -z "$spec_file" ] && [ -z "$plan_file" ]; then
  echo "No spec or plan file found in $development_path" >&2
  exit 66
fi

feature_branch_exists=0
# Refresh remote refs so feature branch check is accurate. Skip if caller set WORKFLOW_SKIP_FETCH (e.g. one fetch before a loop).
if [ -z "${WORKFLOW_SKIP_FETCH:-}" ]; then
  if ! git fetch --prune origin 2>/dev/null; then
    echo "workflow-next-action.sh: warning: git fetch --prune origin failed; refs may be stale" >&2
  fi
fi
# Determine the expected branch prefix from the folder contents:
#   - Spec file present → Full Pipeline → feature/
#   - Plan-only (no spec) → Refactor → refactor/
# This avoids cross-matching: a refactor/*-user-auth branch won't be mistaken
# for progress on a Full Pipeline feature/*-user-auth item, and vice versa.
# feat/ is the alias of feature/ for branches that already exist (#2146).
if [ -n "$spec_file" ]; then
  dev_prefix="feature"
  dev_prefixes="feature feat"
else
  dev_prefix="refactor"
  dev_prefixes="refactor"
fi

# Check for the expected branch (fix/ and hotfix/ don't use development folders).
if [ -n "$slug" ]; then
  slug_ere="$(ere_escape "$slug")"
  for head_prefix in $dev_prefixes; do
    if git show-ref --verify -q "refs/remotes/origin/${head_prefix}/$slug" 2>/dev/null; then
      feature_branch_exists=1
      break
    fi
    # Issue-tracker-prefixed branches: [prefix]/[issue-id]-[slug]
    #   Linear/Jira: ENG-123-user-auth  (pattern: [A-Z]+-[0-9]+-)
    #   GitHub Issues: 42-user-auth     (pattern: [0-9]+-)
    # Anchor to end: branch must end with the slug (no extra suffixes like -v2 or -phase-2).
    while IFS= read -r ref; do
      [ -z "$ref" ] && continue
      if [ "$ref" = "$slug" ] || grep -qE "^([A-Z]+-)?[0-9]+-${slug_ere}$" <<<"$ref"; then
        feature_branch_exists=1
        break
      fi
    done < <(git show-ref 2>/dev/null | sed -n "s|.*refs/remotes/origin/${head_prefix}/||p")
    [ "$feature_branch_exists" -eq 0 ] || break
  done
fi

# When no live dev branch exists and a plan is present, the item could be either
# "Plan Ready (not yet started)" or "Done (branch merged and cleaned up)".
# Disambiguate with a VCS-level merged-PR check — no issue tracker required.
# Falls back gracefully to "Plan Ready" when gh is unavailable (non-GitHub VCS).
feature_branch_merged=0
if [ "$feature_branch_exists" -eq 0 ] && [ -n "$plan_file" ] && gh_available; then
  # Use the same scoped dev_prefix determined above (feature or refactor).
  # Try exact branch name first: [prefix]/<slug>
  merged_pr_args=()
  if [ "$dev_prefix" != "spec" ] && [ "$workflow_mode" = "workflow_hub" ]; then
    merged_target_args="$(github_repo_args_for_action implementation)" || exit 2
    while IFS= read -r arg; do
      [ -n "$arg" ] && merged_pr_args+=("$arg")
    done <<< "$merged_target_args"
  fi
  merged_count=0
  for head_prefix in $dev_prefixes; do
    if ! merged_count="$(gh pr list ${merged_pr_args[@]+"${merged_pr_args[@]}"} --state merged --head "${head_prefix}/$slug" --limit 100 --json number --jq 'length')"; then
      echo "workflow-next-action.sh: warning: could not query merged PRs for ${head_prefix}/$slug; treating as not merged" >&2
      merged_count=0
    fi
    [ "${merged_count:-0}" -eq 0 ] || break
  done
  if [ "${merged_count:-0}" -gt 0 ]; then
    feature_branch_merged=1
  else
    # Try issue-tracker-prefixed pattern: [prefix]/<ISSUE-ID>-<slug>
    # Matches Linear (ENG-123), Jira (PROJ-456), and GitHub Issues (42) prefixes.
    merged_heads_json=""
    if [ "${#merged_pr_args[@]}" -gt 0 ]; then
      if ! merged_heads_json="$(gh pr list "${merged_pr_args[@]}" --state merged --limit 500 --json headRefName)"; then
        echo "workflow-next-action.sh: warning: could not scan merged PR heads; treating as not merged" >&2
      fi
    elif ! merged_heads_json="$(gh pr list --state merged --limit 500 --json headRefName)"; then
      echo "workflow-next-action.sh: warning: could not scan merged PR heads; treating as not merged" >&2
    fi
    if [ -n "$merged_heads_json" ]; then
      # Capture, then match a here-string: a quiet grep at the end of a
      # pipeline can SIGPIPE the producer under pipefail.
      merged_feature_heads="$(jq -r '.[].headRefName' 2>/dev/null <<<"$merged_heads_json" \
          | sed -nE "s#^(${dev_prefixes// /|})/##p")" || merged_feature_heads=""
      if grep -qE "^([A-Z]+-)?[0-9]+-${slug_ere}$" <<<"$merged_feature_heads"; then
        feature_branch_merged=1
      fi
    fi
  fi
fi

# IMPORTANT: The VCS-derived status below is a best-effort heuristic. It cannot reliably
# distinguish "spec/plan PR not yet merged" from "spec/plan PR merged", and development
# folders may be stale (items completed or cancelled in the tracker without folder updates).
# When an issue tracker is configured (e.g., Linear), the orchestrator MUST use the tracker
# as the primary source of truth for item status and should only call this script to enrich
# tracker data with VCS-level detail (branch existence, PR state). Do not use the STATUS
# output from this script to override the tracker status.
if [ -z "$plan_file" ] && [ -n "$spec_file" ]; then
  # Full Pipeline: spec exists but no plan yet
  status_line="Spec Ready"
  next_action="write-plan"
elif [ -z "$plan_file" ] && [ -z "$spec_file" ]; then
  # Should not reach here (guarded above), but be defensive
  status_line="Unknown"
  next_action="unknown"
elif [ "$feature_branch_exists" -eq 1 ]; then
  status_line="In Development"
  next_action="resolve-development-pr"
elif [ "$feature_branch_merged" -eq 1 ]; then
  status_line="Done"
  next_action="skip"
else
  # Plan exists, no live or merged dev branch — ready to implement.
  # Covers both Full Pipeline (spec + plan) and Refactor (plan only).
  status_line="Plan Ready"
  next_action="implement"
fi

# PLAN_FILE is intentionally not emitted; callers that need the path should scan
# "$development_path"/2_*_implementation-plan.md directly.
case "$next_action" in
  implement|resolve-development-pr)
    set +e
    action_context_output="$(repository_context_for_action implementation 2>&1)"
    action_context_status=$?
    set -e
    if [ "$action_context_status" -ne 0 ]; then
      if [ "$action_context_status" -ne 2 ]; then
        printf 'configuration: configuration validation error\n' >&2
        [ "$action_context_status" -ne 3 ] || exit 2
        exit "$action_context_status"
      fi
      printf '%s\n' "$action_context_output"
      print_kv TARGET "development:$development_path"
      [ -n "$spec_file" ] && print_kv SPEC_FILE "$spec_file"
      print_kv STATUS "$status_line"
      print_kv NEXT_ACTION "resolve-repository-selection"
      exit 0
    fi
    ;;
  *)
    action_context_status=0
    action_context_output="$(repository_context_for_action hub 2>&1)" || action_context_status=$?
    if [ "$action_context_status" -ne 0 ]; then
      printf 'configuration: configuration validation error\n' >&2
      [ "$action_context_status" -ne 3 ] || exit 2
      exit "$action_context_status"
    fi
    ;;
esac
print_kv TARGET "development:$development_path"
[ -n "$spec_file" ] && print_kv SPEC_FILE "$spec_file"
print_kv STATUS "$status_line"
print_kv NEXT_ACTION "$next_action"
printf '%s\n' "$action_context_output"

# Optional: read Linear issue ID from spec for orchestrator (tracker is source of truth for status)
linear_issue=""
if [ -n "$spec_file" ] && linear_line="$(grep -m 1 '^\*\*Linear Issue\*\*: ' "$spec_file" 2>/dev/null)"; then
  linear_issue="$(printf '%s\n' "$linear_line" | sed 's/^\*\*Linear Issue\*\*: //' | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
fi
if [ -n "$linear_issue" ]; then
  print_kv LINEAR_ISSUE "$linear_issue"
fi
exit 0
