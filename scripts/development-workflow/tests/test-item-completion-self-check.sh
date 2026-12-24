#!/usr/bin/env bash
# test-item-completion-self-check.sh - completion self-check helper tests.

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
HELPER="$REPO_ROOT/scripts/development-workflow/item-completion-self-check.sh"
TMP_ROOT="$(mktemp -d)"
MOCK_BIN="$TMP_ROOT/bin"
PASS_COUNT=0
FAIL_COUNT=0

cleanup() {
  local status=$?
  rm -rf "$TMP_ROOT"
  case "$status" in
    141) exit 0 ;;
    *) exit "$status" ;;
  esac
}
trap cleanup EXIT

mkdir -p "$MOCK_BIN"
cat > "$MOCK_BIN/gh" <<'MOCK_GH'
#!/usr/bin/env bash
if [ -n "${MOCK_GH_LOG:-}" ]; then
  printf 'gh %s\n' "$*" >> "$MOCK_GH_LOG"
fi

# #2336: gh can print a hint on stderr for a call that succeeds.
if [ "${MOCK_GH_STDERR_HINT:-}" = "1" ]; then
  printf 'hint: run gh event listen if you need to wait for this pull request\n' >&2
fi

# #2336: follow-up reads.
if [ "$1" = "issue" ] && [ "$2" = "view" ]; then
  printf 'OPEN\n'
  exit 0
fi
if [ "$1" = "pr" ] && [ "$2" = "view" ] && [[ " $* " == *" --jq "* ]]; then
  printf 'Closes #1202\n'
  exit 0
fi

# #1870: tracker status read through the real workflow-lib.sh helper.
if [ "$1" = "api" ] && [ "$2" = "graphql" ] && [ -n "${MOCK_GH_TRACKER_MODE:-}" ]; then
  case "$*" in
    *projectItems*)
      if [ "$MOCK_GH_TRACKER_MODE" = "fetch_failed" ]; then
        printf 'tracker graphql unavailable\n' >&2
        exit 1
      fi
      # No Type value: workflow-lib.sh warns on stderr and returns the status.
      jq -nc '{data:{repository:{issue:{projectItems:{nodes:[{id:"ITEM_1",project:{id:"PROJECT_1",number:1},content:{},status:{name:"Development in Review"}}],pageInfo:{hasNextPage:false,endCursor:null}}}}}}'
      exit 0
      ;;
    *projectV2*)
      printf '{"data":{"user":{"projectV2":{"id":"PROJECT_1"}}}}\n'
      exit 0
      ;;
  esac
fi

# #1846: the detached-HEAD returned-to-base rule reads only the PR state.
if [ "$1" = "pr" ] && [ "$2" = "view" ] && [[ " $* " == *" --json state "* ]]; then
  case "${MOCK_GH_PR_STATE:-OPEN}" in
    __FAIL__)
      printf 'pr state unavailable\n' >&2
      exit 1
      ;;
    *)
      jq -nc --arg state "${MOCK_GH_PR_STATE:-OPEN}" '{state: $state}'
      exit 0
      ;;
  esac
fi

if [ "$1" = "pr" ] && [ "$2" = "view" ]; then
  case "${MOCK_GH_PR_MODE:-happy}" in
    wrong_base)
      cat <<'JSON'
{"number":17,"baseRefName":"main","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    missing_label)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    failing_ci)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"FAILURE"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    stale_ci_success)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"FAILURE","completedAt":"2026-07-27T14:28:15Z"},{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS","completedAt":"2026-07-27T14:32:14Z"}],"comments":[{"body":"Automated Reviewer Loop Summary Result: clean"}]}
JSON
      ;;
    failing_status_context)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"context":"legacy-ci","state":"FAILURE"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    no_summary)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"}],"comments":[]}
JSON
      ;;
    null_ci)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":null,"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    non_clean_summary)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"needs-fixes"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: needs_fixes"}]}
JSON
      ;;
    external_file)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"app/out-of-scope.js"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    reviewer_check_failure)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"Cursor Bugbot","status":"COMPLETED","conclusion":"FAILURE"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    reviewer_workflow_failure)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"workflowName":"Cursor Bugbot","status":"COMPLETED","conclusion":"FAILURE"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    wrong_head_oid)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","headRefOid":"0000000000000000000000000000000000000000","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    local_head_live)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","headRefOid":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
    local_head_dynamic|local_head_dynamic_ci_failure)
      ci_conclusion=SUCCESS
      [ "${MOCK_GH_PR_MODE:-}" != "local_head_dynamic_ci_failure" ] || ci_conclusion=FAILURE
      jq -n \
        --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for local_head_dynamic}" \
        --arg ciConclusion "$ci_conclusion" \
        '{
          number: 17,
          baseRefName: "develop",
          headRefName: "feature/1202-self-check",
          headRefOid: $headOid,
          isDraft: false,
          labels: [{name: "ready-for-human-review"}],
          files: [{path: "docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],
          statusCheckRollup: [{name: "ci", status: "COMPLETED", conclusion: $ciConclusion}],
          comments: [{body: "Automated Reviewer Loop Summary\n\nResult: clean"}]
        }'
      ;;
    fetch_failed)
      printf 'pull request read failed\n' >&2
      exit 1
      ;;
    invalid_json)
      printf '{not json]\n'
      ;;
    *)
      cat <<'JSON'
{"number":17,"baseRefName":"develop","headRefName":"feature/1202-self-check","isDraft":false,"labels":[{"name":"ready-for-human-review"}],"files":[{"path":"docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"}],"statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"}],"comments":[{"body":"Automated Reviewer Loop Summary\n\nResult: clean"}]}
JSON
      ;;
  esac
  exit 0
fi

# #2116: human override marker + live permission for local_head_human_override.
if [ "$1" = "api" ] && [ "${MOCK_GH_SUMMARY_MODE:-}" = "local_head_human_override" ]; then
  case "$*" in
    *"/issues/17/comments"*"--slurp"*)
      jq -nc --arg mhead "${MOCK_GH_OVERRIDE_HEAD:-${MOCK_GH_HEAD_OID:?}}" \
        '[[{id:91,user:{login:"maintainer",type:"User"},created_at:"2026-01-01T00:00:01Z",html_url:"https://example.test/c/91",
            body:("<!-- reviewer-loop-human-override:v1 " + ({platform:"local-ai-reviewer",head:$mhead,reason:"doctrine gap"} | tojson) + " -->\nOverride.")}]]'
      exit 0 ;;
    *"/collaborators/maintainer/permission"*)
      printf '%s\n' "${MOCK_GH_OVERRIDE_PERMISSION:-write}"
      exit 0 ;;
  esac
fi

if [ "$1" = "api" ]; then
  case "${2:-}" in
    repos/*/issues/17/comments) ;;
    *) false ;;
  esac && {
  case "${MOCK_GH_SUMMARY_MODE:-${MOCK_GH_PR_MODE:-happy}}" in
    local_head_human_override)
      _history_json="$(jq -nc --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for local_head_human_override}" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"clean",platform_results:[{platform:"local-ai-reviewer",result:"skipped",raw_result:"skipped",raw_reason:"human_override",human_override:{platform:"local-ai-reviewer",head:$headOid,by:"maintainer",reason:"doctrine gap"}}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    small_findings_evidence)
      _body_text="$(printf '### Automated Reviewer Loop Summary\n\nResult: clean\n\n<!-- reviewer-loop-history:v1 -->\n```json\n'; cat "$MOCK_GH_LEDGER_FILE"; printf '\n```\n')"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    fetch_failed)
      printf 'issue comments unavailable\n' >&2
      exit 3
      ;;
    no_summary)
      ;;
    non_clean_summary)
      cat <<'JSON'
{"body":"Automated Reviewer Loop Summary\n\nResult: needs_fixes","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}
JSON
      ;;
    stale_non_clean_summary)
      cat <<'JSON'
{"body":"Automated Reviewer Loop Summary\n\nResult: clean","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}
{"body":"Automated Reviewer Loop Summary\n\nResult: needs_fixes","created_at":"2026-01-01T00:01:00Z","updated_at":"2026-01-01T00:01:00Z"}
JSON
      ;;
    bold_clean_summary)
      _history_json="$(jq -nc --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for bold_clean_summary}" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"clean",platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="### Automated Reviewer Loop Summary

**Result:** clean — no blocking feedback

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    local_head_verified)
      cat <<'JSON'
{"body":"Automated Reviewer Loop Summary\n\nResult: clean\n\n<!-- reviewer-loop-history:v1 -->\n```json\n{\"schema\":\"reviewer_loop_history.v1\",\"entries\":[{\"iteration\":1,\"result\":\"clean\",\"platform_results\":[{\"platform\":\"local-ai-reviewer\",\"result\":\"clean\",\"raw_result\":\"clean\",\"raw_reason\":\"\"}],\"reviewed_heads\":[{\"platform\":\"local-ai-reviewer\",\"reviewed_head\":\"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\",\"state\":\"current\",\"reason\":\"\"}]}]}\n```","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}
JSON
      ;;
    local_head_stale)
      _history_json="$(jq -nc \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"clean",platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",state:"not-current",reason:"head_mismatch"}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    local_head_previous_entry)
      _history_json="$(jq -nc --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for local_head_previous_entry}" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"clean",platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]},{iteration:2,result:"clean",platform_results:[{platform:"codex-github",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"codex-github",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    local_head_non_clean_platform_result)
      _history_json="$(jq -nc --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for local_head_non_clean_platform_result}" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"needs_fixes",platform_results:[{platform:"local-ai-reviewer",result:"needs_fixes",raw_result:"needs_fixes",raw_reason:"blocking_feedback"}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]},{iteration:2,result:"clean",platform_results:[{platform:"codex-github",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"codex-github",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    local_head_skipped_platform_result)
      _history_json="$(jq -nc --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for local_head_skipped_platform_result}" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"skipped",platform_results:[{platform:"local-ai-reviewer",result:"skipped",raw_result:"skipped",raw_reason:"unavailable"}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]},{iteration:2,result:"clean",platform_results:[{platform:"codex-github",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"codex-github",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    local_head_later_non_clean_platform_result)
      _history_json="$(jq -nc --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for local_head_later_non_clean_platform_result}" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"clean",platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]},{iteration:2,result:"needs_fixes",platform_results:[{platform:"local-ai-reviewer",result:"needs_fixes",raw_result:"needs_fixes",raw_reason:"blocking_feedback"}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]},{iteration:3,result:"clean",platform_results:[{platform:"codex-github",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"codex-github",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    local_head_pre_field)
      cat <<'JSON'
{"body":"Automated Reviewer Loop Summary\n\nResult: clean\n\n<!-- reviewer-loop-history:v1 -->\n```json\n{\"schema\":\"reviewer_loop_history.v1\",\"entries\":[{\"iteration\":1,\"head_sha\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\",\"result\":\"clean\"}]}\n```","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}
JSON
      ;;
    local_head_unreadable)
      cat <<'JSON'
{"body":"Automated Reviewer Loop Summary\n\nResult: clean\n\n<!-- reviewer-loop-history:v1 -->\n```json\n{not-json","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}
JSON
      ;;
    local_head_dynamic)
      _history_json="$(jq -nc --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for local_head_dynamic}" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"clean",platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    local_head_missing_platform_results)
      _history_json="$(jq -nc --arg headOid "${MOCK_GH_HEAD_OID:?MOCK_GH_HEAD_OID must be set for local_head_missing_platform_results}" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"clean",reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
    *)
      _head_oid="${MOCK_GH_HEAD_OID:-$(git rev-parse HEAD 2>/dev/null || printf '')}"
      _history_json="$(jq -nc --arg headOid "$_head_oid" \
        '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:"clean",platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_result:"clean",raw_reason:""}],reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$headOid,state:"current",reason:""}]}]}')"
      _body_text="Automated Reviewer Loop Summary

Result: clean

<!-- reviewer-loop-history:v1 -->
\`\`\`json
${_history_json}
\`\`\`"
      jq -n --arg body "$_body_text" \
        '{body:$body, created_at:"2026-01-01T00:00:00Z", updated_at:"2026-01-01T00:00:00Z"}'
      ;;
  esac
  exit 0
  }
fi

if [ "$1" = "api" ]; then
  case "${2:-}" in
    repos/*/pulls/17/comments) ;;
    *) false ;;
  esac && {
  case "${MOCK_GH_REST_THREAD_MODE:-clean}" in
    unreplied)
      cat <<'JSON'
