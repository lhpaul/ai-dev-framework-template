#!/usr/bin/env bash
# test-run-epic-scope-resolver.sh - Unit tests for the read-only /run-epic resolver.
#
# Usage: bash scripts/development-workflow/tests/test-run-epic-scope-resolver.sh

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
RESOLVER="$REPO_ROOT/scripts/development-workflow/run-epic-scope-resolver.sh"

TMP_ROOT="$(mktemp -d)"
MOCK_BIN="$TMP_ROOT/bin"
CALL_LOG="$TMP_ROOT/gh-calls.log"
mkdir -p "$MOCK_BIN"
: > "$CALL_LOG"
REAL_GIT_PATH="$(command -v git)"

# _config_backup / _config_file track any temporary .ai-dev-workflow.yaml swap
# made during provider-normalization tests. _harness_exit restores the file on
# any exit so a set -e abort cannot leave the repo config permanently clobbered.
_config_file="$REPO_ROOT/.ai-dev-workflow.yaml"
_config_backup=""

_harness_exit() {
  local status=$?
  # Restore .ai-dev-workflow.yaml if it was swapped out during provider tests.
  if [ -n "$_config_backup" ] && [ -f "$_config_backup" ]; then
    cp "$_config_backup" "$_config_file"
  fi
  rm -rf "$TMP_ROOT"
  case "$status" in
    141) exit 0 ;;
    *)   exit "$status" ;;
  esac
}
trap _harness_exit EXIT

cat > "$MOCK_BIN/gh" <<'MOCK_GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_CALL_LOG"

# #1805 failure injection: fail one per-prefix fallback search, or one PR view.
if [ -n "${MOCK_PREFIX_SEARCH_FAIL:-}" ] \
  && [[ "$*" == "search prs ${MOCK_PREFIX_SEARCH_FAIL} in:head "*"--head ${MOCK_PREFIX_SEARCH_FAIL_PREFIX:-fix}/ "* ]]; then
  printf 'HTTP 403: API rate limit exceeded\n' >&2
  exit 1
fi
if [ -n "${MOCK_PR_VIEW_FAIL:-}" ] && [[ "$*" == "pr view ${MOCK_PR_VIEW_FAIL} "* ]]; then
  printf 'error connecting to api.github.com\n' >&2
  exit 1
fi

case "$*" in
  auth\ status)
    exit 0
    ;;
  repo\ view\ --json\ nameWithOwner\ --jq\ .nameWithOwner)
    printf 'lhpaul/ai-dev-framework-template\n'
    ;;
  repo\ view\ --json\ owner\ --jq\ .owner.login)
    printf 'lhpaul\n'
    ;;
  repo\ view\ --json\ name\ --jq\ .name)
    printf 'ai-dev-framework-template\n'
    ;;
  issue\ edit*|pr\ create*|pr\ merge*|project\ item-edit*|project\ item-add*)
    printf 'mutating gh command was called: gh %s\n' "$*" >&2
    exit 99
    ;;
  *'mutation'*)
    printf 'mutating GraphQL operation was called: gh %s\n' "$*" >&2
    exit 99
    ;;
  api\ graphql*)
    case "$*" in
      *'projectV2(number:'*)
        cat <<'JSON'
{"data":{"user":{"projectV2":{"id":"PVT_project_1"}},"organization":null}}
JSON
        ;;
      *'projectItems(first:'*)
        issue_number="$(printf '%s\n' "$*" | sed -n 's/.*issueNumber=\([0-9][0-9]*\).*/\1/p')"
        status="Backlog"
        type="Workflow"
        case "$issue_number" in
          102) status="Plan in Review" ;;
          103) status="Merged" ;;
          104) status="Backlog" ;;
          105) status="Backlog" ;;
          106) status="Backlog" ;;
          125) status="Plan Ready" ;;
          126) status="" ;;
          *) status="Backlog" ;;
        esac
        jq -n --arg status "$status" --arg type "$type" '{
          data: {repository: {issue: {projectItems: {
            nodes: [{id: "PVTI_item", project: {id: "PVT_project_1", number: 1}, status: {name: $status}, type: {name: $type}}],
            pageInfo: {hasNextPage: false, endCursor: null}
          }}}}
        }'
        ;;
      *'subIssues(first:'*)
        if [[ "$*" == *"after= -f"* ]]; then
          printf 'empty pagination cursor was passed\n' >&2
          exit 64
        fi
        if [ "${MOCK_EPIC_MODE:-populated}" = "missing" ]; then
          cat <<'JSON'
{"data":{"repository":{"issue":null}}}
JSON
        elif [ "${MOCK_EPIC_MODE:-populated}" = "empty" ]; then
          cat <<'JSON'
{"data":{"repository":{"issue":{"number":900,"title":"Empty epic","subIssues":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
        elif [ "${MOCK_EPIC_MODE:-populated}" = "paginated" ]; then
          if [[ "$*" == *"after=cursor_page_1"* ]]; then
            cat <<'JSON'
{"data":{"repository":{"issue":{"number":900,"title":"Epic","subIssues":{"nodes":[{"number":102,"title":"Two","state":"OPEN"}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
          else
            cat <<'JSON'
{"data":{"repository":{"issue":{"number":900,"title":"Epic","subIssues":{"nodes":[{"number":101,"title":"One","state":"OPEN"}],"pageInfo":{"hasNextPage":true,"endCursor":"cursor_page_1"}}}}}}
JSON
          fi
        elif [ "${MOCK_EPIC_MODE:-populated}" = "mixed-labels" ]; then
          cat <<'JSON'
{"data":{"repository":{"issue":{"number":900,"title":"Epic","subIssues":{"nodes":[{"number":105,"title":"Five","state":"OPEN"},{"number":106,"title":"Six","state":"OPEN"}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
        else
          cat <<'JSON'
{"data":{"repository":{"issue":{"number":900,"title":"Epic","subIssues":{"nodes":[{"number":101,"title":"One","state":"OPEN"},{"number":102,"title":"Two","state":"OPEN"}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
        fi
        ;;
      *'parent { number title }'*)
        child="$(printf '%s\n' "$*" | sed -n 's/.*number=\([0-9][0-9]*\).*/\1/p')"
        parent=900
        [ "${MOCK_PARENT_MODE:-valid}" = "mismatch" ] && parent=901
        jq -n --argjson child "$child" --argjson parent "$parent" \
          '{data:{repository:{issue:{number:$child,parent:{number:$parent,title:"Epic"}}}}}'
        ;;
      *)
        printf 'unexpected gh graphql invocation: gh %s\n' "$*" >&2
        exit 64
        ;;
    esac
    ;;
  issue\ view\ *\ --json\ number,title,state,stateReason,body,labels,projectItems)
    issue_number="${3}"
    title="Issue ${issue_number}"
    state="OPEN"
    state_reason=""
    body=""
    labels_json='[]'
    case "$issue_number" in
      101) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      102) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      103) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      104) body='Depends on #103'; labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      105) labels_json='[{"name":"integration-branch:alpha"}]' ;;
      106) labels_json='[{"name":"integration-branch:beta"}]' ;;
      107) body='Depends on #108'; labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      109) state="CLOSED"; state_reason="NOT_PLANNED"; labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      110) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      111) body='Blocked by #108'; labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      113) labels_json='[{"name":"integration-branch:foo"}]' ;;
      114) labels_json='[]' ;;
      115) labels_json='[]' ;;
      116) labels_json='[{"name":"integration-branch:stale"}]' ;;
      117) labels_json='[{"name":"integration-branch:valid-shared"}]' ;;
      118) labels_json='[{"name":"integration-branch:valid-shared"}]' ;;
      119) labels_json='[{"name":"integration-branch:alpha"}]' ;;
      120) labels_json='[{"name":"integration-branch:beta"}]' ;;
      121) labels_json='[{"name":"integration-branch:remote-failure"}]' ;;
      122) labels_json='[{"name":"integration-branch:remote-failure"}]' ;;
      123) labels_json='[{"name":"integration-branch:stale"}]' ;;
      124) labels_json='[]' ;;
      125) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      126) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      127) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
    esac
    jq -n \
      --argjson number "$issue_number" \
      --arg title "$title" \
      --arg state "$state" \
      --arg stateReason "$state_reason" \
      --arg body "$body" \
      --argjson labels "$labels_json" \
      '{number:$number,title:$title,state:$state,stateReason:$stateReason,body:$body,labels:$labels,projectItems:[{priority:{name:"High"}}]}'
    ;;
  issue\ view\ *\ --json\ labels)
    issue_number="${3}"
    if [ "${MOCK_LABEL_FETCH_FAIL:-}" = "$issue_number" ]; then
      printf 'label fetch failed for #%s\n' "$issue_number" >&2
      exit 64
    fi
    labels_json='[]'
    case "$issue_number" in
      101|102|103|104|107|109|110|111|127) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      105) labels_json='[{"name":"integration-branch:alpha"}]' ;;
      106) labels_json='[{"name":"integration-branch:beta"}]' ;;
      113) labels_json='[{"name":"integration-branch:foo"}]' ;;
      114) labels_json='[]' ;;
      115) labels_json='[]' ;;
      116) labels_json='[{"name":"integration-branch:stale"}]' ;;
      117) labels_json='[{"name":"integration-branch:valid-shared"}]' ;;
      118) labels_json='[{"name":"integration-branch:valid-shared"}]' ;;
      119) labels_json='[{"name":"integration-branch:alpha"}]' ;;
      120) labels_json='[{"name":"integration-branch:beta"}]' ;;
      121) labels_json='[{"name":"integration-branch:remote-failure"}]' ;;
      122) labels_json='[{"name":"integration-branch:remote-failure"}]' ;;
      123) labels_json='[{"name":"integration-branch:stale"}]' ;;
      124) labels_json='[]' ;;
      125) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
      126) labels_json='[{"name":"integration-branch:delegated-epic-orchestration"}]' ;;
    esac
    jq -n --argjson labels "$labels_json" '{labels:$labels}'
    ;;
  issue\ view\ *\ --json\ number,title,state)
    issue_number="${3}"
    state="OPEN"
    [ "$issue_number" = "103" ] && state="CLOSED"
    jq -n --argjson number "$issue_number" --arg state "$state" \
      '{number:$number,title:("Dependency " + ($number|tostring)),state:$state}'
    ;;
  api\ --paginate\ --slurp\ repos/lhpaul/ai-dev-framework-template/pulls\?state=all\&base=*\&per_page=100)
    base="$(printf '%s\n' "$*" | sed -n 's/.*base=\([^&][^&]*\)&per_page=.*/\1/p')"
    case "$base" in
      develop-delegated-epic-orchestration)
        cat <<'JSON'
