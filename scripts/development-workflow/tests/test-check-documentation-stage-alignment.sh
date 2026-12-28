#!/usr/bin/env bash
# test-check-documentation-stage-alignment.sh - Unit tests for documentation-stage PR alignment.
#
# The AC11 cases (#2209, BR12) build their --input fixtures from real inputs:
# a disposable Git repository with a committed .ai-dev-workflow.yaml and a
# spec/<n>-x branch, with changed_files from git diff and head_config from
# git show (plan P14). DOC_STAGE_CHECKER=<path> runs every case against
# another copy of the checker (the planted fail-before proof uses the develop
# copy extracted with git archive, so it sources its own workflow-lib.sh).
#
# Usage: bash scripts/development-workflow/tests/test-check-documentation-stage-alignment.sh
# covers: scripts/development-workflow/check-documentation-stage-alignment.sh
# covers: scripts/development-workflow/workflow-lib.sh

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
CHECKER="${DOC_STAGE_CHECKER:-$REPO_ROOT/scripts/development-workflow/check-documentation-stage-alignment.sh}"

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

# BR12 (#2209): a spec PR in a repository opted in with the Knowledge
# repository home may carry design tree files. The fixtures are built from
# real inputs (plan P14): a disposable Git repository whose base commit holds
# a real .ai-dev-workflow.yaml, and a spec/9-x branch commit adding a real spec
# document and design files; changed_files come from git diff base...head and
# head_config from git show head:.ai-dev-workflow.yaml.
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME="Doc Stage Test" GIT_AUTHOR_EMAIL="doc-stage@example.invalid"
export GIT_COMMITTER_NAME="Doc Stage Test" GIT_COMMITTER_EMAIL="doc-stage@example.invalid"
REAL_DEV="docs/specs/developments/20260101000000_9-x"
REAL_SPEC="$REAL_DEV/1_9-x_specs.md"
KNOWLEDGE_CONFIG='design:
  home: knowledge
  kind: design-intent'

# real_input_fixture <name> <base-config> <head-config|-> <with-spec yes|no> <file>...
# Prints the path of an --input fixture. <head-config> "-" keeps the base
# configuration; any other text is committed on the branch (the PR changes
# the configuration file). An empty <base-config> commits no file.
real_input_fixture() {
  local name="$1" base_config="$2" head_config="$3" with_spec="$4"
  shift 4
  local repo="$TMP_ROOT/real/$name" file head_text files_json fixture
  mkdir -p "$repo"
  git -C "$repo" init -q
  if [ -n "$base_config" ]; then
    printf '%s\n' "$base_config" > "$repo/.ai-dev-workflow.yaml"
  fi
  printf '# Project\n' > "$repo/README.md"
  git -C "$repo" add -A
  git -C "$repo" commit -q -m base
  git -C "$repo" branch -q base
  git -C "$repo" checkout -q -b spec/9-x
  if [ "$with_spec" = "yes" ]; then
    mkdir -p "$repo/$REAL_DEV"
    printf '# Spec\n\n## Design References\n\nNo screens affected.\n' > "$repo/$REAL_SPEC"
  fi
  for file in "$@"; do
    mkdir -p "$(dirname -- "$repo/$file")"
    printf 'changed by %s\n' "$name" >> "$repo/$file"
  done
  if [ "$head_config" != "-" ]; then
    printf '%s\n' "$head_config" > "$repo/.ai-dev-workflow.yaml"
  fi
  git -C "$repo" add -A
  git -C "$repo" commit -q -m head
  files_json="$(git -C "$repo" diff --name-only base...spec/9-x | jq -R -s -c 'split("\n") | map(select(length > 0))')"
  if head_text="$(git -C "$repo" show spec/9-x:.ai-dev-workflow.yaml 2>/dev/null)"; then
    fixture="$(jq -n --argjson files "$files_json" --arg config "$head_text" \
      '{head: "spec/9-x", changed_files: $files, head_config: $config}')"
  else
    fixture="$(jq -n --argjson files "$files_json" '{head: "spec/9-x", changed_files: $files, head_config: null}')"
  fi
  write_fixture "real-$name" "$fixture"
}

