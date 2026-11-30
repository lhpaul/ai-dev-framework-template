#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/development-workflow/run-epic-scope-resolver.sh --epic <issue-number> [--base <branch>] [--delegate-review] [--may-merge] [--may-start-backlog <true|false>] [--max-risk <low|medium|high>] [--json]

Resolves a delegated epic into a read-only execution set.
The resolver never starts backlog items, updates tracker status, creates
branches, opens PRs, merges PRs, closes issues, or deletes branches.

For explicit item lists, use /run-items instead of --items.
EOF
}

json_output=0
epic_number=""
items_arg=""
base_override=""
delegate_review=0
may_merge=0
may_start_backlog="false"
max_risk="low"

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

is_boolean() {
  case "$1" in
    true|false) return 0 ;;
    *) return 1 ;;
  esac
}

valid_max_risk() {
  case "$1" in
    low|medium|high) return 0 ;;
    *) return 1 ;;
  esac
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --epic)
      require_value "$@"
      epic_number="$2"
      shift 2
      ;;
    --items)
      require_value "$@"
      # --items is a deprecated internal flag. Users should use /run-items instead.
      if [ "${RUN_EPIC_SCOPE_RESOLVER_INTERNAL_ITEMS:-0}" != "1" ]; then
        echo "DEPRECATED: --items is not a user-facing flag for run-epic-scope-resolver.sh. Use /run-items for explicit item lists." >&2
      fi
      items_arg="$2"
      shift 2
      ;;
    --base)
      require_value "$@"
      base_override="$2"
      shift 2
      ;;
    --delegate-review)
      delegate_review=1
      shift
      ;;
    --may-merge)
      may_merge=1
      shift
      ;;
    --may-start-backlog)
      require_value "$@"
      may_start_backlog="$2"
      shift 2
      ;;
    --max-risk)
      require_value "$@"
      max_risk="$2"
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

if [ -n "$epic_number" ] && [ -n "$items_arg" ]; then
  echo "ERROR: pass --epic or --items, not both." >&2
  exit 64
fi
if [ -z "$epic_number" ] && [ -z "$items_arg" ]; then
  echo "ERROR: --epic <issue-number> is required. For explicit item lists, use /run-items." >&2
  exit 64
fi
if [ -n "$epic_number" ] && ! is_positive_int "$epic_number"; then
  echo "ERROR: --epic must be a positive integer." >&2
  exit 64
fi
if ! is_boolean "$may_start_backlog"; then
  echo "ERROR: --may-start-backlog must be true or false." >&2
  exit 64
fi
if ! valid_max_risk "$max_risk"; then
  echo "ERROR: --max-risk must be one of low, medium, or high." >&2
  exit 64
fi

require_gh

repo="$(repo_slug)"
owner="${repo%%/*}"
repo_name="${repo#*/}"
workflow_mode_context="$(workflow_repository_mode)"
workflow_mode="$(workflow_context_value WORKFLOW_MODE "$workflow_mode_context")"
base_branch_applies_to="current_repository_prs"
base_branch_validation_note="In single_repo mode, validate the resolved base branch against the current repository remote."
case "$workflow_mode" in
  workflow_hub)
    base_branch_applies_to="product_implementation_prs"
    base_branch_validation_note="In workflow_hub mode, do not validate this base against the hub remote before selecting the product repository; specs and plans stay hub-owned and use the hub artifact base."
    ;;
  product_repo)
    base_branch_validation_note="In product_repo mode, validate the resolved implementation base against the current product repository remote; specs and plans remain hub-owned."
    ;;
esac

tmp_dir="$(mktemp -d)"
items_file="$tmp_dir/items.jsonl"
subissues_file="$tmp_dir/subissues.jsonl"
scope_label_failures_file="$tmp_dir/scope_label_failures.txt"
touch "$items_file" "$subissues_file"
: > "$scope_label_failures_file"

cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

add_unique_item() {
  local issue_number="$1"
  if ! is_positive_int "$issue_number"; then
    echo "ERROR: item '${issue_number}' is not a positive integer." >&2
    exit 64
  fi
  if ! grep -qx "$issue_number" "$subissues_file" 2>/dev/null; then
    printf '%s\n' "$issue_number" >> "$subissues_file"
  fi
}

parse_explicit_items() {
  local raw="$1"
  local remaining="${raw},"
  local part trimmed

  while [ -n "$remaining" ]; do
    part="${remaining%%,*}"
    remaining="${remaining#*,}"
    trimmed="$(printf '%s' "$part" | tr -d '[:space:]')"
    if [ -z "$trimmed" ]; then
      echo "ERROR: --items contains an empty item." >&2
      exit 64
    fi
    add_unique_item "$trimmed"
  done
}