[[{"number":2101,"title":"Merged plan PR","head":{"ref":"implementation-plan/101-one"},"base":{"ref":"develop-delegated-epic-orchestration"},"state":"closed","draft":false,"labels":[],"merged_at":"2026-06-12T11:00:00Z"},{"number":2102,"title":"Plan PR","head":{"ref":"implementation-plan/102-two"},"base":{"ref":"develop-delegated-epic-orchestration"},"state":"open","draft":false,"labels":[{"name":"ready-for-human-review"}],"merged_at":null},{"number":2103,"title":"Merged PR","head":{"ref":"feature/103-three"},"base":{"ref":"develop-delegated-epic-orchestration"},"state":"closed","draft":false,"labels":[],"merged_at":"2026-06-12T12:00:00Z"},{"number":2104,"title":"Closed unmerged PR","head":{"ref":"feature/104-four"},"base":{"ref":"develop-delegated-epic-orchestration"},"state":"closed","draft":false,"labels":[],"merged_at":null},{"number":2110,"title":"Unready PR","head":{"ref":"feature/110-ten"},"base":{"ref":"develop-delegated-epic-orchestration"},"state":"open","draft":false,"labels":[],"merged_at":null},{"number":2112,"title":"Merged unlabeled issue PR","head":{"ref":"feature/112-twelve"},"base":{"ref":"develop-delegated-epic-orchestration"},"state":"closed","draft":false,"labels":[],"merged_at":"2026-06-13T13:00:00Z"},{"number":2127,"title":"Merged feat alias PR","head":{"ref":"feat/127-alias"},"base":{"ref":"develop-delegated-epic-orchestration"},"state":"closed","draft":false,"labels":[],"merged_at":"2026-06-13T14:00:00Z"}]]
JSON
        ;;
      develop-custom)
        cat <<'JSON'
[[{"number":2205,"title":"Merged override PR","head":{"ref":"feature/105-five"},"base":{"ref":"develop-custom"},"state":"closed","draft":false,"labels":[],"merged_at":"2026-06-13T12:00:00Z"}]]
JSON
        ;;
      develop)
        cat <<'JSON'