[{"id":901,"in_reply_to_id":null,"user":{"login":"cursor[bot]"},"body":"outside diff finding"}]
JSON
      ;;
    replied)
      cat <<'JSON'
[{"id":901,"in_reply_to_id":null,"user":{"login":"cursor[bot]"},"body":"outside diff finding"},{"id":902,"in_reply_to_id":901,"user":{"login":"lhpaul"},"body":"ack"}]
JSON
      ;;
    *)
      printf '[]\n'
      ;;
  esac
  exit 0
  }
fi

if [ "$1" = "api" ] && [ "$2" = "graphql" ]; then
  case "${MOCK_GH_THREAD_MODE:-clean}" in
    fetch_failed)
      printf 'graphql unavailable\n' >&2
      exit 3
      ;;
    unresolved)
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"isResolved":false,"isOutdated":false,"comments":{"nodes":[{"databaseId":901,"author":{"login":"cursor"},"body":"blocking thread"}]}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
      ;;
    addressed)
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"isResolved":false,"isOutdated":false,"comments":{"nodes":[{"author":{"login":"cursor"},"body":"✅ Addressed in latest commit"}]}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
      ;;
    human)
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"isResolved":false,"isOutdated":false,"comments":{"nodes":[{"author":{"login":"lhpaul"},"body":"human comment"}]}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
      ;;
    paginated)
      case "$*" in
        *"cursor=PAGE2"*)
          cat <<'JSON'
{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"isResolved":false,"isOutdated":false,"comments":{"nodes":[{"databaseId":903,"author":{"login":"cursor"},"body":"blocking thread on second page"}]}}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
          ;;
        *)
          cat <<'JSON'
{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"isResolved":false,"isOutdated":false,"comments":{"nodes":[{"author":{"login":"lhpaul"},"body":"human first page"}]}}],"pageInfo":{"hasNextPage":true,"endCursor":"PAGE2"}}}}}}
JSON
          ;;
      esac
      ;;
    *)
      cat <<'JSON'
{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}
JSON
      ;;
  esac
  exit 0
fi

if [ "$1" = "repo" ] && [ "$2" = "view" ]; then
  printf 'example/repo\n'
  exit 0
fi

printf 'unexpected gh invocation: gh %s\n' "$*" >&2
exit 64
MOCK_GH
chmod +x "$MOCK_BIN/gh"
export PATH="$MOCK_BIN:$PATH"

run_contains() {
  local name="$1" expected="$2" actual="$3"
  if grep -Fq -- "$expected" <<< "$actual"; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name - expected output to contain '${expected}'"
    printf 'Actual output:\n%s\n' "$actual"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

run_not_contains() {
  local name="$1" unexpected="$2" actual="$3"
  if grep -Fq -- "$unexpected" <<< "$actual"; then
    echo "FAIL: $name - expected output NOT to contain '${unexpected}'"
    printf 'Actual output:\n%s\n' "$actual"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  else
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  fi
}

run_test() {
  local name="$1" expected="$2" actual="$3"
  if [ "$actual" = "$expected" ]; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name - expected '${expected}', got '${actual}'"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

self_check_output() {
  local status output
  set +e
  output="$("$HELPER" "$@" 2>&1)"
  status=$?
  set -e
  printf '%s\n%s\n' "$status" "$output"
}

status_code() {
  head -n 1 <<< "$1"
}

body() {
  tail -n +2 <<< "$1"
}

bind_local_head_fixture() {
  local repo="$1"
  local head_oid
  head_oid="$(git -C "$repo" rev-parse HEAD)"
  export MOCK_GH_HEAD_OID="$head_oid"
  export MOCK_GH_PR_MODE="local_head_dynamic"
  export MOCK_GH_SUMMARY_MODE="local_head_dynamic"
}

make_repo() {
  local name="$1"
  local repo="$TMP_ROOT/$name/repo"
  mkdir -p "$repo"
  git init -q -b develop "$repo"
  git -C "$repo" config user.email test@example.com
  git -C "$repo" config user.name Test
  printf 'base\n' > "$repo/README.md"
  git -C "$repo" add README.md
  git -C "$repo" commit -q -m "init"
  git -C "$repo" switch -q -c feature/1202-self-check
  repo="$(CDPATH='' cd -- "$repo" && pwd -P)"
  printf '%s\n' "$repo"
}

echo ""
echo "=== item completion self-check ==="

repo="$(make_repo happy)"
bind_local_head_fixture "$repo"
gh_log="$TMP_ROOT/target-repo-gh.log"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
export WORKFLOW_TARGET_GITHUB_REPO="example/product-repo"
export MOCK_GH_LOG="$gh_log"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --expected-label ready-for-human-review \
  --forbid-label needs-fixes \
  --require-review-summary true \
  --expected-tracker-status "Development in Review")"
unset WORKFLOW_TARGET_GITHUB_REPO MOCK_GH_LOG MOCK_GH_HEAD_OID MOCK_GH_PR_MODE MOCK_GH_SUMMARY_MODE
run_test "happy_exit_zero" "0" "$(status_code "$out")"
run_contains "happy_heading" "## Ground-Truth Completion Verification" "$(body "$out")"
run_contains "happy_result" "- Result: verified" "$(body "$out")"
run_contains "happy_pr_base" "| pull_request.base | verified | develop |" "$(body "$out")"
run_contains "happy_tracker" "| tracker.status | verified | Development in Review |" "$(body "$out")"
run_contains "target_repo_pr_view_uses_repo" "gh pr view 17 --repo example/product-repo" "$(cat "$gh_log")"

repo="$(make_repo no-pr)"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Plan Ready"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --expected-tracker-status "Plan Ready")"
run_test "no_pr_exit_zero" "0" "$(status_code "$out")"
run_contains "no_pr_not_applicable" "| pull_request | not_applicable | no PR supplied |" "$(body "$out")"

repo="$(make_repo default-repo-root)"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Plan Ready"
out="$(self_check_output \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --expected-tracker-status "Plan Ready")"
run_test "default_repo_root_uses_worktree_exit_zero" "0" "$(status_code "$out")"
run_contains "default_repo_root_path_verified" "| workspace.path | verified | $repo |" "$(body "$out")"

repo="$(make_repo worktree-main)"
worktree_path="$TMP_ROOT/parallel-worktree"
git -C "$repo" switch -q develop
git -C "$repo" branch -D feature/1202-self-check >/dev/null
git -C "$repo" worktree add -q -b feature/1202-self-check "$worktree_path"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$worktree_path" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$worktree_path" \
  --require-ci-green false \
  --tracker-required false)"
run_test "parallel_worktree_exit_zero" "0" "$(status_code "$out")"
run_contains "parallel_worktree_path" "$worktree_path" "$(body "$out")"
run_contains "parallel_worktree_evidence" "| workspace.worktrees | verified |" "$(body "$out")"

# Regression coverage for issue #1333: item-completion-self-check.sh must not
# emit an indistinguishable-from-contamination discrepancy when the caller
# passes the main clone (or any wrong sibling worktree) as --worktree-path
# instead of the actual item worktree. The three cases below establish: (1)
# the false-positive scenario now surfaces a distinct caller.worktree_path
# diagnostic row rather than only a generic repository.branch discrepancy,
# (2) passing the correct worktree path never produces that diagnostic row,
# and (3) genuine branch contamination (the expected branch is not checked
# out anywhere at all) still reports a plain discrepancy with no diagnostic
# row suppressing or explaining it away — the fix must not become more
# permissive.