query_epic_subissues() {
  local after=""
  local has_next="true"
  local response
  local -a graphql_args

  while [ "$has_next" = "true" ]; do
    graphql_args=(
      gh api graphql
      -F owner="$owner"
      -F repo="$repo_name"
      -F number="$epic_number"
    )
    if [ -n "$after" ]; then
      graphql_args+=(-f after="$after")
      graphql_args+=(
        -f query='
        query($owner: String!, $repo: String!, $number: Int!, $after: String) {
          repository(owner: $owner, name: $repo) {
            issue(number: $number) {
              number
              title
              subIssues(first: 100, after: $after) {
                nodes { number title state }
                pageInfo { hasNextPage endCursor }
              }
            }
          }
        }
      '
      )
    else
      graphql_args+=(
        -f query='
        query($owner: String!, $repo: String!, $number: Int!) {
          repository(owner: $owner, name: $repo) {
            issue(number: $number) {
              number
              title
              subIssues(first: 100) {
                nodes { number title state }
                pageInfo { hasNextPage endCursor }
              }
            }
          }
        }
      '
      )
    fi

    if ! response="$("${graphql_args[@]}" 2>/dev/null)"; then
      error_exit "failed to read native sub-issues for epic #${epic_number}."
    fi

    if [ -z "$response" ]; then
      error_exit "empty GraphQL response while reading epic #${epic_number}."
    fi

    if ! printf '%s\n' "$response" | jq -e '.data.repository.issue != null' >/dev/null; then
      error_exit "epic issue #${epic_number} not found or inaccessible."
    fi

    printf '%s\n' "$response" | jq -r '.data.repository.issue.subIssues.nodes[]?.number' \
      >> "$subissues_file" || {
        error_exit "failed to parse sub-issues for epic #${epic_number}."
      }

    if ! has_next="$(printf '%s\n' "$response" | jq -r '.data.repository.issue.subIssues.pageInfo.hasNextPage // false')"; then
      error_exit "failed to parse sub-issue pagination for epic #${epic_number}."
    fi
    if ! after="$(printf '%s\n' "$response" | jq -r '.data.repository.issue.subIssues.pageInfo.endCursor // ""')"; then
      error_exit "failed to parse sub-issue cursor for epic #${epic_number}."
    fi
  done

  sort -n -u "$subissues_file" -o "$subissues_file"

  if [ ! -s "$subissues_file" ]; then
    printf 'EMPTY_EPIC_SCOPE=1\n' > "$tmp_dir/empty_scope"
  fi
}

verify_parent() {
  local child="$1"
  local response parent

  if ! response="$(gh api graphql \
    -F owner="$owner" \
    -F repo="$repo_name" \
    -F number="$child" \
    -f query='
      query($owner: String!, $repo: String!, $number: Int!) {
        repository(owner: $owner, name: $repo) {
          issue(number: $number) {
            number
            parent { number title }
          }
        }
      }
    ' 2>/dev/null)"; then
    error_exit "failed to verify parent relationship for issue #${child}."
  fi
  if ! parent="$(printf '%s\n' "$response" | jq -r '.data.repository.issue.parent.number // empty')"; then
    error_exit "failed to parse parent relationship for issue #${child}."
  fi
  if [ "$parent" != "$epic_number" ]; then
    error_exit "issue #${child} does not point back to epic #${epic_number}."
  fi
}

completed_status() {
  case "$1" in
    Done|Merged|Released) return 0 ;;
    *) return 1 ;;
  esac
}

recognized_tracker_status() {
  case "$1" in
    Backlog|Writing\ Spec|Spec\ in\ Review|Spec\ Ready|Writing\ Plan|Plan\ in\ Review|Plan\ Ready|In\ Development|Development\ in\ Review|Merged|Released|Cancelled) return 0 ;;
    *) return 1 ;;
  esac
}

labels_csv() {
  jq -r '[.labels[].name] | join(",")'
}

integration_label_for_issue_json() {
  jq -r '[.labels[].name | select(startswith("integration-branch:"))] | first // ""'
}

base_branch_cache_file() {
  local branch="$1"
  local safe
  if ! safe="$(printf '%s' "$branch" | od -An -tx1 | tr -d ' \n')"; then
    error_exit "failed to derive PR cache key for base branch ${branch}."
  fi
  printf '%s/prs_base_%s.json\n' "$tmp_dir" "$safe"
}

remote_branch_status() {
  local branch="$1"
  local status
  set +e
  git ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1
  status=$?
  set -e
  case "$status" in
    0) printf 'exists\n' ;;
    2) printf 'missing\n' ;;
    *) printf 'failed\n' ;;
  esac
}

fetch_prs_for_base() {
  local branch="$1"
  local cache_file encoded_branch
  cache_file="$(base_branch_cache_file "$branch")"
  if ! encoded_branch="$(jq -nr --arg branch "$branch" '$branch | @uri')"; then
    error_exit "failed to URI-encode base branch ${branch}."
  fi

  if [ ! -f "$cache_file" ]; then
    if ! gh api --paginate --slurp \
      "repos/${repo}/pulls?state=all&base=${encoded_branch}&per_page=100" \
      > "$cache_file" 2>/dev/null; then
      error_exit "failed to read PRs targeting base branch ${branch}."
    fi
  fi

  printf '%s\n' "$cache_file"
}

# Optional team prefix between kind and issue id, matching
# run-nested-artifact-guard.sh branch_matches_issue (e.g. ENG-, AB12-, lh-).
# Kept as a jq fragment so head-search and base-scan filters stay aligned.
HEAD_REF_TEAM_PREFIX_RE='(([A-Z][A-Z0-9]{1,7}|[a-z][a-z0-9])-)?'