[[{"number":2102,"title":"Plan PR duplicate from develop","head":{"ref":"implementation-plan/102-two"},"base":{"ref":"develop"},"state":"open","draft":false,"labels":[{"name":"ready-for-human-review"}],"merged_at":null}]]
JSON
        ;;
      *)
        printf '[[]]\n'
        ;;
    esac
    ;;
  search\ prs\ 114\ in:head\ --repo\ lhpaul/ai-dev-framework-template\ --head\ feature/\ --json\ number\ -q\ .[].number)
    printf '2114\n'
    ;;
  search\ prs\ 124\ in:head\ --repo\ lhpaul/ai-dev-framework-template\ --head\ feature/\ --json\ number\ -q\ .[].number)
    printf '2124\n'
    ;;
  search\ prs\ 11\ in:head\ --repo\ lhpaul/ai-dev-framework-template\ --head\ feature/\ --json\ number\ -q\ .[].number)
    printf '2114\n'
    ;;
  search\ prs\ 128\ in:head\ --repo\ lhpaul/ai-dev-framework-template\ --head\ feat/\ --json\ number\ -q\ .[].number)
    printf '2128\n'
    ;;
  search\ prs\ *\ in:head\ --repo\ lhpaul/ai-dev-framework-template\ --head\ *\ --json\ number\ -q\ .[].number)
    ;;
  pr\ list\ --state\ all\ --search\ *\ in:head\ --json\ number,title,state,headRefName,baseRefName,isDraft,labels,mergedAt\ --limit\ 100)
    [ "${MOCK_PR_LIST_SEARCH:-0}" = "1" ] || exit 64
    search_issue="$(printf '%s\n' "$*" | sed -n 's/.*--search \([0-9][0-9]*\) in:head .*/\1/p')"
    case "$search_issue" in
      114)
        if [ "${MOCK_PR_LIST_SEARCH_EMPTY:-}" = "$search_issue" ]; then
          printf '[]\n'
          exit 0
        fi
        cat <<'JSON'
[{"number":2114,"title":"Unlabeled primary PR","state":"OPEN","headRefName":"feature/114-unlabeled-primary","baseRefName":"develop-missing-label","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"mergedAt":null}]
JSON
        ;;
      124)
        if [ "${MOCK_PR_LIST_SEARCH_EMPTY:-}" = "$search_issue" ]; then
          printf '[]\n'
          exit 0
        fi
        cat <<'JSON'
[{"number":2124,"title":"Team-prefixed unlabeled PR","state":"OPEN","headRefName":"feature/lh-124-prefixed","baseRefName":"develop","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"mergedAt":null}]
JSON
        ;;
      128)
        if [ "${MOCK_PR_LIST_SEARCH_EMPTY:-}" = "$search_issue" ]; then
          printf '[]\n'
          exit 0
        fi
        cat <<'JSON'
[{"number":2128,"title":"Merged feat alias PR","state":"MERGED","headRefName":"feat/128-alias","baseRefName":"develop","isDraft":false,"labels":[],"mergedAt":"2026-06-14T10:00:00Z"}]
JSON
        ;;
      *)
        printf '[]\n'
        ;;
    esac
    ;;
  pr\ view\ 2128\ --json\ number,title,state,headRefName,baseRefName,isDraft,labels,mergedAt)
    cat <<'JSON'
{"number":2128,"title":"Merged feat alias PR","state":"MERGED","headRefName":"feat/128-alias","baseRefName":"develop","isDraft":false,"labels":[],"mergedAt":"2026-06-14T10:00:00Z"}
JSON
    ;;
  pr\ view\ 2114\ --json\ number,title,state,headRefName,baseRefName,isDraft,labels,mergedAt)
    cat <<'JSON'
{"number":2114,"title":"Unlabeled fallback PR","state":"OPEN","headRefName":"feature/114-unlabeled-fallback","baseRefName":"develop-missing-label","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"mergedAt":null}
JSON
    ;;
  pr\ view\ 2124\ --json\ number,title,state,headRefName,baseRefName,isDraft,labels,mergedAt)
    cat <<'JSON'
{"number":2124,"title":"Team-prefixed fallback PR","state":"OPEN","headRefName":"feature/lh-124-prefixed","baseRefName":"develop","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"mergedAt":null}
JSON
    ;;
  *)
    printf 'unexpected gh invocation: gh %s\n' "$*" >&2
    exit 64
    ;;
esac
MOCK_GH
chmod +x "$MOCK_BIN/gh"

cat > "$MOCK_BIN/git" <<'MOCK_GIT'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$MOCK_GH_CALL_LOG"

case "$*" in
  ls-remote\ --exit-code\ --heads\ origin\ develop-delegated-epic-orchestration)
    printf 'abc123\trefs/heads/develop-delegated-epic-orchestration\n'
    exit 0
    ;;
  ls-remote\ --exit-code\ --heads\ origin\ develop-valid-shared)
    printf 'abc123\trefs/heads/develop-valid-shared\n'
    exit 0
    ;;
  ls-remote\ --exit-code\ --heads\ origin\ develop-stale)
    exit 2
    ;;
  ls-remote\ --exit-code\ --heads\ origin\ develop-remote-failure)
    exit 128
    ;;
esac

exec "$REAL_GIT_PATH" "$@"
MOCK_GIT
chmod +x "$MOCK_BIN/git"

export PATH="$MOCK_BIN:$PATH"
export MOCK_GH_CALL_LOG="$CALL_LOG"
export REAL_GIT_PATH
export GITHUB_PROJECT_OWNER="lhpaul"
export GITHUB_PROJECT_NUMBER="1"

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

