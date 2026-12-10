#!/usr/bin/env bash
# shellcheck shell=bash
# The MOCK_* variables are read by the sourced readiness fixture, which also
# defines the fixtures and counters used here.
# shellcheck disable=SC2034,SC2154
# test-reviewer-waiver.sh - human waiver of a codex-github reviewer that never
# ran, for the readiness-label gate (#2276).
# covers: scripts/development-workflow/apply-readiness-labels.sh
# covers: scripts/development-workflow/workflow-lib.sh
# covers: docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md
# duration: 60
#
# A machine-local override can exclude codex, so codex-github never runs while
# the base policy still requires it (reviewer-check-absent). A human with
# write access can record a waiver for exactly the current head with a
# reviewer-waiver:v1 marker. Everything that is not exactly that stays
# fail-closed. Every case is synthetic: a stubbed gh on PATH serves
# fabricated comments, timelines and permissions; no marker is ever posted.

# shellcheck source=scripts/development-workflow/tests/lib/readiness-label-fixture.sh
source "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/readiness-label-fixture.sh"

# Wrap the fixture's gh stub. Permission reads can answer like the real API
# does for a non-collaborator (HTTP 404) or fail otherwise (HTTP 502). The
# comment read can fail, return nothing, or serve a raw body verbatim; the
# occupancy timeline read can return empty stdout. These knobs are exported
# only by this suite (the fixture itself gains no new default).
mv "$_BIN/gh" "$_BIN/gh-fixture"
cat >"$_BIN/gh" <<'WRAP'
#!/usr/bin/env bash
case "$*" in
  *"collaborators/"*"/permission"*)
    _pl="$(printf '%s' "$*" | sed -n 's#.*collaborators/\([^/]*\)/permission.*#\1#p')"
    for _l in ${MOCK_404_LOGINS:-}; do
      [ "$_l" = "$_pl" ] && { echo 'gh: Not Found (HTTP 404)' >&2; exit 1; }
    done
    for _l in ${MOCK_PERM_FAIL_LOGINS:-}; do
      [ "$_l" = "$_pl" ] && { echo 'gh: Bad Gateway (HTTP 502)' >&2; exit 1; }
    done
    ;;
  *"issues/42/comments"*)
    case "${MOCK_EXC_COMMENTS_MODE:-}" in
      fail) echo 'gh: Bad Gateway (HTTP 502)' >&2; exit 1 ;;
      empty) exit 0 ;;
      raw) printf '%s\n' "${MOCK_RAW_ISSUE_COMMENTS:-}"; exit 0 ;;
    esac
    ;;
  *"HeadRefForcePushedEvent"*)
    case "${MOCK_OCC_TIMELINE_MODE:-}" in
      empty) exit 0 ;;
    esac
    ;;
esac
exec "$(dirname "$0")/gh-fixture" "$@"
WRAP
chmod +x "$_BIN/gh"
export MOCK_404_LOGINS='outsider'
export MOCK_PERM_FAIL_LOGINS=''
export MOCK_EXC_COMMENTS_MODE=''
export MOCK_OCC_TIMELINE_MODE=''

H40='aaaa111000000000000000000000000000000000'
OTHER40='bbbb222000000000000000000000000000000000'
H40_UPPER='AAAA111000000000000000000000000000000000'
# The synthesized occupancy timeline names the 40-character head.
export MOCK_OCC_HEAD_OID="$H40"

_codex_config="$TMP_ROOT/codex-waiver-config"
mkdir -p "$_codex_config"
printf 'review:\n  on_ready:\n    github:\n      - codex-github\n' >"$_codex_config/workflow.yaml"
_codex_yaml='review:
  on_ready:
    github:
      - codex-github'
MOCK_HEAD_CONFIG="$_codex_yaml"
MOCK_BASE_CONFIG="$_codex_yaml"
MOCK_CHECK_RUNS='{"check_runs":[]}'
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'
MOCK_PERMS='maintainer=admin writer=write reader=read'
MOCK_PR_JSON="$(printf '{"headRefOid":"%s","headRefName":"%s","baseRefOid":"%s","labels":[],"statusCheckRollup":[]}' "$H40" "$_BRANCH" "$BASE_SHA")"

# _waiver <login> <user-type> <head> [platform] [by] [prefix]
_waiver() {
  local login="$1" type="$2" head="$3" platform="${4:-codex-github}" by="${5:-}" prefix="${6:-}"
  local by_field=""
  [ -z "$by" ] || by_field=",\"by\":\"$by\""
  jq -cn --arg login "$login" --arg type "$type" --arg prefix "$prefix" \
    --arg marker "<!-- reviewer-waiver:v1 {\"platform\":\"$platform\",\"head\":\"$head\",\"reason\":\"Local override excludes codex; claude approved\"$by_field} -->" \
    '{id: 9101, html_url: "https://github.com/acme/widgets/pull/42#issuecomment-9101",
      created_at: "2026-01-03T00:00:00Z", user: {login: $login, type: $type},
      body: ($prefix + $marker + "\nFree text after the marker.")}'
}

_labels() { grep -c 'add-label ready-for-human-review' "$_LABEL_LOG" || true; }

_expect_refused() {
  local name="$1" reason="${2:-reviewer-check-absent}"
  result="$(run_helper_platform "$_codex_config")"
  run_test "${name}_exit" "1" "${result%%|*}"
  run_test "${name}_reason" "$reason" "$(field "$result" REASON)"
  run_test "${name}_no_waiver_field" "" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
  # The refusal must not leak any waiver evidence: no waived report, no waiver JSON.
  run_test "${name}_no_waiver_json" "" "$(field "$result" REVIEWER_WAIVER_JSON)"
  run_test "${name}_report_not_waived" "0" "$(field "$result" REVIEWER_REPORT | grep -c ':waived' || true)"
  run_test "${name}_no_label" "0" "$(_labels)"
}

# _expect_escalated <name> <reason>
_expect_escalated() {
  local name="$1" reason="$2"
  result="$(run_helper_platform "$_codex_config")"
  run_test "${name}_exit" "2" "${result%%|*}"
  run_test "${name}_reason" "$reason" "$(field "$result" REASON)"
  run_test "${name}_no_waiver_field" "" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
  run_test "${name}_no_label" "0" "$(_labels)"
}

echo "=== Area 1: a valid waiver for the current head stands in for codex-github ==="

MOCK_ISSUE_COMMENTS='[]'
_expect_refused no_waiver

MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
result="$(run_helper_platform "$_codex_config")"
run_test "waived_exit" "0" "${result%%|*}"
run_test "waived_result" "labeled" "$(field "$result" RESULT)"
run_test "waived_reason" "gate-passed" "$(field "$result" REASON)"
run_test "waived_report" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
run_test "waived_platform" "codex-github" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
run_test "waived_json_by" "maintainer" "$(field "$result" REVIEWER_WAIVER_JSON | jq -r '.by')"
run_test "waived_json_head" "$H40" "$(field "$result" REVIEWER_WAIVER_JSON | jq -r '.head')"
run_test "waived_json_reason" "Local override excludes codex; claude approved" "$(field "$result" REVIEWER_WAIVER_JSON | jq -r '.reason')"
run_test "waived_json_comment" "https://github.com/acme/widgets/pull/42#issuecomment-9101" "$(field "$result" REVIEWER_WAIVER_JSON | jq -r '.comment_url')"
run_test "waived_applies_label" "1" "$(_labels)"

MOCK_ISSUE_COMMENTS="[$(_waiver writer User "$H40" codex-github writer)]"
result="$(run_helper_platform "$_codex_config")"
run_test "write_permission_with_by_labels" "labeled" "$(field "$result" RESULT)"

MOCK_LABEL="ready-for-regression"
result="$(run_helper_platform "$_codex_config")"
MOCK_LABEL="ready-for-human-review"
run_test "regression_label_waived" "labeled" "$(field "$result" RESULT)"

# A Codex review counted on the head keeps the existing review path: the
# waiver is not consulted and the report stays codex-github:review.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
MOCK_REVIEWS='[{"id":79,"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$H40"'","state":"COMMENTED","body":"","submitted_at":"2026-01-02T00:00:00Z"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "clean_review_with_waiver_reports_review_result" "labeled" "$(field "$result" RESULT)"
run_test "clean_review_with_waiver_reports_review" "codex-github:review" "$(field "$result" REVIEWER_REPORT)"
run_test "clean_review_with_waiver_no_waiver_field" "" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
MOCK_REVIEWS='[]'

echo ""
echo "=== Area 2: anything else stays fail-closed ==="

MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$OTHER40")]"
_expect_refused other_head
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40_UPPER")]"
_expect_refused uppercase_head_not_waived
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40" claude-code-action)]"
_expect_refused other_platform
MOCK_ISSUE_COMMENTS="[$(_waiver 'chatgpt-codex-connector[bot]' Bot "$H40")]"
_expect_refused bot_author
# A bot-typed author with write permission is still not a waiver author: only
# the comment user-type check refuses it.
_bot_perm_saved="$MOCK_PERMS"
MOCK_PERMS="$MOCK_PERMS botwriter=write"
MOCK_ISSUE_COMMENTS="[$(_waiver botwriter Bot "$H40")]"
_expect_refused bot_type_with_write_not_waived
MOCK_PERMS="$_bot_perm_saved"
MOCK_ISSUE_COMMENTS="[$(_waiver reader User "$H40")]"
_expect_refused read_only_author
MOCK_ISSUE_COMMENTS="[$(_waiver outsider User "$H40")]"
_expect_refused non_collaborator
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40" codex-github writer)]"
_expect_refused by_mismatch
# Prefix with a literal backslash-n: the marker stays on line 1 after text.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40" codex-github '' 'Quoting an old note:\n')]"
_expect_refused marker_not_first_line
# A real newline: the marker on line 2 after a text line.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40" codex-github '' $'Quoting an old note:\n')]"
_expect_refused marker_on_second_line_not_waived
# A blank line before the marker: the waiver allows only spaces or tabs.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40" codex-github '' $'\n')]"
_expect_refused marker_after_blank_line_not_waived
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40" codex-github '' $'\t')]"
result="$(run_helper_platform "$_codex_config")"
run_test "marker_after_tab_waived_exit" "0" "${result%%|*}"
run_test "marker_after_tab_waived_report" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40" | jq -c '.body |= sub("Local override excludes codex; claude approved"; "   ")')]"
_expect_refused blank_reason

# A permission read that fails for any reason but 404 withholds the waiver,
# even when another author's valid waiver exists.
MOCK_PERM_FAIL_LOGINS='writer'
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40"),$(_waiver writer User "$H40" | jq -c '.id = 9102 | .created_at = "2026-01-04T00:00:00Z"')]"
_expect_refused permission_read_fails
MOCK_PERM_FAIL_LOGINS=''
# A 404 (not a collaborator) drops only that author: an older valid waiver
# from another author still stands.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40"),$(_waiver outsider User "$H40" | jq -c '.id = 9102 | .created_at = "2026-01-04T00:00:00Z"')]"
result="$(run_helper_platform "$_codex_config")"
run_test "non_collaborator_then_valid_author_waived_exit" "0" "${result%%|*}"
run_test "non_collaborator_then_valid_author_waived" "maintainer" "$(field "$result" REVIEWER_WAIVER_JSON | jq -r '.by')"

# An unreadable or empty comment read keeps the refusal.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
export MOCK_EXC_COMMENTS_MODE=empty
_expect_refused empty_comment_read
export MOCK_EXC_COMMENTS_MODE=''

# A blocking verdict on the head is never waived: the waiver only stands in
# for a reviewer that never ran.
MOCK_REVIEWS='[{"id":77,"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$H40"'","state":"CHANGES_REQUESTED","body":"","submitted_at":"2026-01-02T00:00:00Z"}]'
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"PullRequestReview","databaseId":77},{"__typename":"IssueComment","databaseId":9101}]'
_expect_refused blocking_review_not_waived blocking-findings
export MOCK_OCC_TIMELINE=''
MOCK_REVIEWS='[]'