# Workflow branch kinds that may carry an item's PR. feat/ is the feature/
# alias (#1401), mirroring workflow-lib.sh branch_prefix(); kept here as jq
# fragments because the filters run inside jq and cannot call the shell
# helper (#2223). HEAD_REF_IMPL_KIND_RE is the implementation subset that
# counts as a merged implementation.
HEAD_REF_IMPL_KIND_RE='(feature|feat|fix|refactor|hotfix)'
HEAD_REF_KIND_RE='(spec|implementation-plan|feature|feat|fix|refactor|hotfix)'
# Prefixes probed by the gh search fallback; same set as HEAD_REF_KIND_RE.
HEAD_REF_KIND_PREFIXES='spec implementation-plan feature feat fix refactor hotfix'

# Fallback when label-derived base scans miss PRs on integration branches
# (develop-<slug>) that are not represented by integration-branch:* labels in scope.
#
# Emits {open: [...], merged: [...], unavailable: <bool>} (#1805). The
# `unavailable` flag is internal to this script: enrich_item surfaces it as the
# per-item `prEvidenceUnavailable` field and keeps `pullRequests` in its
# original {open, merged} shape. It is true only when the per-prefix fallback
# search — the exhaustive lookup — could not complete (a `gh search prs` or
# `gh pr view` call failed), so empty arrays are not proof that no PR exists.
# A failed or empty primary `gh pr list` search alone does not set it, because
# the fallback that follows covers the same head-ref space.
discover_prs_via_head_search() {
  local issue="$1" cache_file result
  cache_file="$tmp_dir/prs_head_${issue}.json"
  # File-backed so results survive command substitutions and base-discovery
  # subshells. Cache empty results too, retaining the existing discovery fallback rules.
  if [ -f "$cache_file" ]; then
    cat "$cache_file"
    return 0
  fi
  if ! result="$(discover_prs_via_head_search_uncached "$issue")"; then
    return 1
  fi
  printf '%s\n' "$result" > "$cache_file"
  printf '%s\n' "$result"
}

discover_prs_via_head_search_uncached() {
  local issue="$1"
  local prefix numbers number pr_json open merged search_json primary_result primary_count
  local unavailable=false
  open='[]'
  merged='[]'

  if search_json="$(gh pr list --state all --search "${issue} in:head" \
      --json number,title,state,headRefName,baseRefName,isDraft,labels,mergedAt \
      --limit 100 2>/dev/null)"; then
    if ! primary_result="$(jq --arg issue "$issue" --arg team_prefix_re "$HEAD_REF_TEAM_PREFIX_RE" --arg kind_re "$HEAD_REF_KIND_RE" '
      {
        open: [
          .[]
          | select(.state == "OPEN")
          | select(.headRefName | test("^" + $kind_re + "/" + $team_prefix_re + $issue + "(-|$)"))
          | {
              number,
              title,
              state: "OPEN",
              headRefName,
              baseRefName,
              isDraft,
              labels: [.labels[].name]
            }
        ],
        merged: [
          .[]
          | select(.mergedAt != null)
          | select(.headRefName | test("^" + $kind_re + "/" + $team_prefix_re + $issue + "(-|$)"))
          | {
              number,
              title,
              state: "MERGED",
              headRefName,
              baseRefName,
              isDraft: false,
              labels: [],
              mergedAt
          }
        ]
      }
    ' <<< "$search_json")"; then
      primary_result=""
    elif ! primary_count="$(printf '%s\n' "$primary_result" | jq '(.open | length) + (.merged | length)')"; then
      primary_count=0
    elif [ "$primary_count" -gt 0 ]; then
      printf '%s\n' "$primary_result" | jq -c '. + {unavailable: false}'
      return 0
    fi
  fi

  for prefix in $HEAD_REF_KIND_PREFIXES; do
    numbers=""
    if ! numbers="$(gh search prs "${issue} in:head" --repo "$repo" --head "${prefix}/" --json number -q '.[].number' 2>/dev/null)"; then
      numbers=""
      unavailable=true
    fi
    for number in $numbers; do
      [ -n "$number" ] || continue
      pr_json=""
      if ! pr_json="$(gh pr view "$number" --json number,title,state,headRefName,baseRefName,isDraft,labels,mergedAt 2>/dev/null)"; then
        unavailable=true
        continue
      fi
      if ! printf '%s\n' "$pr_json" | jq -e \
          --arg prefix "$prefix" \
          --arg issue "$issue" \
          --arg team_prefix_re "$HEAD_REF_TEAM_PREFIX_RE" \
          '.headRefName | test("^" + $prefix + "/" + $team_prefix_re + $issue + "(-|$)")' >/dev/null 2>&1; then
        continue
      fi
      if printf '%s\n' "$pr_json" | jq -e '.mergedAt != null' >/dev/null 2>&1; then
        merged="$(printf '%s\n' "$pr_json" | jq --argjson acc "$merged" '
          $acc + [{
            number: .number,
            title: .title,
            state: "MERGED",
            headRefName: .headRefName,
            baseRefName: .baseRefName,
            isDraft: false,
            labels: [],
            mergedAt: .mergedAt
          }]
        ')"
      elif [ "$(printf '%s\n' "$pr_json" | jq -r '.state')" = "OPEN" ]; then
        open="$(printf '%s\n' "$pr_json" | jq --argjson acc "$open" '
          $acc + [{
            number: .number,
            title: .title,
            state: "OPEN",
            headRefName: .headRefName,
            baseRefName: .baseRefName,
            isDraft: .isDraft,
            labels: [.labels[].name]
          }]
        ')"
      fi
    done
  done
  jq -n --argjson open "$open" --argjson merged "$merged" --argjson unavailable "$unavailable" \
    '{open: $open, merged: $merged, unavailable: $unavailable}'
}

