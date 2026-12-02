#!/usr/bin/env bash
# test-workflow-lib-github-projects.sh — Unit tests for GitHub Projects helpers.
#
# Exercises issue #824's rate-limit fix:
#   1. get_tracker_status_for_issue uses targeted issue->projectItems GraphQL
#   2. ensure_on_project_board checks membership without full-board pagination
#   3. update_tracker_status_best_effort resolves item/status IDs without item-list
#   4. Type helpers read/update project Type and discover open Workflow items
#   5. list_open_workflow_type_issues resolves the real gh item-list key
#      ("custom Type"/configured field), not a hardcoded ".type", and
#      distinguishes an unreadable Type field from a clean [] (issue #1400)
#   6. update_tracker_status_best_effort names the board's valid options for
#      an unknown Status and fails only in strict mode (issue #1564)
#   7. When issue.projectItems is empty but the card is on the board (org
#      project + unlinked personal repository), Status/Type/membership reads
#      fall back to one per-target cached filtered candidate page (issue #1801)
#   8. workflow_correct_stale_in_development_status really applies the bounded
#      In Development -> Plan Ready correction and refuses every other source
#      Status, while a plain backward call stays blocked (issue #1811)
#
# Usage: bash scripts/development-workflow/tests/test-workflow-lib-github-projects.sh
# covers: scripts/development-workflow/workflow-lib.sh

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"

MOCK_BIN="$(mktemp -d)"
CALL_LOG="$(mktemp)"
ITEM_LIST_CACHE_DIR="$(mktemp -d)"
export WORKFLOW_GH_ITEM_LIST_CACHE_DIR="$ITEM_LIST_CACHE_DIR"

_harness_exit() {
  local status=$?
  rm -rf "$MOCK_BIN" "$ITEM_LIST_CACHE_DIR"
  rm -f "$CALL_LOG"
  case "$status" in
    141) exit 0 ;;
    *)   exit "$status" ;;
  esac
}
trap _harness_exit EXIT

cat > "$MOCK_BIN/gh" <<'MOCK_GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_CALL_LOG"

case "$*" in
  "repo view --json owner --jq .owner.login")
    if [ "${MOCK_REPO_VIEW_MODE:-ok}" = "fail" ]; then
      exit 42
    fi
    printf 'lhpaul\n'
    ;;
  "repo view --json name --jq .name")
    if [ "${MOCK_REPO_VIEW_MODE:-ok}" = "fail" ]; then
      exit 42
    fi
    printf 'ai-dev-framework-template\n'
    ;;
  "api --paginate --slurp repos/lhpaul/ai-dev-framework-template/milestones?state=all&per_page=100")
    if [ "${MOCK_MILESTONE_MODE:-existing}" = "fail" ]; then
      printf 'milestone list failed\n' >&2
      exit 42
    elif [ "${MOCK_MILESTONE_MODE:-existing}" = "missing" ]; then
      printf '[[]]\n'
    else
      cat <<'JSON'
[[{"number":7,"title":"v1.2.3","state":"open"},{"number":8,"title":"v0.1.0","state":"closed"}]]
JSON
    fi
    ;;
  "api -X POST repos/lhpaul/ai-dev-framework-template/milestones -f title=v1.2.3 -f description=Release v1.2.3")
    if [ "${MOCK_MILESTONE_CREATE_MODE:-ok}" = "fail" ]; then
      printf 'milestone create failed\n' >&2
      exit 42
    fi
    cat <<'JSON'
{"number":9,"title":"v1.2.3","state":"open"}
JSON
    ;;
  "api -X PATCH repos/lhpaul/ai-dev-framework-template/milestones/7 -f state=closed"|"api -X PATCH repos/lhpaul/ai-dev-framework-template/milestones/9 -f state=closed")
    if [ "${MOCK_MILESTONE_CLOSE_MODE:-ok}" = "fail" ]; then
      printf 'milestone close failed\n' >&2
      exit 42
    fi
    cat <<'JSON'
{"number":7,"title":"v1.2.3","state":"closed"}
JSON
    ;;
  "api -X PATCH repos/lhpaul/ai-dev-framework-template/issues/824 -F milestone=7"|"api -X PATCH repos/lhpaul/ai-dev-framework-template/issues/824 -F milestone=9")
    if [ "${MOCK_ISSUE_PATCH_MODE:-ok}" = "fail" ]; then
      printf 'issue patch failed\n' >&2
      exit 42
    fi
    printf '{"number":824,"milestone":{"number":7}}\n'
    ;;
  "api repos/lhpaul/ai-dev-framework-template/issues/824")
    printf '{"number":824,"title":"Workflow helper issue","state":"open"}\n'
    ;;
  *"api graphql"* )
    case "$*" in
      *"items(first:100,query:"*)
        # Bounded-reader response is independent of exhaustive CLI semantics.
        if [ "${MOCK_ITEM_LIST_MODE:-default}" = "fail" ]; then
          printf 'candidate lookup failed\n' >&2
          exit 42
        fi
        if [ "${MOCK_ITEM_LIST_MODE:-default}" = "empty_board" ]; then
          printf '{"data":{"node":{"items":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}\n'
        elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "foreign_only" ]; then
          printf '{"data":{"node":{"items":{"nodes":[{"id":"foreign","content":{"number":824,"repository":{"nameWithOwner":"other/repo"}}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}\n'
        else
          cat <<'JSON'
{"data":{"node":{"items":{"nodes":[{"id":"PVTI_foreign_824","content":{"number":824,"repository":{"nameWithOwner":"other-org/other-repo"}},"status":{"name":"Done"},"type":{"name":"Bug"}},{"id":"PVTI_item_824","content":{"number":824,"repository":{"nameWithOwner":"lhpaul/ai-dev-framework-template"}},"status":{"name":"Backlog"},"customType":{"name":"Feature"},"priority":{"name":"High"},"size":{"name":"S"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
        fi
        ;;
      *"projectV2(number:"*)
        cat <<'JSON'
{"data":{"user":{"projectV2":{"id":"PVT_project_1"}},"organization":null}}
JSON
        ;;
	      *"projectItems(first:"*)
	        if [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "missing" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "paginated" ]; then
	          case "$*" in
	            *"after=cursor_page_1"*)
	              cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Spec Ready"},"type":{"name":"Workflow"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	              ;;
	            *)
	              cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_other","project":{"id":"PVT_other","number":99},"status":{"name":"Backlog"},"type":{"name":"Bug"}}],"pageInfo":{"hasNextPage":true,"endCursor":"cursor_page_1"}}}}}}
JSON
	              ;;
	          esac
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "legacy_field_value" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"fieldValueByName":{"name":"Spec Ready"},"type":{"name":"Workflow"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "missing_fields" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "custom_type_only" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Spec Ready"},"customType":{"name":"Workflow"},"type":{"name":"Bug"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "configured_type_only" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Spec Ready"},"configuredType":{"name":"Workflow"},"customType":{"name":"Bug"},"type":{"name":"Bug"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "native_type_only" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Spec Ready"},"content":{"issueType":{"name":"Feature"}}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "native_with_custom_type" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Spec Ready"},"content":{"issueType":{"name":"Feature"}},"customType":{"name":"Refactor"},"compactCustomType":{"name":"Bug"},"type":{"name":"Workflow"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "configured_and_native_type" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Spec Ready"},"configuredType":{"name":"Workflow"},"content":{"issueType":{"name":"Feature"}},"customType":{"name":"Refactor"},"type":{"name":"Bug"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "null_native_with_custom_type" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Spec Ready"},"content":{"issueType":null},"customType":{"name":"Refactor"},"type":{"name":"Bug"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "in_development" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"In Development"},"type":{"name":"Bug"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "development_in_review" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Development in Review"},"type":{"name":"Bug"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        elif [ "${MOCK_PROJECT_ITEM_MODE:-existing}" = "released" ]; then
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Released"},"type":{"name":"Workflow"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        else
	          cat <<'JSON'
	{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"id":"PVTI_item_824","project":{"id":"PVT_project_1","number":1},"status":{"name":"Spec Ready"},"type":{"name":"Workflow"}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
	        fi
	        ;;
      *"fields(first:"*)
        if [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "graphql_fail" ]; then
          printf 'GraphQL failure\n' >&2
          exit 42
        elif [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "invalid_json" ]; then
          printf 'not json\n'
        elif [[ "$*" == *"projectId=PVT_project_2"* ]]; then
          cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_type_project_2","name":"Type","options":[{"id":"OPT_workflow_project_2","name":"Workflow"},{"id":"OPT_bug_project_2","name":"Bug"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
        elif [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "paginated" ]; then
          case "$*" in
            *"after=cursor_field_1"*)
              cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_status","name":"Status","options":[{"id":"OPT_spec_ready","name":"Spec Ready"},{"id":"OPT_in_development","name":"In Development"},{"id":"OPT_merged","name":"Merged"},{"id":"OPT_released","name":"Released"}]},{"id":"PVTSSF_type","name":"Type","options":[{"id":"OPT_workflow","name":"Workflow"},{"id":"OPT_bug","name":"Bug"},{"id":"OPT_refactor","name":"Refactor"},{"id":"OPT_feature","name":"Feature"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
              ;;
            *)
              cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_other","name":"Priority","options":[{"id":"OPT_high","name":"High"}]}],"pageInfo":{"hasNextPage":true,"endCursor":"cursor_field_1"}}}}}
JSON
              ;;
          esac
        elif [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "custom_type_after_type" ]; then
          case "$*" in
            *"after=cursor_field_1"*)
              cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_custom_type","name":"Custom Type","options":[{"id":"OPT_workflow_custom","name":"Workflow"},{"id":"OPT_bug_custom","name":"Bug"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
              ;;
            *)
              cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_type","name":"Type","options":[{"id":"OPT_workflow","name":"Workflow"},{"id":"OPT_bug","name":"Bug"}]}],"pageInfo":{"hasNextPage":true,"endCursor":"cursor_field_1"}}}}}