# A waiver covers a reviewer that never ran, not findings it already left.
# With a DISMISSED review (no qualifying current-head review) and open Codex
# findings, the waiver must not hide them.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
MOCK_REVIEWS='[{"id":78,"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$H40"'","state":"DISMISSED","body":"","submitted_at":"2026-01-02T00:00:00Z"}]'
_codex_thread() { # <resolved> <outdated> <author> <body>
  printf '[{"isResolved":%s,"isOutdated":%s,"comments":{"nodes":[{"author":{"login":"%s"},"body":"%s"}]}}]' "$1" "$2" "$3" "$4"
}
export MOCK_REVIEW_THREADS
MOCK_REVIEW_THREADS="$(_codex_thread false false 'chatgpt-codex-connector' 'P1 finding')"
_expect_refused waiver_unresolved_thread_still_blocks blocking-findings
# Positive controls: resolved, outdated, or foreign threads do not block.
MOCK_REVIEW_THREADS="$(_codex_thread true false 'chatgpt-codex-connector' 'P1 finding')"
result="$(run_helper_platform "$_codex_config")"
run_test "waiver_resolved_thread_waived" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
MOCK_REVIEW_THREADS="$(_codex_thread false true 'chatgpt-codex-connector' 'P1 finding')"
result="$(run_helper_platform "$_codex_config")"
run_test "waiver_outdated_thread_waived" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
MOCK_REVIEW_THREADS="$(_codex_thread false false 'someone-else' 'P1 finding')"
result="$(run_helper_platform "$_codex_config")"
run_test "waiver_foreign_thread_waived" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
MOCK_REVIEW_THREADS='[]'
# An unresolved-thread read that fails escalates; it never grants the waiver.
export MOCK_REVIEW_THREADS_EXIT=1
result="$(run_helper_platform "$_codex_config")"
run_test "waiver_thread_read_fails_exit" "2" "${result%%|*}"
run_test "waiver_thread_read_fails_no_waiver_field" "" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
run_test "waiver_thread_read_fails_no_label" "0" "$(_labels)"
export MOCK_REVIEW_THREADS_EXIT=0
# A finding in the body of a dismissed Codex review still blocks.
MOCK_REVIEWS='[{"id":78,"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$H40"'","state":"DISMISSED","body":"P1: off-by-one in the loop bound","submitted_at":"2026-01-02T00:00:00Z"}]'
_expect_refused waiver_dismissed_review_body_blocks blocking-findings
MOCK_REVIEWS='[]'
# An inline finding on this head blocks even with no thread record.
MOCK_COMMENTS='[{"id":501,"user":{"login":"chatgpt-codex-connector[bot]"},"commit_id":"'"$H40"'","created_at":"2026-01-02T00:00:00Z","body":"P1 inline finding"}]'
_expect_refused waiver_inline_finding_still_blocks blocking-findings
MOCK_COMMENTS='[]'
MOCK_REVIEWS='[]'

# An unavailability notice from the bot is never waived either.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40"),{\"id\":9200,\"user\":{\"login\":\"chatgpt-codex-connector[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-02T00:00:00Z\",\"body\":\"You have reached your Codex usage limits for code reviews.\"}]"
_expect_refused unavailability_not_waived reviewer-unavailable
# Without any waiver the same notice also refuses reviewer-unavailable.
MOCK_ISSUE_COMMENTS='[{"id":9200,"user":{"login":"chatgpt-codex-connector[bot]","type":"Bot"},"created_at":"2026-01-02T00:00:00Z","body":"You have reached your Codex usage limits for code reviews."}]'
_expect_refused notice_without_waiver_unavailable reviewer-unavailable

# A usage-limit notice posted while an EARLIER head was the PR head does not
# block the current head: GitHub's timeline shows it before the current head's
# commit node, so it is outside the current occupancy.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40"),{\"id\":9201,\"user\":{\"login\":\"chatgpt-codex-connector[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-02T00:00:00Z\",\"body\":\"You have reached your Codex usage limits for code reviews.\"}]"
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$OTHER40"'"}},{"__typename":"IssueComment","databaseId":9201},{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"IssueComment","databaseId":9101}]'
result="$(run_helper_platform "$_codex_config")"
run_test "stale_notice_earlier_head_exit" "0" "${result%%|*}"
run_test "stale_notice_earlier_head_waived" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
# Without a waiver the earlier-head notice does not refuse unavailable either:
# the ordinary reviewer-check-absent refusal stands.
MOCK_ISSUE_COMMENTS='[{"id":9201,"user":{"login":"chatgpt-codex-connector[bot]","type":"Bot"},"created_at":"2026-01-02T00:00:00Z","body":"You have reached your Codex usage limits for code reviews."}]'
_expect_refused earlier_head_notice_without_waiver_check_absent

# The same notice posted during the current occupancy still refuses.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40"),{\"id\":9201,\"user\":{\"login\":\"chatgpt-codex-connector[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-02T00:00:00Z\",\"body\":\"You have reached your Codex usage limits for code reviews.\"}]"
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$OTHER40"'"}},{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"IssueComment","databaseId":9101},{"__typename":"IssueComment","databaseId":9201}]'
_expect_refused current_occupancy_notice_not_waived reviewer-unavailable

# No head transition recorded for the current head: every notice counts (the
# unbounded fallback), so a notice on the timeline blocks the waiver.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40"),{\"id\":9202,\"user\":{\"login\":\"chatgpt-codex-connector[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-02T00:00:00Z\",\"body\":\"You have reached your Codex usage limits for code reviews.\"}]"
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$OTHER40"'"}},{"__typename":"IssueComment","databaseId":9202},{"__typename":"IssueComment","databaseId":9101}]'
_expect_refused no_transition_notice_not_waived reviewer-unavailable
# No head transition and no notice: no waiver is accepted.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$OTHER40"'"}},{"__typename":"IssueComment","databaseId":9101}]'
_expect_refused no_transition_waiver_refused
export MOCK_OCC_TIMELINE=''

# A waiver recorded during an EARLIER occupancy of the same head does not survive
# A -> B -> A: its comment sits before the last A transition.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"IssueComment","databaseId":9101},{"__typename":"PullRequestCommit","commit":{"oid":"'"$OTHER40"'"}},{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}}]'
_expect_refused waiver_from_earlier_occupancy_not_waived
# Positive control: the same waiver, recorded inside the current occupancy, stands.
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$OTHER40"'"}},{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"IssueComment","databaseId":9101}]'
result="$(run_helper_platform "$_codex_config")"
run_test "waiver_current_occupancy_exit" "0" "${result%%|*}"
run_test "waiver_current_occupancy_waived" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
# A force-push event to the head is a boundary too.
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$OTHER40"'"}},{"__typename":"HeadRefForcePushedEvent","afterCommit":{"oid":"'"$H40"'"}},{"__typename":"IssueComment","databaseId":9101}]'
result="$(run_helper_platform "$_codex_config")"
run_test "waiver_after_force_push_waived" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
# The boundary on page 1 and the waiver comment on page 2: still the current occupancy.
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}}]'
export MOCK_OCC_TIMELINE_PAGE2='[{"__typename":"IssueComment","databaseId":9101}]'
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_comment_on_second_page_waived" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
export MOCK_OCC_TIMELINE_PAGE2=''
export MOCK_OCC_TIMELINE=''

echo ""
echo "=== Area 2 (timeline): unreadable occupancy timelines fail closed ==="