repo="$(make_repo caller-passed-main-clone)"
worktree_path="$TMP_ROOT/caller-passed-main-clone-actual-worktree"
git -C "$repo" switch -q develop
git -C "$repo" branch -D feature/1202-self-check >/dev/null
git -C "$repo" worktree add -q -b feature/1202-self-check "$worktree_path"
worktree_path="$(CDPATH='' cd -- "$worktree_path" && pwd -P)"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --tracker-required false)"
run_test "caller_wrong_path_exit_one" "1" "$(status_code "$out")"
run_contains "caller_wrong_path_branch_discrepancy" "| repository.branch | discrepancy | expected=feature/1202-self-check observed=develop |" "$(body "$out")"
run_contains "caller_wrong_path_hint_row_actual" "| caller.worktree_path | discrepancy | expected branch feature/1202-self-check is checked out at $worktree_path" "$(body "$out")"
run_contains "caller_wrong_path_hint_row_supplied" "not the supplied --worktree-path $repo" "$(body "$out")"

repo="$(make_repo caller-passed-correct-path)"
worktree_path="$TMP_ROOT/caller-passed-correct-path-actual-worktree"
git -C "$repo" switch -q develop
git -C "$repo" branch -D feature/1202-self-check >/dev/null
git -C "$repo" worktree add -q -b feature/1202-self-check "$worktree_path"
worktree_path="$(CDPATH='' cd -- "$worktree_path" && pwd -P)"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$worktree_path" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$worktree_path" \
  --require-ci-green false \
  --tracker-required false)"
run_test "caller_correct_path_exit_zero" "0" "$(status_code "$out")"
run_contains "caller_correct_path_branch_verified" "| repository.branch | verified | feature/1202-self-check |" "$(body "$out")"
run_not_contains "caller_correct_path_no_hint_row" "caller.worktree_path" "$(body "$out")"

repo="$(make_repo true-branch-contamination)"
git -C "$repo" switch -q -c totally-unrelated-branch
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --tracker-required false)"
run_test "true_contamination_exit_one" "1" "$(status_code "$out")"
run_contains "true_contamination_branch_discrepancy" "| repository.branch | discrepancy | expected=feature/1202-self-check observed=totally-unrelated-branch |" "$(body "$out")"
run_not_contains "true_contamination_no_hint_row" "caller.worktree_path" "$(body "$out")"

# Regression coverage for a CodeRabbit finding on PR #1546: when --repo-root
# and --worktree-path are supplied as two different paths, the
# caller.worktree_path diagnostic must compare against the actual
# --worktree-path value, not against the (possibly different) --repo-root
# value it happens to land in after `cd`. Otherwise a wrong --repo-root with
# an already-correct --worktree-path produces a false caller.worktree_path
# row that tells the caller to "fix" the one flag that was already right.
repo="$(make_repo repo-root-worktree-path-differ)"
worktree_path="$TMP_ROOT/repo-root-worktree-path-differ-actual-worktree"
git -C "$repo" switch -q develop
git -C "$repo" branch -D feature/1202-self-check >/dev/null
git -C "$repo" worktree add -q -b feature/1202-self-check "$worktree_path"
worktree_path="$(CDPATH='' cd -- "$worktree_path" && pwd -P)"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$worktree_path" \
  --require-ci-green false \
  --tracker-required false)"
run_test "repo_root_worktree_path_differ_exit_one" "1" "$(status_code "$out")"
run_contains "repo_root_worktree_path_differ_branch_discrepancy" "| repository.branch | discrepancy | expected=feature/1202-self-check observed=develop |" "$(body "$out")"
run_not_contains "repo_root_worktree_path_differ_no_hint_row" "caller.worktree_path" "$(body "$out")"
run_contains "repo_root_worktree_path_differ_workspace_path_discrepancy" "| workspace.path | discrepancy |" "$(body "$out")"

repo="$(make_repo returned-to-base)"
git -C "$repo" switch -q develop
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --expected-label ready-for-human-review \
  --tracker-required false)"
run_test "returned_to_base_exit_zero" "0" "$(status_code "$out")"
run_contains "returned_to_base_branch_allowed" "| repository.branch | verified | develop | local checkout returned to expected base; PR head check verifies item branch |" "$(body "$out")"
run_contains "returned_to_base_worktree_allowed" "| workspace.worktrees | verified | local checkout returned to expected base; PR head check verifies item branch |" "$(body "$out")"

# Regression coverage for issue #1846: post-merge-cleanup.sh detaches the
# caller's own worktree onto the updated base instead of deleting the branch
# it stands on, so `git rev-parse --abbrev-ref HEAD` reports HEAD. For a merged
# PR with a known base, a detached HEAD that equals or descends from the base
# tip counts as returned to the expected base in both repository.branch and
# workspace.worktrees. Unmerged PRs, a HEAD behind or off the base, an
# unreadable PR state, and runs without --pr keep the discrepancy.

# make_detached_after_cleanup <name>
# Main clone holds develop; the item worktree's feature branch was merged into
# develop, then the worktree was detached onto develop and the branch deleted —
# the state post-merge-cleanup.sh leaves behind. Prints the worktree path.
make_detached_after_cleanup() {
  local name="$1" main worktree
  main="$(make_repo "$name")"
  worktree="$TMP_ROOT/$name/item-worktree"
  git -C "$main" switch -q develop
  git -C "$main" branch -D feature/1202-self-check >/dev/null
  git -C "$main" worktree add -q -b feature/1202-self-check "$worktree"
  printf 'item\n' > "$worktree/item.txt"
  git -C "$worktree" add item.txt
  git -C "$worktree" commit -q -m "item change"
  git -C "$main" merge -q --no-ff -m "merge item" feature/1202-self-check
  git -C "$worktree" checkout -q --detach "$(git -C "$main" rev-parse develop)"
  git -C "$main" branch -q -D feature/1202-self-check
  CDPATH='' cd -- "$worktree" && pwd -P
}

detached_self_check() {
  local worktree="$1"
  shift
  self_check_output \
    --repo-root "$worktree" \
    --issue 1202 \
    --branch feature/1202-self-check \
    --stage implementation \
    --worktree-path "$worktree" \
    --expected-label ready-for-human-review \
    --tracker-required false \
    "$@"
}

export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"

worktree="$(make_detached_after_cleanup detached-equal-base)"
base_tip="$(git -C "$worktree" rev-parse --short=12 develop)"
export MOCK_GH_PR_STATE=MERGED
out="$(detached_self_check "$worktree" --pr 17 --expected-base develop)"
run_test "detached_equal_base_exit_zero" "0" "$(status_code "$out")"
run_contains "detached_equal_base_result" "- Result: verified" "$(body "$out")"
run_contains "detached_equal_base_branch_verified" "| repository.branch | verified | HEAD | local checkout returned to expected base (detached HEAD $base_tip equals refs/heads/develop tip; PR #17 merged); PR head check verifies item branch |" "$(body "$out")"
run_contains "detached_equal_base_worktree_verified" "| workspace.worktrees | verified | local checkout returned to expected base (detached HEAD $base_tip equals refs/heads/develop tip; PR #17 merged); PR head check verifies item branch |" "$(body "$out")"

worktree="$(make_detached_after_cleanup detached-descends-base)"
printf 'later\n' > "$worktree/later.txt"
git -C "$worktree" add later.txt
git -C "$worktree" commit -q -m "later base commit"
out="$(detached_self_check "$worktree" --pr 17 --expected-base develop)"
run_test "detached_descends_base_exit_zero" "0" "$(status_code "$out")"
run_contains "detached_descends_base_branch_verified" "| repository.branch | verified | HEAD | local checkout returned to expected base (detached HEAD $(git -C "$worktree" rev-parse --short=12 HEAD) descends from refs/heads/develop tip" "$(body "$out")"
run_contains "detached_descends_base_worktree_verified" "| workspace.worktrees | verified | local checkout returned to expected base (detached HEAD" "$(body "$out")"

# No local base branch: the origin remote-tracking base tip is used instead.
worktree="$(make_detached_after_cleanup detached-remote-base)"
git -C "$worktree" update-ref refs/remotes/origin/main-line "$(git -C "$worktree" rev-parse develop)"
base_tip="$(git -C "$worktree" rev-parse --short=12 develop)"
out="$(detached_self_check "$worktree" --pr 17 --expected-base main-line)"
# The mocked PR targets develop, so only the two #1846 rows are asserted here.
run_contains "detached_remote_base_branch_verified" "| repository.branch | verified | HEAD | local checkout returned to expected base (detached HEAD $base_tip equals refs/remotes/origin/main-line tip; PR #17 merged)" "$(body "$out")"
run_contains "detached_remote_base_worktree_verified" "| workspace.worktrees | verified | local checkout returned to expected base (detached HEAD $base_tip equals refs/remotes/origin/main-line tip" "$(body "$out")"

# Behavior for unmerged items is unchanged: a detached HEAD on the unmerged
# item tip descends from the base tip but the PR is still open.
repo="$(make_repo detached-open-pr)"
printf 'item\n' > "$repo/item.txt"
git -C "$repo" add item.txt
git -C "$repo" commit -q -m "item change"
git -C "$repo" checkout -q --detach
export MOCK_GH_PR_STATE=OPEN
out="$(detached_self_check "$repo" --pr 17 --expected-base develop)"
run_test "detached_open_pr_exit_one" "1" "$(status_code "$out")"
run_contains "detached_open_pr_branch_discrepancy" "| repository.branch | discrepancy | expected=feature/1202-self-check observed=HEAD | git rev-parse --abbrev-ref HEAD; detached HEAD not accepted as expected base: PR #17 is not merged (state=OPEN) |" "$(body "$out")"
run_contains "detached_open_pr_worktree_discrepancy" "| workspace.worktrees | discrepancy | expected branch feature/1202-self-check not found in worktree list |" "$(body "$out")"