discover_integration_bases_for_issue() {
  local issue="$1"
  discover_prs_via_head_search "$issue" \
    | jq -r '.open[].baseRefName, .merged[].baseRefName' \
    | awk '/^develop-/ { print }'
}

resolve_scope_pr_bases() {
  local bases_file issue issue_json integration_label candidate_base
  bases_file="$tmp_dir/pr_bases.txt"
  printf '%s\n' "develop" > "$bases_file"
  if [ -n "$base_override" ]; then
    printf '%s\n' "$base_override" >> "$bases_file"
  fi

  while IFS= read -r issue; do
    [ -n "$issue" ] || continue
    if ! issue_json="$(gh issue view "$issue" --json labels 2>/dev/null)"; then
      if ! issue_json="$(gh issue view "$issue" --json number,title,state,stateReason,body,labels,projectItems 2>/dev/null)"; then
        # Keep scopes read-only and fail-open: later enrichment can still
        # resolve other items, while unresolved base candidates mark only
        # affected unlabeled items ambiguous instead of completing them.
        printf '%s\n' "$issue" >> "$scope_label_failures_file"
        continue
      fi
    fi
    if ! integration_label="$(printf '%s\n' "$issue_json" | integration_label_for_issue_json)"; then
      error_exit "failed to parse issue #${issue} integration branch label."
    fi
    if [ -n "$integration_label" ]; then
      candidate_base="develop-${integration_label#integration-branch:}"
      printf '%s\n' "$candidate_base" >> "$bases_file"
    fi
  done < "$subissues_file"

  while IFS= read -r issue; do
    [ -n "$issue" ] || continue
    while IFS= read -r base; do
      [ -n "$base" ] || continue
      printf '%s\n' "$base" >> "$bases_file"
    done < <(discover_integration_bases_for_issue "$issue")
  done < "$subissues_file"

  sort -u "$bases_file"
}

linked_pr_json() {
  local issue="$1"
  local integration_label="$2"
  local candidate_base bases base cache_file open_prs merged_prs

  candidate_base=""
  if [ -n "$integration_label" ]; then
    candidate_base="develop-${integration_label#integration-branch:}"
  fi
  bases="$(printf '%s\n%s\n' "$scope_pr_bases" "$candidate_base" | sed '/^$/d' | sort -u)"

  # The default unlabeled develop scope is common for `/run-items` Backlog
  # starts. Avoid paginating every historical PR targeting develop when the
  # branch naming convention gives us a precise, issue-scoped lookup.
  if [ -z "$integration_label" ] && [ "$bases" = "develop" ]; then
    discover_prs_via_head_search "$issue" \
      | jq '{open: (.open | unique_by(.number)), merged: (.merged | unique_by(.number)), unavailable: (.unavailable // false)}'
    return 0
  fi

  open_prs="[]"
  merged_prs="[]"
  while IFS= read -r base; do
    [ -n "$base" ] || continue
    cache_file="$(fetch_prs_for_base "$base")"

    if ! open_prs="$(jq --arg issue "$issue" --arg team_prefix_re "$HEAD_REF_TEAM_PREFIX_RE" --arg kind_re "$HEAD_REF_KIND_RE" --argjson acc "$open_prs" '
          $acc + [ .[][] | select(.state == "open")
            | select(.head.ref | test("^" + $kind_re + "/" + $team_prefix_re + $issue + "(-|$)"))
            | {
                number,
                title,
                state: "OPEN",
                headRefName: .head.ref,
                baseRefName: .base.ref,
                isDraft: .draft,
                labels: [.labels[].name]
              }
          ]' "$cache_file")"; then
      error_exit "failed to parse open PRs targeting ${base} while resolving issue #${issue}."
    fi

    if ! merged_prs="$(jq --arg issue "$issue" --arg team_prefix_re "$HEAD_REF_TEAM_PREFIX_RE" --arg kind_re "$HEAD_REF_KIND_RE" --argjson acc "$merged_prs" '
          $acc + [ .[][] | select(.merged_at != null)
            | select(.head.ref | test("^" + $kind_re + "/" + $team_prefix_re + $issue + "(-|$)"))
            | {
                number,
                title,
                state: "MERGED",
                headRefName: .head.ref,
                baseRefName: .base.ref,
                isDraft: false,
                labels: [],
                mergedAt: .merged_at
              }
          ]' "$cache_file")"; then
      error_exit "failed to parse merged PRs targeting ${base} while resolving issue #${issue}."
    fi
  done <<EOF
$bases
EOF

  local _linked_result
  # Base scans that fail to read stop the resolver (fetch_prs_for_base), so a
  # base-scan result is conclusive; only the head-search fallback can report
  # unavailable evidence (#1805).
  _linked_result="$(jq -n --argjson open "$open_prs" --argjson merged "$merged_prs" \
    '{open: ($open | unique_by(.number)), merged: ($merged | unique_by(.number)), unavailable: false}')"
  if [ "$(printf '%s\n' "$_linked_result" | jq '(.open | length) + (.merged | length)')" -eq 0 ]; then
    _linked_result="$(discover_prs_via_head_search "$issue")"
  fi
  _linked_result="$(printf '%s\n' "$_linked_result" | jq '{open: (.open | unique_by(.number)), merged: (.merged | unique_by(.number)), unavailable: (.unavailable // false)}')"
  printf '%s\n' "$_linked_result"
}