JSON
              ;;
          esac
        elif [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "full_status_vocabulary" ]; then
          # The canonical Status options, including Plan Ready (issue #1811).
          cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_status","name":"Status","options":[{"id":"OPT_backlog","name":"Backlog"},{"id":"OPT_spec_ready","name":"Spec Ready"},{"id":"OPT_plan_ready","name":"Plan Ready"},{"id":"OPT_in_development","name":"In Development"},{"id":"OPT_development_in_review","name":"Development in Review"},{"id":"OPT_merged","name":"Merged"},{"id":"OPT_released","name":"Released"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
        elif [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "configured_type" ]; then
          cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_custom_type","name":"Custom Type","options":[{"id":"OPT_workflow_custom","name":"Workflow"}]},{"id":"PVTSSF_configured_type","name":"Configured Type","options":[{"id":"OPT_workflow_configured","name":"Workflow"}]},{"id":"PVTSSF_type","name":"Type","options":[{"id":"OPT_workflow","name":"Workflow"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
        elif [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "priority_configured" ]; then
          # Matches the real board's Priority options verified on issue #1501:
          # Urgent, High, Medium, Low — there is no "Normal" option.
          cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_priority","name":"Priority","options":[{"id":"OPT_urgent","name":"Urgent"},{"id":"OPT_high","name":"High"},{"id":"OPT_medium","name":"Medium"},{"id":"OPT_low","name":"Low"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
        elif [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "priority_normal_only" ]; then
          # Simulates a downstream board still configured per the
          # framework's pre-#1501 docs: Urgent, High, Normal, Low — no
          # "Medium" option (issue #1501 code review).
          cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_priority","name":"Priority","options":[{"id":"OPT_urgent","name":"Urgent"},{"id":"OPT_high","name":"High"},{"id":"OPT_normal","name":"Normal"},{"id":"OPT_low","name":"Low"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
        elif [ "${MOCK_STATUS_FIELD_MODE:-existing}" = "priority_neither" ]; then
          # Simulates a board using an entirely different Priority
          # vocabulary (neither "Medium" nor "Normal" present).
          cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_priority","name":"Priority","options":[{"id":"OPT_p0","name":"P0"},{"id":"OPT_p1","name":"P1"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
        else
          cat <<'JSON'
{"data":{"node":{"fields":{"nodes":[{"id":"PVTSSF_status","name":"Status","options":[{"id":"OPT_spec_ready","name":"Spec Ready"},{"id":"OPT_in_development","name":"In Development"},{"id":"OPT_merged","name":"Merged"},{"id":"OPT_released","name":"Released"}]},{"id":"PVTSSF_type","name":"Type","options":[{"id":"OPT_workflow","name":"Workflow"},{"id":"OPT_bug","name":"Bug"},{"id":"OPT_refactor","name":"Refactor"},{"id":"OPT_feature","name":"Feature"}]}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
JSON
        fi
        ;;
      *"updateProjectV2ItemFieldValue"*)
        cat <<'JSON'
{"data":{"updateProjectV2ItemFieldValue":{"projectV2Item":{"id":"PVTI_item_824"}}}}
JSON
        ;;
      *)
        printf '{}\n'
        ;;
    esac
    ;;
  "issue list --repo lhpaul/ai-dev-framework-template --state open --limit "*" --json number,title,labels,createdAt,url")
    if [ "${MOCK_ISSUE_LIST_MODE:-default}" = "paged" ]; then
      # MOCK_ISSUE_TOTAL open issues numbered 1..N, honouring --limit ($8).
      jq -cn --argjson limit "$8" --argjson total "${MOCK_ISSUE_TOTAL:-1500}" '
        [ range(1; ([$limit, $total] | min) + 1)
          | {number: ., title: "Issue \(.)", labels: [], createdAt: "2026-06-04T00:00:00Z",
             url: "https://github.com/lhpaul/ai-dev-framework-template/issues/\(.)"} ]'
      exit 0
    fi
    cat <<'JSON'
[{"number":824,"title":"Workflow helper issue","labels":[],"createdAt":"2026-06-04T00:00:00Z","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/824"},{"number":825,"title":"Bug helper issue","labels":[],"createdAt":"2026-06-04T01:00:00Z","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/825"},{"number":826,"title":"Done workflow helper issue","labels":[],"createdAt":"2026-06-04T02:00:00Z","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/826"},{"number":827,"title":"Merged workflow helper issue","labels":[],"createdAt":"2026-06-04T03:00:00Z","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/827"},{"number":828,"title":"Released workflow helper issue","labels":[],"createdAt":"2026-06-04T04:00:00Z","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/828"},{"number":829,"title":"Cancelled workflow helper issue","labels":[],"createdAt":"2026-06-04T05:00:00Z","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/829"}]
JSON
    ;;
  "project item-list 1 --owner lhpaul --limit "*" --format json")
    # Real `gh project item-list --format json` derives each item's field
    # key from the field's display name, lowercasing only the first
    # character. "Type" is a reserved GitHub Projects field name, so no
    # conforming board can name its classification field "Type" — the
    # fixture below uses "custom Type" (from a field literally named
    # "Custom Type"), the key a real board actually emits (issue #1400).
    # Content objects follow the live-verified schema (#1804):
    # content.repository is "owner/repo", content.url the full issue URL.
    # The --limit value is the 7th argument.
    mock_limit="$7"
    if [ "${MOCK_ITEM_LIST_MODE:-default}" = "cross_repo_collision" ]; then
      # A foreign repository's Workflow item #824 on the same org board, a
      # foreign item identified only by URL, and an item with no repository
      # identity: none may join this repository's open issue #824 (#1804).
      cat <<'JSON'
{"items":[{"content":{"number":824,"repository":"lhpaul/some-other-repo","type":"Issue","url":"https://github.com/lhpaul/some-other-repo/issues/824"},"status":"Backlog","priority":"High","custom Type":"Workflow","title":"Foreign 824"},{"content":{"number":824,"type":"Issue","url":"https://github.com/lhpaul/some-other-repo/issues/824"},"status":"Backlog","priority":"High","custom Type":"Workflow","title":"Foreign 824 by URL"},{"content":{"number":824},"status":"Backlog","priority":"High","custom Type":"Workflow","title":"Unidentified 824"}],"totalCount":3}
JSON
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "short_of_total" ]; then
      # Fewer items than both the cap and gh's own totalCount (#1804).
      printf '{"items":[],"totalCount":1500}\n'
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "large_issue_join" ]; then
      # Workflow item for open issue #11500 of a 12,000-issue list (#1804).
      cat <<'JSON'
{"items":[{"content":{"number":11500,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/11500"},"status":"Backlog","priority":"High","custom Type":"Workflow","title":"Issue 11500"}],"totalCount":1}
JSON
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "paged" ]; then
      # MOCK_ITEM_TOTAL board items; Workflow item #824 is record 1200.
      jq -cn --argjson limit "$mock_limit" --argjson total "${MOCK_ITEM_TOTAL:-1500}" '
        { items: [ range(1; ([$limit, $total] | min) + 1) as $i
            | (if $i == 1200 then 824 else 100000 + $i end) as $n
            | {content: {number: $n, repository: "lhpaul/ai-dev-framework-template", type: "Issue",
                         url: "https://github.com/lhpaul/ai-dev-framework-template/issues/\($n)"},
               status: "Backlog", priority: "High", "custom Type": "Workflow", title: "Item \($n)"} ],
          totalCount: $total }'
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "configured_field" ]; then
      # Board configured with issue_tracker.custom_fields.type_field:
      # "Classification" — key is "classification".
      cat <<'JSON'
{"items":[{"content":{"number":824,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/824"},"status":"Backlog","priority":"High","classification":"Workflow","custom Type":"Bug","title":"Workflow helper issue"}]}
JSON
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "unreadable" ]; then
      # No key matching any candidate (preferred/"Custom Type"/"CustomType"/
      # "Type") is present anywhere in the payload — simulates a
      # misconfigured or unreadable Type field.
      cat <<'JSON'
{"items":[{"content":{"number":824,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/824"},"status":"Backlog","priority":"High","title":"Workflow helper issue"}]}
JSON
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "org_board_unlinked" ]; then
      # issue #1801: the card is on the board (added with item-add) although
      # repository.issue.projectItems is empty. A foreign repository's #824
      # comes first to prove the fallback joins by repository and number.
      cat <<'JSON'
{"items":[{"id":"PVTI_foreign_824","content":{"number":824,"repository":"other-org/other-repo","type":"Issue","url":"https://github.com/other-org/other-repo/issues/824"},"status":"Done","priority":"Low","custom Type":"Bug","title":"Foreign 824"},{"id":"PVTI_item_824","content":{"number":824,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/824"},"status":"Backlog","priority":"High","size":"S","custom Type":"Feature","title":"Workflow helper issue"}],"totalCount":2}
JSON
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "foreign_only" ]; then
      cat <<'JSON'
{"items":[{"id":"PVTI_foreign_824","content":{"number":824,"repository":"other-org/other-repo","type":"Issue","url":"https://github.com/other-org/other-repo/issues/824"},"status":"Done","priority":"Low","custom Type":"Bug","title":"Foreign 824"}],"totalCount":1}
JSON
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "fail" ]; then
      printf 'item-list failed\n' >&2
      exit 42
    elif [ "${MOCK_ITEM_LIST_MODE:-default}" = "empty_board" ]; then
      # Project board has zero items yet (e.g. open issues not triaged onto
      # the board). This must be a clean "no open Workflow items" result, not
      # an unreadable-Type-field warning — there is nothing to judge the
      # field keys against.
      cat <<'JSON'
{"items":[]}
JSON
    else
      cat <<'JSON'
{"items":[{"content":{"number":824,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/824"},"status":"Backlog","priority":"High","custom Type":"Workflow","title":"Workflow helper issue"},{"content":{"number":825,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/825"},"status":"Backlog","priority":"High","custom Type":"Bug","title":"Bug helper issue"},{"content":{"number":826,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/826"},"status":"Done","priority":"High","custom Type":"Workflow","title":"Done workflow helper issue"},{"content":{"number":827,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/827"},"status":"Merged","priority":"High","custom Type":"Workflow","title":"Merged workflow helper issue"},{"content":{"number":828,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/828"},"status":"Released","priority":"High","custom Type":"Workflow","title":"Released workflow helper issue"},{"content":{"number":829,"repository":"lhpaul/ai-dev-framework-template","type":"Issue","url":"https://github.com/lhpaul/ai-dev-framework-template/issues/829"},"status":"Cancelled","priority":"High","custom Type":"Workflow","title":"Cancelled workflow helper issue"}]}
JSON
    fi
    ;;
  "project item-add "*)
    printf 'PVTI_added\n'
    ;;
  *)
    printf 'unexpected gh invocation: gh %s\n' "$*" >&2
    exit 64
    ;;
esac
MOCK_GH
chmod +x "$MOCK_BIN/gh"

export PATH="$MOCK_BIN:$PATH"
export MOCK_GH_CALL_LOG="$CALL_LOG"
export GITHUB_PROJECT_OWNER="lhpaul"
export GITHUB_PROJECT_NUMBER="1"

# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$REPO_ROOT/scripts/development-workflow/workflow-lib.sh"

workflow_issue_tracker_provider_raw() {
  printf '%s\n' "${MOCK_TRACKER_PROVIDER:-github_projects}"
}

workflow_issue_tracker_project_number() {
  printf '%s\n' "${MOCK_TRACKER_PROJECT_NUMBER-1}"
}

workflow_issue_tracker_custom_field() {
  case "$1" in
    type_field) printf '%s\n' "${MOCK_TRACKER_TYPE_FIELD:-}" ;;
    *) printf '\n' ;;
  esac
}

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
    echo "FAIL: $name — expected '${expected}', got '${actual}'"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

forbidden_project_reads() {
  awk '/project (item-list|view|field-list)/ { print }' "$CALL_LOG"
}

count_log_matches() {
  local pattern="$1"
  awk -v pattern="$pattern" '$0 ~ pattern { count += 1 } END { print count + 0 }' "$CALL_LOG"
}

reset_log() {
  : > "$CALL_LOG"
  rm -f "$ITEM_LIST_CACHE_DIR"/*.json
}

echo ""
echo "=== GitHub Projects targeted lookup helpers ==="

reset_log
status="$(get_tracker_status_for_issue 824)"
run_test "targeted_status_read" "Spec Ready" "$status"
run_test "status_read_avoids_full_board_scan" "" "$(forbidden_project_reads)"

reset_log
tracker_type="$(get_tracker_type_for_issue 824)"
run_test "targeted_type_read" "Workflow" "$tracker_type"
run_test "type_read_avoids_full_board_scan" "" "$(forbidden_project_reads)"

reset_log
export MOCK_PROJECT_ITEM_MODE=custom_type_only
tracker_type="$(get_tracker_type_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
run_test "targeted_type_read_prefers_custom_type" "Workflow" "$tracker_type"
run_test "custom_type_read_passes_empty_configured_field" "1" "$(count_log_matches 'typeFieldName=')"

reset_log
export MOCK_PROJECT_ITEM_MODE=configured_type_only
export MOCK_TRACKER_TYPE_FIELD="Configured Type"
tracker_type="$(get_tracker_type_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_TRACKER_TYPE_FIELD
run_test "targeted_type_read_prefers_configured_field" "Workflow" "$tracker_type"
run_test "configured_type_read_passes_field_name" "1" "$(count_log_matches 'typeFieldName=Configured Type')"

reset_log
export MOCK_PROJECT_ITEM_MODE=native_type_only
tracker_type="$(get_tracker_type_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
run_test "targeted_type_read_uses_native_issue_type" "Feature" "$tracker_type"
run_test "native_type_read_requests_issue_type" "1" "$(count_log_matches 'issueType')"

reset_log
export MOCK_PROJECT_ITEM_MODE=native_type_only
native_type_stderr="$(workflow_github_project_item_for_issue 824 1 2>&1 >/dev/null || true)"
unset MOCK_PROJECT_ITEM_MODE
case "$native_type_stderr" in
  *"named exactly 'Type'"*) native_type_warning_result="warned" ;;
  *) native_type_warning_result="clean" ;;
esac
run_test "native_type_read_suppresses_missing_type_warning" "clean" "$native_type_warning_result"

reset_log
export MOCK_PROJECT_ITEM_MODE=native_with_custom_type
tracker_type="$(get_tracker_type_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
run_test "targeted_type_read_prefers_native_over_custom_fields" "Feature" "$tracker_type"

reset_log
export MOCK_PROJECT_ITEM_MODE=configured_and_native_type
export MOCK_TRACKER_TYPE_FIELD="Configured Type"
tracker_type="$(get_tracker_type_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_TRACKER_TYPE_FIELD
run_test "targeted_type_read_prefers_configured_over_native" "Workflow" "$tracker_type"

reset_log
export MOCK_PROJECT_ITEM_MODE=null_native_with_custom_type
tracker_type="$(get_tracker_type_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
run_test "targeted_type_read_falls_back_when_native_is_null" "Refactor" "$tracker_type"

reset_log
export MOCK_PROJECT_ITEM_MODE=paginated
status="$(get_tracker_status_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
run_test "targeted_status_read_paginates" "Spec Ready" "$status"
run_test "paginated_status_uses_two_item_queries" "2" "$(count_log_matches 'projectItems')"
run_test "paginated_status_avoids_full_board_scan" "" "$(forbidden_project_reads)"

reset_log
export MOCK_PROJECT_ITEM_MODE=legacy_field_value
status="$(get_tracker_status_for_issue 824)"
tracker_type="$(get_tracker_type_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
run_test "legacy_field_value_status_fallback" "Spec Ready" "$status"
run_test "legacy_field_value_type_alias_read" "Workflow" "$tracker_type"
run_test "legacy_field_value_avoids_full_board_scan" "" "$(forbidden_project_reads)"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing_fields
missing_fields_stderr="$(workflow_github_project_item_for_issue 824 1 2>&1 >/dev/null || true)"
unset MOCK_PROJECT_ITEM_MODE
case "$missing_fields_stderr" in
  # issue #1778: when no issue_tracker.custom_fields.type_field override is
  # configured, the Type warning lists the fallback chain ('Custom Type',
  # 'CustomType', 'Type') instead of hardcoding the literal 'Type'.
  *"named exactly 'Status'"*"named exactly 'Custom Type', 'CustomType', or 'Type'"*) missing_fields_result="warned" ;;
  *) missing_fields_result="$missing_fields_stderr" ;;
esac
run_test "project_item_missing_named_fields_warns" "warned" "$missing_fields_result"

reset_log
invalid_item="$(workflow_github_project_item_for_issue "not-a-number" "1" 2>/dev/null)"
run_test "invalid_issue_number_returns_empty" "" "$invalid_item"
run_test "invalid_issue_number_avoids_graphql" "0" "$(count_log_matches 'api graphql')"

reset_log
membership_output="$(ensure_on_project_board 824 "In Development")"
case "$membership_output" in
  *"already on project board"*) membership_result="already-present" ;;
  *) membership_result="$membership_output" ;;
esac
run_test "membership_existing_detected" "already-present" "$membership_result"
run_test "membership_check_avoids_full_board_scan" "" "$(forbidden_project_reads)"
run_test "membership_existing_does_not_add" "0" "$(count_log_matches 'project item-add')"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=empty_board
membership_output="$(ensure_on_project_board 824 "In Development")"
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
case "$membership_output" in
  *"added to project board"*) membership_result="added" ;;
  *) membership_result="$membership_output" ;;
esac
run_test "membership_missing_adds_issue" "added" "$membership_result"
# One bounded candidate read confirms absence; item-add invalidates the cache, so the
# initial-status update re-reads the target once more (issue #1801).
run_test "membership_missing_scans_board_before_and_after_add" "2" "$(count_log_matches 'items[(]first:100,query:')"
run_test "membership_missing_adds_once" "1" "$(count_log_matches 'project item-add')"

echo ""
echo "=== issue.projectItems empty: item-list fallback (#1801) ==="

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
fallback_status="$(get_tracker_status_for_issue 824)"
fallback_type="$(get_tracker_type_for_issue 824)"
fallback_item="$(workflow_github_project_item_for_issue 824 1 2>/dev/null)"
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
run_test "fallback_status_read" "Backlog" "$fallback_status"
run_test "fallback_type_read" "Feature" "$fallback_type"
run_test "fallback_item_id_is_this_repo_card" "PVTI_item_824" "$(printf '%s' "$fallback_item" | jq -r '.item_id')"
run_test "fallback_item_carries_project_id" "PVT_project_1" "$(printf '%s' "$fallback_item" | jq -r '.project_id')"
run_test "fallback_item_carries_priority_and_size" "High/S" "$(printf '%s' "$fallback_item" | jq -r '.priority + "/" + .size')"
run_test "fallback_target_read_once_per_process" "1" "$(count_log_matches 'items[(]first:100,query:')"
run_test "fallback_tries_graphql_first_each_read" "3" "$(count_log_matches 'projectItems')"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
membership_output="$(ensure_on_project_board 824 "In Development")"
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
case "$membership_output" in
  *"already on project board"*) membership_result="already-present" ;;
  *) membership_result="$membership_output" ;;
esac
run_test "fallback_membership_detects_card" "already-present" "$membership_result"
run_test "fallback_membership_does_not_readd" "0" "$(count_log_matches 'project item-add')"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
fallback_update_output="$(update_tracker_status_best_effort 824 "In Development")"
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
case "$fallback_update_output" in
  *"TRACKER_STATUS_APPLIED issue=824"*) fallback_update_result="applied" ;;
  *) fallback_update_result="$fallback_update_output" ;;
esac
run_test "fallback_status_update_applies" "applied" "$fallback_update_result"
run_test "fallback_status_update_mutates_fallback_item" "1" "$(count_log_matches 'itemId=PVTI_item_824')"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=foreign_only
foreign_status="$(get_tracker_status_for_issue 824)"
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
run_test "fallback_ignores_same_number_in_other_repo" "" "$foreign_status"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=fail
failed_fallback_stderr="$(get_tracker_status_for_issue 824 2>&1 >/dev/null || true)"
failed_fallback_status="$(get_tracker_status_for_issue 824 2>/dev/null)"
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
case "$failed_fallback_stderr" in
  *"item-list fallback failed"*) failed_fallback_result="warned" ;;
  *) failed_fallback_result="$failed_fallback_stderr" ;;
esac
run_test "fallback_failure_warns" "warned" "$failed_fallback_result"
run_test "fallback_failure_returns_empty" "" "$failed_fallback_status"
run_test "fallback_failure_is_not_cached" "0" "$(find "$ITEM_LIST_CACHE_DIR" -name '*.json' | wc -l | tr -d ' ')"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
export WORKFLOW_GH_ITEM_LIST_FALLBACK=0
disabled_status="$(get_tracker_status_for_issue 824)"
unset WORKFLOW_GH_ITEM_LIST_FALLBACK
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
run_test "fallback_opt_out_returns_empty" "" "$disabled_status"
run_test "fallback_opt_out_avoids_full_board_scan" "" "$(forbidden_project_reads)"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
export WORKFLOW_GH_ITEM_LIST_CACHE_TTL_MINUTES=0
get_tracker_status_for_issue 824 >/dev/null
get_tracker_status_for_issue 824 >/dev/null
unset WORKFLOW_GH_ITEM_LIST_CACHE_TTL_MINUTES
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
run_test "fallback_zero_ttl_disables_cache_reuse" "2" "$(count_log_matches 'items[(]first:100,query:')"

reset_log
stale_cache_file="$ITEM_LIST_CACHE_DIR/1-stale-1.json"
printf '{"items":[]}' > "$stale_cache_file"
touch -t 200001010000 "$stale_cache_file"
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
get_tracker_status_for_issue 824 >/dev/null
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
run_test "fallback_write_sweeps_hour_old_cache_files" "absent" "$([ -e "$stale_cache_file" ] && echo present || echo absent)"

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
get_tracker_status_for_issue 824 >/dev/null
workflow_github_project_item_list_cache_invalidate
get_tracker_status_for_issue 824 >/dev/null
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
run_test "fallback_cache_invalidate_forces_rescan" "2" "$(count_log_matches 'items[(]first:100,query:')"

# A successful field write must drop the cached target, or the next fallback
# read reports the value this process just overwrote. Each case: one read
# (scan 1), one write whose item lookup reuses the cache, one read (scan 2).
for fallback_write in status type priority; do
  reset_log
  export MOCK_PROJECT_ITEM_MODE=missing
  export MOCK_ITEM_LIST_MODE=org_board_unlinked
  get_tracker_status_for_issue 824 >/dev/null
  case "$fallback_write" in
    status) update_tracker_status_best_effort 824 "In Development" >/dev/null ;;
    type) update_tracker_type_best_effort 824 "Bug" >/dev/null ;;
    priority)
      export MOCK_STATUS_FIELD_MODE=priority_configured
      update_tracker_named_field_best_effort 824 "Priority" "High" >/dev/null 2>&1 || true
      unset MOCK_STATUS_FIELD_MODE
      ;;
  esac
  writes_after="$(count_log_matches 'updateProjectV2ItemFieldValue')"
  get_tracker_status_for_issue 824 >/dev/null
  unset MOCK_PROJECT_ITEM_MODE
  unset MOCK_ITEM_LIST_MODE
  run_test "fallback_${fallback_write}_write_lands" "1" "$writes_after"
  run_test "fallback_${fallback_write}_write_invalidates_board_cache" "2" "$(count_log_matches 'items[(]first:100,query:')"
done

reset_log
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
get_tracker_status_for_issue 824 >/dev/null
export MOCK_STATUS_FIELD_MODE=graphql_fail
update_tracker_status_best_effort 824 "In Development" >/dev/null 2>&1 || true
unset MOCK_STATUS_FIELD_MODE
get_tracker_status_for_issue 824 >/dev/null
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
run_test "fallback_failed_write_keeps_board_cache" "1" "$(count_log_matches 'items[(]first:100,query:')"

reset_log
orphan_tmp_file="$ITEM_LIST_CACHE_DIR/.item-list.orphan1"
printf 'partial' > "$orphan_tmp_file"
touch -t 200001010000 "$orphan_tmp_file"
export MOCK_PROJECT_ITEM_MODE=missing
export MOCK_ITEM_LIST_MODE=org_board_unlinked
get_tracker_status_for_issue 824 >/dev/null
unset MOCK_PROJECT_ITEM_MODE
unset MOCK_ITEM_LIST_MODE
run_test "fallback_write_sweeps_hour_old_orphan_temp_files" "absent" "$([ -e "$orphan_tmp_file" ] && echo present || echo absent)"

reset_log
update_output="$(update_tracker_status_best_effort 824 "In Development" "Spec Ready")"
case "$update_output" in
  *"Updating tracker status for issue #824 to 'In Development'"*) update_result="updated" ;;
  *) update_result="$update_output" ;;
esac
run_test "status_update_runs" "updated" "$update_result"
run_test "status_update_avoids_full_board_scan" "" "$(forbidden_project_reads)"
run_test "status_update_mutates_project_item" "1" "$(count_log_matches 'api graphql' | awk '{print ($1 >= 3) ? 1 : 0}')"

reset_log
export MOCK_STATUS_FIELD_MODE=paginated
update_output="$(update_tracker_status_best_effort 824 "In Development" "Spec Ready")"
unset MOCK_STATUS_FIELD_MODE
case "$update_output" in
  *"Updating tracker status for issue #824 to 'In Development'"*) update_result="updated" ;;
  *) update_result="$update_output" ;;
esac
run_test "status_update_field_lookup_paginates" "updated" "$update_result"
run_test "status_update_field_lookup_uses_two_field_queries" "2" "$(count_log_matches 'fields')"
run_test "status_update_field_lookup_avoids_full_board_scan" "" "$(forbidden_project_reads)"

reset_log
export MOCK_PROJECT_ITEM_MODE=released
update_output="$(update_tracker_status_best_effort 824 "Merged")"
case "$update_output" in
  *"already at status 'Released' (more advanced than 'Merged'); skipping rollback"*) update_result="rollback-skipped" ;;
  *) update_result="$update_output" ;;
esac
run_test "status_update_blocks_backward_move_by_default" "rollback-skipped" "$update_result"
run_test "status_update_default_backward_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
update_output="$(update_tracker_status_best_effort 824 "Merged" "" "allow-backward")"
unset MOCK_PROJECT_ITEM_MODE
case "$update_output" in
  *"Updating tracker status for issue #824 to 'Merged'"*) update_result="updated" ;;
  *) update_result="$update_output" ;;
esac
run_test "status_update_allows_explicit_backward_move" "updated" "$update_result"
run_test "status_update_explicit_backward_mutates_project_item" "1" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

# Stale "In Development" correction (issue #1811). The protocol call used to be
# update_tracker_status_best_effort <n> "Plan Ready" with no allow-backward,
# which the rollback guard always skipped. Pin that the plain call is still a
# no-op (the guard is unchanged) and that the dedicated helper is the bounded
# path that really applies In Development -> Plan Ready.
export MOCK_STATUS_FIELD_MODE=full_status_vocabulary

reset_log
export MOCK_PROJECT_ITEM_MODE=in_development
update_output="$(update_tracker_status_best_effort 824 "Plan Ready")"
case "$update_output" in
  *"already at status 'In Development' (more advanced than 'Plan Ready'); skipping rollback"*) update_result="rollback-skipped" ;;
  *) update_result="$update_output" ;;
esac
run_test "stale_correction_plain_call_is_still_blocked" "rollback-skipped" "$update_result"
run_test "stale_correction_plain_call_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
update_output="$(workflow_correct_stale_in_development_status 824)"
case "$update_output" in
  *"Updating tracker status for issue #824 to 'Plan Ready'"*"TRACKER_STATUS_APPLIED issue=824 status='Plan Ready'"*) update_result="applied" ;;
  *) update_result="$update_output" ;;
esac
run_test "stale_correction_helper_applies_plan_ready" "applied" "$update_result"
run_test "stale_correction_helper_mutates_once" "1" "$(count_log_matches 'updateProjectV2ItemFieldValue')"
run_test "stale_correction_helper_writes_plan_ready_option" "1" "$(count_log_matches 'optionId=OPT_plan_ready')"

reset_log
export MOCK_PROJECT_ITEM_MODE=development_in_review
update_output="$(workflow_correct_stale_in_development_status 824)"
case "$update_output" in
  *"current status 'Development in Review' does not match required source status 'In Development'; skipping update"*) update_result="source-mismatch-skipped" ;;
  *) update_result="$update_output" ;;
esac
run_test "stale_correction_helper_refuses_other_source_status" "source-mismatch-skipped" "$update_result"
run_test "stale_correction_helper_other_source_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
export MOCK_PROJECT_ITEM_MODE=released
update_output="$(workflow_correct_stale_in_development_status 824)"
case "$update_output" in
  *"current status 'Released' does not match required source status 'In Development'; skipping update"*) update_result="source-mismatch-skipped" ;;
  *) update_result="$update_output" ;;
esac
run_test "stale_correction_helper_never_rolls_back_released" "source-mismatch-skipped" "$update_result"
run_test "stale_correction_helper_released_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
update_output="$(workflow_correct_stale_in_development_status "")"
case "$update_output" in
  *"no issue number given; skipping stale 'In Development' correction"*) update_result="skipped" ;;
  *) update_result="$update_output" ;;
esac
run_test "stale_correction_helper_requires_issue_number" "skipped" "$update_result"
run_test "stale_correction_helper_missing_issue_no_gh_calls" "0" "$(count_log_matches 'api graphql')"

unset MOCK_PROJECT_ITEM_MODE
unset MOCK_STATUS_FIELD_MODE

# The protocol text must route the correction through the helper: a bare
# `update_tracker_status_best_effort "$ISSUE_NUMBER" "Plan Ready"` code line is
# the #1811 no-op and must not come back.
for stale_protocol in \
  "$REPO_ROOT/docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md" \
  "$REPO_ROOT/docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"; do
  stale_protocol_name="$(basename "$stale_protocol" .md)"
  run_test "stale_correction_protocol_uses_helper_${stale_protocol_name}" "yes" \
    "$(grep -Fq 'workflow_correct_stale_in_development_status "$ISSUE_NUMBER"' "$stale_protocol" && echo yes || echo no)"
  run_test "stale_correction_protocol_no_bare_backward_call_${stale_protocol_name}" "0" \
    "$(grep -cE '^[[:space:]]*update_tracker_status_best_effort "\$ISSUE_NUMBER" "Plan Ready"[[:space:]]*$' "$stale_protocol" || true)"
done

reset_log
type_update_output="$(update_tracker_type_best_effort 824 "Workflow")"
case "$type_update_output" in
  *"Updating tracker Type for issue #824 to 'Workflow'"*) type_update_result="updated" ;;
  *) type_update_result="$type_update_output" ;;
esac
run_test "type_update_runs" "updated" "$type_update_result"
run_test "type_update_avoids_full_board_scan" "" "$(forbidden_project_reads)"
run_test "type_update_mutates_project_item" "1" "$(count_log_matches 'api graphql' | awk '{print ($1 >= 3) ? 1 : 0}')"

reset_log
__workflow_project_type_field_cache_project_id=""
__workflow_project_type_field_cache_preferred=""
__workflow_project_type_field_cache_json=""
export MOCK_STATUS_FIELD_MODE=paginated
type_field_json="$(workflow_github_project_type_field_json "PVT_project_1")"
unset MOCK_STATUS_FIELD_MODE
type_field_id="$(printf '%s' "$type_field_json" | jq -r '.field_id // empty')"
run_test "type_field_lookup_paginates" "PVTSSF_type" "$type_field_id"
run_test "type_field_lookup_uses_two_field_queries" "2" "$(count_log_matches 'fields')"

reset_log
__workflow_project_type_field_cache_project_id=""
__workflow_project_type_field_cache_preferred=""
__workflow_project_type_field_cache_json=""
export MOCK_STATUS_FIELD_MODE=custom_type_after_type
type_field_json="$(workflow_github_project_type_field_json "PVT_project_1")"
unset MOCK_STATUS_FIELD_MODE
type_field_id="$(printf '%s' "$type_field_json" | jq -r '.field_id // empty')"
type_field_name="$(printf '%s' "$type_field_json" | jq -r '.field_name // empty')"
run_test "type_field_prefers_custom_type_after_type" "PVTSSF_custom_type" "$type_field_id"
run_test "type_field_reports_custom_type_name" "Custom Type" "$type_field_name"
run_test "type_field_custom_type_after_type_uses_two_field_queries" "2" "$(count_log_matches 'fields')"

reset_log
__workflow_project_type_field_cache_project_id=""
__workflow_project_type_field_cache_preferred=""
__workflow_project_type_field_cache_json=""
workflow_issue_tracker_custom_field() {
  case "$1" in
    type_field) printf 'Configured Type\n' ;;
    *) printf '\n' ;;
  esac
}
export MOCK_STATUS_FIELD_MODE=configured_type
type_field_json="$(workflow_github_project_type_field_json "PVT_project_1")"
unset MOCK_STATUS_FIELD_MODE
type_field_id="$(printf '%s' "$type_field_json" | jq -r '.field_id // empty')"
run_test "type_field_prefers_configured_name" "PVTSSF_configured_type" "$type_field_id"

# Restore the real custom-field helper after the override above.
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$REPO_ROOT/scripts/development-workflow/workflow-lib.sh"
workflow_issue_tracker_provider_raw() {
  printf '%s\n' "${MOCK_TRACKER_PROVIDER:-github_projects}"
}
workflow_issue_tracker_project_number() {
  printf '%s\n' "${MOCK_TRACKER_PROJECT_NUMBER-1}"
}

reset_log
type_field_output=""
type_field_exit=0
type_field_output="$(workflow_github_project_type_field_json "" 2>/dev/null)" || type_field_exit=$?
run_test "type_field_empty_project_id_returns_nonzero" "1" "$type_field_exit"
run_test "type_field_empty_project_id_empty_output" "" "$type_field_output"
run_test "type_field_empty_project_id_avoids_graphql" "0" "$(count_log_matches 'api graphql')"

reset_log
__workflow_project_type_field_cache_project_id=""
__workflow_project_type_field_cache_preferred=""
__workflow_project_type_field_cache_json=""
type_field_json="$(workflow_github_project_type_field_json "PVT_project_1")"
type_field_id_one="$(printf '%s' "$type_field_json" | jq -r '.field_id // empty')"
type_field_json="$(workflow_github_project_type_field_json "PVT_project_2")"
type_field_id_two="$(printf '%s' "$type_field_json" | jq -r '.field_id // empty')"
run_test "type_field_cache_project_one_id" "PVTSSF_type" "$type_field_id_one"
run_test "type_field_cache_project_two_id" "PVTSSF_type_project_2" "$type_field_id_two"
run_test "type_field_cache_scoped_by_project" "2" "$(count_log_matches 'fields')"

reset_log
__workflow_project_type_field_cache_project_id=""
__workflow_project_type_field_cache_preferred=""
__workflow_project_type_field_cache_json=""
export MOCK_STATUS_FIELD_MODE=graphql_fail
type_field_output=""
type_field_exit=0
type_field_output="$(workflow_github_project_type_field_json "PVT_project_1" 2>/dev/null)" || type_field_exit=$?
unset MOCK_STATUS_FIELD_MODE
run_test "type_field_graphql_failure_returns_nonzero" "1" "$type_field_exit"
run_test "type_field_graphql_failure_empty_output" "" "$type_field_output"
run_test "type_field_graphql_failure_no_cache" "" "$__workflow_project_type_field_cache_json"

reset_log
__workflow_project_type_field_cache_project_id=""
__workflow_project_type_field_cache_preferred=""
__workflow_project_type_field_cache_json=""
export MOCK_STATUS_FIELD_MODE=graphql_fail
type_field_stderr=""
type_field_stderr="$(workflow_github_project_type_field_json "PVT_project_1" 2>&1 >/dev/null)" || true
unset MOCK_STATUS_FIELD_MODE
case "$type_field_stderr" in
  *"GraphQL project Type field lookup failed"*"  gh: GraphQL failure"*) type_field_stderr_result="captured" ;;
  *) type_field_stderr_result="$type_field_stderr" ;;
esac
run_test "type_field_graphql_failure_reports_captured_gh_stderr" "captured" "$type_field_stderr_result"

reset_log
__workflow_project_status_field_cache_project_id=""
__workflow_project_status_field_cache_json=""
export MOCK_STATUS_FIELD_MODE=graphql_fail
status_field_stderr=""
status_field_stderr="$(workflow_github_project_status_field_json "PVT_project_1" 2>&1 >/dev/null)" || true
unset MOCK_STATUS_FIELD_MODE
case "$status_field_stderr" in
  *"GraphQL project Status field lookup failed"*"  gh: GraphQL failure"*) status_field_stderr_result="captured" ;;
  *) status_field_stderr_result="$status_field_stderr" ;;
esac
run_test "status_field_graphql_failure_reports_captured_gh_stderr" "captured" "$status_field_stderr_result"

reset_log
__workflow_project_type_field_cache_project_id=""
__workflow_project_type_field_cache_preferred=""
__workflow_project_type_field_cache_json=""
export MOCK_STATUS_FIELD_MODE=invalid_json
type_update_output="$(update_tracker_type_best_effort 824 "Workflow" 2>&1)"
unset MOCK_STATUS_FIELD_MODE
case "$type_update_output" in
  *"could not read project Type field metadata"*) type_update_result="metadata-failed" ;;
  *) type_update_result="$type_update_output" ;;
esac
run_test "type_update_metadata_parse_failure_warns" "metadata-failed" "$type_update_result"
run_test "type_update_metadata_parse_failure_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
workflow_issues="$(list_open_workflow_type_issues)"
workflow_issue_numbers="$(printf '%s' "$workflow_issues" | jq -r '.[].number' | tr '\n' ' ' | sed 's/ $//')"
run_test "workflow_type_discovery_filters_open_type" "824" "$workflow_issue_numbers"
run_test "workflow_type_discovery_filters_terminal_statuses" "824" "$workflow_issue_numbers"
run_test "workflow_type_discovery_uses_single_board_scan" "1" "$(count_log_matches 'project item-list')"

# Regression (issue #1400): the payload above uses "custom Type" — the key
# real `gh project item-list --format json` derives from a field literally
# named "Custom Type" (lowercasing only the first character). A hardcoded
# `.type` lookup cannot match this key and silently returns []. Confirm the
# discovered item's reported type reflects the resolved field value.
workflow_issue_types="$(printf '%s' "$workflow_issues" | jq -r '.[].type' | tr '\n' ' ' | sed 's/ $//')"
run_test "workflow_type_discovery_resolves_custom_type_key" "Workflow" "$workflow_issue_types"

# Regression (issue #1400): issue_tracker.custom_fields.type_field names a
# board's classification field something other than "Custom Type"/"Type".
# The configured field must be honored (and preferred over a stray
# "custom Type" key present on the same item, e.g. an unrelated field with
# that literal name).
reset_log
# NOTE: an earlier section (workflow_github_project_type_field_json tests)
# permanently redefines workflow_issue_tracker_custom_field to always
# return "Configured Type", ignoring $MOCK_TRACKER_TYPE_FIELD from here on.
# Restore the $MOCK_TRACKER_TYPE_FIELD-driven stub for this test, then put
# the hardcoded "Configured Type" stub back so later tests are unaffected.
workflow_issue_tracker_custom_field() {
  case "$1" in
    type_field) printf '%s\n' "${MOCK_TRACKER_TYPE_FIELD:-}" ;;
    *) printf '\n' ;;
  esac
}
export MOCK_ITEM_LIST_MODE=configured_field
export MOCK_TRACKER_TYPE_FIELD="Classification"
workflow_issues="$(list_open_workflow_type_issues)"
unset MOCK_ITEM_LIST_MODE
unset MOCK_TRACKER_TYPE_FIELD
workflow_issue_tracker_custom_field() {
  case "$1" in
    type_field) printf 'Configured Type\n' ;;
    *) printf '\n' ;;
  esac
}
workflow_issue_numbers="$(printf '%s' "$workflow_issues" | jq -r '.[].number' | tr '\n' ' ' | sed 's/ $//')"
run_test "workflow_type_discovery_honors_configured_type_field" "824" "$workflow_issue_numbers"

# Regression (issue #1400): when none of the configured/default candidate
# keys (preferred, "Custom Type", "CustomType", "Type") are present
# anywhere in the item-list payload, the empty result must be distinguished
# from a clean "no open Workflow items" scan via a distinct stderr warning
# — otherwise a false-green [] is indistinguishable from an unreadable
# field (the exact silent failure mode this issue reports).
reset_log
export MOCK_ITEM_LIST_MODE=unreadable
workflow_issues_stderr=""
workflow_issues_stderr="$(list_open_workflow_type_issues 2>&1 >/dev/null)"
workflow_issues_unreadable="$(list_open_workflow_type_issues 2>/dev/null)"
unset MOCK_ITEM_LIST_MODE
run_test "workflow_type_discovery_unreadable_field_returns_empty" "[]" "$(printf '%s' "$workflow_issues_unreadable" | jq -c '.')"
case "$workflow_issues_stderr" in
  *"Cannot distinguish 'no open Workflow items' from 'Type field unreadable'"*) unreadable_warning_result="warned" ;;
  *) unreadable_warning_result="$workflow_issues_stderr" ;;
esac
run_test "workflow_type_discovery_unreadable_field_warns_distinctly" "warned" "$unreadable_warning_result"

# Regression (issue #1400 follow-up): an empty project board (zero items —
# e.g. open issues not yet triaged onto the board) must not be confused with
# an unreadable Type field. There is nothing to judge the candidate keys
# against, so no warning should fire and the result must stay a clean [].
reset_log
export MOCK_ITEM_LIST_MODE=empty_board
workflow_issues_empty_board_stderr=""
workflow_issues_empty_board_stderr="$(list_open_workflow_type_issues 2>&1 >/dev/null)"
workflow_issues_empty_board="$(list_open_workflow_type_issues 2>/dev/null)"
unset MOCK_ITEM_LIST_MODE
run_test "workflow_type_discovery_empty_board_returns_empty" "[]" "$(printf '%s' "$workflow_issues_empty_board" | jq -c '.')"
case "$workflow_issues_empty_board_stderr" in
  *"Cannot distinguish"*) empty_board_warning_result="$workflow_issues_empty_board_stderr" ;;
  *) empty_board_warning_result="no-warning" ;;
esac
run_test "workflow_type_discovery_empty_board_no_false_warning" "no-warning" "$empty_board_warning_result"

# Regression (issue #1804): the project item -> open issue join is by
# (repository, number). A foreign repository's Workflow item #824 on the same
# org-owned board — identified by content.repository or only by
# content.url — and an item carrying no repository identity at all must not
# attach to this repository's open issue #824.
reset_log
export MOCK_ITEM_LIST_MODE=cross_repo_collision
workflow_issues_cross_repo="$(list_open_workflow_type_issues 2>/dev/null)"
unset MOCK_ITEM_LIST_MODE
run_test "workflow_type_discovery_excludes_cross_repo_collision" "[]" "$(printf '%s' "$workflow_issues_cross_repo" | jq -c '.')"

# Regression (issue #1804): both reads are exhaustive, not capped at 1000.
reset_log
export MOCK_ITEM_LIST_MODE=paged MOCK_ITEM_TOTAL=1500
workflow_issues_paged_items="$(list_open_workflow_type_issues 2>/dev/null)"
unset MOCK_ITEM_LIST_MODE MOCK_ITEM_TOTAL
run_test "workflow_type_discovery_paginates_item_list" "824" "$(printf '%s' "$workflow_issues_paged_items" | jq -r '.[].number' | tr '\n' ' ' | sed 's/ $//')"
run_test "workflow_type_discovery_item_list_rereads_with_larger_cap" "1" "$(count_log_matches 'project item-list 1 --owner lhpaul --limit 2000 ')"

reset_log
export MOCK_ISSUE_LIST_MODE=paged MOCK_ISSUE_TOTAL=1500
workflow_issues_paged_issues="$(list_open_workflow_type_issues 2>/dev/null)"
unset MOCK_ISSUE_LIST_MODE MOCK_ISSUE_TOTAL
run_test "workflow_type_discovery_paginates_issue_list" "824" "$(printf '%s' "$workflow_issues_paged_issues" | jq -r '.[].number' | tr '\n' ' ' | sed 's/ $//')"
run_test "workflow_type_discovery_issue_list_rereads_with_larger_cap" "1" "$(count_log_matches 'issue list .* --limit 2000 ')"

# A large, successfully fetched issue list must survive the final join; as
# one jq --argjson argument it exceeds the OS argument-size limit
# (local-ai-reviewer finding, #1804).
reset_log
export MOCK_ISSUE_LIST_MODE=paged MOCK_ISSUE_TOTAL=12000 MOCK_ITEM_LIST_MODE=large_issue_join
workflow_issues_large="$(list_open_workflow_type_issues 2>/dev/null)"
unset MOCK_ISSUE_LIST_MODE MOCK_ISSUE_TOTAL MOCK_ITEM_LIST_MODE
run_test "workflow_type_discovery_large_issue_list_join" "11500" "$(printf '%s' "$workflow_issues_large" | jq -r '.[].number' | tr '\n' ' ' | sed 's/ $//')"

# A response shorter than gh's own reported totalCount is incomplete: the
# primitive refuses it rather than treating the board as empty
# (local-ai-reviewer finding, #1804).
reset_log
export MOCK_ITEM_LIST_MODE=short_of_total
workflow_issues_short_stderr="$(list_open_workflow_type_issues 2>&1 >/dev/null)"
unset MOCK_ITEM_LIST_MODE
case "$workflow_issues_short_stderr" in
  *"refusing a truncated list"*) short_warning_result="warned" ;;
  *) short_warning_result="$workflow_issues_short_stderr" ;;
esac
run_test "workflow_type_discovery_short_of_total_count_warns" "warned" "$short_warning_result"

# Past the hard bound the primitive refuses a partial list and warns.
reset_log
export MOCK_ITEM_LIST_MODE=paged MOCK_ITEM_TOTAL=100000
workflow_issues_truncated_stderr="$(list_open_workflow_type_issues 2>&1 >/dev/null)"
workflow_issues_truncated="$(list_open_workflow_type_issues 2>/dev/null)"
unset MOCK_ITEM_LIST_MODE MOCK_ITEM_TOTAL
run_test "workflow_type_discovery_truncated_returns_empty" "[]" "$(printf '%s' "$workflow_issues_truncated" | jq -c '.')"
case "$workflow_issues_truncated_stderr" in
  *"refusing a truncated list"*) truncated_warning_result="warned" ;;
  *) truncated_warning_result="$workflow_issues_truncated_stderr" ;;
esac
run_test "workflow_type_discovery_truncated_warns" "warned" "$truncated_warning_result"

reset_log
export MOCK_TRACKER_PROVIDER=linear
tracker_type="$(get_tracker_type_for_issue 824)"
type_update_output="$(update_tracker_type_best_effort 824 "Workflow" 2>&1)"
workflow_issues="$(list_open_workflow_type_issues)"
unset MOCK_TRACKER_PROVIDER
run_test "type_helpers_wrong_provider_empty_read" "" "$tracker_type"
case "$type_update_output" in
  *"does not support GitHub Projects Type updates"*) provider_guard_result="warned" ;;
  *) provider_guard_result="$type_update_output" ;;
esac
run_test "type_helpers_wrong_provider_warns" "warned" "$provider_guard_result"
run_test "type_helpers_wrong_provider_empty_list" "[]" "$(printf '%s' "$workflow_issues" | jq -c '.')"
run_test "type_helpers_wrong_provider_avoids_api" "0" "$(count_log_matches 'api graphql|issue list|project item-list')"

reset_log
milestone_number="$(workflow_github_milestone_number "v1.2.3")"
run_test "release_stamp_finds_existing_milestone" "7" "$milestone_number"
stamp_output="$(record_release_for_issue_best_effort 824 "v1.2.3" 2>&1)"
case "$stamp_output" in
  *"RELEASE_STAMPED issue=824 version=v1.2.3 provider=github_projects"*) stamp_result="stamped" ;;
  *) stamp_result="$stamp_output" ;;
esac
run_test "release_stamp_assigns_existing_milestone" "stamped" "$stamp_result"
run_test "release_stamp_existing_does_not_create_milestone" "0" "$(count_log_matches 'api -X POST repos/.*/milestones')"
run_test "release_stamp_assigns_issue_milestone" "1" "$(count_log_matches 'api -X PATCH repos/.*/issues/824 -F milestone=[0-9]')"

reset_log
export MOCK_MILESTONE_MODE=missing
stamp_output="$(record_release_for_issue_best_effort 824 "v1.2.3" 2>&1)"
unset MOCK_MILESTONE_MODE
case "$stamp_output" in
  *"RELEASE_STAMPED issue=824 version=v1.2.3 provider=github_projects"*) stamp_result="stamped" ;;
  *) stamp_result="$stamp_output" ;;
esac
run_test "release_stamp_creates_missing_milestone" "stamped" "$stamp_result"
run_test "release_stamp_missing_creates_once" "1" "$(count_log_matches 'api -X POST repos/.*/milestones')"

reset_log
export MOCK_ISSUE_PATCH_MODE=fail
stamp_output="$(record_release_for_issue_best_effort 824 "v1.2.3" 2>&1)"
unset MOCK_ISSUE_PATCH_MODE
case "$stamp_output" in
  *"RELEASE_STAMP_FAILED issue=824 version=v1.2.3 provider=github_projects reason=assignment_failed"*) stamp_result="failed" ;;
  *) stamp_result="$stamp_output" ;;
esac
run_test "release_stamp_assignment_failure_warns" "failed" "$stamp_result"

reset_log
export MOCK_TRACKER_PROVIDER=none
stamp_output="$(record_release_for_issue_best_effort 824 "v1.2.3")"
unset MOCK_TRACKER_PROVIDER
run_test "release_stamp_provider_none_skips" "RELEASE_STAMP_SKIPPED issue=824 version=v1.2.3 provider=none reason=provider_none" "$stamp_output"
run_test "release_stamp_provider_none_avoids_api" "0" "$(count_log_matches 'api |issue edit')"

reset_log
export MOCK_TRACKER_PROVIDER=linear
stamp_output="$(record_release_for_issue_best_effort 824 "v1.2.3")"
unset MOCK_TRACKER_PROVIDER
case "$stamp_output" in
  *"RELEASE_STAMP_SKIPPED issue=824 version=v1.2.3 provider=linear reason=mcp_required release_label=release/v1.2.3"*) stamp_result="linear-skip" ;;
  *) stamp_result="$stamp_output" ;;
esac
run_test "release_stamp_linear_requires_mcp" "linear-skip" "$stamp_result"
run_test "release_stamp_linear_avoids_api" "0" "$(count_log_matches 'api |issue edit')"

reset_log
export MOCK_TRACKER_PROVIDER=jira
stamp_output="$(record_release_for_issue_best_effort 824 "v1.2.3")"
unset MOCK_TRACKER_PROVIDER
run_test "release_stamp_unsupported_provider_skips" "RELEASE_STAMP_SKIPPED issue=824 version=v1.2.3 provider=jira reason=unsupported_provider" "$stamp_output"
run_test "release_stamp_unsupported_provider_avoids_api" "0" "$(count_log_matches 'api |issue edit')"

reset_log
finalize_output="$(finalize_release_marker_best_effort "v1.2.3" 2>&1)"
case "$finalize_output" in
  *"Release marker finalized: v1.2.3"*) finalize_result="finalized" ;;
  *) finalize_result="$finalize_output" ;;
esac
run_test "release_marker_finalize_closes_milestone" "finalized" "$finalize_result"
run_test "release_marker_finalize_calls_patch" "1" "$(count_log_matches 'api -X PATCH repos/.*/milestones/7 -f state=closed')"

reset_log
export MOCK_MILESTONE_CLOSE_MODE=fail
if finalize_output="$(finalize_release_marker_best_effort "v1.2.3" 2>&1)"; then
  finalize_failure_result="unexpected-success"
else
  case "$finalize_output" in
    *"Warning: could not close GitHub release milestone 'v1.2.3'."*) finalize_failure_result="failed" ;;
    *) finalize_failure_result="$finalize_output" ;;
  esac
fi
unset MOCK_MILESTONE_CLOSE_MODE
run_test "release_marker_finalize_close_failure_returns_nonzero" "failed" "$finalize_failure_result"
run_test "release_marker_finalize_close_failure_calls_patch" "1" "$(count_log_matches 'api -X PATCH repos/.*/milestones/7 -f state=closed')"

reset_log
old_project_number="${GITHUB_PROJECT_NUMBER:-}"
unset GITHUB_PROJECT_NUMBER
MOCK_TRACKER_PROJECT_NUMBER=""
tracker_type="$(get_tracker_type_for_issue 824)"
type_update_output="$(update_tracker_type_best_effort 824 "Workflow" 2>&1)"
workflow_issues="$(list_open_workflow_type_issues 2>/dev/null)"
MOCK_TRACKER_PROJECT_NUMBER="not-a-number"
invalid_type_update_output="$(update_tracker_type_best_effort 824 "Workflow" 2>&1)"
invalid_workflow_issues="$(list_open_workflow_type_issues 2>/dev/null)"
export GITHUB_PROJECT_NUMBER="$old_project_number"
unset MOCK_TRACKER_PROJECT_NUMBER
run_test "type_helpers_missing_project_empty_read" "" "$tracker_type"
case "$type_update_output" in
  *"GITHUB_PROJECT_NUMBER not set"*) project_guard_result="warned" ;;
  *) project_guard_result="$type_update_output" ;;