worktree="$(make_detached_after_cleanup detached-behind-base)"
git -C "$worktree" checkout -q --detach "$(git -C "$worktree" rev-parse 'develop^1')"
export MOCK_GH_PR_STATE=MERGED
out="$(detached_self_check "$worktree" --pr 17 --expected-base develop)"
run_test "detached_behind_base_exit_one" "1" "$(status_code "$out")"
run_contains "detached_behind_base_branch_discrepancy" "does not equal or descend from refs/heads/develop tip" "$(body "$out")"
run_contains "detached_behind_base_worktree_discrepancy" "| workspace.worktrees | discrepancy |" "$(body "$out")"

worktree="$(make_detached_after_cleanup detached-state-unavailable)"
export MOCK_GH_PR_STATE=__FAIL__
out="$(detached_self_check "$worktree" --pr 17 --expected-base develop)"
run_test "detached_state_unavailable_exit_one" "1" "$(status_code "$out")"
run_contains "detached_state_unavailable_discrepancy" "detached HEAD not accepted as expected base: PR #17 state unavailable" "$(body "$out")"

worktree="$(make_detached_after_cleanup detached-missing-base)"
export MOCK_GH_PR_STATE=MERGED
out="$(detached_self_check "$worktree" --pr 17 --expected-base no-such-base)"
run_test "detached_missing_base_exit_one" "1" "$(status_code "$out")"
run_contains "detached_missing_base_discrepancy" "expected base no-such-base not found locally" "$(body "$out")"

worktree="$(make_detached_after_cleanup detached-no-pr)"
gh_log="$TMP_ROOT/detached-no-pr-gh.log"
export MOCK_GH_LOG="$gh_log"
: > "$gh_log"
out="$(detached_self_check "$worktree" --expected-base develop --require-ci-green false)"
unset MOCK_GH_LOG
run_test "detached_no_pr_exit_one" "1" "$(status_code "$out")"
run_contains "detached_no_pr_branch_discrepancy" "| repository.branch | discrepancy | expected=feature/1202-self-check observed=HEAD | git rev-parse --abbrev-ref HEAD |" "$(body "$out")"
run_contains "detached_no_pr_worktree_discrepancy" "| workspace.worktrees | discrepancy |" "$(body "$out")"
run_not_contains "detached_no_pr_no_state_read" "--json state" "$(cat "$gh_log")"
unset MOCK_GH_PR_STATE

repo="$(make_repo wrong-base)"
export MOCK_GH_PR_MODE=wrong_base
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --expected-label ready-for-human-review \
  --expected-tracker-status "Development in Review")"
unset MOCK_GH_PR_MODE
run_test "wrong_base_exit_one" "1" "$(status_code "$out")"
run_contains "wrong_base_discrepancy" "| pull_request.base | discrepancy | expected=develop observed=main |" "$(body "$out")"
run_contains "wrong_base_result" "- Result: discrepancy" "$(body "$out")"

repo="$(make_repo missing-label)"
export MOCK_GH_PR_MODE=missing_label
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --expected-label ready-for-human-review)"
unset MOCK_GH_PR_MODE
run_test "missing_label_exit_one" "1" "$(status_code "$out")"
run_contains "missing_label_discrepancy" "| pull_request.label.ready-for-human-review | discrepancy |" "$(body "$out")"

repo="$(make_repo dirty)"
printf 'dirty\n' >> "$repo/README.md"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false)"
run_test "dirty_exit_one" "1" "$(status_code "$out")"
run_contains "dirty_status_discrepancy" "| workspace.status | discrepancy |" "$(body "$out")"

repo="$(make_repo failing-ci)"
export MOCK_GH_PR_MODE=failing_ci
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE
run_test "failing_ci_exit_one" "1" "$(status_code "$out")"
run_contains "failing_ci_discrepancy" "| pull_request.ci | discrepancy | ci:FAILURE |" "$(body "$out")"

repo="$(make_repo stale-ci-success)"
export MOCK_GH_PR_MODE=stale_ci_success
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE
run_test "stale_ci_success_exit_zero" "0" "$(status_code "$out")"
run_contains "stale_ci_success_verified" "| pull_request.ci | verified | ci:SUCCESS |" "$(body "$out")"

repo="$(make_repo changed-file-scope)"
export MOCK_GH_PR_MODE=external_file
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --changed-file-prefix docs/workflow/)"
unset MOCK_GH_PR_MODE
run_test "changed_file_scope_exit_one" "1" "$(status_code "$out")"
run_contains "changed_file_scope_discrepancy" "| pull_request.changed_files | discrepancy | outside_prefix=app/out-of-scope.js |" "$(body "$out")"

repo="$(make_repo invalid-json)"
export MOCK_GH_PR_MODE=invalid_json
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE
run_test "invalid_json_exit_one" "1" "$(status_code "$out")"
run_contains "invalid_json_structured" "| pull_request | unavailable_required | invalid JSON from gh pr view |" "$(body "$out")"

repo="$(make_repo failing-status-context)"
export MOCK_GH_PR_MODE=failing_status_context
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE
run_test "failing_status_context_exit_one" "1" "$(status_code "$out")"
run_contains "failing_status_context_discrepancy" "| pull_request.ci | discrepancy | legacy-ci:FAILURE |" "$(body "$out")"

repo="$(make_repo null-ci)"
export MOCK_GH_PR_MODE=null_ci
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE
run_test "null_ci_exit_zero" "0" "$(status_code "$out")"
run_contains "null_ci_structured" "| pull_request.ci | verified | no checks |" "$(body "$out")"

# Shared fixture: a reviewer config where `bugbot` IS configured. Several
# tests below assert behavior that only engages when the fixture's mock bot
# (authored as `cursor` / `Cursor Bugbot`, bugbot's login and check name) is
# recognized as belonging to a *configured* review platform. Pinning this
# config explicitly via AI_DEV_WORKFLOW_CONFIG_FILE — rather than depending on
# whatever review.on_draft.github / review.on_ready.github this repository
# happens to have committed — is what makes these tests independent of live
# repository configuration (issue #1549).
bugbot_configured_config="$TMP_ROOT/bugbot-configured-workflow.yaml"
cat > "$bugbot_configured_config" <<'YAML'
review:
  on_draft:
    github:
      - pr-agent
  on_ready:
    github:
      - bugbot
YAML

repo="$(make_repo reviewer-check-failure)"
export MOCK_GH_PR_MODE=reviewer_check_failure
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE AI_DEV_WORKFLOW_CONFIG_FILE
run_test "reviewer_check_failure_excluded_exit_zero" "0" "$(status_code "$out")"
run_contains "reviewer_check_failure_excluded" "| pull_request.ci | verified | no checks |" "$(body "$out")"

repo="$(make_repo reviewer-workflow-failure)"
export MOCK_GH_PR_MODE=reviewer_workflow_failure
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE AI_DEV_WORKFLOW_CONFIG_FILE
run_test "reviewer_workflow_failure_excluded_exit_zero" "0" "$(status_code "$out")"
run_contains "reviewer_workflow_failure_excluded" "| pull_request.ci | verified | no checks |" "$(body "$out")"

repo="$(make_repo wrong-head-oid)"
export MOCK_GH_PR_MODE=wrong_head_oid
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE
run_test "wrong_head_oid_exit_one" "1" "$(status_code "$out")"
run_contains "wrong_head_oid_discrepancy" "| repository.head.pr_tip | discrepancy |" "$(body "$out")"

repo="$(make_repo stale-non-clean-summary)"
export MOCK_GH_SUMMARY_MODE=stale_non_clean_summary
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true)"
unset MOCK_GH_SUMMARY_MODE
run_test "stale_non_clean_summary_exit_one" "1" "$(status_code "$out")"
run_contains "stale_non_clean_summary_discrepancy" "| pull_request.review_summary | discrepancy | summary present but not clean/skipped |" "$(body "$out")"

repo="$(make_repo bold-clean-summary)"
bind_local_head_fixture "$repo"
export MOCK_GH_SUMMARY_MODE=bold_clean_summary
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true)"
unset MOCK_GH_SUMMARY_MODE MOCK_GH_PR_MODE MOCK_GH_HEAD_OID
run_test "bold_clean_summary_exit_zero" "0" "$(status_code "$out")"
run_contains "bold_clean_summary_verified" "| pull_request.review_summary | verified | clean_or_skipped |" "$(body "$out")"

repo="$(make_repo optional-summary-fetch-failed)"
export MOCK_GH_SUMMARY_MODE=fetch_failed
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary false)"
unset MOCK_GH_SUMMARY_MODE
run_test "optional_summary_fetch_failed_exit_zero" "0" "$(status_code "$out")"
run_contains "optional_summary_fetch_failed_optional" "| pull_request.review_summary | unavailable_optional |" "$(body "$out")"

local_ai_config="$TMP_ROOT/local-ai-workflow.yaml"
cat > "$local_ai_config" <<'YAML'
review:
  on_draft:
    github:
      - local-ai-reviewer
  on_ready:
    github: []
YAML

no_bugbot_config="$TMP_ROOT/no-bugbot-workflow.yaml"
cat > "$no_bugbot_config" <<'YAML'
review:
  on_draft:
    github:
      - pr-agent
  on_ready:
    github: []
YAML

repo="$(make_repo local-head-verified)"
bind_local_head_fixture "$repo"
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_verified_exit_zero" "0" "$(status_code "$out")"
run_contains "local_head_verified_row" "| pull_request.local_reviewer_head | verified |" "$(body "$out")"

repo="$(make_repo local-head-previous-entry)"
bind_local_head_fixture "$repo"
export MOCK_GH_SUMMARY_MODE=local_head_previous_entry
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_previous_entry_exit_zero" "0" "$(status_code "$out")"
run_contains "local_head_previous_entry_verified" "| pull_request.local_reviewer_head | verified |" "$(body "$out")"