run_fails_contains() {
  local name="$1"
  local expected="$2"
  shift 2
  local output status

  set +e
  output="$("$@" 2>&1)"
  status=$?
  set -e

  if [ "$status" -ne 0 ] && grep -Fq -- "$expected" <<< "$output"; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name - expected failure containing '${expected}'"
    printf 'Status: %s\nOutput:\n%s\n' "$status" "$output"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

run_json() {
  "$RESOLVER" "$@" --json
}

echo ""
echo "=== Run epic scope resolver ==="

run_fails_contains "requires_scope" "--epic <issue-number> is required" "$RESOLVER"
run_fails_contains "rejects_both_scope_inputs" "not both" "$RESOLVER" --epic 900 --items 101
run_fails_contains "rejects_invalid_items" "not a positive integer" "$RESOLVER" --items "101,nope"
run_fails_contains "rejects_empty_item_token" "contains an empty item" "$RESOLVER" --items "101,,102"
run_fails_contains "continuation_whitespace_items" "contains an empty item" "$RESOLVER" --items "   "
run_fails_contains "rejects_invalid_may_start_backlog" "--may-start-backlog must be true or false" "$RESOLVER" --items 101 --may-start-backlog maybe
run_fails_contains "rejects_invalid_max_risk" "--max-risk must be one of low, medium, or high" "$RESOLVER" --items 101 --max-risk blocked
run_fails_contains "rejects_flag_as_may_start_backlog_value" "--may-start-backlog requires a value" "$RESOLVER" --items 101 --may-start-backlog --json
run_fails_contains "rejects_flag_as_max_risk_value" "--max-risk requires a value" "$RESOLVER" --items 101 --max-risk --json
run_fails_contains "missing_epic_clear_error" "not found or inaccessible" env MOCK_EPIC_MODE=missing "$RESOLVER" --epic 900
run_fails_contains "parent_mismatch_rejected" "does not point back" env MOCK_PARENT_MODE=mismatch "$RESOLVER" --epic 900
items_output="$(run_json --items 101,101,102 --delegate-review --may-merge --may-start-backlog true --max-risk medium)"
run_test "explicit_items_deduped" "2" "$(printf '%s\n' "$items_output" | jq '.items | length')"
run_test "explicit_items_no_expansion" "101,102" "$(printf '%s\n' "$items_output" | jq -r '[.items[].number] | join(",")')"
run_test "policy_delegate_review" "true" "$(printf '%s\n' "$items_output" | jq -r '.policy.delegateReview')"
run_test "policy_may_merge" "true" "$(printf '%s\n' "$items_output" | jq -r '.policy.mayMerge')"
run_test "policy_may_start_backlog" "true" "$(printf '%s\n' "$items_output" | jq -r '.policy.mayStartBacklog')"
run_test "policy_max_risk" "medium" "$(printf '%s\n' "$items_output" | jq -r '.policy.maxRisk')"
run_test "shared_integration_label_base" "develop-delegated-epic-orchestration" "$(printf '%s\n' "$items_output" | jq -r '.baseBranch')"
run_test "merged_plan_pr_not_complete" "eligible" "$(printf '%s\n' "$items_output" | jq -r '.items[] | select(.number == 101) | .group')"
run_test "in_review_group_detected" "102" "$(printf '%s\n' "$items_output" | jq -r '.groups.in_review[0].number')"
run_test "continuation_merged_plus_eligible" "continue" "$(printf '%s\n' "$items_output" | jq -r '.continuation.outcome')"
run_test "continuation_merged_plus_eligible_remaining" "101,102" "$(printf '%s\n' "$items_output" | jq -r '.continuation.remainingItems | join(",")')"

authorized_backlog_output="$(run_json --items 101 --may-start-backlog true)"
run_test "continuation_authorized_backlog" "continue" "$(printf '%s\n' "$authorized_backlog_output" | jq -r '.continuation.outcome')"
run_test "continuation_authorized_backlog_remaining" "101" "$(printf '%s\n' "$authorized_backlog_output" | jq -r '.continuation.remainingItems | join(",")')"

in_review_continuation_output="$(run_json --items 102 --may-start-backlog false)"
run_test "continuation_in_review" "continue" "$(printf '%s\n' "$in_review_continuation_output" | jq -r '.continuation.outcome')"
run_test "continuation_in_review_remaining" "102" "$(printf '%s\n' "$in_review_continuation_output" | jq -r '.continuation.remainingItems | join(",")')"

eligible_blocked_output="$(run_json --items 125,107 --may-start-backlog false)"
run_test "continuation_eligible_plus_blocked" "continue" "$(printf '%s\n' "$eligible_blocked_output" | jq -r '.continuation.outcome')"
run_test "continuation_eligible_plus_blocked_remaining" "125" "$(printf '%s\n' "$eligible_blocked_output" | jq -r '.continuation.remainingItems | join(",")')"
run_test "continuation_eligible_plus_blocked_affected_empty" "0" "$(printf '%s\n' "$eligible_blocked_output" | jq '.continuation.affectedItems | length')"

text_output="$("$RESOLVER" --items 101 --delegate-review --may-start-backlog false --max-risk high)"
run_test "text_policy_includes_delegate_review" "yes" "$(grep -q 'Delegated review: true' <<< "$text_output" && echo yes || echo no)"
run_test "text_policy_includes_backlog_policy" "yes" "$(grep -q 'May start Backlog: false' <<< "$text_output" && echo yes || echo no)"
run_test "text_policy_includes_max_risk" "yes" "$(grep -q 'Max risk: high' <<< "$text_output" && echo yes || echo no)"
run_test "text_continuation_stable_keys" "yes" "$(
  grep -q 'continuation.outcome=needs_resolution' <<< "$text_output" &&
    grep -q 'continuation.terminal=true' <<< "$text_output" &&
    grep -q 'continuation.next_action=resolve_tracker_context' <<< "$text_output" &&
    grep -q 'continuation.affected_items=101' <<< "$text_output" &&
    grep -q 'continuation.stop_condition=missing_tracker_context' <<< "$text_output" &&
    ! grep -q 'continuation.human_action=' <<< "$text_output" &&
    echo yes || echo no
)"

override_output="$(run_json --items 105,106 --base develop-custom)"
run_test "base_override_wins" "develop-custom" "$(printf '%s\n' "$override_output" | jq -r '.baseBranch')"
run_test "base_override_lookup_detects_merged" "105" "$(printf '%s\n' "$override_output" | jq -r '.groups.already_merged[0].number')"
run_test "base_override_keeps_remaining_eligible" "106" "$(printf '%s\n' "$override_output" | jq -r '.groups.eligible[0].number')"

ambiguous_output="$(run_json --items 105,106)"
run_test "conflicting_labels_fall_back_to_develop" "develop" "$(printf '%s\n' "$ambiguous_output" | jq -r '.baseBranch')"
run_test "conflicting_labels_base_not_ambiguous" "false" "$(printf '%s\n' "$ambiguous_output" | jq -r '.baseAmbiguous')"
run_test "conflicting_labels_warning" "true" "$(printf '%s\n' "$ambiguous_output" | jq -r '.baseWarnings | any(test("mixed integration branch labels"))')"
run_test "conflicting_labels_keep_items_eligible" "2" "$(printf '%s\n' "$ambiguous_output" | jq '.groups.eligible | length')"

no_label_output="$(run_json --items 114,115)"
run_test "explicit_no_label_base_develop" "develop" "$(printf '%s\n' "$no_label_output" | jq -r '.baseBranch')"
run_test "explicit_no_label_has_no_warning" "0" "$(printf '%s\n' "$no_label_output" | jq '.baseWarnings | length')"

partial_label_output="$(run_json --items 115,116)"
run_test "partial_label_falls_back_to_develop" "develop" "$(printf '%s\n' "$partial_label_output" | jq -r '.baseBranch')"
run_test "partial_label_warning" "true" "$(printf '%s\n' "$partial_label_output" | jq -r '.baseWarnings | any(test("partial integration branch label"))')"
run_test "partial_label_validation_skipped" "skipped_partial_label_coverage" "$(printf '%s\n' "$partial_label_output" | jq -r '.baseValidation.result')"