esac
run_test "type_helpers_missing_project_warns" "warned" "$project_guard_result"
run_test "type_helpers_missing_project_empty_list" "[]" "$(printf '%s' "$workflow_issues" | jq -c '.')"
case "$invalid_type_update_output" in
  *"project number 'not-a-number' is not numeric"*) invalid_project_guard_result="warned" ;;
  *) invalid_project_guard_result="$invalid_type_update_output" ;;
esac
run_test "type_helpers_invalid_project_warns" "warned" "$invalid_project_guard_result"
run_test "type_helpers_invalid_project_empty_list" "[]" "$(printf '%s' "$invalid_workflow_issues" | jq -c '.')"
run_test "type_helpers_missing_invalid_project_avoids_api" "0" "$(count_log_matches 'api graphql|issue list|project item-list')"

resolve_owner_from_remote() {
  local remote_url="$1"
  local tmp_repo owner
  tmp_repo="$(mktemp -d)"
  (
    export MOCK_REPO_VIEW_MODE=fail
    cd "$tmp_repo"
    git init -q
    git remote add origin "$remote_url"
    owner="$(workflow_resolve_github_repo_owner 2>/dev/null)"
    printf '%s' "$owner"
  )
  rm -rf "$tmp_repo"
}

resolve_repo_from_remote() {
  local remote_url="$1"
  local tmp_repo repo_name
  tmp_repo="$(mktemp -d)"
  (
    export MOCK_REPO_VIEW_MODE=fail
    cd "$tmp_repo"
    git init -q
    git remote add origin "$remote_url"
    repo_name="$(workflow_resolve_github_repo_name 2>/dev/null)"
    printf '%s' "$repo_name"
  )
  rm -rf "$tmp_repo"
}