DESIGN_FILES=(design/README.md design/tokens.json design/mockups/intent-app/index.html design/mockups/intent-app/mockup-manifest.js)

# assert_ac11 <name> <fixture> <expected-result> <expected-status> <expected-unexpected-json> <expected-design-opt-in|absent>
assert_ac11() {
  local name="$1" fixture="$2" want_result="$3" want_status="$4" want_unexpected="$5" want_optin="$6"
  local output status
  set +e
  output="$("$CHECKER" --input "$fixture" --json 2>&1)"
  status=$?
  set -e
  run_test "$name" "$want_result exit $want_status" \
    "$(printf '%s\n' "$output" | jq -r '.result' 2>/dev/null || echo unparsable) exit $status"
  run_test "${name}_unexpected_files" "$want_unexpected" "$(printf '%s\n' "$output" | jq -c '.unexpected_files' 2>/dev/null || echo unparsable)"
  run_test "${name}_design_opt_in" "$want_optin" "$(printf '%s\n' "$output" | jq -r 'if has("design_opt_in") then .design_opt_in else "absent" end' 2>/dev/null || echo unparsable)"
}

fixture="$(real_input_fixture knowledge "$KNOWLEDGE_CONFIG" - yes ${DESIGN_FILES[@]+"${DESIGN_FILES[@]}"})"
assert_ac11 "ac11_knowledge_home_accepts_design_tree_files" "$fixture" aligned 0 '[]' opted_in
run_test "ac11_knowledge_home_reports_design_home" "knowledge" "$("$CHECKER" --input "$fixture" --json | jq -r '.design_home')"
run_test "ac11_text_output_reports_design_opt_in" "DESIGN_OPT_IN=opted_in" "$("$CHECKER" --input "$fixture" | grep '^DESIGN_OPT_IN=' || true)"

fixture="$(real_input_fixture knowledge-notes "$KNOWLEDGE_CONFIG" - yes ${DESIGN_FILES[@]+"${DESIGN_FILES[@]}"} design/notes.txt)"
assert_ac11 "ac11_other_file_under_design_root_stays_unexpected" "$fixture" mismatch 8 '["design/notes.txt"]' opted_in

fixture="$(real_input_fixture root-dot "$KNOWLEDGE_CONFIG
  root: ." - yes README.md tokens.json mockups/intent-app/index.html scripts/build.sh)"
assert_ac11 "ac11_root_dot_keeps_script_unexpected" "$fixture" mismatch 8 '["scripts/build.sh"]' opted_in

fixture="$(real_input_fixture product 'design:
  home: product
  kind: design-intent' - yes ${DESIGN_FILES[@]+"${DESIGN_FILES[@]}"})"
assert_ac11 "ac11_product_home_rejects_design_tree_files" "$fixture" mismatch 8 \
  '["design/README.md","design/mockups/intent-app/index.html","design/mockups/intent-app/mockup-manifest.js","design/tokens.json"]' opted_in
run_test "ac11_product_home_reports_design_home" "product" "$("$CHECKER" --input "$fixture" --json | jq -r '.design_home' || true)"

fixture="$(real_input_fixture not-opted-in 'workflow:
  integration_branch: develop' - yes ${DESIGN_FILES[@]+"${DESIGN_FILES[@]}"})"
assert_ac11 "ac11_not_opted_in_rejects_design_tree_files" "$fixture" mismatch 8 \
  '["design/README.md","design/mockups/intent-app/index.html","design/mockups/intent-app/mockup-manifest.js","design/tokens.json"]' absent

fixture="$(real_input_fixture no-config-file "" - yes ${DESIGN_FILES[@]+"${DESIGN_FILES[@]}"})"
assert_ac11 "ac11_missing_config_file_rejects_design_tree_files" "$fixture" mismatch 8 \
  '["design/README.md","design/mockups/intent-app/index.html","design/mockups/intent-app/mockup-manifest.js","design/tokens.json"]' absent