valid_shared_label_output="$(run_json --items 117,118)"
run_test "valid_shared_label_uses_integration_base" "develop-valid-shared" "$(printf '%s\n' "$valid_shared_label_output" | jq -r '.baseBranch')"
run_test "valid_shared_label_validation_exists" "exists" "$(printf '%s\n' "$valid_shared_label_output" | jq -r '.baseValidation.result')"
run_test "valid_shared_label_reason_reports_validation" "true" "$(printf '%s\n' "$valid_shared_label_output" | jq -r '.baseReason | test("remote branch verified")')"

stale_shared_label_output="$(run_json --items 116,123)"
run_test "stale_shared_label_falls_back_to_develop" "develop" "$(printf '%s\n' "$stale_shared_label_output" | jq -r '.baseBranch')"
run_test "stale_shared_label_validation_missing" "missing" "$(printf '%s\n' "$stale_shared_label_output" | jq -r '.baseValidation.result')"
run_test "stale_shared_label_warning" "true" "$(printf '%s\n' "$stale_shared_label_output" | jq -r '.baseWarnings | any(test("was not found on origin"))')"

remote_failure_output="$(run_json --items 121,122)"
run_test "remote_failure_falls_back_to_develop" "develop" "$(printf '%s\n' "$remote_failure_output" | jq -r '.baseBranch')"
run_test "remote_failure_validation_failed" "failed" "$(printf '%s\n' "$remote_failure_output" | jq -r '.baseValidation.result')"
run_test "remote_failure_warning" "true" "$(printf '%s\n' "$remote_failure_output" | jq -r '.baseWarnings | any(test("could not verify"))')"

dependency_output="$(run_json --items 104)"
run_test "satisfied_dependency_not_blocked" "eligible" "$(printf '%s\n' "$dependency_output" | jq -r '.items[0].group')"
run_test "resolver_items_include_issue_body" "Depends on #103" "$(printf '%s\n' "$dependency_output" | jq -r '.items[0].body')"

blocked_output="$(run_json --items 107)"
run_test "blocked_dependency_group_detected" "blocked" "$(printf '%s\n' "$blocked_output" | jq -r '.items[0].group')"
run_test "continuation_blocked_stop" "needs_resolution" "$(printf '%s\n' "$blocked_output" | jq -r '.continuation.outcome')"
run_test "continuation_blocked_stop_condition" "unclear_requirements" "$(printf '%s\n' "$blocked_output" | jq -r '.continuation.stopCondition')"
run_test "continuation_blocked_affected" "107" "$(printf '%s\n' "$blocked_output" | jq -r '.continuation.affectedItems | join(",")')"
run_test "continuation_blocked_human_action_names_dependency" "true" "$(printf '%s\n' "$blocked_output" | jq -r '.continuation.humanAction | test("#108")')"

blocked_variant_output="$(run_json --items 111)"
run_test "blocked_dependency_variant_detected" "blocked" "$(printf '%s\n' "$blocked_variant_output" | jq -r '.items[0].group')"

merged_output="$(run_json --items 103)"
run_test "merged_pr_group_detected" "already_merged" "$(printf '%s\n' "$merged_output" | jq -r '.items[0].group')"
run_test "continuation_all_merged" "complete" "$(printf '%s\n' "$merged_output" | jq -r '.continuation.outcome')"
run_test "continuation_all_merged_terminal" "true" "$(printf '%s\n' "$merged_output" | jq -r '.continuation.terminal')"

unready_pr_output="$(run_json --items 110)"
run_test "unready_open_pr_remains_eligible" "eligible" "$(printf '%s\n' "$unready_pr_output" | jq -r '.items[0].group')"

head_search_output="$(run_json --items 114)"
run_test "head_search_fallback_detects_unlabeled_open_pr" "in_review" "$(printf '%s\n' "$head_search_output" | jq -r '.items[0].group')"
run_test "head_search_fallback_preserves_pr_number" "2114" "$(printf '%s\n' "$head_search_output" | jq -r '.items[0].pullRequests.open[0].number')"

: > "$CALL_LOG"
primary_pr_list_output="$(MOCK_PR_LIST_SEARCH=1 run_json --items 114)"
run_test "primary_pr_list_detects_unlabeled_open_pr" "in_review" "$(printf '%s\n' "$primary_pr_list_output" | jq -r '.items[0].group')"
run_test "primary_pr_list_uses_single_issue_search" "yes" "$(
  grep -q 'pr list --state all --search 114 in:head' "$CALL_LOG" && echo yes || echo no
)"
run_test "primary_pr_list_avoids_prefix_search_loop" "no" "$(
  awk 'index($0, "search prs 114 in:head --repo lhpaul/ai-dev-framework-template --head feature/") { found=1 } END { print found ? "yes" : "no" }' "$CALL_LOG"
)"

: > "$CALL_LOG"
primary_empty_fallback_output="$(MOCK_PR_LIST_SEARCH=1 MOCK_PR_LIST_SEARCH_EMPTY=114 run_json --items 114)"
run_test "primary_empty_search_falls_back_to_prefix_loop" "in_review" "$(printf '%s\n' "$primary_empty_fallback_output" | jq -r '.items[0].group')"
run_test "primary_empty_search_uses_prefix_fallback" "yes" "$(
  awk 'index($0, "search prs 114 in:head --repo lhpaul/ai-dev-framework-template --head feature/") { found=1 } END { print found ? "yes" : "no" }' "$CALL_LOG"
)"

head_search_boundary_output="$(run_json --items 11)"
run_test "head_search_boundary_ignores_partial_issue_match" "eligible" "$(printf '%s\n' "$head_search_boundary_output" | jq -r '.items[0].group')"
run_test "head_search_boundary_returns_no_wrong_pr" "0" "$(printf '%s\n' "$head_search_boundary_output" | jq '.items[0].pullRequests.open | length')"

team_prefix_head_search_output="$(MOCK_PR_LIST_SEARCH=1 run_json --items 124)"
run_test "head_search_detects_team_prefixed_branch" "in_review" "$(printf '%s\n' "$team_prefix_head_search_output" | jq -r '.items[0].group')"
run_test "head_search_preserves_team_prefixed_pr_number" "2124" "$(printf '%s\n' "$team_prefix_head_search_output" | jq -r '.items[0].pullRequests.open[0].number')"
run_test "head_search_preserves_team_prefixed_head_ref" "feature/lh-124-prefixed" "$(printf '%s\n' "$team_prefix_head_search_output" | jq -r '.items[0].pullRequests.open[0].headRefName')"