reset_log
run_test "remote_owner_https_fallback_validates_github_host" "lhpaul" "$(resolve_owner_from_remote "https://github.com/lhpaul/ai-dev-framework-template.git")"
run_test "remote_repo_https_fallback_validates_github_host" "ai-dev-framework-template" "$(resolve_repo_from_remote "https://github.com/lhpaul/ai-dev-framework-template.git")"
run_test "remote_owner_fallback_rejects_non_github_host" "" "$(resolve_owner_from_remote "https://github.com.evil/lhpaul/ai-dev-framework-template.git")"
run_test "remote_repo_fallback_rejects_extra_path_segments" "" "$(resolve_repo_from_remote "https://github.com/lhpaul/ai-dev-framework-template/extra.git")"
run_test "remote_owner_fallback_rejects_invalid_owner" "" "$(resolve_owner_from_remote "git@github.com:bad_owner/ai-dev-framework-template.git")"
run_test "remote_repo_fallback_rejects_invalid_repo" "" "$(resolve_repo_from_remote "git@github.com:lhpaul/bad!repo.git")"

echo ""
echo "=== workflow_github_project_named_field_json ==="

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
named_field_tmpout="$(mktemp)"
workflow_github_project_named_field_json "PVT_project_1" "Status" > "$named_field_tmpout" 2>/dev/null
named_field_id="$(python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('field_id',''))" < "$named_field_tmpout" 2>/dev/null)"
run_test "named_field_lookup_returns_field_id" "PVTSSF_status" "$named_field_id"
run_test "named_field_lookup_avoids_full_board_scan" "" "$(forbidden_project_reads)"