# An unreadable occupancy timeline escalates fail-closed: no waiver, no label.
export MOCK_OCC_TIMELINE=''
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
export MOCK_OCC_TIMELINE_EXIT=1
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_read_fails_not_waived_exit" "2" "${result%%|*}"
run_test "timeline_read_fails_reason" "codex-occupancy-timeline-fetch-failed" "$(field "$result" REASON)"
run_test "timeline_read_fails_no_waiver_field" "" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
run_test "timeline_read_fails_no_label" "0" "$(_labels)"
export MOCK_OCC_TIMELINE_EXIT=0
# An empty timeline response is a failed read, never an empty timeline.
export MOCK_OCC_TIMELINE_MODE=empty
_expect_escalated timeline_empty_stdout codex-occupancy-timeline-fetch-failed
export MOCK_OCC_TIMELINE_MODE=''

# A GraphQL error or a null pullRequest is an UNREADABLE timeline, never an empty
# one: it escalates fail-closed, with no waiver and no label.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
export MOCK_OCC_TIMELINE_RAW='[{"errors":[{"message":"Something went wrong"}],"data":{"repository":{"pullRequest":null}}}]'
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_graphql_error_exit" "2" "${result%%|*}"
run_test "timeline_graphql_error_reason" "codex-occupancy-timeline-parse-failed" "$(field "$result" REASON)"
run_test "timeline_graphql_error_no_waiver_field" "" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
run_test "timeline_graphql_error_no_label" "0" "$(_labels)"
export MOCK_OCC_TIMELINE_RAW='[{"data":{"repository":{"pullRequest":null}}}]'
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_null_pullrequest_exit" "2" "${result%%|*}"
run_test "timeline_null_pullrequest_reason" "codex-occupancy-timeline-parse-failed" "$(field "$result" REASON)"
run_test "timeline_null_pullrequest_no_label" "0" "$(_labels)"
# Each shape-guard disjunct has its own case: GraphQL errors with a
# readable pullRequest, a non-array node list, and an empty page list.
export MOCK_OCC_TIMELINE_RAW='[{"errors":[{"message":"partial"}],"data":{"repository":{"pullRequest":{"timelineItems":{"nodes":[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"IssueComment","databaseId":9101}]}}}}}]'
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_errors_readable_exit" "2" "${result%%|*}"
run_test "timeline_errors_readable_reason" "codex-occupancy-timeline-parse-failed" "$(field "$result" REASON)"
run_test "timeline_errors_readable_no_label" "0" "$(_labels)"
export MOCK_OCC_TIMELINE_RAW='[{"data":{"repository":{"pullRequest":{"timelineItems":{"nodes":"oops"}}}}}]'
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_nodes_not_array_exit" "2" "${result%%|*}"
run_test "timeline_nodes_not_array_reason" "codex-occupancy-timeline-parse-failed" "$(field "$result" REASON)"
run_test "timeline_nodes_not_array_no_label" "0" "$(_labels)"
export MOCK_OCC_TIMELINE_RAW='[]'
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_empty_pages_exit" "2" "${result%%|*}"
run_test "timeline_empty_pages_reason" "codex-occupancy-timeline-parse-failed" "$(field "$result" REASON)"
run_test "timeline_empty_pages_no_label" "0" "$(_labels)"
# Non-JSON input fails the parse as well.
export MOCK_OCC_TIMELINE_RAW='not json'
_expect_escalated timeline_not_json codex-occupancy-timeline-parse-failed
unset MOCK_OCC_TIMELINE_RAW
# Page 1 readable, page 2 malformed: any malformed page escalates.
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}}]'
export MOCK_OCC_TIMELINE_PAGE2='"oops"'
_expect_escalated timeline_second_page_malformed codex-occupancy-timeline-parse-failed
export MOCK_OCC_TIMELINE_PAGE2=''
export MOCK_OCC_TIMELINE=''

# A timeline comment node without a databaseId escalates; it never defaults to 0.
MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"IssueComment"}]'
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_comment_without_id_exit" "2" "${result%%|*}"
run_test "timeline_comment_without_id_reason" "codex-occupancy-timeline-parse-failed" "$(field "$result" REASON)"
run_test "timeline_comment_without_id_no_waiver_field" "" "$(field "$result" REVIEWER_WAIVER_PLATFORM)"
run_test "timeline_comment_without_id_no_label" "0" "$(_labels)"
# The same for a review node after the boundary.
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"PullRequestReview"},{"__typename":"IssueComment","databaseId":9101}]'
_expect_escalated timeline_review_without_id codex-occupancy-timeline-parse-failed
# Control: a node without an id BEFORE the boundary is not inspected.
export MOCK_OCC_TIMELINE='[{"__typename":"IssueComment"},{"__typename":"PullRequestReview"},{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"IssueComment","databaseId":9101}]'
result="$(run_helper_platform "$_codex_config")"
run_test "timeline_node_without_id_before_boundary_not_escalated" "1" "$([ "${result%%|*}" != 2 ] && echo 1 || echo 0)"
run_test "timeline_node_without_id_before_boundary_waived" "codex-github:waived" "$(field "$result" REVIEWER_REPORT)"
export MOCK_OCC_TIMELINE=''

echo ""
echo "=== Area 3: the library rejects unsupported input ==="

MOCK_ISSUE_COMMENTS="[$(_waiver maintainer User "$H40")]"
_lib() {
  PATH="$_BIN:$PATH" MOCK_ISSUE_COMMENTS="$MOCK_ISSUE_COMMENTS" MOCK_PERMS="$MOCK_PERMS" \
    MOCK_CALL_LOG="$_CALL_LOG" MOCK_TMP_ROOT="$TMP_ROOT" \
    workflow_reviewer_waiver_json "$@"
}
_rc=0; _lib acme/widgets 42 "$H40" codex-github >/dev/null || _rc=$?; run_test "lib_valid_rc" "0" "$_rc"
_rc=0; _lib acme/widgets 42 "$H40" local-ai-reviewer >/dev/null || _rc=$?; run_test "lib_other_platform_rc" "1" "$_rc"
_rc=0; _lib acme/widgets 42 "abc123" codex-github >/dev/null || _rc=$?; run_test "lib_short_head_rc" "1" "$_rc"
_rc=0; _lib acme/widgets abc "$H40" codex-github >/dev/null || _rc=$?; run_test "lib_bad_pr_rc" "1" "$_rc"
# A failed comment read inside the waiver lookup grants no waiver (it returns
# 1, so the gate falls through to reviewer-check-absent).
export MOCK_EXC_COMMENTS_MODE=fail
_rc=0; _lib acme/widgets 42 "$H40" codex-github >/dev/null || _rc=$?; run_test "lib_comment_read_fails_rc" "1" "$_rc"
export MOCK_EXC_COMMENTS_MODE=''