repo="$(make_repo local-head-non-clean-platform-result)"
bind_local_head_fixture "$repo"
export MOCK_GH_SUMMARY_MODE=local_head_non_clean_platform_result
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_non_clean_platform_result_exit_one" "1" "$(status_code "$out")"
run_contains "local_head_non_clean_platform_result_blocks" "| pull_request.local_reviewer_head | unavailable_required | local-ai-reviewer head not recorded |" "$(body "$out")"

repo="$(make_repo local-head-skipped-platform-result)"
bind_local_head_fixture "$repo"
export MOCK_GH_SUMMARY_MODE=local_head_skipped_platform_result
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_skipped_platform_result_exit_one" "1" "$(status_code "$out")"
run_contains "local_head_skipped_platform_result_blocks" "| pull_request.local_reviewer_head | unavailable_required | local-ai-reviewer head not recorded |" "$(body "$out")"

repo="$(make_repo local-head-later-non-clean-platform-result)"
bind_local_head_fixture "$repo"
export MOCK_GH_SUMMARY_MODE=local_head_later_non_clean_platform_result
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_later_non_clean_platform_result_exit_one" "1" "$(status_code "$out")"
run_contains "local_head_later_non_clean_platform_result_blocks" "| pull_request.local_reviewer_head | unavailable_required | local-ai-reviewer head not recorded |" "$(body "$out")"

# #2116: a human override of local-ai-reviewer counts only with a live,
# current-head marker from a write-access author.
for _ho_case in valid old_head no_write; do
  repo="$(make_repo "local-head-human-override-${_ho_case}")"
  bind_local_head_fixture "$repo"
  export MOCK_GH_SUMMARY_MODE=local_head_human_override
  unset MOCK_GH_OVERRIDE_HEAD MOCK_GH_OVERRIDE_PERMISSION
  case "$_ho_case" in
    old_head) export MOCK_GH_OVERRIDE_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb ;;
    no_write) export MOCK_GH_OVERRIDE_PERMISSION=read ;;
  esac
  export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
  out="$(self_check_output \
    --repo-root "$repo" \
    --issue 1648 \
    --branch feature/1202-self-check \
    --stage implementation \
    --worktree-path "$repo" \
    --pr 17 \
    --expected-base develop \
    --require-review-summary true \
    --require-ci-green false)"
  if [ "$_ho_case" = valid ]; then
    run_test "2116_human_override_valid_exit_zero" "0" "$(status_code "$out")"
    run_contains "2116_human_override_valid_verified" "| pull_request.local_reviewer_head | verified | human override by @maintainer matches live headRefOid" "$(body "$out")"
  else
    run_test "2116_human_override_${_ho_case}_exit_one" "1" "$(status_code "$out")"
    run_contains "2116_human_override_${_ho_case}_discrepancy" "| pull_request.local_reviewer_head | discrepancy | ledger records a human override but no valid live override marker" "$(body "$out")"
  fi
done
unset _ho_case MOCK_GH_OVERRIDE_HEAD MOCK_GH_OVERRIDE_PERMISSION

repo="$(make_repo local-head-missing-platform-results)"
bind_local_head_fixture "$repo"
export MOCK_GH_SUMMARY_MODE=local_head_missing_platform_results
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_missing_platform_results_exit_one" "1" "$(status_code "$out")"
run_contains "local_head_missing_platform_results_blocks" "| pull_request.local_reviewer_head | unavailable_required | local-ai-reviewer head not recorded |" "$(body "$out")"

repo="$(make_repo local-head-stale)"
export MOCK_GH_PR_MODE=local_head_live
export MOCK_GH_SUMMARY_MODE=local_head_stale
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_stale_exit_one" "1" "$(status_code "$out")"
run_contains "local_head_stale_discrepancy" "| pull_request.local_reviewer_head | discrepancy |" "$(body "$out")"

repo="$(make_repo local-head-pre-field)"
export MOCK_GH_PR_MODE=local_head_live
export MOCK_GH_SUMMARY_MODE=local_head_pre_field
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_pre_field_exit_one" "1" "$(status_code "$out")"
run_contains "local_head_pre_field_unavailable" "| pull_request.local_reviewer_head | unavailable_required | pre-field ledger entry |" "$(body "$out")"

repo="$(make_repo local-head-unreadable)"
export MOCK_GH_PR_MODE=local_head_live
export MOCK_GH_SUMMARY_MODE=local_head_unreadable
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_test "local_head_unreadable_exit_one" "1" "$(status_code "$out")"
run_contains "local_head_unreadable_unavailable" "| pull_request.local_reviewer_head | unavailable_required | ledger unreadable |" "$(body "$out")"

repo="$(make_repo local-head-not-configured)"
export MOCK_GH_PR_MODE=local_head_live
export MOCK_GH_SUMMARY_MODE=local_head_verified
export AI_DEV_WORKFLOW_CONFIG_FILE="$no_bugbot_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false)"
run_contains "local_head_not_configured_optional" "| pull_request.local_reviewer_head | unavailable_optional | local-ai-reviewer not configured |" "$(body "$out")"

repo="$(make_repo local-head-not-required)"
export MOCK_GH_PR_MODE=local_head_live
export MOCK_GH_SUMMARY_MODE=local_head_stale
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1648 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary false \
  --require-ci-green false)"
run_contains "local_head_not_required_optional" "| pull_request.local_reviewer_head | unavailable_optional | not claimed |" "$(body "$out")"
unset MOCK_GH_PR_MODE MOCK_GH_SUMMARY_MODE AI_DEV_WORKFLOW_CONFIG_FILE

repo="$(make_repo unconfigured-reviewer-check-failure)"
no_bugbot_config="$TMP_ROOT/no-bugbot-workflow.yaml"
cat > "$no_bugbot_config" <<'YAML'
review:
  on_draft:
    github:
      - pr-agent
  on_ready:
    github: []
YAML
export MOCK_GH_PR_MODE=reviewer_check_failure
export AI_DEV_WORKFLOW_CONFIG_FILE="$no_bugbot_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop)"
unset MOCK_GH_PR_MODE AI_DEV_WORKFLOW_CONFIG_FILE
run_test "unconfigured_reviewer_check_failure_exit_one" "1" "$(status_code "$out")"
run_contains "unconfigured_reviewer_check_failure_blocks_ci" "| pull_request.ci | discrepancy | Cursor Bugbot:FAILURE |" "$(body "$out")"

repo="$(make_repo non-clean-summary)"
export MOCK_GH_PR_MODE=non_clean_summary
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-ci-green false)"
unset MOCK_GH_PR_MODE
run_test "non_clean_summary_optional_exit_zero" "0" "$(status_code "$out")"
run_contains "non_clean_summary_observed" "| pull_request.review_summary | verified | non_clean_summary_observed |" "$(body "$out")"

repo="$(make_repo addressed-thread)"
bind_local_head_fixture "$repo"
export MOCK_GH_THREAD_MODE=addressed
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_THREAD_MODE AI_DEV_WORKFLOW_CONFIG_FILE MOCK_GH_HEAD_OID MOCK_GH_PR_MODE MOCK_GH_SUMMARY_MODE
run_test "addressed_thread_exit_zero" "0" "$(status_code "$out")"
run_contains "addressed_thread_verified" "| pull_request.review_threads | verified | unresolved=0 |" "$(body "$out")"

repo="$(make_repo human-thread)"
bind_local_head_fixture "$repo"
export MOCK_GH_THREAD_MODE=human
export BUGBOT_BOT_LOGIN=cursor
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_THREAD_MODE BUGBOT_BOT_LOGIN MOCK_GH_HEAD_OID MOCK_GH_PR_MODE MOCK_GH_SUMMARY_MODE
run_test "human_thread_exit_zero" "0" "$(status_code "$out")"
run_contains "human_thread_ignored" "| pull_request.review_threads | verified | unresolved=0 |" "$(body "$out")"

repo="$(make_repo non-thread-platform-logins)"
non_thread_platforms_config="$TMP_ROOT/non-thread-platforms-workflow.yaml"
cat > "$non_thread_platforms_config" <<'YAML'
review:
  on_draft:
    github:
      - pr-agent
  on_ready:
    github:
      - haystack
YAML
export AI_DEV_WORKFLOW_CONFIG_FILE="$non_thread_platforms_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset AI_DEV_WORKFLOW_CONFIG_FILE
run_test "non_thread_platform_logins_exit_zero" "0" "$(status_code "$out")"
run_contains "non_thread_platform_logins_not_applicable" "| pull_request.review_threads | not_applicable |" "$(body "$out")"

repo="$(make_repo no-thread-bot-logins)"
no_thread_bots_config="$TMP_ROOT/no-thread-bots-workflow.yaml"
cat > "$no_thread_bots_config" <<'YAML'
review:
  on_draft:
    github:
      - custom-reviewer
  on_ready:
    github: []
YAML
export AI_DEV_WORKFLOW_CONFIG_FILE="$no_thread_bots_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset AI_DEV_WORKFLOW_CONFIG_FILE
run_test "no_thread_bot_logins_exit_one" "1" "$(status_code "$out")"
run_contains "no_thread_bot_logins_unavailable" "| pull_request.review_threads | unavailable_required | no configured bot logins |" "$(body "$out")"

repo="$(make_repo local_reviewer_only)"
bind_local_head_fixture "$repo"
local_reviewer_only_config="$TMP_ROOT/local_reviewer_only-workflow.yaml"
cat > "$local_reviewer_only_config" <<'YAML'
review:
  on_draft:
    github:
      - local-ai-reviewer
  on_ready:
    github: []
YAML
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_reviewer_only_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false \
  --require-review-threads true)"
unset AI_DEV_WORKFLOW_CONFIG_FILE MOCK_GH_HEAD_OID MOCK_GH_PR_MODE MOCK_GH_SUMMARY_MODE
run_test "local_reviewer_only_exit" "0" "$(status_code "$out")"
run_contains "local_reviewer_only_row" "| pull_request.review_threads | not_applicable |" "$(body "$out")"

