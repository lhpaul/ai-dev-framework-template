#!/usr/bin/env bash
# test-check-documentation-stage-alignment.sh - Unit tests for documentation-stage PR alignment.
#
# Usage: bash scripts/development-workflow/tests/test-check-documentation-stage-alignment.sh

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
CHECKER="$REPO_ROOT/scripts/development-workflow/check-documentation-stage-alignment.sh"

TMP_ROOT="$(mktemp -d)"
MOCK_BIN="$TMP_ROOT/bin"
CALL_LOG="$TMP_ROOT/gh-calls.log"
mkdir -p "$MOCK_BIN"
: > "$CALL_LOG"

_harness_exit() {
  local status=$?
  rm -rf "$TMP_ROOT"
  case "$status" in
    141) exit 0 ;;
    *)   exit "$status" ;;
  esac
}
trap _harness_exit EXIT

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

write_fixture() {
  local name="$1"
  local content="$2"
  local path="$TMP_ROOT/${name}.json"
  printf '%s\n' "$content" > "$path"
  printf '%s\n' "$path"
}

run_checker_json() {
  "$CHECKER" --input "$1" --json
}

run_checker_expect_status() {
  local expected_status="$1"
  shift
  local output status

  set +e
  output="$("$@" 2>&1)"
  status=$?
  set -e

  if [ "$status" -ne "$expected_status" ]; then
    printf 'EXPECTED_STATUS=%s\nACTUAL_STATUS=%s\n%s\n' "$expected_status" "$status" "$output"
    return 1
  fi
  printf '%s\n' "$output"
}

echo ""
echo "=== Documentation-stage alignment checker ==="

run_fails_contains "requires_one_pr_source" "Pass exactly one of --pr or --input" "$CHECKER"
run_fails_contains "rejects_conflicting_sources" "not both" "$CHECKER" --pr 1 --input "$TMP_ROOT/missing.json"
run_fails_contains "rejects_invalid_pr_number" "--pr must be a positive integer" "$CHECKER" --pr nope
run_fails_contains "rejects_flag_as_pr_value" "--pr requires a value" "$CHECKER" --pr --json
run_fails_contains "rejects_flag_as_input_value" "--input requires a value" "$CHECKER" --input --json
run_fails_contains "rejects_missing_fixture" "input file not found" "$CHECKER" --input "$TMP_ROOT/missing.json"
printf '{not-json\n' > "$TMP_ROOT/malformed.json"
run_fails_contains "rejects_malformed_fixture" "not valid JSON" "$CHECKER" --input "$TMP_ROOT/malformed.json"
: > "$TMP_ROOT/empty.json"
run_fails_contains "rejects_empty_fixture" "input file is empty" "$CHECKER" --input "$TMP_ROOT/empty.json"

spec_ok_fixture="$(write_fixture spec-ok '{
  "head": "spec/1206-block-implementation-code-in-plan-prs",
  "changed_files": [
    "docs/specs/developments/20260714165420_1206-block-implementation-code-in-plan-prs/1_1206-block-implementation-code-in-plan-prs_specs.md"
  ]
}')"
spec_ok_output="$(run_checker_json "$spec_ok_fixture")"
run_test "spec_branch_allows_spec_doc" "aligned" "$(printf '%s\n' "$spec_ok_output" | jq -r '.result')"
run_test "spec_branch_reports_spec_stage" "spec" "$(printf '%s\n' "$spec_ok_output" | jq -r '.stage')"

spec_doc_ok_fixture="$(write_fixture spec-doc-ok '{
  "head": "spec/1206-block-implementation-code-in-plan-prs",
  "changed_files": [
    "docs/specs/developments/20260714165420_1206-block-implementation-code-in-plan-prs/1_1206-block-implementation-code-in-plan-prs_specs.doc.md"
  ]
}')"
spec_doc_ok_output="$(run_checker_json "$spec_doc_ok_fixture")"
run_test "spec_branch_allows_doc_md_spec_doc" "aligned" "$(printf '%s\n' "$spec_doc_ok_output" | jq -r '.result')"