echo ""
echo "=== Area 3b: shared marker rules (waiver and #2116 override) ==="

WM='reviewer-waiver:v1'
OM='reviewer-loop-human-override:v1'
_payload() { # [head] [reason]
  jq -cn --arg h "${1:-$H40}" --arg r "${2-Local override excludes codex}" '{platform:"codex-github",head:$h,reason:$r}'
}
WP="$(_payload)"

# _comment_json <body> [type] [login] [id] [created_at]
_comment_json() {
  jq -cn --arg b "$1" --arg t "${2:-User}" --arg l "${3-maintainer}" --argjson id "${4:-9101}" --arg c "${5:-2026-01-03T00:00:00Z}" \
    '{id:$id, html_url:("https://github.com/acme/widgets/pull/42#issuecomment-" + ($id|tostring)), created_at:$c, user:{login:$l, type:$t}, body:$b}'
}

# _cands <mode> <marker> — runs helper 1 against the current
# MOCK_ISSUE_COMMENTS; prints the number of candidates, or rc<N> on failure.
_cands() {
  local out rc=0
  out="$(PATH="$_BIN:$PATH" MOCK_ISSUE_COMMENTS="$MOCK_ISSUE_COMMENTS" MOCK_CALL_LOG="$_CALL_LOG" \
    workflow_human_marker_candidates acme/widgets 42 "$H40" "$2" "$1")" || rc=$?
  if [ "$rc" -ne 0 ]; then printf 'rc%s' "$rc"; return 0; fi
  if [ -z "$out" ]; then printf '0'; else printf '%s\n' "$out" | wc -l | tr -d ' '; fi
}

# _rule <case> <expected-waiver-mode> <expected-override-mode> <prefix> <payload> <suffix>
# Builds the same comment with each marker name and checks helper 1 in that
# marker's mode. The suffix defaults to a free-text second line.
_rule() {
  local name="$1" exp_w="$2" exp_o="$3" prefix="$4" payload="$5" suffix="${6-$'\nFree text.'}"
  MOCK_ISSUE_COMMENTS="[$(_comment_json "${prefix}<!-- ${WM} ${payload} -->${suffix}")]"
  run_test "marker_rules_${name}_waiver" "$exp_w" "$(_cands first-line-only "$WM")"
  MOCK_ISSUE_COMMENTS="[$(_comment_json "${prefix}<!-- ${OM} ${payload} -->${suffix}")]"
  run_test "marker_rules_${name}_override" "$exp_o" "$(_cands allow-leading-blank-lines "$OM")"
}

# E1 offset 0 with free text; E2 spaces or tabs before the marker.
_rule e1_offset_zero 1 1 '' "$WP"
_rule e2_spaces_tabs 1 1 $'  \t ' "$WP"
# E3 blank lines before the marker: the waiver refuses, the override accepts.
_rule e3_blank_line_lf 0 1 $'\n' "$WP"
_rule e3_blank_line_crlf 0 1 $'\r\n\r\n' "$WP"
_rule e3_space_then_blank_line 0 1 $' \n' "$WP"
# E4 text before the marker on line 1; E5 marker on line 2 after a text line.
_rule e4_text_before_same_line 0 0 'Quoting: ' "$WP"
_rule e5_marker_on_second_line 0 0 $'Quoting an old note:\n' "$WP"
# E6 spaces/tabs after "-->", then LF, CRLF or end of body.
_rule e6_trailing_ws_lf 1 1 '' "$WP" $' \t\nFree text.'
_rule e6_trailing_ws_crlf 1 1 '' "$WP" $'  \r\nFree text.'
_rule e6_end_of_body 1 1 '' "$WP" $' \t'
# E7 other text after "-->" on the same line.
_rule e7_text_after_marker 0 0 '' "$WP" ' trailing text'
# E8 two markers on one line: the greedy capture is not valid JSON.
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${WP} --> <!-- ${WM} ${WP} -->")]"
run_test "marker_rules_e8_two_markers_waiver" "0" "$(_cands first-line-only "$WM")"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${OM} ${WP} --> <!-- ${OM} ${WP} -->")]"
run_test "marker_rules_e8_two_markers_override" "0" "$(_cands allow-leading-blank-lines "$OM")"
# E9 name variants: case, version, spacing.
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- Reviewer-Waiver:v1 ${WP} -->")]"
run_test "marker_rules_e9_name_case_waiver" "0" "$(_cands first-line-only "$WM")"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- reviewer-waiver:v2 ${WP} -->")]"
run_test "marker_rules_e9_version_waiver" "0" "$(_cands first-line-only "$WM")"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM}  ${WP} -->")]"
run_test "marker_rules_e9_two_spaces_waiver" "0" "$(_cands first-line-only "$WM")"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM}${WP} -->")]"
run_test "marker_rules_e9_no_space_waiver" "0" "$(_cands first-line-only "$WM")"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- Reviewer-Loop-Human-Override:v1 ${WP} -->")]"
run_test "marker_rules_e9_name_case_override" "0" "$(_cands allow-leading-blank-lines "$OM")"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- reviewer-loop-human-override:v2 ${WP} -->")]"
run_test "marker_rules_e9_version_override" "0" "$(_cands allow-leading-blank-lines "$OM")"
# E11 payload: invalid JSON, an array, split over two lines.
_rule e11_invalid_json 0 0 '' '{not json}'
_rule e11_array_payload 0 0 '' '[1,2]'
_rule e11_split_payload 0 0 '' "{\"platform\":\"codex-github\","$'\n'"\"head\":\"$H40\",\"reason\":\"x\"}"
# E12 reason holding "-->" or "}" inside the JSON string is accepted.
_rule e12_reason_with_terminator 1 1 '' "$(_payload "$H40" 'a --> b } c')"
# E13 head: another head, uppercase, 39 characters, missing.
_rule e13_other_head 0 0 '' "$(_payload "$OTHER40")"
_rule e13_uppercase_head 0 0 '' "$(_payload "$H40_UPPER")"
_rule e13_short_head 0 0 '' "$(_payload "${H40:0:39}")"
_rule e13_missing_head 0 0 '' '{"platform":"codex-github","reason":"x"}'
# E15 reason: missing, a number, empty, whitespace only.
_rule e15_missing_reason 0 0 '' "{\"platform\":\"codex-github\",\"head\":\"$H40\"}"
_rule e15_number_reason 0 0 '' "{\"platform\":\"codex-github\",\"head\":\"$H40\",\"reason\":5}"
_rule e15_empty_reason 0 0 '' "$(_payload "$H40" '')"
_rule e15_blank_reason 0 0 '' "$(_payload "$H40" $' \t ')"
# E17 by: absent (author), equal, different, a number.
_rule e17_by_equal 1 1 '' "{\"platform\":\"codex-github\",\"head\":\"$H40\",\"reason\":\"x\",\"by\":\"maintainer\"}"
_rule e17_by_different 0 0 '' "{\"platform\":\"codex-github\",\"head\":\"$H40\",\"reason\":\"x\",\"by\":\"writer\"}"
_rule e17_by_number 0 0 '' "{\"platform\":\"codex-github\",\"head\":\"$H40\",\"reason\":\"x\",\"by\":5}"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${WP} -->")]"
run_test "marker_rules_e17_by_absent_is_author" "maintainer" \
  "$(PATH="$_BIN:$PATH" MOCK_ISSUE_COMMENTS="$MOCK_ISSUE_COMMENTS" workflow_human_marker_candidates acme/widgets 42 "$H40" "$WM" first-line-only | jq -r .by)"