fixture="$(real_input_fixture invalid 'design:
  home: nowhere
  kind: design-intent' - yes ${DESIGN_FILES[@]+"${DESIGN_FILES[@]}"})"
assert_ac11 "ac11_invalid_block_rejects_design_tree_files" "$fixture" mismatch 8 \
  '["design/README.md","design/mockups/intent-app/index.html","design/mockups/intent-app/mockup-manifest.js","design/tokens.json"]' invalid

fixture="$(real_input_fixture no-spec "$KNOWLEDGE_CONFIG" - no ${DESIGN_FILES[@]+"${DESIGN_FILES[@]}"})"
assert_ac11 "ac11_no_spec_document_rejects_design_tree_files" "$fixture" mismatch 8 \
  '["design/README.md","design/mockups/intent-app/index.html","design/mockups/intent-app/mockup-manifest.js","design/tokens.json"]' absent

fixture="$(real_input_fixture config-in-pr 'workflow:
  integration_branch: develop' "$KNOWLEDGE_CONFIG" yes ${DESIGN_FILES[@]+"${DESIGN_FILES[@]}"})"
assert_ac11 "ac11_configuration_file_in_the_pr_stays_unexpected" "$fixture" mismatch 8 '[".ai-dev-workflow.yaml"]' opted_in

# Inline cases.
inline_spec_fixture() {
  local name="$1" extra="$2"
  shift 2
  local files_json
  files_json="$(printf '%s\n' "$REAL_SPEC" "$@" | jq -R -s -c 'split("\n") | map(select(length > 0))')"
  write_fixture "$name" "$(jq -n --argjson files "$files_json" --arg config "$KNOWLEDGE_CONFIG" --argjson extra "$extra" \
    '{head: "spec/9-x", changed_files: $files, head_config: $config} + $extra')"
}
fixture="$(inline_spec_fixture inline-unsafe '{}' design/mockups/../../scripts/x.sh design/./README.md design//tokens.json)"
assert_ac11 "ac11_unsafe_segments_stay_unexpected" "$fixture" mismatch 8 \
  '["design/mockups/../../scripts/x.sh","design/./README.md","design//tokens.json"]' opted_in
fixture="$(inline_spec_fixture inline-read-failed '{"head_config_error": true}' design/README.md)"
assert_ac11 "ac11_failed_read_fails_closed" "$fixture" mismatch 8 '["design/README.md"]' unreadable
run_test "ac11_failed_read_reason" "unexpected implementation or non-stage files changed; the design opt-in at the PR head could not be read, so design tree files were checked as today" \
  "$("$CHECKER" --input "$fixture" --json | jq -r '.reason' || true)"
fixture="$(inline_spec_fixture inline-bad-type '{"head_config": 7}' design/README.md)"
run_fails_contains "ac11_non_string_head_config_is_a_fixture_error" "head_config must be a string or null" "$CHECKER" --input "$fixture"
fixture="$(inline_spec_fixture inline-spec-only '{"head_config_error": true}')"
assert_ac11 "ac11_accepted_spec_pr_reads_no_configuration" "$fixture" aligned 0 '[]' absent
plan_design_fixture="$(write_fixture plan-design "$(jq -n --arg config "$KNOWLEDGE_CONFIG" '{
  head: "implementation-plan/9-x",
  changed_files: ["docs/specs/developments/20260101000000_9-x/2_9-x_implementation-plan.md", "design/README.md"],
  head_config: $config}')")"
assert_ac11 "ac11_plan_stage_rejects_design_tree_files" "$plan_design_fixture" mismatch 8 '["design/README.md"]' absent

run_test "warning_comment_uses_stable_marker" "<!-- documentation-stage-alignment -->" "$(printf '%s\n' "$plan_bad_output" | jq -r '.warning_marker')"

cat > "$MOCK_BIN/gh" <<'MOCK_GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_CALL_LOG"