repo="$(make_repo pr_agent_local_reviewer)"
bind_local_head_fixture "$repo"
pr_agent_local_reviewer_config="$TMP_ROOT/pr_agent_local_reviewer-workflow.yaml"
cat > "$pr_agent_local_reviewer_config" <<'YAML'
review:
  on_draft:
    github:
      - pr-agent
      - local-ai-reviewer
  on_ready:
    github: []
YAML
export AI_DEV_WORKFLOW_CONFIG_FILE="$pr_agent_local_reviewer_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-summary true \
  --require-ci-green false \
  --require-review-threads true)"
unset AI_DEV_WORKFLOW_CONFIG_FILE MOCK_GH_HEAD_OID MOCK_GH_PR_MODE MOCK_GH_SUMMARY_MODE
run_test "pr_agent_local_reviewer_exit" "0" "$(status_code "$out")"
run_contains "pr_agent_local_reviewer_row" "| pull_request.review_threads | not_applicable |" "$(body "$out")"

repo="$(make_repo local_reviewer_custom_mixed)"
local_reviewer_custom_mixed_config="$TMP_ROOT/local_reviewer_custom_mixed-workflow.yaml"
cat > "$local_reviewer_custom_mixed_config" <<'YAML'
review:
  on_draft:
    github:
      - local-ai-reviewer
      - custom-reviewer
  on_ready:
    github: []
YAML
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_reviewer_custom_mixed_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset AI_DEV_WORKFLOW_CONFIG_FILE
run_test "local_reviewer_custom_mixed_exit" "1" "$(status_code "$out")"
run_contains "local_reviewer_custom_mixed_row" "| pull_request.review_threads | unavailable_required | no configured bot logins |" "$(body "$out")"

repo="$(make_repo graphql-thread-fetch-failed)"
export MOCK_GH_THREAD_MODE=fetch_failed
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_THREAD_MODE AI_DEV_WORKFLOW_CONFIG_FILE
run_test "graphql_thread_fetch_failed_exit_one" "1" "$(status_code "$out")"
run_contains "graphql_thread_fetch_failed_unavailable" "| pull_request.review_threads | unavailable_required |" "$(body "$out")"
run_contains "graphql_thread_fetch_failed_overall" "- Result: unavailable_required" "$(body "$out")"

repo="$(make_repo unresolved-thread)"
export MOCK_GH_THREAD_MODE=unresolved
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_THREAD_MODE AI_DEV_WORKFLOW_CONFIG_FILE
run_test "unresolved_thread_exit_one" "1" "$(status_code "$out")"
run_contains "unresolved_thread_discrepancy" "| pull_request.review_threads | discrepancy | unresolved=1 graph=1 rest=0 |" "$(body "$out")"

repo="$(make_repo rest-unreplied-thread)"
export MOCK_GH_REST_THREAD_MODE=unreplied
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_REST_THREAD_MODE AI_DEV_WORKFLOW_CONFIG_FILE
run_test "rest_unreplied_thread_exit_one" "1" "$(status_code "$out")"
run_contains "rest_unreplied_thread_discrepancy" "| pull_request.review_threads | discrepancy | unresolved=1 graph=0 rest=1 |" "$(body "$out")"

repo="$(make_repo graph-rest-same-thread)"
export MOCK_GH_THREAD_MODE=unresolved
export MOCK_GH_REST_THREAD_MODE=unreplied
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_THREAD_MODE MOCK_GH_REST_THREAD_MODE AI_DEV_WORKFLOW_CONFIG_FILE
run_test "graph_rest_same_thread_exit_one" "1" "$(status_code "$out")"
run_contains "graph_rest_same_thread_not_double_counted" "| pull_request.review_threads | discrepancy | unresolved=1 graph=1 rest=0 |" "$(body "$out")"

repo="$(make_repo paginated-thread)"
export MOCK_GH_THREAD_MODE=paginated
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_THREAD_MODE AI_DEV_WORKFLOW_CONFIG_FILE
run_test "paginated_thread_exit_one" "1" "$(status_code "$out")"
run_contains "paginated_thread_discrepancy" "| pull_request.review_threads | discrepancy | unresolved=1 graph=1 rest=0 |" "$(body "$out")"

# Regression guard (issue #1549): thread and CI-check-exclusion detection
# must depend only on whether `bugbot` itself is configured, never on the
# ambient repository config or on what else happens to be configured
# alongside it. Prove both directions with the same fixture thread: (a) an
# unrelated/irrelevant platform set that still includes bugbot still detects
# the thread; (b) an explicitly empty config does not detect it. If this
# coupling regresses again — e.g. a future edit drops the
# AI_DEV_WORKFLOW_CONFIG_FILE pin from the tests above — this pair keeps
# failing (or silently passing for the wrong reason) independent of whatever
# review.on_draft.github / review.on_ready.github this repository commits.
alt_bugbot_config="$TMP_ROOT/alt-bugbot-workflow.yaml"
cat > "$alt_bugbot_config" <<'YAML'
review:
  on_draft:
    github:
      - some-unrelated-platform
  on_ready:
    github:
      - another-unrelated-platform
      - bugbot
YAML

repo="$(make_repo unresolved-thread-alt-config)"
export MOCK_GH_THREAD_MODE=unresolved
export AI_DEV_WORKFLOW_CONFIG_FILE="$alt_bugbot_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_THREAD_MODE AI_DEV_WORKFLOW_CONFIG_FILE WORKFLOW_SELF_CHECK_TRACKER_STATUS
run_test "unresolved_thread_alt_config_exit_one" "1" "$(status_code "$out")"
run_contains "unresolved_thread_alt_config_discrepancy" "| pull_request.review_threads | discrepancy | unresolved=1 graph=1 rest=0 |" "$(body "$out")"

empty_review_config="$TMP_ROOT/empty-review-workflow.yaml"
cat > "$empty_review_config" <<'YAML'
review:
  on_draft:
    github: []
  on_ready:
    github: []
YAML

repo="$(make_repo unresolved-thread-empty-config)"
export MOCK_GH_THREAD_MODE=unresolved
export AI_DEV_WORKFLOW_CONFIG_FILE="$empty_review_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --pr 17 \
  --expected-base develop \
  --require-review-threads true)"
unset MOCK_GH_THREAD_MODE AI_DEV_WORKFLOW_CONFIG_FILE WORKFLOW_SELF_CHECK_TRACKER_STATUS
run_test "unresolved_thread_empty_config_exit_one" "1" "$(status_code "$out")"
run_contains "unresolved_thread_empty_config_unavailable" "| pull_request.review_threads | unavailable_required | no configured bot logins |" "$(body "$out")"

# BEGIN stderr-separation cases
# Issues #2336 and #1870: stderr from a read that succeeds must not reach the
# value that is parsed or compared; stderr from a read that fails is evidence.
# No WORKFLOW_TARGET_GITHUB_REPO here, so the repository slug is also read from
# gh, and no WORKFLOW_SELF_CHECK_TRACKER_STATUS in the tracker cases, so the
# status comes from workflow-lib.sh.
stderr_check() {
  self_check_output \
    --repo-root "$repo" \
    --issue 1202 \
    --branch feature/1202-self-check \
    --stage implementation \
    --worktree-path "$repo" \
    --expected-base develop \
    "$@"
}

repo="$(make_repo gh-stderr-hint)"
bind_local_head_fixture "$repo"
export MOCK_GH_STDERR_HINT=1
export AI_DEV_WORKFLOW_CONFIG_FILE="$bugbot_configured_config"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="Development in Review"
out="$(stderr_check --pr 17 --require-review-summary true --require-review-threads true --followup 1895=deferred)"
run_test "gh_stderr_hint_exit_zero" "0" "$(status_code "$out")"
run_contains "gh_stderr_hint_result" "- Result: verified" "$(body "$out")"
run_contains "gh_stderr_hint_pr_head" "| pull_request.head | verified | feature/1202-self-check |" "$(body "$out")"
run_contains "gh_stderr_hint_review_summary" "| pull_request.review_summary | verified | clean_or_skipped |" "$(body "$out")"
run_contains "gh_stderr_hint_review_threads" "| pull_request.review_threads | verified | unresolved=0 |" "$(body "$out")"
run_contains "gh_stderr_hint_followup" "| followup.#1895 | verified |" "$(body "$out")"
run_not_contains "gh_stderr_hint_not_in_output" "gh event listen" "$(body "$out")"

export MOCK_GH_PR_MODE=invalid_json
out="$(stderr_check --pr 17)"
run_test "gh_stderr_hint_invalid_json_exit_one" "1" "$(status_code "$out")"
run_contains "gh_stderr_hint_invalid_json_row" "| pull_request | unavailable_required | invalid JSON from gh pr view |" "$(body "$out")"

export MOCK_GH_PR_MODE=fetch_failed
out="$(stderr_check --pr 17)"
run_test "gh_pr_read_failed_exit_one" "1" "$(status_code "$out")"
run_contains "gh_pr_read_failed_row" "| pull_request | unavailable_required |" "$(body "$out")"
run_contains "gh_pr_read_failed_stderr_evidence" "pull request read failed" "$(body "$out")"
bind_local_head_fixture "$repo"

export MOCK_GH_THREAD_MODE=fetch_failed
out="$(stderr_check --pr 17 --require-review-threads true)"
run_contains "gh_thread_read_failed_stderr_evidence" "graphql unavailable | gh api graphql reviewThreads |" "$(body "$out")"
unset MOCK_GH_THREAD_MODE MOCK_GH_HEAD_OID MOCK_GH_PR_MODE MOCK_GH_SUMMARY_MODE