dependency_json() {
  local body="$1"
  local deps dep state title
  deps="$(
    printf '%s\n' "$body" |
      awk '
        {
          line = tolower($0)
          while (match(line, /(depends on|blocked by|requires|waiting on) #[0-9]+/)) {
            token = substr(line, RSTART, RLENGTH)
            sub(/^.*#/, "", token)
            print token
            line = substr(line, RSTART + RLENGTH)
          }
        }
      ' |
      sort -n -u
  )"
  if [ -z "$deps" ]; then
    jq -n '{state:"none", issues:[]}'
    return 0
  fi

  local dep_file="$tmp_dir/deps.jsonl"
  : > "$dep_file"
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    if ! dep_view="$(gh issue view "$dep" --json number,title,state 2>/dev/null)"; then
      error_exit "failed to read dependency issue #${dep}."
    fi
    if ! state="$(printf '%s\n' "$dep_view" | jq -r '.state')"; then
      error_exit "failed to parse dependency issue #${dep} state."
    fi
    if ! title="$(printf '%s\n' "$dep_view" | jq -r '.title')"; then
      error_exit "failed to parse dependency issue #${dep} title."
    fi
    jq -n --argjson number "$dep" --arg title "$title" --arg state "$state" \
      '{number:$number,title:$title,state:$state}' >> "$dep_file"
  done <<< "$deps"

  jq -s '
    {
      state: (if any(.[]; .state != "CLOSED") then "blocked" else "satisfied" end),
      issues: .
    }
  ' "$dep_file"
}

enrich_item() {
  local issue="$1"
  local issue_json title state state_reason labels integration_label status type priority pr_json dep_json group body
  local merged_impl_count open_review_count dep_state ambiguity_reason scope_base_ambiguity_reason
  local pr_evidence_unavailable

  if ! issue_json="$(gh issue view "$issue" --json number,title,state,stateReason,body,labels,projectItems 2>/dev/null)"; then
    jq -n --argjson number "$issue" '{number:$number,title:"",state:"UNKNOWN",group:"ambiguous",ambiguityReason:"issue could not be read"}'
    return 0
  fi

  if ! title="$(printf '%s\n' "$issue_json" | jq -r '.title')"; then
    error_exit "failed to parse issue #${issue} title."
  fi
  if ! state="$(printf '%s\n' "$issue_json" | jq -r '.state')"; then
    error_exit "failed to parse issue #${issue} state."
  fi
  if ! state_reason="$(printf '%s\n' "$issue_json" | jq -r '.stateReason // ""')"; then
    error_exit "failed to parse issue #${issue} state reason."
  fi
  if ! body="$(printf '%s\n' "$issue_json" | jq -r '.body // ""')"; then
    error_exit "failed to parse issue #${issue} body."
  fi
  if ! labels="$(printf '%s\n' "$issue_json" | labels_csv)"; then
    error_exit "failed to parse issue #${issue} labels."
  fi
  if ! integration_label="$(printf '%s\n' "$issue_json" | integration_label_for_issue_json)"; then
    error_exit "failed to parse issue #${issue} integration branch label."
  fi
  if ! status="$(get_tracker_status_for_issue "$issue" 2>/dev/null)"; then
    error_exit "failed to read tracker status for issue #${issue}."
  fi
  # For the Linear provider, get_tracker_status_for_issue emits a
  # TRACKER_ACTION_REQUIRED=read_status line instead of a status string.
  # Filter it out so it is not mistaken for a workflow status value.
  case "$status" in
    TRACKER_ACTION_REQUIRED=read_status*) status="" ;;
  esac
  if ! type="$(get_tracker_type_for_issue "$issue" 2>/dev/null)"; then
    error_exit "failed to read tracker type for issue #${issue}."
  fi
  if ! priority="$(printf '%s\n' "$issue_json" | jq -r '
    .projectItems[0].priority as $priority |
    if ($priority | type) == "object" then ($priority.name // "")
    elif ($priority | type) == "string" then $priority
    else ""
    end
  ')"; then
    error_exit "failed to parse issue #${issue} priority."
  fi
  scope_base_ambiguity_reason=""
  if [ -z "$integration_label" ] && [ -z "$base_override" ] && grep -Fxq "$issue" "$scope_label_failures_file"; then
    scope_base_ambiguity_reason="scope integration branch candidates could not be fully resolved"
  fi
  if [ -n "$scope_base_ambiguity_reason" ]; then
    # No PR lookup ran, so empty arrays here are not confirmed absence (#1805).
    pr_json="$(jq -n '{open: [], merged: [], unavailable: true}')"
  else
    pr_json="$(linked_pr_json "$issue" "$integration_label")"
  fi
  if ! pr_evidence_unavailable="$(printf '%s\n' "$pr_json" | jq -r 'if .unavailable == true then "true" else "false" end')"; then
    error_exit "failed to parse PR evidence availability for issue #${issue}."
  fi
  if ! pr_json="$(printf '%s\n' "$pr_json" | jq -c '{open: .open, merged: .merged}')"; then
    error_exit "failed to normalize PR state for issue #${issue}."
  fi
  dep_json="$(dependency_json "$body")"
  if ! merged_impl_count="$(printf '%s\n' "$pr_json" | jq --arg impl_kind_re "$HEAD_REF_IMPL_KIND_RE" '[.merged[] | select(.headRefName | test("^" + $impl_kind_re + "/"))] | length')"; then
    error_exit "failed to parse merged PR state for issue #${issue}."
  fi
  if ! open_review_count="$(printf '%s\n' "$pr_json" | jq '[.open[] | select(.labels | index("ready-for-human-review"))] | length')"; then
    error_exit "failed to parse open PR state for issue #${issue}."
  fi
  if ! dep_state="$(printf '%s\n' "$dep_json" | jq -r '.state')"; then
    error_exit "failed to parse dependency state for issue #${issue}."
  fi

  group="eligible"
  ambiguity_reason=""
  if [ -n "$scope_base_ambiguity_reason" ]; then
    group="ambiguous"
    ambiguity_reason="$scope_base_ambiguity_reason"
  elif completed_status "$status" || [ "$state_reason" = "COMPLETED" ] \
    || [ "$merged_impl_count" -gt 0 ]; then
    group="already_merged"
  elif [ "$status" = "Cancelled" ] || { [ "$state" = "CLOSED" ] && [ "$state_reason" != "COMPLETED" ]; }; then
    group="ambiguous"
    ambiguity_reason="issue closed or cancelled without completed state"
  elif ! recognized_tracker_status "$status"; then
    group="ambiguous"
    ambiguity_reason="tracker status missing or unrecognized"
  elif [ "$open_review_count" -gt 0 ] \
    || [ "$status" = "Spec in Review" ] \
    || [ "$status" = "Plan in Review" ] \
    || [ "$status" = "Development in Review" ]; then
    group="in_review"
  elif [ "$dep_state" = "blocked" ]; then
    group="blocked"
  fi

  jq -n \
    --argjson number "$issue" \
    --arg title "$title" \
    --arg body "$body" \
    --arg state "$state" \
    --arg stateReason "$state_reason" \
    --arg labels "$labels" \
    --arg integrationLabel "$integration_label" \
    --arg status "$status" \
    --arg type "$type" \
    --arg priority "$priority" \
    --argjson prs "$pr_json" \
    --argjson prEvidenceUnavailable "$pr_evidence_unavailable" \
    --argjson dependencies "$dep_json" \
    --arg group "$group" \
    --arg ambiguityReason "$ambiguity_reason" \
    '{
      number: $number,
      title: $title,
      body: $body,
      issueState: $state,
      issueStateReason: $stateReason,
      labels: (if $labels == "" then [] else ($labels | split(",")) end),
      integrationBranchLabel: $integrationLabel,
      status: $status,
      type: $type,
      priority: $priority,
      dependencies: $dependencies,
      pullRequests: $prs,
      prEvidenceUnavailable: $prEvidenceUnavailable,
      group: $group,
      ambiguityReason: (if $ambiguityReason == "" then null else $ambiguityReason end)
    }'
}