team_prefix_fallback_output="$(MOCK_PR_LIST_SEARCH=1 MOCK_PR_LIST_SEARCH_EMPTY=124 run_json --items 124)"
run_test "head_search_fallback_detects_team_prefixed_branch" "in_review" "$(printf '%s\n' "$team_prefix_fallback_output" | jq -r '.items[0].group')"
run_test "head_search_fallback_preserves_team_prefixed_pr_number" "2124" "$(printf '%s\n' "$team_prefix_fallback_output" | jq -r '.items[0].pullRequests.open[0].number')"
run_test "head_search_fallback_uses_broad_prefix_query" "yes" "$(
  awk 'index($0, "search prs 124 in:head --repo lhpaul/ai-dev-framework-template --head feature/") { found=1 } END { print found ? "yes" : "no" }' "$CALL_LOG"
)"

# #2223: feat/ is the feature/ alias (#1401). A merged feat/ child counts as a
# merged implementation through the base scan, the primary head search and
# the per-prefix fallback search.
feat_base_scan_output="$(run_json --items 127)"
run_test "feat_alias_base_scan_finds_merged_pr" "2127" "$(printf '%s\n' "$feat_base_scan_output" | jq -r '.items[0].pullRequests.merged[0].number')"
run_test "feat_alias_base_scan_counts_merged_implementation" "already_merged" "$(printf '%s\n' "$feat_base_scan_output" | jq -r '.items[0].group')"

feat_head_search_output="$(MOCK_PR_LIST_SEARCH=1 run_json --items 128)"
run_test "feat_alias_head_search_finds_merged_pr" "feat/128-alias" "$(printf '%s\n' "$feat_head_search_output" | jq -r '.items[0].pullRequests.merged[0].headRefName')"
run_test "feat_alias_head_search_counts_merged_implementation" "already_merged" "$(printf '%s\n' "$feat_head_search_output" | jq -r '.items[0].group')"

: > "$CALL_LOG"
feat_fallback_output="$(MOCK_PR_LIST_SEARCH=1 MOCK_PR_LIST_SEARCH_EMPTY=128 run_json --items 128)"
run_test "feat_alias_fallback_counts_merged_implementation" "already_merged" "$(printf '%s\n' "$feat_fallback_output" | jq -r '.items[0].group')"
run_test "feat_alias_fallback_probes_feat_prefix" "yes" "$(
  awk 'index($0, "search prs 128 in:head --repo lhpaul/ai-dev-framework-template --head feat/ ") { found=1 } END { print found ? "yes" : "no" }' "$CALL_LOG"
)"

closed_output="$(run_json --items 109)"
run_test "closed_not_planned_not_complete" "ambiguous" "$(printf '%s\n' "$closed_output" | jq -r '.items[0].group')"
run_test "continuation_ambiguous_stop" "needs_resolution" "$(printf '%s\n' "$closed_output" | jq -r '.continuation.outcome')"
run_test "continuation_ambiguous_stop_condition" "missing_tracker_context" "$(printf '%s\n' "$closed_output" | jq -r '.continuation.stopCondition')"

epic_output="$(run_json --epic 900)"
run_test "epic_subissues_resolved" "101,102" "$(printf '%s\n' "$epic_output" | jq -r '[.items[].number] | join(",")')"

paginated_output="$(MOCK_EPIC_MODE=paginated run_json --epic 900)"
run_test "epic_pagination_resolved" "101,102" "$(printf '%s\n' "$paginated_output" | jq -r '[.items[].number] | join(",")')"

epic_mixed_output="$(MOCK_EPIC_MODE=mixed-labels run_json --epic 900)"
run_test "epic_mixed_labels_no_base" "null" "$(printf '%s\n' "$epic_mixed_output" | jq -r '.baseBranch')"
run_test "epic_mixed_labels_base_ambiguous" "true" "$(printf '%s\n' "$epic_mixed_output" | jq -r '.baseAmbiguous')"
run_test "epic_mixed_labels_mark_items_ambiguous" "2" "$(printf '%s\n' "$epic_mixed_output" | jq '.groups.ambiguous | length')"

empty_output="$(MOCK_EPIC_MODE=empty run_json --epic 900)"
run_test "empty_epic_reports_scope" "true" "$(printf '%s\n' "$empty_output" | jq -r '.emptyEpicScope')"
run_test "continuation_empty_scope" "needs_resolution" "$(printf '%s\n' "$empty_output" | jq -r '.continuation.outcome')"
run_test "continuation_empty_scope_condition" "missing_tracker_context" "$(printf '%s\n' "$empty_output" | jq -r '.continuation.stopCondition')"

unauthorized_backlog_output="$(run_json --items 101 --may-start-backlog false)"
run_test "continuation_unauthorized_backlog" "needs_resolution" "$(printf '%s\n' "$unauthorized_backlog_output" | jq -r '.continuation.outcome')"
run_test "continuation_unauthorized_backlog_affected" "101" "$(printf '%s\n' "$unauthorized_backlog_output" | jq -r '.continuation.affectedItems | join(",")')"
run_test "continuation_unauthorized_backlog_condition" "missing_tracker_context" "$(printf '%s\n' "$unauthorized_backlog_output" | jq -r '.continuation.stopCondition')"

unknown_status_output="$(run_json --items 126 --may-start-backlog false)"
run_test "unknown_status_is_ambiguous" "ambiguous" "$(printf '%s\n' "$unknown_status_output" | jq -r '.items[0].group')"
run_test "unknown_status_reason" "tracker status missing or unrecognized" "$(printf '%s\n' "$unknown_status_output" | jq -r '.items[0].ambiguityReason')"
run_test "unknown_status_blocks_continuation" "missing_tracker_context" "$(printf '%s\n' "$unknown_status_output" | jq -r '.continuation.stopCondition')"

run_test "json_read_only_guarantee" "yes" "$(
  printf '%s\n' "$items_output" | jq -e '.readOnlyGuarantee | test("No tracker status")' >/dev/null && echo yes || echo no
)"
run_test "no_mutating_gh_commands" "no" "$(
  grep -Eq '(^issue edit|^pr create|^pr merge|^project item-edit|^project item-add|mutation)' "$CALL_LOG" && echo yes || echo no
)"

: > "$CALL_LOG"
cache_probe_output="$(run_json --items 101,102)"
run_test "pr_lookup_uses_base_scoped_pagination" "yes" "$(
  grep -q 'pulls?state=all&base=develop-delegated-epic-orchestration&per_page=100' "$CALL_LOG" && echo yes || echo no
)"
run_test "pr_lookup_includes_develop_base" "yes" "$(
  grep -q 'pulls?state=all&base=develop&per_page=100' "$CALL_LOG" && echo yes || echo no
)"
run_test "pr_lookup_avoids_unbounded_rest_history" "no" "$(
  grep -q 'pulls?state=\(open\|closed\|all\)&per_page=100' "$CALL_LOG" && echo yes || echo no
)"
run_test "pr_lookup_cache_preserves_grouping" "102" "$(printf '%s\n' "$cache_probe_output" | jq -r '.groups.in_review[0].number')"
run_test "linked_prs_dedupe_overlapping_bases" "1" "$(printf '%s\n' "$cache_probe_output" | jq '[.items[] | select(.number == 102)][0].pullRequests.open | length')"