reset_log
workflow_github_project_named_field_json "PVT_project_1" "Status" > "$named_field_tmpout" 2>/dev/null
cached_field_id="$(python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('field_id',''))" < "$named_field_tmpout" 2>/dev/null)"
rm -f "$named_field_tmpout"
run_test "named_field_cache_hit_returns_correct_id" "PVTSSF_status" "$cached_field_id"
run_test "named_field_cache_hit_makes_zero_graphql_calls" "0" "$(count_log_matches 'api graphql')"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
named_not_found_exit=0
named_not_found_stderr=""
named_not_found_stderr="$(workflow_github_project_named_field_json "PVT_project_1" "Priority" 2>&1 >/dev/null)" || named_not_found_exit=$?
run_test "named_field_not_found_returns_nonzero" "1" "$named_not_found_exit"
case "$named_not_found_stderr" in
  *"Priority"*"not found"*) named_not_found_result="warned" ;;
  *) named_not_found_result="$named_not_found_stderr" ;;
esac
run_test "named_field_not_found_warns" "warned" "$named_not_found_result"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
empty_name_exit=0
workflow_github_project_named_field_json "PVT_project_1" "" > /dev/null 2>&1 || empty_name_exit=$?
run_test "named_field_empty_name_returns_nonzero" "1" "$empty_name_exit"
run_test "named_field_empty_name_avoids_graphql" "0" "$(count_log_matches 'api graphql')"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
export MOCK_STATUS_FIELD_MODE=graphql_fail
named_gql_fail_exit=0
named_gql_fail_out="$(workflow_github_project_named_field_json "PVT_project_1" "Status" 2>/dev/null)" || named_gql_fail_exit=$?
unset MOCK_STATUS_FIELD_MODE
run_test "named_field_graphql_failure_returns_nonzero" "1" "$named_gql_fail_exit"
run_test "named_field_graphql_failure_empty_output" "" "$named_gql_fail_out"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
export MOCK_STATUS_FIELD_MODE=paginated
named_paged_json="$(workflow_github_project_named_field_json "PVT_project_1" "Priority" 2>/dev/null)"
named_paged_id="$(printf '%s' "$named_paged_json" | python3 -c "import json,sys; print(json.loads(sys.stdin.read()).get('field_id',''))" 2>/dev/null)"
calls_page_one="$(count_log_matches 'api graphql')"
reset_log
named_paged_status_json="$(workflow_github_project_named_field_json "PVT_project_1" "Status" 2>/dev/null)"
named_paged_status_id="$(printf '%s' "$named_paged_status_json" | python3 -c "import json,sys; print(json.loads(sys.stdin.read()).get('field_id',''))" 2>/dev/null)"
calls_page_two="$(count_log_matches 'api graphql')"
unset MOCK_STATUS_FIELD_MODE
run_test "named_field_found_on_first_page" "PVTSSF_other" "$named_paged_id"
run_test "named_field_first_page_uses_one_call" "1" "$calls_page_one"
run_test "named_field_found_on_second_page" "PVTSSF_status" "$named_paged_status_id"
run_test "named_field_second_page_uses_two_calls" "2" "$calls_page_two"