# serve_pages <filter> <file> - like gh api --paginate --jq: applies the
# caller's own filter to each 100-entry page of the JSON array in <file>.
serve_pages() {
  jq -c '. as $all | range(0; [length, 1] | max; 100) as $i | $all[$i:$i + 100]' "$2" | jq -c "$1"
}
# serve_files <filter> <path>... - the same for a list of paths.
serve_files() {
  local filter="$1"
  shift
  printf '%s\n' "$@" | jq -R '{filename: ., status: "added"}' | jq -s -c '.' | jq -c "$filter"
}

case "$*" in
  auth\ status)
    if [ "${MOCK_GH_MODE:-ok}" = "auth-fail" ]; then
      exit 1
    fi
    exit 0
    ;;
  pr\ view\ 42\ --repo\ example/repo\ --json\ number,headRefName,baseRefName,title,headRefOid)
    cat <<'JSON'
{"number":42,"headRefName":"implementation-plan/1206-block-implementation-code-in-plan-prs","baseRefName":"develop","title":"Plan with code","headRefOid":"4242424242424242424242424242424242424242"}
JSON
    ;;
  pr\ view\ 43\ --repo\ example/repo\ --json\ number,headRefName,baseRefName,title,headRefOid)
    cat <<'JSON'
{"number":43,"headRefName":"spec/9-x","baseRefName":"develop","title":"Spec with design","headRefOid":"4343434343434343434343434343434343434343"}
JSON
    ;;
  api\ repos/example/repo/pulls/43/files\?per_page=100\ --paginate\ --jq\ *)
    serve_files "$5" \
      'docs/specs/developments/20260101000000_9-x/1_9-x_specs.md' \
      'design/README.md' \
      'design/mockups/intent-app/index.html'
    ;;
  api\ repos/example/repo/git/trees/4343434343434343434343434343434343434343)
    cat <<'JSON'
{"sha":"4343434343434343434343434343434343434343","tree":[{"path":".ai-dev-workflow.yaml","mode":"100644","type":"blob","sha":"b10b000000000000000000000000000000000001"},{"path":"design","mode":"040000","type":"tree","sha":"7ee0000000000000000000000000000000000001"}],"truncated":false}
JSON
    ;;
  api\ repos/example/repo/git/blobs/b10b000000000000000000000000000000000001)
    cat "$MOCK_GH_BLOB_JSON"
    ;;
  pr\ view\ 44\ --repo\ example/repo\ --json\ number,headRefName,baseRefName,title,headRefOid)
    cat <<'JSON'
{"number":44,"headRefName":"spec/9-x","baseRefName":"develop","title":"Spec only","headRefOid":"4444444444444444444444444444444444444444"}
JSON
    ;;
  api\ repos/example/repo/pulls/44/files\?per_page=100\ --paginate\ --jq\ *)
    serve_files "$5" 'docs/specs/developments/20260101000000_9-x/1_9-x_specs.md'
    ;;
  api\ repos/example/repo/pulls/42/files\?per_page=100\ --paginate\ --jq\ *)
    serve_files "$5" \
      'docs/specs/developments/20260714165420_1206-block-implementation-code-in-plan-prs/2_1206-block-implementation-code-in-plan-prs_implementation-plan.md' \
      'src/example.ts'
    ;;
  pr\ view\ 404\ *)
    echo 'GraphQL: Could not resolve to a PullRequest with the number of 404.' >&2
    exit 1
    ;;
  pr\ view\ 50\ --repo\ example/repo\ --json\ number,headRefName,baseRefName,title,headRefOid)
    cat <<'JSON'
{"number":50,"headRefName":"spec/9-x","baseRefName":"develop","title":"Large spec PR","headRefOid":"5050505050505050505050505050505050505050"}
JSON
    ;;
  pr\ diff\ *)
    echo 'could not find pull request diff: HTTP 406: Sorry, the diff exceeded the maximum number of files (300).' >&2
    exit 1
    ;;
  api\ repos/example/repo/pulls/50/files\?per_page=100\ --paginate\ --jq\ *)
    if [ "${MOCK_GH_MODE:-ok}" = "files-fail" ]; then
      echo 'gh: Bad Gateway (HTTP 502)' >&2
      exit 1
    fi
    serve_pages "$5" "$MOCK_GH_FILES_JSON"
    ;;
  api\ repos/example/repo/git/trees/5050505050505050505050505050505050505050)
    echo '{"tree":[],"truncated":false}'
    ;;
  api\ repos/example/repo/issues/50/comments\ --paginate\ --slurp)
    echo '[[]]'
    ;;
  pr\ comment\ 50\ --repo\ example/repo\ --body\ *)
    printf '%s' "$7" > "$MOCK_GH_COMMENT_BODY"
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
live_output="$(run_checker_expect_status 8 "$CHECKER" --pr 42 --json || true)"
export PATH="$MOCK_PATH_ORIGINAL"
unset WORKFLOW_TARGET_GITHUB_REPO
run_test "warning_comment_updates_existing_marker" "true" "$(grep -Fq 'api -X PATCH repos/example/repo/issues/comments/99 -f body=' "$CALL_LOG" && echo true || echo false)"
run_test "live_mode_reports_mismatch" "mismatch" "$(printf '%s\n' "$live_output" | jq -r '.result' 2>/dev/null || echo unparsable)"
run_test "warning_body_avoids_shell_backticks" "false" "$(grep -F 'api -X PATCH repos/example/repo/issues/comments/99 -f body=' "$CALL_LOG" | grep -F '`' > /dev/null && echo true || echo false)"
run_test "live_mode_uses_explicit_repo" "true" "$(grep -Fq 'pr view 42 --repo example/repo' "$CALL_LOG" && grep -Fq 'api repos/example/repo/pulls/42/files?per_page=100 --paginate' "$CALL_LOG" && echo true || echo false)"