unlabeled_shared_base_output="$(run_json --items 101,112)"
run_test "unlabeled_item_uses_scope_shared_base" "112" "$(printf '%s\n' "$unlabeled_shared_base_output" | jq -r '.groups.already_merged[] | select(.number == 112) | .number')"

label_fetch_failure_output="$(MOCK_LABEL_FETCH_FAIL=101 run_json --items 101,112)"
run_test "label_fetch_failure_keeps_partial_scope" "2" "$(printf '%s\n' "$label_fetch_failure_output" | jq '.items | length')"
run_test "label_fetch_failure_partial_label_uses_develop" "develop" "$(printf '%s\n' "$label_fetch_failure_output" | jq -r '.baseBranch')"
run_test "label_fetch_failure_partial_label_warns" "true" "$(printf '%s\n' "$label_fetch_failure_output" | jq -r '.baseWarnings | any(test("partial integration branch label"))')"
run_test "label_fetch_failure_does_not_poison_unrelated_unlabeled_item" "112" "$(printf '%s\n' "$label_fetch_failure_output" | jq -r '.groups.already_merged[] | select(.number == 112) | .number')"
run_test "label_fetch_failure_avoids_unrelated_ambiguity" "yes" "$(
  ! printf '%s\n' "$label_fetch_failure_output" | jq -e '.groups.ambiguous[] | select(.number == 112)' >/dev/null &&
    echo yes || echo no
)"

: > "$CALL_LOG"
cache_collision_output="$(run_json --items 113 --base develop/foo)"
run_test "pr_lookup_cache_keys_do_not_collide" "yes" "$(
  grep -q 'pulls?state=all&base=develop-foo&per_page=100' "$CALL_LOG" &&
    grep -q 'pulls?state=all&base=develop%2Ffoo&per_page=100' "$CALL_LOG" &&
    echo yes || echo no
)"
run_test "cache_collision_probe_still_resolves_item" "113" "$(printf '%s\n' "$cache_collision_output" | jq -r '.items[0].number')"

echo ""
echo "=== Provider normalization and deferred-read signals (#966) ==="

# Text-output mode (no --json) emits PROVIDER= and TRACKER_READ_DEFERRED= lines.
# Temporarily swap .ai-dev-workflow.yaml to test non-default providers.
# _harness_exit() restores the real config on any exit.
_config_backup="$TMP_ROOT/ai-dev-workflow.yaml.bak"
cp "$_config_file" "$_config_backup"

# --- github_projects provider ---
# The real config already has github_projects; run text-mode and verify PROVIDER=.
github_text_output="$("$RESOLVER" --items 101 2>/dev/null)"
case "$github_text_output" in
  *"PROVIDER=github_projects"*) github_provider_result="emitted" ;;
  *) github_provider_result="missing" ;;
esac
run_test "text_output_emits_provider_github_projects" "emitted" "$github_provider_result"

# TRACKER_READ_DEFERRED must NOT appear for github_projects.
case "$github_text_output" in
  *"TRACKER_READ_DEFERRED"*) github_deferred_result="leaked" ;;
  *) github_deferred_result="not-present" ;;
esac
run_test "github_provider_no_tracker_read_deferred" "not-present" "$github_deferred_result"

echo ""
echo "=== Repository mode base-routing context ==="

# --- workflow_hub base-routing context ---
cat > "$_config_file" <<'WORKFLOW_HUB_CONFIG'
schema_version: 2
mode: workflow_hub
issue_tracker:
  provider: github_projects
WORKFLOW_HUB_CONFIG

hub_output="$(run_json --items 101,102)"
run_test "workflow_hub_mode_reported" "workflow_hub" "$(printf '%s\n' "$hub_output" | jq -r '.workflowMode')"
run_test "workflow_hub_base_applies_to_product" "product_implementation_prs" "$(printf '%s\n' "$hub_output" | jq -r '.baseBranchAppliesTo')"
run_test "workflow_hub_base_note_blocks_hub_validation" "yes" "$(
  printf '%s\n' "$hub_output" | jq -e '.baseBranchValidationNote | test("do not validate this base against the hub remote")' >/dev/null && echo yes || echo no
)"

hub_text_output="$("$RESOLVER" --items 101 --delegate-review --may-start-backlog false --max-risk high)"
run_test "text_output_includes_workflow_mode" "yes" "$(grep -q 'Workflow mode: workflow_hub' <<< "$hub_text_output" && echo yes || echo no)"
run_test "text_output_includes_base_context" "yes" "$(grep -q 'Base applies to: product_implementation_prs' <<< "$hub_text_output" && echo yes || echo no)"

# --- single_repo base-routing context ---
cat > "$_config_file" <<'SINGLE_REPO_CONFIG'
schema_version: 2
mode: single_repo
issue_tracker:
  provider: github_projects
SINGLE_REPO_CONFIG

single_repo_output="$(run_json --items 101)"
run_test "single_repo_mode_reported" "single_repo" "$(printf '%s\n' "$single_repo_output" | jq -r '.workflowMode')"
run_test "single_repo_base_applies_to_current_repo" "current_repository_prs" "$(printf '%s\n' "$single_repo_output" | jq -r '.baseBranchAppliesTo')"
run_test "single_repo_base_note_keeps_repo_validation" "yes" "$(
  printf '%s\n' "$single_repo_output" | jq -e '.baseBranchValidationNote | test("current repository remote")' >/dev/null && echo yes || echo no
)"

# --- product_repo base-routing context ---
cat > "$_config_file" <<'PRODUCT_REPO_CONFIG'
schema_version: 2
mode: product_repo
issue_tracker:
  provider: github_projects
PRODUCT_REPO_CONFIG

product_repo_output="$(run_json --items 101)"
run_test "product_repo_mode_reported" "product_repo" "$(printf '%s\n' "$product_repo_output" | jq -r '.workflowMode')"
run_test "product_repo_base_applies_to_current_repo" "current_repository_prs" "$(printf '%s\n' "$product_repo_output" | jq -r '.baseBranchAppliesTo')"
run_test "product_repo_base_note_uses_product_repo" "yes" "$(
  printf '%s\n' "$product_repo_output" | jq -e '.baseBranchValidationNote | test("current product repository remote")' >/dev/null && echo yes || echo no
)"

# --- linear provider ---
cat > "$_config_file" <<'LINEAR_CONFIG'
schema_version: 2
issue_tracker:
  provider: linear
