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

# @@AREAS_1_2@@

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

# @@AREAS_4_6@@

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