plan_ok_fixture="$(write_fixture plan-ok '{
  "headRefName": "implementation-plan/1206-block-implementation-code-in-plan-prs",
  "files": [
    {"path": "docs/specs/developments/20260714165420_1206-block-implementation-code-in-plan-prs/2_1206-block-implementation-code-in-plan-prs_implementation-plan.md"},
    {"path": "docs/testing/workflow/1206-block-implementation-code-in-plan-prs.smoke-test.md"}
  ]
}')"
plan_ok_output="$(run_checker_json "$plan_ok_fixture")"
run_test "plan_branch_allows_plan_doc_and_runbook" "aligned" "$(printf '%s\n' "$plan_ok_output" | jq -r '.result')"
run_test "plan_branch_reports_plan_stage" "plan" "$(printf '%s\n' "$plan_ok_output" | jq -r '.stage')"

plan_doc_ok_fixture="$(write_fixture plan-doc-ok '{
  "head": "implementation-plan/1206-block-implementation-code-in-plan-prs",
  "changed_files": [
    "docs/specs/developments/20260714165420_1206-block-implementation-code-in-plan-prs/2_1206-block-implementation-code-in-plan-prs_implementation-plan.doc.md"
  ]
}')"
plan_doc_ok_output="$(run_checker_json "$plan_doc_ok_fixture")"
run_test "plan_branch_allows_doc_md_plan_doc" "aligned" "$(printf '%s\n' "$plan_doc_ok_output" | jq -r '.result')"

feature_fixture="$(write_fixture feature '{
  "head": "feature/1206-block-implementation-code-in-plan-prs",
  "changed_files": ["src/components/PlanView.tsx"]
}')"
feature_output="$(run_checker_json "$feature_fixture")"
run_test "implementation_branch_not_applicable" "not_applicable" "$(printf '%s\n' "$feature_output" | jq -r '.result')"

spec_bad_fixture="$(write_fixture spec-bad '{
  "head": "spec/1206-block-implementation-code-in-plan-prs",
  "changed_files": [
    "docs/specs/developments/20260714165420_1206-block-implementation-code-in-plan-prs/1_1206-block-implementation-code-in-plan-prs_specs.md",
    "src/components/PlanView.tsx"
  ]
}')"
spec_bad_output="$(run_checker_expect_status 8 "$CHECKER" --input "$spec_bad_fixture" --json)"
run_test "spec_branch_blocks_source_file" "mismatch" "$(printf '%s\n' "$spec_bad_output" | jq -r '.result')"
run_test "spec_branch_reports_unexpected_file" "src/components/PlanView.tsx" "$(printf '%s\n' "$spec_bad_output" | jq -r '.unexpected_files[0]')"

plan_bad_fixture="$(write_fixture plan-bad '{
  "head": "implementation-plan/1206-block-implementation-code-in-plan-prs",
  "changed_files": [
    "docs/specs/developments/20260714165420_1206-block-implementation-code-in-plan-prs/2_1206-block-implementation-code-in-plan-prs_implementation-plan.md",
    "src/example.ts",
    "supabase/migrations/20260714000000_example.sql"
  ]
}')"
plan_bad_output="$(run_checker_expect_status 8 "$CHECKER" --input "$plan_bad_fixture" --json)"
run_test "plan_branch_blocks_migration_and_source_file" "2" "$(printf '%s\n' "$plan_bad_output" | jq -r '.unexpected_files | length')"
run_test "plan_branch_keeps_source_order" "src/example.ts" "$(printf '%s\n' "$plan_bad_output" | jq -r '.unexpected_files[0]')"

empty_fixture="$(write_fixture empty-diff '{
  "head": "implementation-plan/1206-block-implementation-code-in-plan-prs",
  "changed_files": []
}')"
empty_output="$(run_checker_expect_status 8 "$CHECKER" --input "$empty_fixture" --json)"
run_test "documentation_stage_empty_diff_blocks_readiness" "no stage artifact changed" "$(printf '%s\n' "$empty_output" | jq -r '.reason')"