worktree="$(make_detached_after_cleanup gh-stderr-hint-detached)"
export MOCK_GH_PR_STATE=MERGED
out="$(detached_self_check "$worktree" --pr 17 --expected-base develop)"
run_test "gh_stderr_hint_detached_exit_zero" "0" "$(status_code "$out")"
run_contains "gh_stderr_hint_detached_branch" "| repository.branch | verified | HEAD |" "$(body "$out")"
unset MOCK_GH_PR_STATE MOCK_GH_STDERR_HINT AI_DEV_WORKFLOW_CONFIG_FILE WORKFLOW_SELF_CHECK_TRACKER_STATUS

tracker_config="$TMP_ROOT/tracker-workflow.yaml"
cat > "$tracker_config" <<'YAML'
issue_tracker:
  provider: github_projects
  project_number: 1
YAML
repo="$(make_repo tracker-stderr)"
export AI_DEV_WORKFLOW_CONFIG_FILE="$tracker_config"
export GITHUB_PROJECT_OWNER=example
export MOCK_GH_TRACKER_MODE=missing_type
out="$(stderr_check --tracker-required true --expected-tracker-status "Development in Review")"
run_test "tracker_stderr_warning_exit_zero" "0" "$(status_code "$out")"
run_contains "tracker_stderr_warning_verified" "| tracker.status | verified | Development in Review | get_tracker_status_for_issue 1202 |" "$(body "$out")"

out="$(stderr_check --tracker-required true --expected-tracker-status "Plan Ready")"
run_test "tracker_stderr_wrong_status_exit_one" "1" "$(status_code "$out")"
run_contains "tracker_stderr_wrong_status_discrepancy" "| tracker.status | discrepancy | expected=Plan Ready observed=Development in Review |" "$(body "$out")"
run_contains "tracker_stderr_wrong_status_evidence" "stderr: Warning: project item for issue #1202 has no Type value" "$(body "$out")"

export MOCK_GH_TRACKER_MODE=fetch_failed
out="$(stderr_check --tracker-required true --expected-tracker-status "Development in Review")"
run_test "tracker_read_failed_exit_one" "1" "$(status_code "$out")"
run_contains "tracker_read_failed_unavailable" "| tracker.status | unavailable_required | no status returned |" "$(body "$out")"
run_contains "tracker_read_failed_evidence" "tracker graphql unavailable" "$(body "$out")"
out="$(stderr_check --tracker-required false)"
run_contains "tracker_read_failed_optional" "| tracker.status | unavailable_optional | not claimed |" "$(body "$out")"
unset MOCK_GH_TRACKER_MODE GITHUB_PROJECT_OWNER AI_DEV_WORKFLOW_CONFIG_FILE
# END stderr-separation cases

repo="$(make_repo tracker-required)"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="__FAIL__"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --tracker-required true)"
run_test "tracker_required_exit_one" "1" "$(status_code "$out")"
run_contains "tracker_required_unavailable" "| tracker.status | unavailable_required |" "$(body "$out")"
run_contains "tracker_required_overall_unavailable" "- Result: unavailable_required" "$(body "$out")"
unset WORKFLOW_SELF_CHECK_TRACKER_STATUS

repo="$(make_repo tracker-deferred)"
export WORKFLOW_SELF_CHECK_TRACKER_STATUS="TRACKER_ACTION_REQUIRED=read_status issue=1202"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --tracker-required true)"
run_test "tracker_deferred_required_exit_one" "1" "$(status_code "$out")"
run_contains "tracker_deferred_required" "| tracker.status | unavailable_required | TRACKER_ACTION_REQUIRED=read_status issue=1202 |" "$(body "$out")"
unset WORKFLOW_SELF_CHECK_TRACKER_STATUS

repo="$(make_repo optional-claim)"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --claim "browser|false|")"
run_test "optional_claim_exit_zero" "0" "$(status_code "$out")"
run_contains "optional_claim_unavailable" "| external.browser | unavailable_optional |" "$(body "$out")"

repo="$(make_repo pipe-claim)"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --claim "runtime|true|observed left | observed right")"
run_test "pipe_claim_exit_zero" "0" "$(status_code "$out")"
run_contains "pipe_claim_preserves_evidence" "| external.runtime | verified | observed left \\| observed right |" "$(body "$out")"

repo="$(make_repo required-claim)"
out="$(self_check_output \
  --repo-root "$repo" \
  --issue 1202 \
  --branch feature/1202-self-check \
  --stage implementation \
  --worktree-path "$repo" \
  --require-ci-green false \
  --claim "runtime|true|")"
run_test "required_claim_exit_one" "1" "$(status_code "$out")"
run_contains "required_claim_unavailable" "| external.runtime | unavailable_required | missing evidence |" "$(body "$out")"

# #2124: feed the production loop decision into the completion self-check.
# Fabricated ledger only; never read a real repository's private config.
repo="$(make_repo small-findings-completion)"
bind_local_head_fixture "$repo"
export AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config"
export MOCK_GH_SUMMARY_MODE=small_findings_evidence
export MOCK_GH_LEDGER_FILE="$TMP_ROOT/small-findings-ledger.json"
(
  HARNESS_MODE=1 source "$REPO_ROOT/scripts/development-workflow/pr-review-loop.sh"
  h="$MOCK_GH_HEAD_OID"
  entry="$(jq -nc --arg h "$h" '{
    iteration:1, classification_head:$h, head_sha:$h,
    result:"needs_fixes", reason:"blocking_feedback", blocking_count:1,
    small_findings_only:true, small_findings_stop:false,
    small_findings_rounds:1, small_findings_required_rounds:2,
    small_findings_paths:["CHANGELOG.md"], unresolved_thread_count:0,
    contributing_platforms:["local-ai-reviewer"],
    platform_results:[{platform:"local-ai-reviewer",result:"needs_fixes",raw_result:"needs_fixes"}],
    reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$h,state:"current"}]
  }')"
  prior="$(jq -nc --argjson e "$entry" '{schema:"reviewer_loop_history.v1",entries:[$e]}')"
  summary="$(printf '<!-- reviewer-loop-history:v1 -->\n```json\n%s\n```\n' "$prior")"
  decision="$(printf '%s\n' '{"path":"CHANGELOG.md","platform":"local-ai-reviewer","body":"cosmetic typo"}' \
    | reviewer_loop_evaluate_small_findings_terminal "$summary" "$h" 2 0 "local-ai-reviewer:$h")"
  jq -n --argjson e "$entry" --argjson d "$decision" '{schema:"reviewer_loop_history.v1",
    entries:[$e, ($e + $d + {iteration:2})]}' > "$MOCK_GH_LEDGER_FILE"
)
valid_small_ledger="$(cat "$MOCK_GH_LEDGER_FILE")"
run_test "small_findings_loop_result" "clean" "$(jq -r '.entries[-1].result' "$MOCK_GH_LEDGER_FILE")"
run_test "small_findings_loop_reason" "small_findings_terminal" "$(jq -r '.entries[-1].reason' "$MOCK_GH_LEDGER_FILE")"

small_completion_check() {
  self_check_output --repo-root "$repo" --issue 2124 \
    --branch feature/1202-self-check --stage implementation --worktree-path "$repo" \
    --pr 17 --expected-base develop --require-review-summary true \
    --require-review-threads true --require-ci-green true
}
out="$(small_completion_check)"
run_test "small_findings_completion_accepts" "0" "$(status_code "$out")"
run_contains "small_findings_preserves_verdict_diagnostic" "local verdict remains needs_fixes" "$(body "$out")"
run_test "small_findings_ledger_unchanged" "$valid_small_ledger" "$(cat "$MOCK_GH_LEDGER_FILE")"

# Planted violations: retain aggregate clean but remove one owed piece of proof.
while IFS='|' read -r name mutation; do
  [ -n "$name" ] || continue
  printf '%s\n' "$valid_small_ledger" | jq "$mutation" > "$MOCK_GH_LEDGER_FILE"
  out="$(small_completion_check)"
  run_test "small_findings_${name}_blocked" "1" "$(status_code "$out")"
  run_contains "small_findings_${name}_actionable" "rerun reviewer loop on current head" "$(body "$out")"
done <<'CASES'
missing_prior|.entries = [.entries[-1]]
wrong_schema|.schema = "unknown"
missing_threshold|del(.entries[-1].small_findings_required_rounds)
invalid_threshold|.entries[-1].small_findings_required_rounds = "2"
invalid_round_count|.entries[-1].small_findings_rounds = "2"
insufficient_rounds|.entries[-1].small_findings_rounds = 1
stale_prior|.entries[0].classification_head = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
stale_contributor|.entries[0].reviewed_heads[0].reviewed_head = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
missing_contributors|.entries[0].contributing_platforms = []
unknown_head|.entries[-1].reviewed_heads[0].reviewed_head = "unknown-head"
missing_head|del(.entries[-1].reviewed_heads)
non_small|.entries[0].small_findings_only = false
missing_stop|.entries[-1].small_findings_stop = false
unresolved_threads|.entries[-1].unresolved_thread_count = 1
local_skipped|.entries[-1].platform_results[0].result = "skipped"
later_local_block|.entries += [(.entries[-1] + {result:"needs_fixes",reason:"small_findings_terminal",small_findings_stop:false})]
CASES
printf '%s\n' "$valid_small_ledger" > "$MOCK_GH_LEDGER_FILE"
export MOCK_GH_PR_MODE=local_head_dynamic_ci_failure
out="$(small_completion_check)"
run_test "small_findings_ci_still_blocks" "1" "$(status_code "$out")"
run_contains "small_findings_ci_failure_observed" "| pull_request.ci | discrepancy |" "$(body "$out")"
run_contains "small_findings_ci_independent_of_head" "local verdict remains needs_fixes" "$(body "$out")"
bind_local_head_fixture "$repo"
export MOCK_GH_SUMMARY_MODE=small_findings_evidence
out="$(small_completion_check)"
run_test "small_findings_restored_proof_passes" "0" "$(status_code "$out")"
unset MOCK_GH_LEDGER_FILE