# E18 author: Bot type, empty login, no user.
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${WP} -->" Bot)]"
run_test "marker_rules_e18_bot_author" "0" "$(_cands first-line-only "$WM")"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${WP} -->" User '')]"
run_test "marker_rules_e18_empty_login" "0" "$(_cands first-line-only "$WM")"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${WP} -->" | jq -c 'del(.user)')]"
run_test "marker_rules_e18_no_user" "0" "$(_cands first-line-only "$WM")"
# E16 reason sanitized and cut.
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} $(_payload "$H40" $'  a <b> `c`\nd\te  ') -->")]"
run_test "marker_rules_e16_reason_sanitized" "a ‹b› 'c' d e" \
  "$(PATH="$_BIN:$PATH" MOCK_ISSUE_COMMENTS="$MOCK_ISSUE_COMMENTS" workflow_human_marker_candidates acme/widgets 42 "$H40" "$WM" first-line-only | jq -r .reason)"
_long_reason="$(printf 'x%.0s' $(seq 1 600))"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} $(_payload "$H40" "$_long_reason") -->")]"
run_test "marker_rules_e16_reason_cut_500" "500" \
  "$(PATH="$_BIN:$PATH" MOCK_ISSUE_COMMENTS="$MOCK_ISSUE_COMMENTS" workflow_human_marker_candidates acme/widgets 42 "$H40" "$WM" first-line-only | jq -r '.reason | length')"
# E19 several valid markers: newest created_at first.
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${WP} -->" User maintainer 9101 2026-01-03T00:00:00Z),$(_comment_json "<!-- ${WM} ${WP} -->" User writer 9102 2026-01-04T00:00:00Z)]"
run_test "marker_rules_e19_newest_first" "9102,9101" \
  "$(PATH="$_BIN:$PATH" MOCK_ISSUE_COMMENTS="$MOCK_ISSUE_COMMENTS" workflow_human_marker_candidates acme/widgets 42 "$H40" "$WM" first-line-only | jq -r .comment_id | paste -sd, -)"
# E20 comment pages: slurped pages, a flat list, non-object entries skipped.
_c1="$(_comment_json "<!-- ${WM} ${WP} -->" User maintainer 9101)"
_c2="$(_comment_json "<!-- ${WM} ${WP} -->" User writer 9102 2026-01-04T00:00:00Z)"
export MOCK_EXC_COMMENTS_MODE=raw
export MOCK_RAW_ISSUE_COMMENTS="[[${_c1}],[${_c2}]]"
run_test "marker_rules_e20_two_pages" "2" "$(_cands first-line-only "$WM")"
export MOCK_RAW_ISSUE_COMMENTS="[${_c1}]"
run_test "marker_rules_e20_flat_list" "1" "$(_cands first-line-only "$WM")"
export MOCK_RAW_ISSUE_COMMENTS="[[1,\"x\",null,${_c1}]]"
run_test "marker_rules_e20_non_object_skipped" "1" "$(_cands first-line-only "$WM")"
export MOCK_RAW_ISSUE_COMMENTS='not json'
run_test "marker_rules_unparseable_read_rc" "rc1" "$(_cands first-line-only "$WM")"
export MOCK_EXC_COMMENTS_MODE=empty
run_test "marker_rules_empty_read_no_candidates" "0" "$(_cands first-line-only "$WM")"
export MOCK_EXC_COMMENTS_MODE=fail
run_test "marker_rules_failed_read_rc" "rc1" "$(_cands first-line-only "$WM")"
export MOCK_EXC_COMMENTS_MODE=''
unset MOCK_RAW_ISSUE_COMMENTS
# Input validation: the marker name and the mode are checked before any read.
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${WP} -->")]"
run_test "marker_rules_bad_marker_name_rc" "rc1" "$(_cands first-line-only 'Bad(.*):v1')"
run_test "marker_rules_bad_mode_rc" "rc1" "$(_cands any-line "$WM")"

# E10 and E14 are wrapper-level: each wrapper reads only its own marker name
# and its own platform.
_wrap() { # <function> <platform>: prints by, or none
  local out
  if out="$(PATH="$_BIN:$PATH" MOCK_ISSUE_COMMENTS="$MOCK_ISSUE_COMMENTS" MOCK_PERMS="$MOCK_PERMS" "$1" acme/widgets 42 "$H40" "$2")"; then
    printf '%s' "$out" | jq -r .by
  else
    printf 'none'
  fi
}
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${OM} ${WP} -->")]"
run_test "marker_rules_e10_override_marker_not_waiver" "none" "$(_wrap workflow_reviewer_waiver_json codex-github)"
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} {\"platform\":\"local-ai-reviewer\",\"head\":\"$H40\",\"reason\":\"x\"} -->")]"
run_test "marker_rules_e10_waiver_marker_not_override" "none" "$(_wrap workflow_reviewer_human_override_json local-ai-reviewer)"
for _plat_case in 'missing|{"head":"H","reason":"x"}' 'other|{"platform":"claude-code-action","head":"H","reason":"x"}' \
    'case|{"platform":"Codex-Github","head":"H","reason":"x"}' 'trailing_space|{"platform":"codex-github ","head":"H","reason":"x"}'; do
  _pc_name="${_plat_case%%|*}"
  _pc_payload="${_plat_case#*|}"
  MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${_pc_payload//\"H\"/\"$H40\"} -->")]"
  run_test "marker_rules_e14_platform_${_pc_name}" "none" "$(_wrap workflow_reviewer_waiver_json codex-github)"
done
MOCK_ISSUE_COMMENTS="[$(_comment_json "<!-- ${WM} ${WP} -->")]"
run_test "marker_rules_waiver_wrapper_valid" "maintainer" "$(_wrap workflow_reviewer_waiver_json codex-github)"
# The #2116 override keeps its own lead: a marker after leading blank lines
# is still an override, while the waiver refuses the same placement.
MOCK_ISSUE_COMMENTS="[$(_comment_json $'\n\n'"<!-- ${OM} {\"platform\":\"local-ai-reviewer\",\"head\":\"$H40\",\"reason\":\"x\"} -->")]"
run_test "override_leading_blank_line_accepted" "maintainer" "$(_wrap workflow_reviewer_human_override_json local-ai-reviewer)"
MOCK_ISSUE_COMMENTS="[$(_comment_json $'\n\n'"<!-- ${WM} ${WP} -->")]"
run_test "waiver_leading_blank_line_refused" "none" "$(_wrap workflow_reviewer_waiver_json codex-github)"