if [ -n "$epic_number" ]; then
  query_epic_subissues
  if [ -s "$subissues_file" ]; then
    while IFS= read -r child; do
      verify_parent "$child"
    done < "$subissues_file"
  fi
else
  parse_explicit_items "$items_arg"
fi

scope_pr_bases="$(resolve_scope_pr_bases)"

while IFS= read -r issue; do
  [ -n "$issue" ] || continue
  enrich_item "$issue" >> "$items_file"
done < "$subissues_file"

items_json="$(jq -s '.' "$items_file")"

integration_labels="$(printf '%s\n' "$items_json" | jq -r '[.[].integrationBranchLabel | select(. != "")] | unique | .[]')"
integration_count="$(printf '%s\n' "$integration_labels" | sed '/^$/d' | wc -l | tr -d ' ')"
item_count="$(printf '%s\n' "$items_json" | jq 'length')"
labeled_item_count="$(printf '%s\n' "$items_json" | jq '[.[] | select((.integrationBranchLabel // "") != "")] | length')"
base_warnings_json="[]"
base_validation_result="not_applicable"
base_validation_branch=""

base_branch=""
base_reason=""
set_ambiguous=0
if [ -n "$base_override" ]; then
  base_branch="$base_override"
  base_reason="supplied --base override"
elif [ "$integration_count" -eq 1 ]; then
  label="$(printf '%s\n' "$integration_labels" | sed -n '1p')"
  candidate_branch="develop-${label#integration-branch:}"
  base_validation_branch="$candidate_branch"
  if [ "$labeled_item_count" -lt "$item_count" ]; then
    base_branch="develop"
    base_reason="partial integration branch label coverage for ${label}; falling back to develop"
    base_validation_result="skipped_partial_label_coverage"
    base_warnings_json="$(jq -nc \
      --arg labelText "$label" \
      --argjson labeled "$labeled_item_count" \
      --argjson total "$item_count" \
      '[("partial integration branch label " + $labelText + " applies to " + ($labeled|tostring) + " of " + ($total|tostring) + " items; using develop")]')"
  elif [ "$base_branch_applies_to" != "current_repository_prs" ]; then
    base_branch="$candidate_branch"
    base_reason="shared integration branch label ${label}; branch validation deferred for ${base_branch_applies_to}"
    base_validation_result="deferred"
  else
    base_validation_result="$(remote_branch_status "$candidate_branch")"
    if [ "$base_validation_result" = "exists" ]; then
      base_branch="$candidate_branch"
      base_reason="shared integration branch label ${label}; remote branch verified"
    elif [ "$base_validation_result" = "missing" ]; then
      base_branch="develop"
      base_reason="shared integration branch label ${label} points to missing branch ${candidate_branch}; falling back to develop"
      base_warnings_json="$(jq -nc \
        --arg labelText "$label" \
        --arg branch "$candidate_branch" \
        '[("integration branch " + $branch + " from label " + $labelText + " was not found on origin; using develop")]')"
    else
      base_branch="develop"
      base_reason="could not verify integration branch ${candidate_branch}; falling back to develop"
      base_warnings_json="$(jq -nc \
        --arg labelText "$label" \
        --arg branch "$candidate_branch" \
        '[("could not verify integration branch " + $branch + " from label " + $labelText + "; using develop")]')"
    fi
  fi