diff_error_fixture="$(write_fixture diff-error '{
  "head": "spec/1206-block-implementation-code-in-plan-prs",
  "diff_error": true
}')"
diff_error_output="$(run_checker_expect_status 10 "$CHECKER" --input "$diff_error_fixture" --json || true)"
run_test "diff_read_failure_exits_infrastructure_error" "true" "$(grep -Fq 'fixture indicates changed-file read failure' <<< "$diff_error_output" && echo true || echo false)"

# Design assets in a spec PR (#1994): Protocol 01 copies confirmed design
# assets into <dev-folder>/assets/, so the spec stage accepts them only when the
# same PR changes that folder's 1_*_specs.md document.
ASSET_DEV="docs/specs/developments/20261001120000_709-account-home"
ASSET_SPEC="$ASSET_DEV/1_709-account-home_specs.md"

assert_spec_assets() {
  local name="$1"
  local expected="$2"
  local expected_unexpected="$3"
  shift 3
  local fixture output files_json

  files_json="$(printf '%s\n' "$@" | jq -R -s -c 'split("\n") | map(select(length > 0))')"
  fixture="$(write_fixture "$name" "$(jq -n --argjson files "$files_json" '{head: "spec/709-account-home", changed_files: $files}')")"
  set +e
  output="$("$CHECKER" --input "$fixture" --json 2>&1)"
  set -e
  run_test "$name" "$expected" "$(printf '%s\n' "$output" | jq -r '.result')"
  run_test "${name}_unexpected_files" "$expected_unexpected" "$(printf '%s\n' "$output" | jq -c '.unexpected_files')"
}

assert_spec_assets "spec_allows_assets_with_same_folder_spec" "aligned" '[]' \
  "$ASSET_SPEC" "$ASSET_DEV/assets/README.md" "$ASSET_DEV/assets/account.html" "$ASSET_DEV/assets/home.html"
assert_spec_assets "spec_allows_nested_assets_listed_before_spec" "aligned" '[]' \
  "$ASSET_DEV/assets/screens/home.png" "$ASSET_SPEC"
assert_spec_assets "spec_allows_assets_with_doc_md_spec" "aligned" '[]' \
  "$ASSET_DEV/1_709-account-home_specs.doc.md" "$ASSET_DEV/assets/home.html"
assert_spec_assets "spec_rejects_assets_only_pr" "mismatch" "[\"$ASSET_DEV/assets/home.html\"]" \
  "$ASSET_DEV/assets/home.html"
assert_spec_assets "spec_rejects_assets_from_other_folder" "mismatch" '["docs/specs/developments/20261002120000_710-other/assets/home.html"]' \
  "$ASSET_SPEC" "docs/specs/developments/20261002120000_710-other/assets/home.html"
assert_spec_assets "spec_rejects_dotdot_asset_segment" "mismatch" "[\"$ASSET_DEV/assets/../../20261002120000_710-other/assets/x.html\"]" \
  "$ASSET_SPEC" "$ASSET_DEV/assets/../../20261002120000_710-other/assets/x.html"
assert_spec_assets "spec_rejects_dot_asset_segment" "mismatch" "[\"$ASSET_DEV/assets/./home.html\"]" \
  "$ASSET_SPEC" "$ASSET_DEV/assets/./home.html"
assert_spec_assets "spec_rejects_non_asset_file_in_same_folder" "mismatch" "[\"$ASSET_DEV/notes.md\"]" \
  "$ASSET_SPEC" "$ASSET_DEV/notes.md"

plan_assets_fixture="$(write_fixture plan-assets '{
  "head": "implementation-plan/709-account-home",
  "changed_files": [
    "docs/specs/developments/20261001120000_709-account-home/2_709-account-home_implementation-plan.md",
    "docs/specs/developments/20261001120000_709-account-home/1_709-account-home_specs.md",
    "docs/specs/developments/20261001120000_709-account-home/assets/home.html"
  ]
}')"
plan_assets_output="$(run_checker_expect_status 8 "$CHECKER" --input "$plan_assets_fixture" --json)"
run_test "plan_stage_still_rejects_assets" "docs/specs/developments/20261001120000_709-account-home/assets/home.html" "$(printf '%s\n' "$plan_assets_output" | jq -r '.unexpected_files[-1]')"