: > "$CALL_LOG"
export PATH="$MOCK_BIN:$PATH"
export WORKFLOW_TARGET_GITHUB_REPO="example/repo"
export MOCK_GH_MODE="auth-fail"
auth_fail_output="$(run_checker_expect_status 10 "$CHECKER" --pr 42 --json || true)"
unset MOCK_GH_MODE
unset WORKFLOW_TARGET_GITHUB_REPO
export PATH="$MOCK_PATH_ORIGINAL"
run_test "live_auth_failure_exits_infrastructure_error" "true" "$(grep -Fq 'GitHub CLI authentication is required' <<< "$auth_fail_output" && echo true || echo false)"


# Live mode BR12 (#2209): the configuration at the PR head is read through the
# REST trees and blobs API only when today's rules leave a path unexpected.
MOCK_GH_BLOB_JSON="$TMP_ROOT/blob.json"
jq -n --arg content "$(printf '%s\n' "$KNOWLEDGE_CONFIG" | base64 | tr -d '\n' | fold -w 20)" \
  '{sha: "b10b000000000000000000000000000000000001", encoding: "base64", content: $content}' > "$MOCK_GH_BLOB_JSON"
export MOCK_GH_BLOB_JSON
: > "$CALL_LOG"
export PATH="$MOCK_BIN:$PATH"
export WORKFLOW_TARGET_GITHUB_REPO="example/repo"
live_design_output="$(run_checker_expect_status 0 "$CHECKER" --pr 43 --json || true)"
export PATH="$MOCK_PATH_ORIGINAL"
unset WORKFLOW_TARGET_GITHUB_REPO
run_test "live_knowledge_spec_pr_accepts_design_tree_files" "aligned" "$(printf '%s\n' "$live_design_output" | jq -r '.result' 2>/dev/null || echo unparsable)"
run_test "live_reads_head_tree_and_blob" "true" "$(grep -Fqx 'api repos/example/repo/git/trees/4343434343434343434343434343434343434343' "$CALL_LOG" && grep -Fqx 'api repos/example/repo/git/blobs/b10b000000000000000000000000000000000001' "$CALL_LOG" && echo true || echo false)"