# Helper 2: permission-read return codes in both modes.
_perm() { # <login> <mode>: prints "<rc>:<permission>"
  local out rc=0
  out="$(PATH="$_BIN:$PATH" MOCK_PERMS="$MOCK_PERMS" workflow_human_marker_author_permission acme/widgets "$1" "$2")" || rc=$?
  printf '%s:%s' "$rc" "$out"
}
export MOCK_PERM_FAIL_LOGINS='flaky'
run_test "permission_mode_skip_author_ok" "0:admin" "$(_perm maintainer skip-author)"
run_test "permission_mode_fail_closed_ok" "0:write" "$(_perm writer fail-closed-except-404)"
run_test "permission_mode_skip_author_404" "1:" "$(_perm outsider skip-author)"
run_test "permission_mode_fail_closed_404" "1:" "$(_perm outsider fail-closed-except-404)"
run_test "permission_mode_skip_author_502" "1:" "$(_perm flaky skip-author)"
run_test "permission_mode_fail_closed_502" "2:" "$(_perm flaky fail-closed-except-404)"
run_test "permission_mode_skip_author_silent_failure" "1:" "$(_perm stranger skip-author)"
run_test "permission_mode_fail_closed_silent_failure" "2:" "$(_perm stranger fail-closed-except-404)"
run_test "permission_mode_unknown_mode" "2:" "$(_perm maintainer any)"

# Helper 3: the newest authorized candidate.
_newest() { # <mode> <candidate-lines>: prints by, or rc<N>
  local out rc=0
  out="$(PATH="$_BIN:$PATH" MOCK_PERMS="$MOCK_PERMS" workflow_human_marker_newest_authorized acme/widgets "$1" <<<"$2")" || rc=$?
  if [ "$rc" -ne 0 ]; then printf 'rc%s' "$rc"; else printf '%s' "$out" | jq -r .by; fi
}
_cand() { jq -cn --arg by "$1" '{by:$by, comment_id: 1}'; }
run_test "marker_rules_newest_authorized_skips_reader" "maintainer" \
  "$(_newest fail-closed-except-404 "$(_cand reader)"$'\n'"$(_cand maintainer)")"
run_test "marker_rules_newest_404_then_valid_fail_closed" "maintainer" \
  "$(_newest fail-closed-except-404 "$(_cand outsider)"$'\n'"$(_cand maintainer)")"
run_test "marker_rules_newest_502_then_valid_fail_closed" "rc1" \
  "$(_newest fail-closed-except-404 "$(_cand flaky)"$'\n'"$(_cand maintainer)")"
run_test "marker_rules_newest_502_then_valid_skip_author" "maintainer" \
  "$(_newest skip-author "$(_cand flaky)"$'\n'"$(_cand maintainer)")"
run_test "marker_rules_newest_unreadable_fail_closed" "rc1" \
  "$(_newest fail-closed-except-404 'not json'$'\n'"$(_cand maintainer)")"
run_test "marker_rules_newest_unreadable_skip_author" "maintainer" \
  "$(_newest skip-author 'not json'$'\n'"$(_cand maintainer)")"
run_test "marker_rules_newest_none" "rc1" "$(_newest fail-closed-except-404 "$(_cand reader)")"
run_test "marker_rules_newest_empty_input" "rc1" "$(_newest fail-closed-except-404 '')"
run_test "marker_rules_newest_unknown_mode" "rc1" "$(_newest any "$(_cand maintainer)")"
export MOCK_PERM_FAIL_LOGINS=''

echo ""
echo "=== Area 4: waiver_in_current_occupancy fails closed on every branch ==="

# Callers only test truthiness, so any non-zero status (jq's own codes included)
# is normalized to 1. The function is defined in the script under test, which is not sourceable, so
# load only its definition from the file. A missing definition fails every case.
_fn_src="$(awk '/^waiver_in_current_occupancy\(\) \{/{p=1} p{print} p&&/^\}/{exit}' "$REPO_ROOT/scripts/development-workflow/apply-readiness-labels.sh" 2>/dev/null || true)"
[ -n "$_fn_src" ] || _fn_src='waiver_in_current_occupancy() { return 2; }'
eval "$_fn_src"

_occ() { # <boundary_found> <occupancy_ids_json> <waiver_json>
  local _r=0
  _occupancy_boundary_found="$1" _occupancy_out="$2" waiver_in_current_occupancy "$3" || _r=1
  printf '%s' "$_r"
}
_W='{"comment_id":9101,"head":"x"}'
run_test "occ_in_set_true" "0" "$(_occ 1 '[9100,9101]' "$_W")"
run_test "occ_not_in_set_false" "1" "$(_occ 1 '[9100]' "$_W")"
run_test "occ_empty_set_false" "1" "$(_occ 1 '[]' "$_W")"
run_test "occ_no_boundary_false" "1" "$(_occ 0 '[9101]' "$_W")"
run_test "occ_boundary_unset_false" "1" "$(_r=0; unset _occupancy_boundary_found; _occupancy_out='[9101]' waiver_in_current_occupancy "$_W" || _r=1; printf '%s' "$_r")"
run_test "occ_null_comment_id_false" "1" "$(_occ 1 '[9101]' '{"comment_id":null}')"
run_test "occ_missing_comment_id_false" "1" "$(_occ 1 '[9101]' '{"head":"x"}')"
run_test "occ_missing_comment_id_not_defaulted" "1" "$(_occ 1 '[0]' '{"head":"x"}')"
run_test "occ_zero_comment_id_not_defaulted" "1" "$(_occ 1 '[]' '{"comment_id":0}')"
run_test "occ_unreadable_waiver_json_false" "1" "$(_occ 1 '[9101]' 'not json')"
run_test "occ_unreadable_set_false" "1" "$(_occ 1 'not json' "$_W")"
run_test "occ_empty_waiver_false" "1" "$(_occ 1 '[9101]' '')"