echo ""
echo "=== update_tracker_named_field_best_effort ==="

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
named_update_output="$(update_tracker_named_field_best_effort 824 "Status" "Spec Ready" 2>&1)"
case "$named_update_output" in
  *"Updating tracker 'Status' for issue #824 to 'Spec Ready'"*) named_update_result="updated" ;;
  *) named_update_result="$named_update_output" ;;
esac
run_test "named_field_update_happy_path" "updated" "$named_update_result"
run_test "named_field_update_mutates_project_item" "1" "$(count_log_matches 'updateProjectV2ItemFieldValue')"
run_test "named_field_update_avoids_full_board_scan" "" "$(forbidden_project_reads)"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
named_miss_output="$(update_tracker_named_field_best_effort 824 "Priority" "High" 2>&1)"
case "$named_miss_output" in
  *"could not read project 'Priority' field metadata"*) named_miss_result="field-not-found" ;;
  *) named_miss_result="$named_miss_output" ;;
esac
run_test "named_field_update_field_not_found_warns" "field-not-found" "$named_miss_result"
run_test "named_field_update_field_not_found_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
named_opt_output="$(update_tracker_named_field_best_effort 824 "Status" "NonExistentOption" 2>&1)"
case "$named_opt_output" in
  *"could not resolve 'Status' field or option 'NonExistentOption'"*) named_opt_result="option-not-found" ;;
  *) named_opt_result="$named_opt_output" ;;