elif [ "$integration_count" -gt 1 ]; then
  base_validation_result="skipped_mixed_labels"
  if [ -n "$epic_number" ]; then
    base_branch=""
    base_reason="conflicting integration branch labels"
    set_ambiguous=1
  else
    base_branch="develop"
    base_reason="mixed integration branch labels; falling back to develop"
    base_warnings_json="$(printf '%s\n' "$integration_labels" | jq -R -s -c \
      'split("\n") | map(select(. != "")) | [("mixed integration branch labels in scope: " + join(", ") + "; using develop")]')"
  fi
else
  base_branch="develop"
  base_reason="no integration branch label"
fi

if [ "$set_ambiguous" -eq 1 ]; then
  items_json="$(printf '%s\n' "$items_json" | jq 'map(.group = "ambiguous" | .ambiguityReason = "conflicting integration branch labels")')"
fi

empty_epic=0
[ -f "$tmp_dir/empty_scope" ] && empty_epic=1

summary_json="$(jq -n \
  --arg scopeSource "$([ -n "$epic_number" ] && printf 'epic' || printf 'items')" \
  --arg epicNumber "$epic_number" \
  --arg itemInput "$items_arg" \
  --arg baseBranch "$base_branch" \
  --arg baseReason "$base_reason" \
  --arg baseValidationResult "$base_validation_result" \
  --arg baseValidationBranch "$base_validation_branch" \
  --arg workflowMode "$workflow_mode" \
  --arg baseBranchAppliesTo "$base_branch_applies_to" \
  --arg baseBranchValidationNote "$base_branch_validation_note" \
  --argjson baseWarnings "$base_warnings_json" \
  --argjson delegateReview "$delegate_review" \
  --argjson mayMerge "$may_merge" \
  --arg mayStartBacklog "$may_start_backlog" \
  --arg maxRisk "$max_risk" \
  --argjson items "$items_json" \
  --argjson emptyEpic "$empty_epic" \
  '{
    scopeSource: $scopeSource,
    epicNumber: (if $epicNumber == "" then null else ($epicNumber | tonumber) end),
    itemInput: $itemInput,
    baseBranch: (if $baseBranch == "" then null else $baseBranch end),
    baseAmbiguous: ($baseBranch == ""),
    baseReason: $baseReason,
    baseWarnings: $baseWarnings,
    baseValidation: {
      branch: (if $baseValidationBranch == "" then null else $baseValidationBranch end),
      result: $baseValidationResult
    },
    workflowMode: $workflowMode,
    baseBranchAppliesTo: $baseBranchAppliesTo,
    baseBranchValidationNote: $baseBranchValidationNote,
    policy: {
      delegateReview: ($delegateReview == 1),
      mayMerge: ($mayMerge == 1),
      mayStartBacklog: ($mayStartBacklog == "true"),
      maxRisk: $maxRisk
    },
    emptyEpicScope: ($emptyEpic == 1),
    readOnlyGuarantee: "No tracker status, branch, PR, merge, issue-close, or cleanup mutation was performed.",
    groups: {
      eligible: [$items[] | select(.group == "eligible")],
      blocked: [$items[] | select(.group == "blocked")],
      already_merged: [$items[] | select(.group == "already_merged")],
      in_review: [$items[] | select(.group == "in_review")],
      ambiguous: [$items[] | select(.group == "ambiguous")],
      out_of_scope: [$items[] | select(.group == "out_of_scope")]
    },
    items: $items
  }
  | . as $summary
  | (
      $summary.items
      | map(select(
          .group == "in_review"
          or (
            .group == "eligible"
            and (
              ((.status // "") | IN("Writing Spec", "Spec Ready", "Writing Plan", "Plan Ready", "In Development"))
              or ((.status // "") == "Backlog" and $summary.policy.mayStartBacklog)
            )
          )
        ))
    ) as $actionable
  | (
      $summary.groups.blocked
      | map(
          "Resolve dependency for #"
          + (.number | tostring)
          + (
            [
              .dependencies.issues[]?
              | select((.state // "") != "CLOSED")
              | "#" + (.number | tostring)
            ] as $openDeps
            | if ($openDeps | length) > 0
              then " (blocked by " + ($openDeps | join(", ")) + ")"
            else ""
            end
          )
        )
      | join("; ")
    ) as $blockedAction
  | .continuation = (
      if ($actionable | length) > 0 then {
        outcome: "continue",
        terminal: false,
        nextAction: "advance_remaining_child_work",
        remainingItems: ($actionable | map(.number)),
        affectedItems: [],
        stopCondition: null,
        humanAction: null
      }
      elif $summary.emptyEpicScope then {
        outcome: "needs_resolution",
        terminal: true,
        nextAction: "resolve_tracker_context",
        remainingItems: [],
        affectedItems: [],
        stopCondition: "missing_tracker_context",
        humanAction: null
      }
      elif (($summary.items | length) > 0 and ($summary.items | all(.group == "already_merged"))) then {
        outcome: "complete",
        terminal: true,
        nextAction: "no_remaining_child_work",
        remainingItems: [],
        affectedItems: [],
        stopCondition: null,
        humanAction: null
      }
      elif ($summary.groups.ambiguous | length) > 0 then {
        outcome: "needs_resolution",
        terminal: true,
        nextAction: "resolve_tracker_context",
        remainingItems: [],
        affectedItems: [],
        stopCondition: "missing_tracker_context",
        humanAction: null
      }
      elif ($summary.groups.blocked | length) > 0 then {
        outcome: "needs_resolution",
        terminal: true,
        nextAction: "resolve_blocked_dependency",
        remainingItems: [],
        affectedItems: ($summary.groups.blocked | map(.number)),
        stopCondition: "unclear_requirements",
        humanAction: (if $blockedAction == "" then null else $blockedAction end)
      }
      elif ($summary.groups.eligible | map(select((.status // "") == "Backlog")) | length) > 0 then {
        outcome: "needs_resolution",
        terminal: true,
        nextAction: "resolve_tracker_context",
        remainingItems: [],
        affectedItems: ($summary.groups.eligible | map(select((.status // "") == "Backlog")) | map(.number)),
        stopCondition: "missing_tracker_context",
        humanAction: null
      }
      else {
        outcome: "needs_resolution",
        terminal: true,
        nextAction: "resolve_tracker_context",
        remainingItems: [],
        affectedItems: [],
        stopCondition: "missing_tracker_context",
        humanAction: null
      }
      end
    )')"

if [ "$json_output" -eq 1 ]; then
  printf '%s\n' "$summary_json"
  exit 0
fi

_resolver_provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
printf 'PROVIDER=%s\n' "${_resolver_provider:-none}"
if [ "$_resolver_provider" = "linear" ]; then
  printf 'TRACKER_READ_DEFERRED=yes\n'
fi
printf 'Run Epic Scope Resolver\n'
printf 'Scope source: %s\n' "$(printf '%s\n' "$summary_json" | jq -r '.scopeSource')"
if [ -n "$epic_number" ]; then
  printf 'Epic: #%s\n' "$epic_number"
fi
if [ "$(printf '%s\n' "$summary_json" | jq -r '.emptyEpicScope')" = "true" ]; then
  printf 'Native sub-issues: none resolved for epic #%s\n' "$epic_number"
fi
printf 'Base branch: %s (%s)\n' "${base_branch:-ambiguous}" "$base_reason"
printf '%s\n' "$summary_json" | jq -r '.baseWarnings[]? | "WARNING: " + .'
printf 'Workflow mode: %s\n' "$workflow_mode"
printf 'Base applies to: %s\n' "$base_branch_applies_to"
printf 'Base validation note: %s\n' "$base_branch_validation_note"
printf 'Delegated review: %s\n' "$(printf '%s\n' "$summary_json" | jq -r '.policy.delegateReview')"
printf 'May merge: %s\n' "$(printf '%s\n' "$summary_json" | jq -r '.policy.mayMerge')"
printf 'May start Backlog: %s\n' "$(printf '%s\n' "$summary_json" | jq -r '.policy.mayStartBacklog')"
printf 'Max risk: %s\n' "$(printf '%s\n' "$summary_json" | jq -r '.policy.maxRisk')"
printf 'Read-only: %s\n\n' "$(printf '%s\n' "$summary_json" | jq -r '.readOnlyGuarantee')"
printf 'continuation.outcome=%s\n' "$(printf '%s\n' "$summary_json" | jq -r '.continuation.outcome')"
printf 'continuation.terminal=%s\n' "$(printf '%s\n' "$summary_json" | jq -r '.continuation.terminal')"
printf 'continuation.next_action=%s\n' "$(printf '%s\n' "$summary_json" | jq -r '.continuation.nextAction')"
printf 'continuation.remaining_items=%s\n' "$(printf '%s\n' "$summary_json" | jq -r '.continuation.remainingItems | join(",")')"
printf 'continuation.affected_items=%s\n' "$(printf '%s\n' "$summary_json" | jq -r '.continuation.affectedItems | join(",")')"
continuation_stop_condition="$(printf '%s\n' "$summary_json" | jq -r '.continuation.stopCondition // empty')"
if [ -n "$continuation_stop_condition" ]; then
  printf 'continuation.stop_condition=%s\n' "$continuation_stop_condition"
fi
continuation_human_action="$(printf '%s\n' "$summary_json" | jq -r '.continuation.humanAction // empty')"
if [ -n "$continuation_human_action" ]; then
  printf 'continuation.human_action=%s\n' "$continuation_human_action"
fi
printf '\n'

for group in eligible blocked already_merged in_review ambiguous out_of_scope; do
  count="$(printf '%s\n' "$summary_json" | jq ".groups.${group} | length")"
  printf '%s (%s)\n' "$group" "$count"
  printf '%s\n' "$summary_json" | jq -r ".groups.${group}[] | \"- #\\(.number) \\(.title) [status=\\(.status // \"\"), type=\\(.type // \"\"), state=\\(.issueState)]\""
done