LINEAR_CONFIG

linear_text_output="$("$RESOLVER" --items 101 2>/dev/null)"

# Restore immediately; _harness_exit is the safety net.
cp "$_config_backup" "$_config_file"

case "$linear_text_output" in
  *"PROVIDER=linear"*) linear_provider_result="emitted" ;;
  *) linear_provider_result="missing" ;;
esac
run_test "text_output_emits_provider_linear" "emitted" "$linear_provider_result"

# TRACKER_READ_DEFERRED=yes must appear for linear.
case "$linear_text_output" in
  *"TRACKER_READ_DEFERRED=yes"*) linear_deferred_result="emitted" ;;
  *) linear_deferred_result="missing" ;;
esac
run_test "linear_provider_emits_tracker_read_deferred" "emitted" "$linear_deferred_result"

# TRACKER_READ_DEFERRED must appear BEFORE the human-readable header line.
case "$linear_text_output" in
  *"TRACKER_READ_DEFERRED=yes"*"Run Epic Scope Resolver"*)
    deferred_before_header="yes" ;;
  *) deferred_before_header="no" ;;
esac
run_test "tracker_read_deferred_before_human_header" "yes" "$deferred_before_header"

# --- #1805: PR-search failure is distinct from confirmed-no-PR evidence ---
confirmed_none_output="$(run_json --items 115)"
run_test "pr_evidence_confirmed_none_is_available" "false" "$(printf '%s\n' "$confirmed_none_output" | jq -r '.items[0].prEvidenceUnavailable')"
run_test "pr_evidence_confirmed_none_empty_arrays" "0" "$(printf '%s\n' "$confirmed_none_output" | jq '.items[0].pullRequests | (.open | length) + (.merged | length)')"
run_test "pull_requests_shape_unchanged" "merged,open" "$(printf '%s\n' "$confirmed_none_output" | jq -r '.items[0].pullRequests | keys | join(",")')"
run_test "pr_evidence_field_in_groups" "false" "$(printf '%s\n' "$confirmed_none_output" | jq -r '.groups.eligible[0].prEvidenceUnavailable')"

prefix_failure_output="$(MOCK_PREFIX_SEARCH_FAIL=115 run_json --items 115)"
run_test "prefix_search_failure_marks_unavailable" "true" "$(printf '%s\n' "$prefix_failure_output" | jq -r '.items[0].prEvidenceUnavailable')"
run_test "prefix_search_failure_keeps_empty_arrays" "0" "$(printf '%s\n' "$prefix_failure_output" | jq '.items[0].pullRequests | (.open | length) + (.merged | length)')"
run_test "prefix_search_failure_shape_unchanged" "merged,open" "$(printf '%s\n' "$prefix_failure_output" | jq -r '.items[0].pullRequests | keys | join(",")')"
run_test "prefix_search_failure_keeps_group" "eligible" "$(printf '%s\n' "$prefix_failure_output" | jq -r '.items[0].group')"

pr_view_failure_output="$(MOCK_PR_VIEW_FAIL=2114 run_json --items 114)"
run_test "pr_view_failure_marks_unavailable" "true" "$(printf '%s\n' "$pr_view_failure_output" | jq -r '.items[0].prEvidenceUnavailable')"
run_test "pr_view_failure_drops_unreadable_pr" "0" "$(printf '%s\n' "$pr_view_failure_output" | jq '.items[0].pullRequests.open | length')"

fallback_found_output="$(run_json --items 114)"
run_test "fallback_found_pr_is_available" "false" "$(printf '%s\n' "$fallback_found_output" | jq -r '.items[0].prEvidenceUnavailable')"

primary_conclusive_output="$(MOCK_PR_LIST_SEARCH=1 MOCK_PREFIX_SEARCH_FAIL=114 MOCK_PREFIX_SEARCH_FAIL_PREFIX=feature run_json --items 114)"
run_test "primary_search_hit_is_available" "false" "$(printf '%s\n' "$primary_conclusive_output" | jq -r '.items[0].prEvidenceUnavailable')"
run_test "primary_search_hit_preserves_pr" "2114" "$(printf '%s\n' "$primary_conclusive_output" | jq -r '.items[0].pullRequests.open[0].number')"

primary_empty_prefix_failure_output="$(MOCK_PR_LIST_SEARCH=1 MOCK_PR_LIST_SEARCH_EMPTY=114 MOCK_PREFIX_SEARCH_FAIL=114 MOCK_PREFIX_SEARCH_FAIL_PREFIX=fix run_json --items 114)"
run_test "primary_empty_prefix_failure_with_hit_is_present" "2114" "$(printf '%s\n' "$primary_empty_prefix_failure_output" | jq -r '.items[0].pullRequests.open[0].number')"
run_test "primary_empty_prefix_failure_with_hit_flags_incomplete" "true" "$(printf '%s\n' "$primary_empty_prefix_failure_output" | jq -r '.items[0].prEvidenceUnavailable')"

base_scan_output="$(run_json --items 103)"
run_test "base_scan_result_is_available" "false" "$(printf '%s\n' "$base_scan_output" | jq -r '.items[0].prEvidenceUnavailable')"

# #1805 end to end through run-bounded-prelude.sh: the single-item framework-mode
# Backlog-routing gate (#1583) must read a failed PR lookup as `unavailable`
# (pass, deferred) instead of `none` (stop). Issue 115 is a mocked Workflow-typed
# Backlog item with no PRs, folders, or branches. In a consumer repository the
# gate is skipped entirely, so neither run stops there.
prelude_stop_condition() {
  "$REPO_ROOT/scripts/development-workflow/run-bounded-prelude.sh" \
    --original-command "/run-item 115" --issue 115 \
    --delegate-review --no-may-merge --may-start-backlog true --max-risk medium \
    --json 2>/dev/null | jq -r '.stopCondition // "none"' || true
}
prelude_confirmed_none_stop="$(prelude_stop_condition)"
prelude_search_failure_stop="$(MOCK_PREFIX_SEARCH_FAIL=115 prelude_stop_condition)"
if [ "$(grep -E '^[[:space:]]*is_template:[[:space:]]*true' "$REPO_ROOT/.ai-dev-workflow.yaml" >/dev/null 2>&1 && echo true || echo false)" = "true" ]; then
  run_test "prelude_confirmed_no_pr_still_stops" "missing_tracker_context" "$prelude_confirmed_none_stop"
else
  run_test "prelude_confirmed_no_pr_consumer_mode_no_stop" "none" "$prelude_confirmed_none_stop"
fi
run_test "prelude_pr_search_failure_does_not_stop" "none" "$prelude_search_failure_stop"

echo ""
echo "=== Summary ==="
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"

if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