esac
run_test "named_field_update_option_not_found_warns" "option-not-found" "$named_opt_result"
run_test "named_field_update_option_not_found_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
export MOCK_TRACKER_PROVIDER=linear
named_linear_output="$(update_tracker_named_field_best_effort 824 "Priority" "High" 2>&1)"
unset MOCK_TRACKER_PROVIDER
case "$named_linear_output" in
  *"does not support GitHub Projects"*) named_linear_result="warned" ;;
  *) named_linear_result="$named_linear_output" ;;
esac
run_test "named_field_update_wrong_provider_warns" "warned" "$named_linear_result"
run_test "named_field_update_wrong_provider_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
priority_exit=0
priority_output=""
priority_output="$(update_tracker_priority_best_effort 824 "High" 2>&1)" || priority_exit=$?
case "$priority_output" in
  *"Error:"*"could not read project 'Priority' field metadata"*) priority_result="routed-to-priority" ;;
  *) priority_result="$priority_output" ;;
esac
run_test "priority_convenience_routes_to_named_field" "routed-to-priority" "$priority_result"
# Issue #1501: Priority is always passed to update_tracker_named_field_best_effort
# in "required" mode, so a field that cannot be resolved is a hard error.
run_test "priority_convenience_required_mode_returns_nonzero" "1" "$priority_exit"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
export MOCK_STATUS_FIELD_MODE=priority_configured
priority_medium_exit=0
priority_medium_output=""
priority_medium_output="$(update_tracker_priority_best_effort 824 "Medium" 2>&1)" || priority_medium_exit=$?
run_test "priority_medium_resolves_against_real_board_options" "0" "$priority_medium_exit"
case "$priority_medium_output" in
  *"Error:"*) priority_medium_output_result="has-error" ;;
  *) priority_medium_output_result="no-error" ;;
esac
run_test "priority_medium_output_has_no_error" "no-error" "$priority_medium_output_result"
# Regression for issue #1501: assert the requested priority is actually
# present on the board item afterward — the mutation must carry the Medium
# option ID resolved from the board's real options, not a hardcoded/aliased
# value. There is no "Normal" option on the board.
run_test "priority_medium_mutation_uses_medium_option" "1" "$(count_log_matches 'optionId=OPT_medium')"
run_test "priority_medium_mutation_avoids_normal_option" "0" "$(count_log_matches 'optionId=OPT_normal')"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
priority_urgent_exit=0
priority_urgent_output=""
priority_urgent_output="$(update_tracker_priority_best_effort 824 "Urgent" 2>&1)" || priority_urgent_exit=$?
run_test "priority_urgent_resolves_against_real_board_options" "0" "$priority_urgent_exit"
case "$priority_urgent_output" in
  *"Error:"*) priority_urgent_output_result="has-error" ;;
  *) priority_urgent_output_result="no-error" ;;
esac
run_test "priority_urgent_output_has_no_error" "no-error" "$priority_urgent_output_result"
run_test "priority_urgent_mutation_uses_urgent_option" "1" "$(count_log_matches 'optionId=OPT_urgent')"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
priority_bad_exit=0
priority_bad_output=""
priority_bad_output="$(update_tracker_priority_best_effort 824 "Normal" 2>&1)" || priority_bad_exit=$?
unset MOCK_STATUS_FIELD_MODE
# Issue #1501: "Normal" is not a real board option; requesting it must be a
# hard error, not a silent no-op.
run_test "priority_normal_is_hard_error" "1" "$priority_bad_exit"
case "$priority_bad_output" in
  *"Error:"*"could not resolve 'Priority' field or option 'Normal'"*) priority_bad_result="errored" ;;
  *) priority_bad_result="$priority_bad_output" ;;
esac
run_test "priority_normal_error_message" "errored" "$priority_bad_result"
run_test "priority_normal_sends_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

echo ""
echo "=== workflow_tracker_priority_resolvable (issue #1501 code review: pre-flight, no issue required) ==="

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
export MOCK_STATUS_FIELD_MODE=priority_configured
resolvable_medium_exit=0
workflow_tracker_priority_resolvable "Medium" || resolvable_medium_exit=$?
run_test "resolvable_medium_returns_zero" "0" "$resolvable_medium_exit"
# No issue-specific lookups: no projectItems (issue membership) query is sent.
run_test "resolvable_check_avoids_issue_lookup" "0" "$(count_log_matches 'projectItems')"

resolvable_bad_exit=0
workflow_tracker_priority_resolvable "NoSuchPriority" || resolvable_bad_exit=$?
run_test "resolvable_bad_value_returns_one" "1" "$resolvable_bad_exit"
unset MOCK_STATUS_FIELD_MODE

reset_log
export MOCK_TRACKER_PROVIDER=linear
resolvable_wrong_provider_exit=0
workflow_tracker_priority_resolvable "AnythingAtAll" || resolvable_wrong_provider_exit=$?
unset MOCK_TRACKER_PROVIDER
# A provider that doesn't support GitHub Projects fields has nothing to
# validate against — must not block (permissive, matches
# update_tracker_named_field_best_effort's own provider-mismatch handling).
run_test "resolvable_wrong_provider_returns_zero" "0" "$resolvable_wrong_provider_exit"
run_test "resolvable_wrong_provider_avoids_api" "0" "$(count_log_matches 'api graphql')"

reset_log
old_project_number="${GITHUB_PROJECT_NUMBER:-}"
unset GITHUB_PROJECT_NUMBER
MOCK_TRACKER_PROJECT_NUMBER=""
resolvable_no_project_exit=0
workflow_tracker_priority_resolvable "AnythingAtAll" || resolvable_no_project_exit=$?
export GITHUB_PROJECT_NUMBER="$old_project_number"
unset MOCK_TRACKER_PROJECT_NUMBER
# No project configured — same permissive rule: nothing to validate against.
run_test "resolvable_no_project_returns_zero" "0" "$resolvable_no_project_exit"
run_test "resolvable_no_project_avoids_api" "0" "$(count_log_matches 'api graphql')"

echo ""
echo "=== workflow_tracker_default_priority_value (issue #1501 code review: adaptive default) ==="

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
export MOCK_STATUS_FIELD_MODE=priority_configured
default_medium_value="$(workflow_tracker_default_priority_value)"
unset MOCK_STATUS_FIELD_MODE
run_test "default_prefers_medium_when_present" "Medium" "$default_medium_value"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
export MOCK_STATUS_FIELD_MODE=priority_normal_only
default_normal_value="$(workflow_tracker_default_priority_value)"
unset MOCK_STATUS_FIELD_MODE
# A downstream board still configured per the pre-#1501 docs (no "Medium"
# option) must keep working exactly as it did before this fix.
run_test "default_falls_back_to_normal_when_medium_absent" "Normal" "$default_normal_value"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
export MOCK_STATUS_FIELD_MODE=priority_neither
default_neither_value="$(workflow_tracker_default_priority_value)"
unset MOCK_STATUS_FIELD_MODE
# Neither candidate present on a confirmed, successfully-read board — the
# caller must leave Priority unset (empty), not force a default that will
# never resolve.
run_test "default_empty_when_neither_candidate_present" "" "$default_neither_value"

reset_log
export MOCK_TRACKER_PROVIDER=linear
default_wrong_provider_value="$(workflow_tracker_default_priority_value)"
unset MOCK_TRACKER_PROVIDER
# Provider mismatch is an inconclusive case (nothing to adapt against) —
# falls back to the static "Medium" literal, same as before this helper
# existed.
run_test "default_wrong_provider_returns_medium" "Medium" "$default_wrong_provider_value"

reset_log
__workflow_project_named_field_cache_keys=()
__workflow_project_named_field_cache_vals=()
# issue #1778: update_tracker_size_best_effort now always runs in "required"
# mode, so a lookup failure like this one returns non-zero. This test only
# cares about the message content, not the exit code — swallow it with
# `|| true` so set -e cannot abort the whole suite on this assignment.
size_output="$(update_tracker_size_best_effort 824 "S" 2>&1 || true)"
case "$size_output" in
  *"could not read project 'Size' field metadata"*) size_result="routed-to-size" ;;
  *) size_result="$size_output" ;;
esac
run_test "size_convenience_routes_to_named_field" "routed-to-size" "$size_result"

reset_log
workflow_github_project_item_for_issue() {
  printf 'not json'
}
type_update_output="$(update_tracker_type_best_effort 824 "Workflow" 2>&1)"
case "$type_update_output" in
  *"could not parse project item ID"*) type_update_result="item-parse-failed" ;;
  *) type_update_result="$type_update_output" ;;
esac
run_test "type_update_item_parse_failure_warns" "item-parse-failed" "$type_update_result"
run_test "type_update_item_parse_failure_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

echo ""
echo "=== Linear deferred-action signal tests (#966) ==="

# Restore workflow_github_project_item_for_issue to the real implementation
# (a prior test overwrote it with a broken stub to test parse-failure handling).
# Re-source workflow-lib.sh so the real function definition is available again.
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$REPO_ROOT/scripts/development-workflow/workflow-lib.sh"
workflow_issue_tracker_provider_raw() {
  printf '%s\n' "${MOCK_TRACKER_PROVIDER:-github_projects}"
}
workflow_issue_tracker_project_number() {
  printf '%s\n' "${MOCK_TRACKER_PROJECT_NUMBER-1}"
}

# Test: emit_linear_deferred_action formats the canonical line.
# Multi-word values are single-quoted to make the format unambiguous for parsers
# (e.g. target_status='Plan in Review' rather than target_status=Plan in Review).
emit_result="$(emit_linear_deferred_action "set_status" "ENG-123" "target_status=Plan in Review")"
run_test "emit_linear_deferred_action_set_status" \
  "TRACKER_ACTION_REQUIRED=set_status issue=ENG-123 target_status='Plan in Review'" \
  "$emit_result"

emit_read_result="$(emit_linear_deferred_action "read_status" "ENG-456")"
run_test "emit_linear_deferred_action_read_status" \
  "TRACKER_ACTION_REQUIRED=read_status issue=ENG-456" \
  "$emit_read_result"

# Single-word values are not quoted (no ambiguity).
emit_single_word_result="$(emit_linear_deferred_action "set_status" "ENG-000" "target_status=Backlog")"
run_test "emit_linear_deferred_action_single_word_unquoted" \
  "TRACKER_ACTION_REQUIRED=set_status issue=ENG-000 target_status=Backlog" \
  "$emit_single_word_result"

# Note: create_item is NOT emitted via emit_linear_deferred_action.
# add-backlog-item.sh uses printf directly with "title=<title>" (not "issue=<id>")
# because there is no issue ID for a new item being created.
# That path is covered in test-add-backlog-item.sh (linear_create_item_* tests).

# Test: workflow_emit_deferred_tracker_action is a public alias
alias_result="$(workflow_emit_deferred_tracker_action "set_status" "ENG-789" "target_status=Backlog")"
run_test "workflow_emit_deferred_tracker_action_alias" \
  "TRACKER_ACTION_REQUIRED=set_status issue=ENG-789 target_status=Backlog" \
  "$alias_result"