# #2344: human deferrals of local-ai-reviewer findings. A gh layer serves the
# loop summary, the live markers and the follow-ups; the rest goes to the stub.
fd_bin="$TMP_ROOT/fd-bin"
mkdir -p "$fd_bin"
cat > "$fd_bin/gh" <<'FD_GH'
#!/usr/bin/env bash
case "$*" in
  *"/issues/17/comments"*"--slurp"*|*"--slurp"*"/issues/17/comments"*)
    [ "${FD_FAIL:-}" != comments ] || exit 1
    jq -s . "$FD_COMMENTS" ;;
  *"/issues/17/comments"*)
    filter="${*: -1}"
    jq -c "$filter" "$FD_COMMENTS" ;;
  *HeadRefForcePushedEvent*) jq -n --arg head "$MOCK_GH_HEAD_OID" '[{data:{repository:{pullRequest:{timelineItems:{nodes:(
      [{__typename:"PullRequestCommit",commit:{oid:$head}}] + [range(1; 9) | {__typename:"IssueComment",databaseId:.}])}}}}}]' ;;
  *"/collaborators/maintainer/permission"*) printf 'write\n' ;;
  "issue view "*)
    printf '%s\n' "$*" >> "$FD_ISSUE_LOG"
    [ "${FD_ISSUE_STATE:-OPEN}" != FAIL ] || { echo 'issue read failed' >&2; exit 1; }
    printf '%s\n' "${FD_ISSUE_STATE:-OPEN}" ;;
  "pr view "*"--jq"*) printf '%s\n' "${FD_PR_TEXT:-Closes #2124}" ;;
  *) exec "$FD_NEXT_GH" "$@" ;;
esac
FD_GH
chmod +x "$fd_bin/gh"
FD_NEXT_GH="$(command -v gh)"
export FD_NEXT_GH FD_COMMENTS="$TMP_ROOT/fd-comments.json" FD_ISSUE_LOG="$TMP_ROOT/fd-issues.log"
# fd_ledger <result> <findings> <follow-up>...: one deferral per follow-up.
fd_ledger() {
  local result="$1" count="$2"
  shift 2
  jq -cn --arg head "$MOCK_GH_HEAD_OID" --arg result "$result" --argjson n "$count" '
    def id($i): "lf-" + ("\($i)" * 16);
    {schema:"reviewer_loop_history.v1",entries:[{iteration:1,result:$result,
      reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$head,state:"current"}],
      platform_results:[{platform:"local-ai-reviewer",result:$result,raw_reason:"finding_deferral",
        blocking_findings:{reported:$n,listed:$n,items:[range(1; $n + 1) | {id:id(.),deferrable:true,why:""}]},
        finding_deferrals:[$ARGS.positional | to_entries[] | {finding:id(.key + 1),by:"maintainer",reason:"Tracked",
          follow_up:.value,comment_id:(.key + 1),comment_url:"https://example.test/",created_at:"2026-01-01T00:00:01Z"}]}]}]}' --args "$@"
}
fd_publish() { # <ledger> [ids of the deferrals whose marker is still there]
  jq -n --argjson ledger "$1" --arg live "${2:-1 2 3 4 5 6 7 8}" --arg head "$MOCK_GH_HEAD_OID" '
    ($live | split(" ") | map(select(length > 0) | tonumber)) as $live
    | [{id:90,user:{login:"loop-runner",type:"User"},created_at:"2026-01-01T00:01:00Z",updated_at:"2026-01-01T00:01:00Z",
        body:("### Automated Reviewer Loop Summary\n\n**Result:** clean\n\n<!-- reviewer-loop-history:v1 -->\n```json\n" + ($ledger | tojson)
          + "\n```\n\n*Posted automatically by `pr-review-loop.sh`.*")}]
      + [$ledger.entries[].platform_results[].finding_deferrals[]? | select(.comment_id as $id | $live | index($id) != null)
         | {id:.comment_id,user:{login:.by,type:"User"},created_at,updated_at:.created_at,
            body:("<!-- reviewer-finding-deferral:v1 " + ({platform:"local-ai-reviewer",head:$head,finding,follow_up,reason} | tojson) + " -->")}]' > "$FD_COMMENTS"
}
fd_check() { : > "$FD_ISSUE_LOG"; out="$(PATH="$fd_bin:$PATH" small_completion_check_with "$@")"; }
small_completion_check_with() {
  self_check_output --repo-root "$repo" --issue 2124 \
    --branch feature/1202-self-check --stage implementation --worktree-path "$repo" \
    --pr 17 --expected-base develop --require-review-summary true \
    --require-review-threads true --require-ci-green true "$@"
}
fd_head_row="| pull_request.local_reviewer_head |"
unset MOCK_GH_SUMMARY_MODE
fd_publish "$(fd_ledger clean 1 '#7')"
fd_check
run_test "2344_covered_exit_zero" 0 "$(status_code "$out")"
run_contains "2344_covered_names_finding" "$fd_head_row verified | ledger head matches live headRefOid; deferred by a human: lf-1111111111111111 to #7 |" "$(body "$out")"
run_contains "2344_followup_reported_without_flag" "| followup.#7 | verified | deferred to future PR; open; not closed by PR" "$(body "$out")"
fd_check --followup 7=deferred
run_test "2344_followup_listed_twice_one_row" 1 "$(grep -c '^| followup\.' <<< "$(body "$out")")"
fd_check --followup 7=fixed
run_test "2344_followup_declared_fixed_exit_one" 1 "$(status_code "$out")"
run_contains "2344_followup_declared_fixed_row" "| followup.#7 | discrepancy | declared fixed, but a human deferral moved a reviewer finding to it |" "$(body "$out")"
FD_FAIL=comments fd_check
run_contains "2344_unreadable_refuses" "$fd_head_row unavailable_required | the finding deferrals of the local verdict are unreadable |" "$(body "$out")"
fd_publish "$(fd_ledger clean 1 '#7')" " "
fd_check
run_test "2344_withdrawn_exit_one" 1 "$(status_code "$out")"
run_contains "2344_withdrawn_refuses" "$fd_head_row discrepancy | a human deferral this verdict depends on is no longer valid" "$(body "$out")"
fd_publish "$(fd_ledger needs_fixes 2 '#7')"
fd_check
run_test "2344_one_of_two_deferred_not_verified" 0 "$(grep -cF "$fd_head_row verified" <<< "$out" || true)"
run_contains "2344_one_of_two_deferred_row" "$fd_head_row unavailable_required | local-ai-reviewer head not recorded |" "$(body "$out")"
fd_publish "$(fd_ledger clean 0 | jq -c 'del(.entries[].platform_results[] | .finding_deferrals, .blocking_findings, .raw_reason)')"
fd_check
run_contains "2344_independent_unchanged" "$fd_head_row verified | ledger head matches live headRefOid | " "$(body "$out")"
run_test "2344_independent_no_followup_rows" 0 "$(grep -c '^| followup\.' <<< "$out" || true)"

# A small-findings stop that also rests on one deferral.
fd_small="$(jq -c --argjson verdict "$(fd_ledger needs_fixes 2 '#7' | jq '.entries[0].platform_results[0] | del(.result)')" '
  .entries |= map(.platform_results |= map(. + $verdict))' <<< "$valid_small_ledger")"
fd_publish "$fd_small"
fd_check
run_test "2344_small_findings_with_deferral_exit_zero" 0 "$(status_code "$out")"
run_contains "2344_small_findings_with_deferral" "local verdict remains needs_fixes; deferred by a human: lf-1111111111111111 to #7" "$(body "$out")"
fd_publish "$fd_small" " "
fd_check
run_contains "2344_small_findings_cannot_hide_withdrawal" "$fd_head_row discrepancy | a human deferral this verdict depends on is no longer valid" "$(body "$out")"

# Every follow-up form: open, closed, unreadable, and closed by this PR. The
# pull request and the tracker live in the repository the stub reports.
fd_own="$(PATH="$fd_bin:$PATH" gh repo view --json nameWithOwner --jq .nameWithOwner)"
fd_forms() { fd_publish "$(fd_ledger clean 6 '#7' "$fd_own#8" "https://github.com/$fd_own/issues/9/" 'Other/Repo#11' 'https://github.com/other/repo/issues/12/' 'ENG-123')"; }
fd_forms
fd_check --followup-observed-state "ENG-123=In Progress"
run_test "2344_forms_open_exit_zero" 0 "$(status_code "$out")"
for fd_row in '#7' '#8' '#9' 'other/repo#11' 'other/repo#12' ENG-123; do
  run_contains "2344_form_open: $fd_row" "| followup.$fd_row | verified |" "$(body "$out")"
done
run_test "2344_form_reads_other_repository" 2 "$(grep -c '^issue view 1[12] --repo other/repo ' "$FD_ISSUE_LOG")"
FD_ISSUE_STATE=CLOSED fd_check --followup-observed-state "ENG-123=Done"
run_test "2344_forms_closed_are_discrepancies" 6 "$(grep -c '^| followup\..* | discrepancy | deferred but ' <<< "$out")"
FD_ISSUE_STATE=FAIL fd_check
run_test "2344_forms_unreadable_are_unavailable" 6 "$(grep -c '^| followup\..* | unavailable_required |' <<< "$out")"
FD_PR_TEXT="Closes https://github.com/$fd_own/issues/7
Fixes #8, closes $fd_own#9
Resolves other/repo#11 and closes https://github.com/Other/repo/issues/12
Fixes ENG-123" fd_check --followup-observed-state "ENG-123=In Progress"
run_test "2344_forms_closed_by_pr_are_discrepancies" 6 "$(grep -c '^| followup\..* | discrepancy | deferred but PR title' <<< "$out")"
# A number that only another repository closes does not match.
FD_PR_TEXT="Closes #11, closes other/repo#7" fd_check --followup-observed-state "ENG-123=In Progress"
run_test "2344_same_number_elsewhere_is_not_closed" 0 "$(status_code "$out")"
unset FD_NEXT_GH FD_COMMENTS FD_ISSUE_LOG

echo ""
echo "=== Results ==="
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"

if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