: > "$CALL_LOG"
export PATH="$MOCK_BIN:$PATH"
export WORKFLOW_TARGET_GITHUB_REPO="example/repo"
live_lazy_output="$(run_checker_expect_status 0 "$CHECKER" --pr 44 --json || true)"
export PATH="$MOCK_PATH_ORIGINAL"
unset WORKFLOW_TARGET_GITHUB_REPO
run_test "live_accepted_spec_pr_is_aligned" "aligned" "$(printf '%s\n' "$live_lazy_output" | jq -r '.result' 2>/dev/null || echo unparsable)"
run_test "live_accepted_spec_pr_makes_no_tree_read" "false" "$(grep -Fq 'git/trees' "$CALL_LOG" && echo true || echo false)"
run_test "live_accepted_spec_pr_output_unchanged" "absent" "$(printf '%s\n' "$live_lazy_output" | jq -r 'if has("design_opt_in") then .design_opt_in else "absent" end' 2>/dev/null || echo unparsable)"

# More than 300 changed files (#2370): gh pr diff answers HTTP 406 there (the
# mock does the same for every PR), so live mode reads the paginated files API.
# Each live result is compared with --input for the same file list.
export MOCK_GH_FILES_JSON="$TMP_ROOT/pr-files.json"
export MOCK_GH_COMMENT_BODY="$TMP_ROOT/pr-comment.md"
LONG_NAME="$(printf 'x%.0s' {1..120})"

# large_files <count> <prefix> - a files API array: one spec document plus
# <count> - 1 files under <prefix>.
large_files() {
  jq -n --arg spec "$REAL_SPEC" --arg prefix "$2" --arg long "$LONG_NAME" --argjson count "$1" \
    '[{filename: $spec, status: "added"}] + [range(1; $count) | {filename: "\($prefix)\($long)-\(.).html", status: "added"}]' \
    > "$MOCK_GH_FILES_JSON"
}

# run_live_50 <mode> - sets live_out and live_status.
run_live_50() {
  : > "$CALL_LOG"
  rm -f "$MOCK_GH_COMMENT_BODY"
  set +e
  live_out="$(PATH="$MOCK_BIN:$PATH" WORKFLOW_TARGET_GITHUB_REPO="example/repo" MOCK_GH_MODE="$1" \
    "$CHECKER" --pr 50 --json 2>"$TMP_ROOT/live-50.err")"
  live_status=$?
  set -e
}

# assert_live_matches_input <name> <expected-result> <expected-status>
assert_live_matches_input() {
  local name="$1" fixture input_out input_status
  fixture="$TMP_ROOT/large-input.json"
  jq '{head: "spec/9-x", changed_files: map(.filename)}' "$MOCK_GH_FILES_JSON" > "$fixture"
  set +e
  input_out="$("$CHECKER" --input "$fixture" --json 2>/dev/null)"
  input_status=$?
  set -e
  run_live_50 ok
  run_test "$name" "$2 exit $3" "$(jq -r '.result' <<< "$live_out" 2>/dev/null || true) exit $live_status"
  run_test "${name}_matches_input" "same" \
    "$([ -n "$live_out" ] && [ "$live_out" = "$input_out" ] && [ "$live_status" = "$input_status" ] && echo same || echo different)"
}

# assert_live_infrastructure_error <name> <expected-message>
assert_live_infrastructure_error() {
  run_test "$1" "exit 10 with message" \
    "exit $live_status $(grep -Fq -- "$2" "$TMP_ROOT/live-50.err" && echo 'with message' || echo 'without message')"
}

large_files 301 "$REAL_DEV/assets/"
assert_live_matches_input "live_301_files_aligned" aligned 0
large_files 1000 "src/"
assert_live_matches_input "live_1000_files_mismatch" mismatch 8
run_test "live_1000_files_reports_every_unexpected_file" "999" "$(jq '.unexpected_files | length' <<< "$live_out" 2>/dev/null || true)"
run_test "live_1000_files_comment_fits_github_limit" "true" \
  "$([ -s "$MOCK_GH_COMMENT_BODY" ] && [ "$(wc -c < "$MOCK_GH_COMMENT_BODY")" -le 65536 ] && echo true || echo false)"