# Test: update_tracker_status_best_effort for Linear emits TRACKER_ACTION_REQUIRED=set_status
reset_log
export MOCK_TRACKER_PROVIDER=linear
linear_update_out="$(update_tracker_status_best_effort ENG-123 "Plan in Review" 2>/dev/null)"
unset MOCK_TRACKER_PROVIDER
case "$linear_update_out" in
  *"TRACKER_ACTION_REQUIRED=set_status"*) linear_update_result="deferred" ;;
  *) linear_update_result="$linear_update_out" ;;
esac
run_test "linear_update_emits_deferred_action" "deferred" "$linear_update_result"

# Multi-word status value must be single-quoted in the output.
case "$linear_update_out" in
  *"target_status='Plan in Review'"*) linear_update_target_result="has-target" ;;
  *) linear_update_target_result="missing-target" ;;
esac
run_test "linear_update_deferred_action_has_target_status" "has-target" "$linear_update_target_result"

# Confirm no unstructured Warning: line from old behavior
case "$linear_update_out" in
  *"Warning: Linear tracker detected"*) linear_update_warn_result="has-warning" ;;
  *) linear_update_warn_result="no-warning" ;;
esac
run_test "linear_update_no_unstructured_warning" "no-warning" "$linear_update_warn_result"

# Confirm no GitHub mutation was attempted
run_test "linear_update_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

# Test: get_tracker_status_for_issue for Linear emits TRACKER_ACTION_REQUIRED=read_status
reset_log
export MOCK_TRACKER_PROVIDER=linear
linear_status_out="$(get_tracker_status_for_issue ENG-123 2>/dev/null)"
unset MOCK_TRACKER_PROVIDER
case "$linear_status_out" in
  *"TRACKER_ACTION_REQUIRED=read_status"*) linear_status_result="deferred" ;;
  *) linear_status_result="$linear_status_out" ;;
esac
run_test "linear_get_status_emits_deferred_action" "deferred" "$linear_status_result"

# Confirm no GitHub query was attempted
run_test "linear_get_status_no_gh_query" "0" "$(count_log_matches 'api graphql')"

# Test: GitHub provider status read is unaffected (regression guard)
reset_log
gh_status="$(get_tracker_status_for_issue 824 2>/dev/null)"
run_test "github_get_status_unchanged" "Spec Ready" "$gh_status"

# Test: GitHub provider update is unaffected (backward-guard regression)
reset_log
export MOCK_PROJECT_ITEM_MODE=released
gh_backward_out="$(update_tracker_status_best_effort 824 "Merged" 2>&1)"
unset MOCK_PROJECT_ITEM_MODE
case "$gh_backward_out" in
  *"skipping rollback"*) gh_backward_result="rollback-skipped" ;;
  *) gh_backward_result="$gh_backward_out" ;;
esac
run_test "github_update_backward_guard_unchanged" "rollback-skipped" "$gh_backward_result"

# --- Issue #1564: an unknown Status names the board's valid options ---
reset_log
unknown_rc=0
unknown_out="$(update_tracker_status_best_effort 824 "In Progress" 2>&1)" || unknown_rc=$?
run_test "unknown_status_best_effort_returns_zero" "0" "$unknown_rc"
case "$unknown_out" in
  *"'In Progress' is not an option of the Status field"*"Valid options: Spec Ready, In Development, Merged, Released."*) unknown_result="named" ;;
  *) unknown_result="$unknown_out" ;;
esac
run_test "unknown_status_warning_names_valid_options" "named" "$unknown_result"
case "$unknown_out" in
  *"TRACKER_STATUS_UNRESOLVED issue=824 requested='In Progress' reason=unknown_status_option valid_options='Spec Ready, In Development, Merged, Released'"*) unknown_result="machine-line" ;;
  *) unknown_result="$unknown_out" ;;
esac
run_test "unknown_status_emits_machine_readable_line" "machine-line" "$unknown_result"
run_test "unknown_status_does_not_mutate" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
strict_rc=0
strict_out="$(WORKFLOW_TRACKER_STATUS_STRICT=true update_tracker_status_best_effort 824 "In Progress" 2>&1)" || strict_rc=$?
run_test "unknown_status_strict_returns_two" "2" "$strict_rc"
case "$strict_out" in
  *"Valid options: Spec Ready, In Development, Merged, Released."*) strict_result="named" ;;
  *) strict_result="$strict_out" ;;
esac
run_test "unknown_status_strict_still_names_options" "named" "$strict_result"
run_test "unknown_status_strict_does_not_mutate" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

reset_log
strict_known_rc=0
strict_known_out="$(WORKFLOW_TRACKER_STATUS_STRICT=true update_tracker_status_best_effort 824 "In Development" 2>&1)" || strict_known_rc=$?
run_test "known_status_strict_returns_zero" "0" "$strict_known_rc"
case "$strict_known_out" in
  *"Updating tracker status for issue #824 to 'In Development'"*) strict_known_result="updated" ;;
  *) strict_known_result="$strict_known_out" ;;
esac
run_test "known_status_strict_updates" "updated" "$strict_known_result"
case "$strict_known_out" in
  *"TRACKER_STATUS_APPLIED issue=824 status='In Development'"*) strict_known_result="marker" ;;
  *) strict_known_result="$strict_known_out" ;;
esac
run_test "known_status_emits_applied_marker" "marker" "$strict_known_result"

# An unreadable Status field can be transient, so it stays best-effort even in
# strict mode — only a definite vocabulary mismatch fails.
reset_log
__workflow_project_status_field_cache_project_id=""
__workflow_project_status_field_cache_json=""
export MOCK_STATUS_FIELD_MODE=graphql_fail
field_rc=0
field_out="$(WORKFLOW_TRACKER_STATUS_STRICT=true update_tracker_status_best_effort 824 "In Development" 2>&1)" || field_rc=$?
unset MOCK_STATUS_FIELD_MODE
__workflow_project_status_field_cache_project_id=""
__workflow_project_status_field_cache_json=""
run_test "status_field_unavailable_strict_returns_zero" "0" "$field_rc"
case "$field_out" in
  *"TRACKER_STATUS_UNRESOLVED issue=824 requested='In Development' reason=status_field_unavailable"*) field_result="field-unavailable" ;;
  *) field_result="$field_out" ;;
esac
run_test "status_field_unavailable_reason_reported" "field-unavailable" "$field_result"
run_test "status_field_unavailable_does_not_mutate" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

# A complete field scan with no field named "Status" is a permanent board
# misconfiguration (PR #1833 review): distinct reason, and it fails in strict
# mode like an unknown option. The priority_configured fixture has only a
# Priority field and no next page.
for strict_value in "" "true"; do
  reset_log
  __workflow_project_status_field_cache_project_id=""
  __workflow_project_status_field_cache_json=""
  export MOCK_STATUS_FIELD_MODE=priority_configured
  missing_rc=0
  missing_out="$(WORKFLOW_TRACKER_STATUS_STRICT="$strict_value" update_tracker_status_best_effort 824 "In Development" 2>&1)" || missing_rc=$?
  unset MOCK_STATUS_FIELD_MODE
  __workflow_project_status_field_cache_project_id=""
  __workflow_project_status_field_cache_json=""
  if [ -n "$strict_value" ]; then
    run_test "status_field_missing_strict_returns_two" "2" "$missing_rc"
  else
    run_test "status_field_missing_best_effort_returns_zero" "0" "$missing_rc"
  fi
  case "$missing_out" in
    *"has no field named 'Status'"*"TRACKER_STATUS_UNRESOLVED issue=824 requested='In Development' reason=status_field_missing"*) missing_result="missing" ;;
    *) missing_result="$missing_out" ;;
  esac
  run_test "status_field_missing_reason_reported_strict_${strict_value:-off}" "missing" "$missing_result"
  run_test "status_field_missing_does_not_mutate_strict_${strict_value:-off}" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"
done

echo ""
echo "=== zsh sourcing resolves the config file (#1860) ==="

# zsh does not set BASH_SOURCE. Before #1860 workflow_script_dir failed there,
# .ai-dev-workflow.yaml was never found, and update_tracker_status_best_effort
# skipped for lack of a project number. The fixture links the real scripts
# under a temporary repository root whose config names project 77, so a
# value can only come from that file.
ZSH_FIXTURE_ROOT="$(mktemp -d)"
mkdir -p "$ZSH_FIXTURE_ROOT/scripts"
ln -s "$REPO_ROOT/scripts/development-workflow" "$ZSH_FIXTURE_ROOT/scripts/development-workflow"
cat > "$ZSH_FIXTURE_ROOT/.ai-dev-workflow.yaml" <<'YAML'
issue_tracker:
  provider: github_projects
  project_number: 77
YAML
ZSH_FIXTURE_LIB="$ZSH_FIXTURE_ROOT/scripts/development-workflow/workflow-lib.sh"

# The -c scripts are single-quoted on purpose: "$1" expands in the child shell.
# shellcheck disable=SC2016
bash_fixture_number="$(cd / && env -u GITHUB_PROJECT_NUMBER bash -c 'source "$1"; workflow_issue_tracker_project_number' _ "$ZSH_FIXTURE_LIB" 2>/dev/null || true)"
run_test "fixture_project_number_bash" "77" "$bash_fixture_number"

# shellcheck disable=SC2016
if command -v zsh >/dev/null 2>&1; then
  zsh_fixture_dir="$(cd / && env -u GITHUB_PROJECT_NUMBER zsh -c 'source "$1"; workflow_script_dir' _ "$ZSH_FIXTURE_LIB" 2>&1 || true)"
  run_test "zsh_source_resolves_script_dir" "$ZSH_FIXTURE_ROOT/scripts/development-workflow" "$zsh_fixture_dir"
  zsh_fixture_number="$(cd / && env -u GITHUB_PROJECT_NUMBER zsh -c 'source "$1"; workflow_issue_tracker_project_number' _ "$ZSH_FIXTURE_LIB" 2>&1 || true)"
  run_test "zsh_source_reads_project_number" "77" "$zsh_fixture_number"

  reset_log
  zsh_update_output="$(cd / && env -u GITHUB_PROJECT_NUMBER zsh -c 'source "$1"; update_tracker_status_best_effort 824 "In Development"' _ "$ZSH_FIXTURE_LIB" 2>&1 || true)"
  case "$zsh_update_output" in
    *"GITHUB_PROJECT_NUMBER not set"*) zsh_update_result="skipped-no-project-number" ;;
    *"Updating tracker status for issue #824 to 'In Development'"*) zsh_update_result="updated" ;;
    *) zsh_update_result="$zsh_update_output" ;;
  esac
  run_test "zsh_update_uses_config_project_number" "updated" "$zsh_update_result"
  run_test "zsh_update_mutates_project_item" "1" "$(count_log_matches 'updateProjectV2ItemFieldValue')"
else
  echo "SKIP: zsh not installed; zsh sourcing cases not run (#1860)"
fi
rm -rf "$ZSH_FIXTURE_ROOT"

reset_log
old_project_number="${GITHUB_PROJECT_NUMBER:-}"
unset GITHUB_PROJECT_NUMBER
MOCK_TRACKER_PROJECT_NUMBER=""
skip_stderr="$(update_tracker_status_best_effort 824 "In Development" 2>&1 >/dev/null)"
export GITHUB_PROJECT_NUMBER="$old_project_number"
unset MOCK_TRACKER_PROJECT_NUMBER
case "$skip_stderr" in
  *"WARNING: tracker status for issue #824 not set to 'In Development': no GitHub project number"*".ai-dev-workflow.yaml"*) skip_stderr_result="warned" ;;
  *) skip_stderr_result="$skip_stderr" ;;
esac
run_test "missing_project_number_warns_on_stderr" "warned" "$skip_stderr_result"
run_test "missing_project_number_no_mutation" "0" "$(count_log_matches 'updateProjectV2ItemFieldValue')"

echo ""
echo "Test summary: ${PASS_COUNT} passed, ${FAIL_COUNT} failed"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