echo ""
echo "=== Area 5: the JSON verdict carries the waiver only when one was used ==="

# emit_verdict is extracted the same way its other test consumers do (the
# body ends at the first line starting with "}"), and run with only the
# globals it reads. A missing definition fails every case.
_ev_src="$(awk '/^emit_verdict\(\) \{/{p=1} p{print} p&&/^\}/{exit}' "$REPO_ROOT/scripts/development-workflow/apply-readiness-labels.sh" 2>/dev/null || true)"
[ -n "$_ev_src" ] || _ev_src='emit_verdict() { return 2; }'
_emit_json() { # [waiver_platform] [waiver_json]: prints the JSON verdict line
  (
    eval "$_ev_src"
    result=labeled reason=gate-passed pr_number=42 repo=acme/widgets label=ready-for-human-review
    head_sha="$H40" reviewer_report=codex-github:waived blocking_count=0 pending_count=0 failing_count=0
    dry_run=false json_output=true _adapter_evidence_diff=''
    if [ -n "${1:-}" ]; then
      reviewer_waiver_platform="$1"
      reviewer_waiver_json="${2:-null}"
    else
      unset reviewer_waiver_platform reviewer_waiver_json
    fi
    emit_verdict 2>/dev/null | tail -n 1
  )
}
_ev_waiver='{"platform":"codex-github","head":"'"$H40"'","by":"maintainer","reason":"Local override excludes codex","comment_id":9101,"comment_url":"https://github.com/acme/widgets/pull/42#issuecomment-9101","created_at":"2026-01-03T00:00:00Z"}'
_ev_out="$(_emit_json codex-github "$_ev_waiver")"
run_test "emit_verdict_json_waiver_platform" "codex-github" "$(printf '%s' "$_ev_out" | jq -r '.reviewerWaiverPlatform')"
run_test "emit_verdict_json_waiver_by" "maintainer" "$(printf '%s' "$_ev_out" | jq -r '.reviewerWaiver.by')"
run_test "emit_verdict_json_waiver_head" "$H40" "$(printf '%s' "$_ev_out" | jq -r '.reviewerWaiver.head')"
run_test "emit_verdict_json_waiver_reason" "Local override excludes codex" "$(printf '%s' "$_ev_out" | jq -r '.reviewerWaiver.reason')"
run_test "emit_verdict_json_waiver_comment" "https://github.com/acme/widgets/pull/42#issuecomment-9101" "$(printf '%s' "$_ev_out" | jq -r '.reviewerWaiver.comment_url')"
_ev_kv="$(eval "$_ev_src"; result=labeled reason=gate-passed pr_number=42 repo=acme/widgets label=x head_sha="$H40" reviewer_report=r blocking_count=0 pending_count=0 failing_count=0 dry_run=false json_output=false reviewer_waiver_platform=codex-github reviewer_waiver_json="$_ev_waiver"; emit_verdict 2>/dev/null)"
run_test "emit_verdict_plain_waiver_platform" "codex-github" "$(printf '%s\n' "$_ev_kv" | sed -n 's/^REVIEWER_WAIVER_PLATFORM=//p')"
run_test "emit_verdict_plain_waiver_json_by" "maintainer" "$(printf '%s\n' "$_ev_kv" | sed -n 's/^REVIEWER_WAIVER_JSON=//p' | jq -r .by)"
_ev_out="$(_emit_json)"
run_test "emit_verdict_json_no_waiver" "blockingFindingCount,dryRun,failingCheckCount,headSha,label,pendingCheckCount,prNumber,reason,repo,result,reviewerReport" \
  "$(printf '%s' "$_ev_out" | jq -r 'keys | join(",")')"

echo ""
echo "=== Area 6: the fail-closed timeline read binds every comment-only platform (BR6) ==="

# coderabbit: a review on the head, but the timeline response carries GraphQL
# errors with a readable pullRequest and an array of nodes, so only the
# errors disjunct of the shape guard rejects it.
_rabbit_only_yaml='review:
  on_ready:
    github:
      - coderabbit'
MOCK_HEAD_CONFIG="$_rabbit_only_yaml"
MOCK_BASE_CONFIG="$_rabbit_only_yaml"
MOCK_ISSUE_COMMENTS='[]'
MOCK_REVIEWS='[{"id":77,"user":{"login":"coderabbitai"},"commit_id":"'"$H40"'","state":"COMMENTED","body":"Ready for review","submitted_at":"2026-01-02T00:00:00Z"}]'
export MOCK_OCC_TIMELINE_RAW='[{"errors":[{"message":"partial"}],"data":{"repository":{"pullRequest":{"timelineItems":{"nodes":[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"PullRequestReview","databaseId":77}]}}}}}]'
_expect_escalated br6_coderabbit_parse_failed codex-occupancy-timeline-parse-failed
# Control: the same coderabbit review with a readable timeline labels.
unset MOCK_OCC_TIMELINE_RAW
export MOCK_OCC_TIMELINE='[{"__typename":"PullRequestCommit","commit":{"oid":"'"$H40"'"}},{"__typename":"PullRequestReview","databaseId":77}]'
result="$(run_helper_platform "$_codex_config")"
run_test "br6_coderabbit_readable_control" "labeled" "$(field "$result" RESULT)"
export MOCK_OCC_TIMELINE=''
# greptile: a non-array nodes timeline escalates the same code.
_greptile_only_yaml='review:
  on_ready:
    github:
      - greptile'
MOCK_HEAD_CONFIG="$_greptile_only_yaml"
MOCK_BASE_CONFIG="$_greptile_only_yaml"
MOCK_REVIEWS='[]'
export MOCK_OCC_TIMELINE_RAW='[{"data":{"repository":{"pullRequest":{"timelineItems":{"nodes":"oops"}}}}}]'
_expect_escalated br6_greptile_parse_failed codex-occupancy-timeline-parse-failed
unset MOCK_OCC_TIMELINE_RAW
MOCK_HEAD_CONFIG="$_codex_yaml"
MOCK_BASE_CONFIG="$_codex_yaml"
MOCK_REVIEWS='[]'
MOCK_ISSUE_COMMENTS='[]'

# shellcheck disable=SC2154 # Counters provided by the sourced fixture.
echo "$pass passed, $fail failed"
if [ "$fail" -ne 0 ]; then
  exit 1
fi