run_test "warning_comment_uses_stable_marker" "<!-- documentation-stage-alignment -->" "$(printf '%s\n' "$plan_bad_output" | jq -r '.warning_marker')"

cat > "$MOCK_BIN/gh" <<'MOCK_GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_CALL_LOG"

case "$*" in
  auth\ status)
    if [ "${MOCK_GH_MODE:-ok}" = "auth-fail" ]; then
      exit 1
    fi
    exit 0
    ;;
  pr\ view\ 42\ --repo\ example/repo\ --json\ number,headRefName,baseRefName,title)
    cat <<'JSON'
{"number":42,"headRefName":"implementation-plan/1206-block-implementation-code-in-plan-prs","baseRefName":"develop","title":"Plan with code"}
JSON
    ;;
  pr\ diff\ 42\ --repo\ example/repo\ --name-only)
    printf '%s\n' \
      'docs/specs/developments/20260714165420_1206-block-implementation-code-in-plan-prs/2_1206-block-implementation-code-in-plan-prs_implementation-plan.md' \
      'src/example.ts'
    ;;
  api\ repos/example/repo/issues/42/comments\ --paginate\ --slurp)
    cat <<'JSON'
[[{"id":99,"body":"<!-- documentation-stage-alignment -->\nold warning"}]]
JSON
    ;;
  api\ -X\ PATCH\ repos/example/repo/issues/comments/99\ -f\ body=*)
    exit 0
    ;;
  pr\ comment*)
    printf 'expected update, not new comment: gh %s\n' "$*" >&2
    exit 99
    ;;
  *)
    printf 'unexpected gh invocation: gh %s\n' "$*" >&2
    exit 64
    ;;
esac
MOCK_GH
chmod +x "$MOCK_BIN/gh"
MOCK_PATH_ORIGINAL="$PATH"
export PATH="$MOCK_BIN:$PATH"
export MOCK_GH_CALL_LOG="$CALL_LOG"
export WORKFLOW_TARGET_GITHUB_REPO="example/repo"
live_output="$(run_checker_expect_status 8 "$CHECKER" --pr 42 --json)"
export PATH="$MOCK_PATH_ORIGINAL"
unset WORKFLOW_TARGET_GITHUB_REPO
run_test "warning_comment_updates_existing_marker" "true" "$(grep -Fq 'api -X PATCH repos/example/repo/issues/comments/99 -f body=' "$CALL_LOG" && echo true || echo false)"
run_test "live_mode_reports_mismatch" "mismatch" "$(printf '%s\n' "$live_output" | jq -r '.result')"
run_test "warning_body_avoids_shell_backticks" "false" "$(grep -F 'api -X PATCH repos/example/repo/issues/comments/99 -f body=' "$CALL_LOG" | grep -F '`' > /dev/null && echo true || echo false)"
run_test "live_mode_uses_explicit_repo" "true" "$(grep -Fq 'pr view 42 --repo example/repo' "$CALL_LOG" && grep -Fq 'pr diff 42 --repo example/repo' "$CALL_LOG" && echo true || echo false)"

: > "$CALL_LOG"
export PATH="$MOCK_BIN:$PATH"
export WORKFLOW_TARGET_GITHUB_REPO="example/repo"
export MOCK_GH_MODE="auth-fail"
auth_fail_output="$(run_checker_expect_status 10 "$CHECKER" --pr 42 --json || true)"
unset MOCK_GH_MODE
unset WORKFLOW_TARGET_GITHUB_REPO
export PATH="$MOCK_PATH_ORIGINAL"
run_test "live_auth_failure_exits_infrastructure_error" "true" "$(grep -Fq 'GitHub CLI authentication is required' <<< "$auth_fail_output" && echo true || echo false)"

echo ""
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"

if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