run_test "live_1000_files_comment_counts_omitted_files" "true" \
  "$(grep -Fq -- '- ... and 799 more;' "$MOCK_GH_COMMENT_BODY" 2>/dev/null && echo true || echo false)"
large_files 201 "src/"
run_live_50 ok
run_test "live_200_unexpected_files_comment_lists_all" "200" "$(grep -c '^- src/' "$MOCK_GH_COMMENT_BODY" 2>/dev/null || true)"
run_test "live_200_unexpected_files_comment_omits_none" "false" \
  "$(grep -Fq -- '- ... and' "$MOCK_GH_COMMENT_BODY" 2>/dev/null && echo true || echo false)"

large_files 1001 "$REAL_DEV/assets/"
run_live_50 ok
assert_live_infrastructure_error "live_1001_files_exceeds_limit" "exceeds documentation-stage alignment limit of 1000 files"

echo '[]' > "$MOCK_GH_FILES_JSON"
assert_live_matches_input "live_empty_file_list_is_a_mismatch" mismatch 8

# A renamed file counts under its new path; unusual names survive intact.
jq -n --arg spec "$REAL_SPEC" --arg dev "$REAL_DEV" '[
  {filename: $spec, status: "added"},
  {filename: ($dev + "/assets/home.html"), previous_filename: "src/home.html", status: "renamed"},
  {filename: ($dev + "/assets/a b*\n\u00f1.html"), status: "added"}]' > "$MOCK_GH_FILES_JSON"
assert_live_matches_input "live_renamed_and_unusual_names" aligned 0

# A line break in a spec folder name must not add a second allowed folder.
jq -n '[
  {filename: "docs/specs/developments/d\nsrc/1_a_specs.md", status: "added"},
  {filename: "src/assets/evil.sh", status: "added"}]' > "$MOCK_GH_FILES_JSON"
assert_live_matches_input "live_newline_in_spec_folder_allows_no_other_folder" mismatch 8
run_test "live_newline_in_spec_folder_reports_the_other_file" "true" \
  "$(jq '.unexpected_files | index("src/assets/evil.sh") != null' <<< "$live_out" 2>/dev/null || true)"

# Names in the comment stay on one line and are cut, so 200 of the longest fit.
jq -n --arg spec "$REAL_SPEC" '[{filename: $spec, status: "added"}, {filename: "src/a\n## b.ts", status: "added"}]
  + [range(0; 199) | {filename: ("src/" + ("y" * 400) + "\(.)"), status: "added"}]' > "$MOCK_GH_FILES_JSON"
run_live_50 ok
run_test "live_long_names_comment_fits_github_limit" "true" \
  "$([ -s "$MOCK_GH_COMMENT_BODY" ] && [ "$(wc -c < "$MOCK_GH_COMMENT_BODY")" -le 65536 ] && echo true || echo false)"
run_test "live_newline_name_stays_on_one_comment_line" "1" "$(grep -Fxc -- '- src/a ## b.ts' "$MOCK_GH_COMMENT_BODY" 2>/dev/null || true)"

echo '[{"status": "added"}]' > "$MOCK_GH_FILES_JSON"
run_live_50 ok
assert_live_infrastructure_error "live_entry_without_filename_is_an_infrastructure_error" "failed to normalize changed files for PR #50"

large_files 301 "$REAL_DEV/assets/"
run_live_50 files-fail
assert_live_infrastructure_error "live_files_api_failure_is_an_infrastructure_error" "failed to read changed files for PR #50"
missing_pr_output="$(run_checker_expect_status 10 \
  env PATH="$MOCK_BIN:$PATH" WORKFLOW_TARGET_GITHUB_REPO="example/repo" "$CHECKER" --pr 404 --json || true)"
run_test "live_missing_pr_is_an_infrastructure_error" "ERROR: failed to read PR #404" "$missing_pr_output"

echo ""
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"

if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
