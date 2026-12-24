#!/usr/bin/env bash
# test-run-epic-risk-classifier.sh - Unit tests for delegated PR risk classification.
#
# Usage: bash scripts/development-workflow/tests/test-run-epic-risk-classifier.sh

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
CLASSIFIER="$REPO_ROOT/scripts/development-workflow/run-epic-risk-classifier.sh"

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

cat > "$MOCK_BIN/gh" <<'MOCK_GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_CALL_LOG"

if [ "${BUDGET_RISK_MODE:-}" = merge ]; then
  case "$*" in
    api\ rate_limit)
      jq -n --argjson reset "$(($(date +%s) + 3600))" '{resources:{graphql:{remaining:5000,limit:5000,reset:$reset}}}'; exit 0 ;;
    repo\ view\ --json\ nameWithOwner)
      printf '{"nameWithOwner":"lhpaul/ai-dev-framework-template"}\n'; exit 0 ;;
    repo\ view*)
      printf 'lhpaul/ai-dev-framework-template\n'; exit 0 ;;
    api\ graphql*MergeBudgetPR*)
      printf '{"data":{"repository":{"pullRequest":{"number":1,"state":"OPEN","headRefName":"feature/budget-fixture","headRefOid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","baseRefName":"develop","isInMergeQueue":false,"autoMergeRequest":null}}}}\n'; exit 0 ;;
    pr\ view*--json\ isCrossRepository\ --jq*)
      printf 'false\n'; exit 0 ;;
    pr\ view\ 1*)
      printf '{"number":1,"state":"OPEN","headRefName":"feature/budget-fixture","headRefOid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","baseRefName":"develop","isInMergeQueue":false,"autoMergeRequest":null,"body":"","closingIssuesReferences":[]}\n'; exit 0 ;;
  esac
fi
case "$*" in
  auth\ status)
    if [ "${MOCK_GH_MODE:-ok}" = "auth-fail" ]; then
      exit 1
    fi
    exit 0
    ;;
  pr\ view\ 42\ --json*)
    if [ "${MOCK_GH_MODE:-ok}" = "view-fail" ]; then
      exit 1
    fi
    if [ "${MOCK_GH_MODE:-ok}" = "view-empty" ]; then
      exit 0
    fi
    cat <<'JSON'
{
  "number": 42,
  "url": "https://github.com/lhpaul/ai-dev-framework-template/pull/42",
  "title": "Live low risk",
  "baseRefName": "develop-delegated-epic-orchestration",
  "headRefName": "docs/live-low",
  "headRefOid": "42424242424242424242424242424242424242",
  "headRepository": {"name": "fork", "owner": {"login": "contributor"}},
  "mergeStateStatus": "CLEAN",
  "isDraft": false,
  "reviewDecision": "APPROVED",
  "labels": [{"name": "ready-for-human-review"}],
  "statusCheckRollup": [
    {"__typename": "CheckRun", "name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"},
    {"__typename": "StatusContext", "context": "Reviewer-loop completion guard (#42)", "state": "SUCCESS"}
  ]
}
JSON
    ;;
  pr\ diff\ 42\ --name-only)
    if [ "${MOCK_GH_MODE:-ok}" = "diff-fail" ]; then
      exit 1
    fi
    printf '%s\n' 'docs/workflow/development-workflow/protocols/95-run-epic-protocol.md'
    ;;
  pr\ view\ 44\ --json*)
    # Issue #1559: the live rollup for PR 44 is supplied per test so the
    # superseded-run and genuine-failure shapes share one mock.
    jq -n --argjson rollup "${MOCK_ROLLUP_44:-[]}" '{
      number: 44,
      url: "https://github.com/lhpaul/ai-dev-framework-template/pull/44",
      title: "Live rollup dedupe",
      baseRefName: "develop",
      headRefName: "docs/live-rollup",
      headRefOid: "4444444444444444444444444444444444444444",
      headRepository: {name: "ai-dev-framework-template", owner: {login: "lhpaul"}},
      mergeStateStatus: "CLEAN",
      isDraft: false,
      reviewDecision: "APPROVED",
      labels: [{name: "ready-for-human-review"}],
      statusCheckRollup: $rollup
    }'
    ;;
  pr\ diff\ 44\ --name-only)
    printf '%s\n' 'docs/README.md'
    ;;
  pr\ view\ 43\ --json*)
    cat <<'JSON'
{
  "number": 43,
  "url": "https://github.com/lhpaul/ai-dev-framework-template/pull/43",
  "title": "Live medium risk",
  "baseRefName": "develop",
  "headRefName": "fix/43-live-medium",
  "headRepository": {"name": "ai-dev-framework-template", "owner": {"login": "lhpaul"}},
  "mergeStateStatus": "CLEAN",
  "isDraft": false,
  "reviewDecision": "APPROVED",
  "labels": [{"name": "ready-for-human-review"}],
  "statusCheckRollup": [
    {"__typename": "CheckRun", "name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}
  ]
}
JSON
    ;;
  pr\ diff\ 43\ --name-only)
    printf '%s\n' 'scripts/development-workflow/run-epic-risk-classifier.sh'
    ;;
  api\ --paginate\ --slurp\ repos/example/project/issues/1/comments\?per_page=100)
    printf '[[]]\n'
    ;;
  issue\ edit*|pr\ create*|pr\ merge*|project\ item-edit*|project\ item-add*|pr\ comment*|pr\ close*|pr\ edit*)
    printf 'mutating gh command was called: gh %s\n' "$*" >&2
    exit 99
    ;;
  *'mutation'*)
    printf 'mutating GraphQL operation was called: gh %s\n' "$*" >&2
    exit 99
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

run_config_fails_metadata() {
  local name="$1" opaque="$2" status=0 output expected
  shift 2
  local stdout_file="$TMP_ROOT/config-error.stdout" stderr_file="$TMP_ROOT/config-error.stderr"
  "$@" >"$stdout_file" 2>"$stderr_file" || status=$?
  output="$(cat "$stdout_file" "$stderr_file")"
  expected=$'ERROR: configuration: configuration validation error; key=guardrails.risk_paths\nERROR: project risk path configuration or evidence is invalid'
  if [ "$status" -eq 1 ] && [ ! -s "$stdout_file" ] &&
      [ "$(cat "$stderr_file")" = "$expected" ] &&
      ! grep -Fq -- "$opaque" <<< "$output" &&
      ! grep -Fq -- "$TMP_ROOT" <<< "$output"; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name - expected status 1 and metadata-only stderr with empty stdout"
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

classify_fixture() {
  "$CLASSIFIER" --input "$1" --max-risk "${2:-low}" --json
}

echo ""
echo "=== Run epic risk classifier ==="

run_fails_contains "requires_one_pr_source" "pass exactly one of --pr or --input" "$CLASSIFIER"
run_fails_contains "rejects_conflicting_pr_sources" "not both" "$CLASSIFIER" --pr 1 --input "$TMP_ROOT/missing.json"
run_fails_contains "rejects_invalid_pr_number" "--pr must be a positive integer" "$CLASSIFIER" --pr nope
run_fails_contains "rejects_flag_as_pr_value" "--pr requires a value" "$CLASSIFIER" --pr --json
run_fails_contains "rejects_flag_as_input_value" "--input requires a value" "$CLASSIFIER" --input --json
run_fails_contains "rejects_flag_as_max_risk_value" "--max-risk requires a value" "$CLASSIFIER" --input "$TMP_ROOT/missing.json" --max-risk --json
run_fails_contains "rejects_invalid_max_risk" "--max-risk must be one of low, medium, or high" "$CLASSIFIER" --input "$TMP_ROOT/missing.json" --max-risk blocked
run_fails_contains "rejects_missing_fixture" "input file not found" "$CLASSIFIER" --input "$TMP_ROOT/missing.json"
printf '{not-json\n' > "$TMP_ROOT/malformed.json"
run_fails_contains "rejects_malformed_fixture" "not valid JSON" "$CLASSIFIER" --input "$TMP_ROOT/malformed.json"
: > "$TMP_ROOT/empty.json"
run_fails_contains "rejects_empty_fixture" "input file is empty" "$CLASSIFIER" --input "$TMP_ROOT/empty.json"
printf ' \n\t\n' > "$TMP_ROOT/whitespace.json"
run_fails_contains "rejects_whitespace_fixture" "not valid JSON" "$CLASSIFIER" --input "$TMP_ROOT/whitespace.json"

low_fixture="$(write_fixture low '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/testing/workflow/919-pr-risk-classification.smoke-test.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
low_output="$(classify_fixture "$low_fixture" low)"
run_test "classifies_low_docs_and_tests" "low" "$(printf '%s\n' "$low_output" | jq -r '.risk')"
run_test "low_merge_permitted" "true" "$(printf '%s\n' "$low_output" | jq -r '.merge_permitted')"

# --input carrying headRefOid directly (the same shape --pr builds internally)
# must still surface it as head_sha, not just the normalized head_sha field.
headrefoid_fixture="$(write_fixture headrefoid-input '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "headRefOid": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/testing/workflow/919-pr-risk-classification.smoke-test.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
headrefoid_output="$(classify_fixture "$headrefoid_fixture" low)"
run_test "input_head_sha_falls_back_to_headrefoid" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$(printf '%s\n' "$headrefoid_output" | jq -r '.head_sha')"

# When both head_sha and headRefOid are present, the already-normalized
# head_sha field takes precedence over a raw headRefOid.
both_head_fields_fixture="$(write_fixture both-head-fields '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "head_sha": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
  "headRefOid": "cccccccccccccccccccccccccccccccccccccccc",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/testing/workflow/919-pr-risk-classification.smoke-test.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
both_head_fields_output="$(classify_fixture "$both_head_fields_fixture" low)"
run_test "input_head_sha_takes_precedence_over_headrefoid" "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" "$(printf '%s\n' "$both_head_fields_output" | jq -r '.head_sha')"

no_ci_fixture="$(write_fixture no-ci '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [],
  "ci_policy": "none",
  "changed_files": ["docs/readme.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
no_ci_output="$(classify_fixture "$no_ci_fixture" medium)"
run_test "ci_policy_none_allows_missing_checks" "true" "$(printf '%s\n' "$no_ci_output" | jq -r '.merge_permitted')"

hub_ci_dir="$TMP_ROOT/hub-ci-policy-none"
mkdir -p "$hub_ci_dir"
git -C "$hub_ci_dir" init -q -b main
cat > "$hub_ci_dir/.ai-dev-workflow.yaml" <<'YAML'
schema_version: 2
mode: workflow_hub

workflow_hub:
  product_repos:
    - name: mobile-app
      github_repo: example/mobile-app
      ci_policy: none
YAML
hub_slug_fixture="$(write_fixture hub-slug '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [],
  "github_repo": "example/mobile-app",
  "changed_files": ["docs/readme.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
hub_slug_output="$("$CLASSIFIER" --input "$hub_slug_fixture" --repo-root "$hub_ci_dir" --max-risk medium --json)"
run_test "hub_ci_policy_from_github_slug" "true" "$(printf '%s\n' "$hub_slug_output" | jq -r '.merge_permitted')"

product_ci_dir="$TMP_ROOT/product-ci-none"
mkdir -p "$product_ci_dir"
git -C "$product_ci_dir" init -q -b main
cat > "$product_ci_dir/.git/config" <<'GITCONFIG'
[remote "origin"]
	url = https://github.com/example/mobile-app
	fetch = +refs/heads/*:refs/remotes/origin/*
GITCONFIG
cat > "$product_ci_dir/.ai-dev-workflow.yaml" <<'YAML'
schema_version: 2
mode: product_repo

product_repo:
  ci_policy: none
  workflow_hub:
    github_repo: example/workflow-hub
YAML
product_slug_fixture="$(write_fixture product-slug '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [],
  "changed_files": ["docs/readme.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
product_slug_output="$("$CLASSIFIER" --input "$product_slug_fixture" --repo-root "$product_ci_dir" --max-risk medium --json)"
run_test "product_repo_ci_policy_none_from_resolver" "true" "$(printf '%s\n' "$product_slug_output" | jq -r '.merge_permitted')"

hub_via_env_fixture="$(write_fixture hub-via-env '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [],
  "github_repo": "example/mobile-app",
  "changed_files": ["docs/readme.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
product_hub_lookup_dir="$TMP_ROOT/product-hub-lookup"
mkdir -p "$product_hub_lookup_dir"
git -C "$product_hub_lookup_dir" init -q -b main
cat > "$product_hub_lookup_dir/.git/config" <<'GITCONFIG'
[remote "origin"]
	url = https://github.com/example/mobile-app
	fetch = +refs/heads/*:refs/remotes/origin/*
GITCONFIG
cat > "$product_hub_lookup_dir/.ai-dev-workflow.yaml" <<'YAML'
schema_version: 2
mode: product_repo

product_repo:
  workflow_hub:
    github_repo: example/workflow-hub
YAML
hub_via_env_output="$(env WORKFLOW_HUB_REPO_ROOT="$hub_ci_dir" "$CLASSIFIER" --input "$hub_via_env_fixture" --repo-root "$product_hub_lookup_dir" --max-risk medium --json)"
run_test "inherited_hub_locator_does_not_replace_product_ci_policy" "false" "$(printf '%s\n' "$hub_via_env_output" | jq -r '.merge_permitted')"

run_test "json_output_has_reasons" "yes" "$(printf '%s\n' "$low_output" | jq -e '.reasons | length > 0' >/dev/null && echo yes || echo no)"
run_test "json_output_shape_stable" "yes" "$(
  printf '%s\n' "$low_output" |
    jq -e '
      has("pr_number") and
      has("risk") and
      has("max_risk") and
      has("merge_permitted") and
      has("gate_reason") and
      (.reasons | type == "array") and
      (.blockers | type == "array") and
      has("why_safe_to_merge") and
      has("read_only_guarantee")
    ' >/dev/null && echo yes || echo no
)"

test_script_fixture="$(write_fixture test-script '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["scripts/development-workflow/tests/test-run-epic-risk-classifier.sh"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
test_script_output="$(classify_fixture "$test_script_fixture" low)"
run_test "classifies_workflow_test_script_low" "low" "$(printf '%s\n' "$test_script_output" | jq -r '.risk')"

boundary_fixture="$(write_fixture boundary-risk '{
  "pr_number": 1,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/authenticate-button.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
boundary_output="$(classify_fixture "$boundary_fixture" low)"
run_test "auth_substring_not_high_risk" "low" "$(printf '%s\n' "$boundary_output" | jq -r '.risk')"

medium_fixture="$(write_fixture medium '{
  "pr_number": 2,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["scripts/development-workflow/run-epic-risk-classifier.sh"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0},
  "why_safe_to_merge": {
    "scope": "single read-only classifier helper",
    "tests": "fixture tests cover risk classes",
    "reviewer_outcome": "reviewer loop clean",
    "ci_outcome": "CI green",
    "rollback_or_cleanup_risk": "remove helper and docs if needed"
  }
}')"
medium_output="$(classify_fixture "$medium_fixture" medium)"
run_test "classifies_medium_workflow_script_with_evidence" "medium" "$(printf '%s\n' "$medium_output" | jq -r '.risk')"
run_test "medium_merge_permitted_with_medium_threshold" "true" "$(printf '%s\n' "$medium_output" | jq -r '.merge_permitted')"
run_test "medium_has_why_safe" "single read-only classifier helper" "$(printf '%s\n' "$medium_output" | jq -r '.why_safe_to_merge.scope')"

medium_missing_fixture="$(write_fixture medium-missing '{
  "pr_number": 3,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["scripts/development-workflow/run-epic-risk-classifier.sh"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0},
  "why_safe_to_merge": {
    "scope": "single helper",
    "tests": "fixture tests",
    "reviewer_outcome": "clean",
    "ci_outcome": "",
    "rollback_or_cleanup_risk": "low"
  }
}')"
medium_missing_output="$(classify_fixture "$medium_missing_fixture" medium)"
run_test "blocks_medium_without_evidence" "blocked" "$(printf '%s\n' "$medium_missing_output" | jq -r '.risk')"
run_test "missing_evidence_blocks_merge" "false" "$(printf '%s\n' "$medium_missing_output" | jq -r '.merge_permitted')"

# ---------------------------------------------------------------------------
# CI workflow granularity (issue #1565)
#
# Every .github/workflows change used to score `high`, so a PR that wires a
# test suite into CI exceeded a medium ceiling and could not merge under
# delegated policy — the risk model penalised closing a test-coverage gap.
# Adding a test or lint job now scores medium; deployment, release, and
# permission behavior still score high.
# ---------------------------------------------------------------------------

# ci_workflow_fixture <name> <changed-files-json> — a clean PR differing only
# in which files it touches, with why_safe_to_merge evidence supplied so the
# result reflects file risk rather than the separate evidence blocker.
ci_workflow_fixture() {
  if [ "$#" -ne 2 ] || [ -z "${1:-}" ] || [ -z "${2:-}" ]; then
    printf 'ERROR: ci_workflow_fixture requires <name> <changed-files-json>\n' >&2
    exit 2
  fi
  write_fixture "$1" '{
  "pr_number": 30,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": '"$2"',
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0},
  "why_safe_to_merge": {
    "scope": "ci workflow classification fixture",
    "tests": "fixture tests cover risk classes",
    "reviewer_outcome": "reviewer loop clean",
    "ci_outcome": "CI green",
    "rollback_or_cleanup_risk": "revert the workflow file"
  }
}'
}

ci_workflow_risk() {
  [ "$#" -eq 2 ] || { printf 'ERROR: ci_workflow_risk requires <name> <changed-files-json>\n' >&2; exit 2; }
  classify_fixture "$(ci_workflow_fixture "$1" "$2")" medium | jq -r '.risk'
}

ci_workflow_merge() {
  [ "$#" -eq 2 ] || { printf 'ERROR: ci_workflow_merge requires <name> <changed-files-json>\n' >&2; exit 2; }
  classify_fixture "$(ci_workflow_fixture "$1" "$2")" medium | jq -r '.merge_permitted'
}

# AC-1 / AC-2: the diff shape from PR #1536 — a test workflow plus the workflow
# script it covers — must fit inside a medium ceiling.
run_test "ci_test_workflow_is_medium" "medium" \
  "$(ci_workflow_risk wf-test '[".github/workflows/workflow-tests.yml","scripts/development-workflow/batch-merge.sh"]')"

run_test "ci_test_workflow_alone_is_medium" "medium" \
  "$(ci_workflow_risk wf-test-alone '[".github/workflows/test-pr-review-loop.yml"]')"
run_test "ci_test_workflow_merge_permitted" "true" \
  "$(ci_workflow_merge wf-test-merge '[".github/workflows/test-pr-review-loop.yml"]')"
run_test "ci_lint_workflow_is_medium" "medium" \
  "$(ci_workflow_risk wf-lint '[".github/workflows/markdown-lint.yml"]')"
run_test "ci_shellcheck_workflow_is_medium" "medium" \
  "$(ci_workflow_risk wf-shellcheck '[".github/workflows/shellcheck.yml"]')"

# AC-3: deployment, release, and permission behavior stay high.
run_test "ci_deploy_workflow_is_high" "high" \
  "$(ci_workflow_risk wf-deploy '[".github/workflows/deploy.yml"]')"
run_test "ci_deploy_workflow_blocked_at_medium" "false" \
  "$(ci_workflow_merge wf-deploy-merge '[".github/workflows/deploy.yml"]')"
run_test "ci_release_workflow_is_high" "high" \
  "$(ci_workflow_risk wf-release '[".github/workflows/auto-tag-release.yml"]')"
run_test "ci_policy_workflow_is_high" "high" \
  "$(ci_workflow_risk wf-policy '[".github/workflows/pr-policy.yml"]')"
run_test "ci_permissions_workflow_is_high" "high" \
  "$(ci_workflow_risk wf-permissions '[".github/workflows/permissions.yml"]')"
run_test "ci_permission_workflow_is_high" "high" \
  "$(ci_workflow_risk wf-permission '[".github/workflows/permission-sync.yml"]')"
run_test "ci_token_workflow_is_high" "high" \
  "$(ci_workflow_risk wf-token '[".github/workflows/token-refresh.yml"]')"

# .yaml variants of the allowlist are accepted too.
run_test "ci_test_workflow_yaml_ext_is_medium" "medium" \
  "$(ci_workflow_risk wf-yaml '[".github/workflows/test-thing.yaml"]')"
run_test "ci_singular_test_suffix_is_medium" "medium" \
  "$(ci_workflow_risk wf-singular '[".github/workflows/smoke-test.yml"]')"

# An unrecognised workflow name is not assumed safe.
run_test "ci_unknown_workflow_is_high" "high" \
  "$(ci_workflow_risk wf-unknown '[".github/workflows/e2e-regression.yml"]')"

# The deny-list beats the allowlist: a name claiming both is not a test job.
run_test "ci_test_named_release_workflow_is_high" "high" \
  "$(ci_workflow_risk wf-test-release '[".github/workflows/test-release.yml"]')"

# A test workflow alongside a genuinely sensitive path stays high.
run_test "ci_test_workflow_with_auth_path_is_high" "high" \
  "$(ci_workflow_risk wf-test-auth '[".github/workflows/workflow-tests.yml","auth/token.sh"]')"

# The reason string distinguishes the two categories rather than reusing one.
run_test "ci_test_workflow_reason_is_specific" "yes" \
  "$(classify_fixture "$(ci_workflow_fixture wf-reason '[".github/workflows/test-pr-review-loop.yml"]')" medium \
     | jq -e '.reasons | any(startswith("test or lint CI workflow change:"))' >/dev/null && echo yes || echo no)"
run_test "ci_deploy_workflow_reason_is_sensitive" "yes" \
  "$(classify_fixture "$(ci_workflow_fixture wf-reason-deploy '[".github/workflows/deploy.yml"]')" medium \
     | jq -e '.reasons | any(startswith("sensitive or broad file category:"))' >/dev/null && echo yes || echo no)"

high_fixture="$(write_fixture high '{
  "pr_number": 4,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": [".github/workflows/release.yml", "scripts/development-workflow/auth-token-helper.sh"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
high_output="$(classify_fixture "$high_fixture" high)"
run_test "classifies_high_sensitive_scope" "high" "$(printf '%s\n' "$high_output" | jq -r '.risk')"
run_test "high_merge_permitted_with_high_threshold" "true" "$(printf '%s\n' "$high_output" | jq -r '.merge_permitted')"

blocked_fixture="$(write_fixture blocked '{
  "pr_number": 5,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review", "needs-setup"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "FAILURE"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "failed", "blocking_count": 1, "unresolved_blocking_threads": 1},
  "missing_credentials": true,
  "ambiguous_tracker_state": true,
  "unclear_base_branch": true,
  "force_push_required": true,
  "destructive_action_required": true
}')"
blocked_output="$(classify_fixture "$blocked_fixture" high)"
run_test "hard_blockers_take_precedence" "blocked" "$(printf '%s\n' "$blocked_output" | jq -r '.risk')"
run_test "blocked_not_mergeable" "false" "$(printf '%s\n' "$blocked_output" | jq -r '.merge_permitted')"
run_test "hard_blocker_count" "yes" "$(printf '%s\n' "$blocked_output" | jq -e '.blockers | length >= 8' >/dev/null && echo yes || echo no)"

authorized_push_blocker_fixture="$(write_fixture authorized-push-blocker '{
  "pr_number": 15,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0},
  "force_push_required": true,
  "destructive_action_required": true,
  "branch_push_authorization": {
    "authorization_id": "auth-1",
    "canonical_repo": "lhpaul/ai-dev-framework-template",
    "branch_ref": "refs/heads/feature/test",
    "action": "force-with-lease",
    "expected_remote_tip": "abc123",
    "single_use": true
  }
}')"
authorized_push_blocker_output="$(classify_fixture "$authorized_push_blocker_fixture" high)"
run_test "push_authorization_does_not_clear_force_blocker" "yes" "$(printf '%s\n' "$authorized_push_blocker_output" | jq -e '.blockers[] | select(. == "force-push is required")' >/dev/null && echo yes || echo no)"
run_test "push_authorization_does_not_clear_destructive_blocker" "yes" "$(printf '%s\n' "$authorized_push_blocker_output" | jq -e '.blockers[] | select(. == "destructive action is required")' >/dev/null && echo yes || echo no)"
run_test "push_authorization_still_blocks_merge" "false" "$(printf '%s\n' "$authorized_push_blocker_output" | jq -r '.merge_permitted')"

missing_check_fixture="$(write_fixture missing-check '{
  "pr_number": 6,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
missing_check_output="$(classify_fixture "$missing_check_fixture" high)"
run_test "missing_check_state_blocks" "blocked" "$(printf '%s\n' "$missing_check_output" | jq -r '.risk')"
run_test "missing_check_state_reason_clear" "yes" "$(printf '%s\n' "$missing_check_output" | jq -e '.blockers[] | select(test("missing or ambiguous"))' >/dev/null && echo yes || echo no)"

incomplete_success_fixture="$(write_fixture incomplete-success '{
  "pr_number": 6,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "IN_PROGRESS", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
incomplete_success_output="$(classify_fixture "$incomplete_success_fixture" high)"
run_test "incomplete_success_check_blocks" "blocked" "$(printf '%s\n' "$incomplete_success_output" | jq -r '.risk')"

implementation_plan_skipped_fixture="$(write_fixture implementation-plan-skipped '{
  "pr_number": 7,
  "head": "implementation-plan/955-run-epic-skipped-regression-checks",
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [
    {"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"},
    {"name": "E2E regression (placeholder)", "status": "COMPLETED", "conclusion": "SKIPPED"}
  ],
  "changed_files": ["docs/specs/developments/2026-06-15_run-epic-skipped-regression-checks/2_run-epic-skipped-regression-checks_implementation-plan.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
implementation_plan_skipped_output="$(classify_fixture "$implementation_plan_skipped_fixture" low)"
run_test "implementation_plan_skipped_regression_check_allowed" "low" "$(printf '%s\n' "$implementation_plan_skipped_output" | jq -r '.risk')"
run_test "implementation_plan_skipped_regression_merge_permitted" "true" "$(printf '%s\n' "$implementation_plan_skipped_output" | jq -r '.merge_permitted')"

spec_neutral_fixture="$(write_fixture spec-neutral '{
  "pr_number": 7,
  "head": "spec/955-run-epic-skipped-regression-checks",
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [
    {"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"},
    {"name": "E2E regression (placeholder)", "status": "COMPLETED", "conclusion": "NEUTRAL"}
  ],
  "changed_files": ["docs/specs/developments/2026-06-15_run-epic-skipped-regression-checks/1_run-epic-skipped-regression-checks_specs.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
spec_neutral_output="$(classify_fixture "$spec_neutral_fixture" low)"
run_test "spec_neutral_regression_check_allowed" "low" "$(printf '%s\n' "$spec_neutral_output" | jq -r '.risk')"
run_test "spec_neutral_regression_merge_permitted" "true" "$(printf '%s\n' "$spec_neutral_output" | jq -r '.merge_permitted')"

state_only_success_fixture="$(write_fixture state-only-success '{
  "pr_number": 7,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "legacy", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
state_only_success_output="$(classify_fixture "$state_only_success_fixture" low)"
run_test "empty_status_success_conclusion_allowed" "low" "$(printf '%s\n' "$state_only_success_output" | jq -r '.risk')"
run_test "empty_status_success_conclusion_merge_permitted" "true" "$(printf '%s\n' "$state_only_success_output" | jq -r '.merge_permitted')"

for terminal_conclusion in FAILURE CANCELLED TIMED_OUT ACTION_REQUIRED STARTUP_FAILURE ""; do
  fixture_suffix="${terminal_conclusion:-missing}"
  terminal_fixture="$(write_fixture "terminal-${fixture_suffix}" "{
    \"pr_number\": 7,
    \"merge_state\": \"CLEAN\",
    \"labels\": [\"ready-for-human-review\"],
    \"status_checks\": [{\"name\": \"guard\", \"status\": \"COMPLETED\", \"conclusion\": \"${terminal_conclusion}\"}],
    \"changed_files\": [\"docs/README.md\"],
    \"reviewer\": {\"status\": \"clean\", \"blocking_count\": 0, \"unresolved_blocking_threads\": 0}
  }")"
  terminal_output="$(classify_fixture "$terminal_fixture" high)"
  run_test "completed_${fixture_suffix}_check_blocks" "blocked" "$(printf '%s\n' "$terminal_output" | jq -r '.risk')"
done

for pending_state in IN_PROGRESS QUEUED PENDING EXPECTED; do
  pending_fixture="$(write_fixture "pending-${pending_state}" "{
    \"pr_number\": 7,
    \"merge_state\": \"CLEAN\",
    \"labels\": [\"ready-for-human-review\"],
    \"status_checks\": [{\"name\": \"guard\", \"status\": \"${pending_state}\", \"conclusion\": \"SUCCESS\"}],
    \"changed_files\": [\"docs/README.md\"],
    \"reviewer\": {\"status\": \"clean\", \"blocking_count\": 0, \"unresolved_blocking_threads\": 0}
  }")"
  pending_output="$(classify_fixture "$pending_fixture" high)"
  run_test "${pending_state}_check_blocks" "blocked" "$(printf '%s\n' "$pending_output" | jq -r '.risk')"
done

dedupe_checks_fixture="$(write_fixture dedupe-checks '{
  "pr_number": 8,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [
    {"name": "guard", "status": "COMPLETED", "conclusion": "FAILURE", "completed_at": "2026-06-12T10:00:00Z"},
    {"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS", "completed_at": "2026-06-12T10:05:00Z"}
  ],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
dedupe_checks_output="$(classify_fixture "$dedupe_checks_fixture" low)"
run_test "stale_check_failure_deduped_by_latest_success" "low" "$(printf '%s\n' "$dedupe_checks_output" | jq -r '.risk')"
run_test "stale_check_failure_does_not_block" "true" "$(printf '%s\n' "$dedupe_checks_output" | jq -r '.merge_permitted')"

mixed_timestamp_fixture="$(write_fixture mixed-timestamp-checks '{
  "pr_number": 8,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [
    {"name": "guard", "status": "COMPLETED", "conclusion": "FAILURE", "completed_at": "2026-06-12T10:00:00Z"},
    {"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}
  ],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
mixed_timestamp_output="$(classify_fixture "$mixed_timestamp_fixture" low)"
run_test "mixed_timestamp_checks_use_latest_input_entry" "low" "$(printf '%s\n' "$mixed_timestamp_output" | jq -r '.risk')"
run_test "mixed_timestamp_checks_merge_permitted" "true" "$(printf '%s\n' "$mixed_timestamp_output" | jq -r '.merge_permitted')"

reviewer_available_fixture="$(write_fixture reviewer-available '{
  "pr_number": 9,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
reviewer_available_output="$(classify_fixture "$reviewer_available_fixture" low)"
run_test "reviewer_clean_zero_threads_allowed" "low" "$(printf '%s\n' "$reviewer_available_output" | jq -r '.risk')"
run_test "reviewer_clean_zero_threads_merge_permitted" "true" "$(printf '%s\n' "$reviewer_available_output" | jq -r '.merge_permitted')"

reviewer_unavailable_fixture="$(write_fixture reviewer-unavailable '{
  "pr_number": 10,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "unavailable", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
reviewer_unavailable_output="$(classify_fixture "$reviewer_unavailable_fixture" low)"
run_test "reviewer_unavailable_blocks" "blocked" "$(printf '%s\n' "$reviewer_unavailable_output" | jq -r '.risk')"

one_thread_fixture="$(write_fixture one-thread '{
  "pr_number": 11,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 1}
}')"
one_thread_output="$(classify_fixture "$one_thread_fixture" low)"
run_test "one_unresolved_blocking_thread_blocks" "blocked" "$(printf '%s\n' "$one_thread_output" | jq -r '.risk')"

for blocker_flag in ambiguous_tracker_state unclear_base_branch missing_credentials destructive_action_required force_push_required; do
  blocker_fixture="$(write_fixture "blocker-${blocker_flag}" "{
    \"pr_number\": 12,
    \"merge_state\": \"CLEAN\",
    \"labels\": [\"ready-for-human-review\"],
    \"status_checks\": [{\"name\": \"guard\", \"status\": \"COMPLETED\", \"conclusion\": \"SUCCESS\"}],
    \"changed_files\": [\"docs/README.md\"],
    \"reviewer\": {\"status\": \"clean\", \"blocking_count\": 0, \"unresolved_blocking_threads\": 0},
    \"${blocker_flag}\": true
  }")"
  blocker_output="$(classify_fixture "$blocker_fixture" high)"
  run_test "${blocker_flag}_blocks" "blocked" "$(printf '%s\n' "$blocker_output" | jq -r '.risk')"
done

needs_setup_fixture="$(write_fixture needs-setup '{
  "pr_number": 13,
  "merge_state": "CLEAN",
  "labels": ["ready-for-human-review", "needs-setup"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
needs_setup_output="$(classify_fixture "$needs_setup_fixture" high)"
run_test "needs_setup_label_blocks" "blocked" "$(printf '%s\n' "$needs_setup_output" | jq -r '.risk')"

dirty_merge_fixture="$(write_fixture dirty-merge '{
  "pr_number": 14,
  "merge_state": "DIRTY",
  "labels": ["ready-for-human-review"],
  "status_checks": [{"name": "guard", "status": "COMPLETED", "conclusion": "SUCCESS"}],
  "changed_files": ["docs/README.md"],
  "reviewer": {"status": "clean", "blocking_count": 0, "unresolved_blocking_threads": 0}
}')"
dirty_merge_output="$(classify_fixture "$dirty_merge_fixture" high)"
run_test "dirty_merge_state_blocks" "blocked" "$(printf '%s\n' "$dirty_merge_output" | jq -r '.risk')"

threshold_output="$(classify_fixture "$medium_fixture" low)"
run_test "max_risk_gate_blocks_excess_risk" "false" "$(printf '%s\n' "$threshold_output" | jq -r '.merge_permitted')"
run_test "max_risk_gate_reason" "yes" "$(printf '%s\n' "$threshold_output" | jq -e '.gate_reason | test("exceeds max risk")' >/dev/null && echo yes || echo no)"

live_output="$("$CLASSIFIER" --pr 42 --max-risk low --json)"
run_test "live_pr_path_read_only_classifies" "low" "$(printf '%s\n' "$live_output" | jq -r '.risk')"
run_test "live_pr_path_merge_permitted" "true" "$(printf '%s\n' "$live_output" | jq -r '.merge_permitted')"
run_test "live_pr_path_head_sha_from_headrefoid" "42424242424242424242424242424242424242" "$(printf '%s\n' "$live_output" | jq -r '.head_sha')"
run_test "json_read_only_guarantee" "yes" "$(printf '%s\n' "$live_output" | jq -e '.read_only_guarantee | test("No tracker status")' >/dev/null && echo yes || echo no)"
run_fails_contains "live_pr_view_failure_errors" "failed to read PR #42" env MOCK_GH_MODE=view-fail "$CLASSIFIER" --pr 42 --json
run_fails_contains "live_pr_empty_response_errors" "empty PR response for #42" env MOCK_GH_MODE=view-empty "$CLASSIFIER" --pr 42 --json
run_fails_contains "live_pr_diff_failure_errors" "failed to read changed files for PR #42" env MOCK_GH_MODE=diff-fail "$CLASSIFIER" --pr 42 --json

# Issue #1559: the live rollup keeps superseded runs. A failure followed by a
# passing re-run classifies as green (AC-2); a success followed by a current
# failure still blocks (AC-3); same-named jobs in two workflows stay distinct,
# so one workflow's failure is not hidden by the other's later success.
superseded_rollup='[
  {"__typename": "StatusContext", "context": "policy", "state": "FAILURE", "startedAt": "2026-06-01T05:26:31Z"},
  {"__typename": "CheckRun", "name": "guard", "workflowName": "CI", "status": "COMPLETED", "conclusion": "FAILURE", "startedAt": "2026-06-01T05:26:31Z", "completedAt": "2026-06-01T05:27:00Z"},
  {"__typename": "StatusContext", "context": "policy", "state": "SUCCESS", "startedAt": "2026-06-01T05:28:16Z"},
  {"__typename": "CheckRun", "name": "guard", "workflowName": "CI", "status": "COMPLETED", "conclusion": "SUCCESS", "startedAt": "2026-06-01T05:28:16Z", "completedAt": "2026-06-01T05:29:00Z"}
]'
live_superseded_output="$(env MOCK_ROLLUP_44="$superseded_rollup" "$CLASSIFIER" --pr 44 --max-risk low --json)"
run_test "live_superseded_failure_is_green_1559" "true" "$(printf '%s\n' "$live_superseded_output" | jq -r '.merge_permitted')"
current_failure_rollup='[
  {"__typename": "StatusContext", "context": "policy", "state": "SUCCESS", "startedAt": "2026-06-01T05:26:31Z"},
  {"__typename": "StatusContext", "context": "policy", "state": "FAILURE", "startedAt": "2026-06-01T05:28:16Z"}
]'
live_current_failure_output="$(env MOCK_ROLLUP_44="$current_failure_rollup" "$CLASSIFIER" --pr 44 --max-risk low --json)"
run_test "live_current_failure_still_blocks_1559" "false" "$(printf '%s\n' "$live_current_failure_output" | jq -r '.merge_permitted')"
two_workflow_rollup='[
  {"__typename": "CheckRun", "name": "test", "workflowName": "unit", "status": "COMPLETED", "conclusion": "FAILURE", "startedAt": "2026-06-01T05:26:31Z", "completedAt": "2026-06-01T05:27:00Z"},
  {"__typename": "CheckRun", "name": "test", "workflowName": "e2e", "status": "COMPLETED", "conclusion": "SUCCESS", "startedAt": "2026-06-01T05:28:16Z", "completedAt": "2026-06-01T05:29:00Z"}
]'
live_two_workflow_output="$(env MOCK_ROLLUP_44="$two_workflow_rollup" "$CLASSIFIER" --pr 44 --max-risk low --json)"
run_test "live_same_name_other_workflow_failure_blocks_1559" "false" "$(printf '%s\n' "$live_two_workflow_output" | jq -r '.merge_permitted')"
run_test "live_same_name_other_workflow_failure_named_1559" "yes" "$(printf '%s\n' "$live_two_workflow_output" | jq -e '.blockers[] | select(test("unit / test"))' >/dev/null && echo yes || echo no)"
# A check run "test" of workflow "unit" projects to the name "unit / test";
# a status context literally named "unit / test" must stay a separate check,
# so its newer success cannot erase the run's failure.
name_collision_rollup='[
  {"__typename": "CheckRun", "name": "test", "workflowName": "unit", "status": "COMPLETED", "conclusion": "FAILURE", "startedAt": "2026-06-01T05:26:31Z", "completedAt": "2026-06-01T05:27:00Z"},
  {"__typename": "StatusContext", "context": "unit / test", "state": "SUCCESS", "startedAt": "2026-06-01T05:28:16Z"}
]'
live_name_collision_output="$(env MOCK_ROLLUP_44="$name_collision_rollup" "$CLASSIFIER" --pr 44 --max-risk low --json)"
run_test "live_check_run_and_status_context_name_collision_blocks_1559" "false" "$(printf '%s\n' "$live_name_collision_output" | jq -r '.merge_permitted')"

# --- issue #1497: --pr cannot attach why_safe_to_merge, so a medium-risk PR
# --- classified via --pr always ends up "blocked" without --why-safe-file ---
live_medium_no_evidence_output="$("$CLASSIFIER" --pr 43 --max-risk medium --json)"
run_test "live_pr_medium_risk_without_why_safe_file_is_blocked" "blocked" "$(printf '%s\n' "$live_medium_no_evidence_output" | jq -r '.risk')"
run_test "live_pr_medium_risk_without_why_safe_file_reason" "yes" "$(printf '%s\n' "$live_medium_no_evidence_output" | jq -e '.blockers[] | select(test("why_safe_to_merge"))' >/dev/null && echo yes || echo no)"

why_safe_fixture="$(write_fixture why-safe '{
  "scope": "single read-only classifier helper",
  "tests": "fixture tests cover risk classes",
  "reviewer_outcome": "reviewer loop clean",
  "ci_outcome": "CI green",
  "rollback_or_cleanup_risk": "remove helper and docs if needed"
}')"
live_medium_with_evidence_output="$("$CLASSIFIER" --pr 43 --why-safe-file "$why_safe_fixture" --max-risk medium --json)"
run_test "live_pr_medium_risk_with_why_safe_file_reaches_medium" "medium" "$(printf '%s\n' "$live_medium_with_evidence_output" | jq -r '.risk')"
run_test "live_pr_medium_risk_with_why_safe_file_merge_permitted" "true" "$(printf '%s\n' "$live_medium_with_evidence_output" | jq -r '.merge_permitted')"
run_test "live_pr_why_safe_file_carried_through" "single read-only classifier helper" "$(printf '%s\n' "$live_medium_with_evidence_output" | jq -r '.why_safe_to_merge.scope')"

# --why-safe-file also works with --input mode, and overrides any
# why_safe_to_merge already embedded in the --input file's contents.
why_safe_override_fixture="$(write_fixture why-safe-override '{
  "scope": "overridden via --why-safe-file",
  "tests": "overridden",
  "reviewer_outcome": "overridden",
  "ci_outcome": "overridden",
  "rollback_or_cleanup_risk": "overridden"
}')"
input_with_why_safe_override_output="$("$CLASSIFIER" --input "$medium_fixture" --why-safe-file "$why_safe_override_fixture" --max-risk medium --json)"
run_test "why_safe_file_overrides_input_why_safe" "overridden via --why-safe-file" "$(printf '%s\n' "$input_with_why_safe_override_output" | jq -r '.why_safe_to_merge.scope')"

non_object_why_safe_fixture="$(write_fixture why-safe-non-object '["not", "an", "object"]')"
run_fails_contains "rejects_non_object_why_safe_file" "--why-safe-file must contain a JSON object" \
  "$CLASSIFIER" --pr 43 --why-safe-file "$non_object_why_safe_fixture" --max-risk medium --json
run_fails_contains "rejects_missing_why_safe_file" "input file not found" \
  "$CLASSIFIER" --pr 43 --why-safe-file "$TMP_ROOT/missing-why-safe.json" --max-risk medium --json
run_fails_contains "rejects_flag_as_why_safe_file_value" "--why-safe-file requires a value" \
  "$CLASSIFIER" --pr 43 --why-safe-file --max-risk medium --json

# Unknown --why-safe-file keys warn on stderr without changing classification (#1841).
typo_why_safe_fixture="$(write_fixture why-safe-typo '{
  "scope": "single read-only classifier helper",
  "tests": "fixture tests cover risk classes",
  "reviewer_outcome": "reviewer loop clean",
  "ci_outcome": "CI green",
  "rollback_cleanup_risk": "misspelled key"
}')"
typo_stderr_file="$TMP_ROOT/typo-why-safe.stderr"
typo_stdout="$("$CLASSIFIER" --pr 43 --why-safe-file "$typo_why_safe_fixture" --max-risk medium --json 2>"$typo_stderr_file")"
run_test "why_safe_file_unknown_key_warns_on_stderr" "yes" "$(grep -Fq 'WARNING: --why-safe-file has unknown key(s) that are ignored: "rollback_cleanup_risk" (valid keys' "$typo_stderr_file" && echo yes || echo no)"
run_test "why_safe_file_unknown_key_stdout_stays_json" "blocked" "$(printf '%s\n' "$typo_stdout" | jq -r '.risk')"
run_test "why_safe_file_unknown_key_missing_field_still_blocks" "yes" "$(printf '%s\n' "$typo_stdout" | jq -e '.blockers[] | select(test("why_safe_to_merge"))' >/dev/null && echo yes || echo no)"
multi_why_safe_fixture="$(write_fixture why-safe-multi '{
  "scope": "s", "tests": "t", "reviewer_outcome": "r", "ci_outcome": "c",
  "rollback_or_cleanup_risk": "x", "zeta": 1, "alpha": 2
}')"
multi_stderr_file="$TMP_ROOT/multi-why-safe.stderr"
"$CLASSIFIER" --pr 43 --why-safe-file "$multi_why_safe_fixture" --max-risk medium --json >/dev/null 2>"$multi_stderr_file"
run_test "why_safe_file_mixed_valid_and_multiple_unknown_keys_listed" "yes" "$(grep -Fq 'ignored: "zeta", "alpha" (valid keys' "$multi_stderr_file" && echo yes || echo no)"
empty_key_why_safe_fixture="$(write_fixture why-safe-empty-key '{"": "only an unnamed key"}')"
empty_key_stderr_file="$TMP_ROOT/empty-key-why-safe.stderr"
"$CLASSIFIER" --pr 43 --why-safe-file "$empty_key_why_safe_fixture" --max-risk medium --json >/dev/null 2>"$empty_key_stderr_file"
run_test "why_safe_file_empty_string_key_still_warns" "yes" "$(grep -Fq 'ignored: "" (valid keys' "$empty_key_stderr_file" && echo yes || echo no)"
valid_stderr_file="$TMP_ROOT/valid-why-safe.stderr"
"$CLASSIFIER" --pr 43 --why-safe-file "$why_safe_fixture" --max-risk medium --json >/dev/null 2>"$valid_stderr_file"
run_test "why_safe_file_valid_keys_emit_no_warning" "0" "$(grep -c 'WARNING' "$valid_stderr_file" || true)"

# A fork source must not replace the target product identity.
fork_root="$TMP_ROOT/fork-hub"
mkdir -p "$fork_root"
cat > "$fork_root/.ai-dev-workflow.yaml" <<'YAML'
mode: workflow_hub
workflow_hub:
  product_repos:
    - name: app
      github_repo: lhpaul/ai-dev-framework-template
      guardrails:
        risk_paths:
          - glob: docs/**
            risk: low
            reason: Fork target map
    - name: opaque-wrong-target-configuration-material
      github_repo: example/other
YAML
fork_result="$("$CLASSIFIER" --pr 42 --repo-root "$fork_root" --product-repo app --max-risk low --json)"
run_test "fork_pr_target_map_risk" low "$(printf '%s\n' "$fork_result" | jq -r '.risk')"
run_test "fork_pr_selects_target_map" true "$(printf '%s\n' "$fork_result" | jq -r '[.reasons[] | contains("Fork target map")] | any')"
run_config_fails_metadata "fork_pr_rejects_wrong_target" "opaque-wrong-target-configuration-material" "$CLASSIFIER" --pr 42 --repo-root "$fork_root" --product-repo opaque-wrong-target-configuration-material --json

# #1949: project categories never replace sensitive-path floors.
project_root="$TMP_ROOT/project-risk-map"
mkdir -p "$project_root"
cat > "$project_root/.ai-dev-workflow.yaml" <<'YAML'
guardrails:
  risk_paths:
    - glob: "**"
      risk: low
      reason: "Project ordinary files"
YAML
jq '.changed_files=["docs/store/first-review/release-checklist.json"]' "$low_fixture" > "$TMP_ROOT/incident-risk.json"
incident_risk="$("$CLASSIFIER" --input "$TMP_ROOT/incident-risk.json" --max-risk low --json)"
run_test "release_checklist_docs_are_low_without_map" low "$(printf '%s\n' "$incident_risk" | jq -r '.risk')"
run_test "release_checklist_low_ceiling_permits" true "$(printf '%s\n' "$incident_risk" | jq -r '.merge_permitted')"

for mapped_risk in low medium; do
  cat > "$project_root/.ai-dev-workflow.yaml" <<YAML
guardrails:
  risk_paths:
    - glob: "**"
      risk: $mapped_risk
      reason: "Project ordinary files"
YAML
  for family in auth authentication secret secrets credential credentials permission permissions; do
    for file in "$family/value.txt" "docs/$family/value.txt" "tests/nested/$family"; do
      jq --arg file "$file" '.changed_files=[$file]' "$low_fixture" > "$TMP_ROOT/floor-risk.json"
      floor_risk="$("$CLASSIFIER" --input "$TMP_ROOT/floor-risk.json" --repo-root "$project_root" --max-risk low --json)"
      run_test "floor_${mapped_risk}_${file}" high "$(printf '%s\n' "$floor_risk" | jq -r '.risk')"
      run_test "floor_denies_${mapped_risk}_${file}" false "$(printf '%s\n' "$floor_risk" | jq -r '.merge_permitted')"
    done
  done
done

cat > "$project_root/.ai-dev-workflow.yaml" <<'YAML'
guardrails:
  risk_paths:
    - glob: "**"
      risk: low
      reason: "Project ordinary files"
YAML
for file in scripts/development-workflow/prepare-release-post-merge-cleanup.sh \
    scripts/tools/release.py .github/workflows/auto-tag-release.yml \
    .github/workflows/deploy.yml .claude/commands/prepare-release.md \
    .cursor/commands/prepare-release.md .agents/skills/prepare-release/SKILL.md \
    .codex/skills/prepare-release/SKILL.md scripts/branch-deletion.sh scripts/delete-branch.sh; do
  jq --arg file "$file" '.changed_files=[$file]' "$low_fixture" > "$TMP_ROOT/tooling-risk.json"
  tooling_risk="$("$CLASSIFIER" --input "$TMP_ROOT/tooling-risk.json" --repo-root "$project_root" --json)"
  run_test "tooling_floor_${file}" high "$(printf '%s\n' "$tooling_risk" | jq -r '.risk')"
done

jq '.changed_files=["apps/demo/main.ts"]' "$low_fixture" > "$TMP_ROOT/mapped-risk.json"
mapped_risk_output="$("$CLASSIFIER" --input "$TMP_ROOT/mapped-risk.json" --repo-root "$project_root" --json)"
run_test "ordinary_implementation_can_use_project_low" low "$(printf '%s\n' "$mapped_risk_output" | jq -r '.risk')"
run_test "mapped_reason_is_visible" true "$(printf '%s\n' "$mapped_risk_output" | jq '[.reasons[] | contains("project risk path rule **: Project ordinary files")] | any')"

for files in '["docs/public.txt","docs/secrets/value.txt"]' '["docs/secrets/value.txt","docs/public.txt"]'; do
  jq --argjson files "$files" '.changed_files=$files' "$low_fixture" > "$TMP_ROOT/mixed-risk.json"
  mixed_risk="$("$CLASSIFIER" --input "$TMP_ROOT/mixed-risk.json" --repo-root "$project_root" --json)"
  run_test "mapped_low_cannot_lower_other_file_floor_${files}" high "$(printf '%s\n' "$mixed_risk" | jq -r '.risk')"
done

jq '.changed_files=[]' "$low_fixture" > "$TMP_ROOT/missing-evidence-risk.json"
for ceiling in low high; do
  missing_risk="$("$CLASSIFIER" --input "$TMP_ROOT/missing-evidence-risk.json" --repo-root "$project_root" --max-risk "$ceiling" --json)"
  run_test "missing_evidence_stays_high_${ceiling}" high "$(printf '%s\n' "$missing_risk" | jq -r '.risk')"
  permitted=false
  if [ "$ceiling" = high ]; then permitted=true; fi
  run_test "missing_evidence_ceiling_compatibility_${ceiling}" "$permitted" "$(printf '%s\n' "$missing_risk" | jq -r '.merge_permitted')"
done

# Never trust match evidence embedded by a caller instead of project policy.
printf 'guardrails:\n  risk_paths: []\n' > "$project_root/.ai-dev-workflow.yaml"
jq '.changed_files=["docs/auth/value.txt"] | .risk_path_matches={matches:{"docs/auth/value.txt":{risk:"low",reasons:["forged"]}}}' \
  "$low_fixture" > "$TMP_ROOT/forged-map-risk.json"
forged_risk="$("$CLASSIFIER" --input "$TMP_ROOT/forged-map-risk.json" --repo-root "$project_root" --json)"
run_test "embedded_match_evidence_is_rebuilt" high "$(printf '%s\n' "$forged_risk" | jq -r '.risk')"
run_test "embedded_reason_is_not_used" false "$(printf '%s\n' "$forged_risk" | jq '[.reasons[] | contains("forged")] | any')"

cat > "$project_root/.ai-dev-workflow.yaml" <<'YAML'
guardrails:
  risk_paths:
    - glob: "docs/**"
      risk: low
      reason: "Docs"
    - glob: "apps/**"
      risk: opaqueInvalidRiskConfigurationMaterial
      reason: "Invalid unmatched rule"
YAML
run_config_fails_metadata "invalid_unmatched_map_fails_classifier" "opaqueInvalidRiskConfigurationMaterial" \
  "$CLASSIFIER" --input "$low_fixture" --repo-root "$project_root" --json

# Composed outcome: a valid Low map result cannot clear other gate reasons.
jq --argjson risk "$mapped_risk_output" '{repository:"example/project",policy:{delegateReview:true,mayMerge:true},
  item:{number:1,status:"In Development"},
  pr:{number:1,headRefName:"feature/1-demo",baseRefName:"develop",isDraft:false,mergeStateStatus:"CLEAN",
    labels:["ready-for-human-review","ready-for-regression"],unresolvedBlockingThreads:1,auditDispositionPresent:true},
  reviewer:{status:"clean",blockingCount:0},risk:$risk,
  statusChecks:[{name:"ci",status:"COMPLETED",conclusion:"FAILURE"}],
  checkpoint_policy:{effective:[{item_number:1,stage:"implementation",satisfaction_state:"pending",domain:"technical"}]}}' \
  "$low_fixture" > "$TMP_ROOT/composed-map-gate.json"
composed_gate="$("$REPO_ROOT/scripts/development-workflow/run-epic-delegated-gate.sh" --input "$TMP_ROOT/composed-map-gate.json" --json)"
run_test "mapped_low_keeps_composed_gate_denied" false "$(printf '%s\n' "$composed_gate" | jq -r '.mergePermitted')"
run_test "mapped_low_keeps_ci_reason" true "$(printf '%s\n' "$composed_gate" | jq '[.reasons[] | test("CI|ci|check")] | any')"
run_test "mapped_low_keeps_review_reason" true "$(printf '%s\n' "$composed_gate" | jq '[.reasons[] | test("thread|review")] | any')"
run_test "mapped_low_keeps_checkpoint_reason" true "$(printf '%s\n' "$composed_gate" | jq '[.reasons[] | test("checkpoint")] | any')"

BUDGET_OWNER="$TMP_ROOT/budget-risk-owner"
mkdir -p "$BUDGET_OWNER"
git -C "$BUDGET_OWNER" init -q
git -C "$BUDGET_OWNER" remote add origin https://github.com/lhpaul/ai-dev-framework-template.git
printf 'issue_tracker:\n  provider: none\n' > "$BUDGET_OWNER/.ai-dev-workflow.yaml"
export BUDGET_RISK_MODE=merge
jq '.github_repo="lhpaul/ai-dev-framework-template" | .head_sha="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" | .base="develop"' "$low_fixture" > "$TMP_ROOT/budget-risk.json"
jq --arg root "$BUDGET_OWNER" '{ownerRoot:$root,prs:[{repo:.github_repo,pr:.pr_number,head:.head_sha,base:.base,root:$root,phases:["merge_api"]}]}' "$TMP_ROOT/budget-risk.json" > "$TMP_ROOT/budget-risk-manifest.json"
cd "$BUDGET_OWNER"
budget_result="$(python3 "$REPO_ROOT/scripts/development-workflow/workflow-merge-budget.py" begin --input "$TMP_ROOT/budget-risk-manifest.json" --repo-root "$BUDGET_OWNER")" || { printf '%s\n' "$budget_result" >&2; exit 1; }
budget_session="$(printf '%s\n' "$budget_result" | jq -er '.session')"
baseline_risk="$("$CLASSIFIER" --input "$TMP_ROOT/budget-risk.json" --json)"
bound_risk="$("$CLASSIFIER" --input "$TMP_ROOT/budget-risk.json" --merge-session "$budget_session" --repo-root "$BUDGET_OWNER" --json)"
run_test "optional_session_attaches_durable_metadata" "true" "$(printf '%s\n' "$bound_risk" | jq -r '.budget.admissionValid')"
run_test "optional_session_never_changes_risk" "$(printf '%s\n' "$baseline_risk" | jq -c 'del(.budget)')" "$(printf '%s\n' "$bound_risk" | jq -c 'del(.budget)')"
bad_bound_risk="$("$CLASSIFIER" --input "$TMP_ROOT/budget-risk.json" --merge-session "$TMP_ROOT/missing-session" --repo-root "$BUDGET_OWNER" --json)"
run_test "unreadable_optional_session_preserves_classification" "$(printf '%s\n' "$baseline_risk" | jq -r '.risk')" "$(printf '%s\n' "$bad_bound_risk" | jq -r '.risk')"
unset BUDGET_RISK_MODE

# #1449: --paths-only classifies changed paths with the gate's own rules and
# reports one files entry per path, with floor set for paths a map cannot lower.
paths_root="$TMP_ROOT/paths-only-root"
mkdir -p "$paths_root"
paths_only() {
  local files_json="$1" input="$TMP_ROOT/paths-only.json"
  jq -n --argjson files "$files_json" '{changed_files: $files}' > "$input"
  "$CLASSIFIER" --paths-only --input "$input" --repo-root "$paths_root" --json
}
paths_case() {
  local name="$1" files_json="$2" expected="$3" out
  out="$(paths_only "$files_json")"
  run_test "paths_only_${name}" "$expected" "$(printf '%s\n' "$out" | jq -c '[.risk, [.files[] | [.path, .risk, .floor]]]')"
}
paths_case uncategorized '["apps/main.py"]' '["medium",[["apps/main.py","medium",false]]]'
paths_case test_workflow '[".github/workflows/test-unit.yml"]' '["medium",[[".github/workflows/test-unit.yml","medium",false]]]'
paths_case deploy_workflow '[".github/workflows/deploy.yml"]' '["high",[[".github/workflows/deploy.yml","high",true]]]'
paths_case docs '["docs/a.md"]' '["low",[["docs/a.md","low",false]]]'
paths_case workflow_script '["scripts/development-workflow/x.sh"]' '["medium",[["scripts/development-workflow/x.sh","medium",false]]]'
paths_case mixed '["docs/a.md","apps/main.py","auth/x.py"]' '["high",[["docs/a.md","low",false],["apps/main.py","medium",false],["auth/x.py","high",true]]]'
paths_shape="$(paths_only '["apps/main.py"]')"
run_test "paths_only_output_keys" '["files","read_only_guarantee","reasons","risk"]' "$(printf '%s\n' "$paths_shape" | jq -c 'keys')"
run_test "paths_only_file_entry_keys" '["floor","path","reasons","risk"]' "$(printf '%s\n' "$paths_shape" | jq -c '.files[0] | keys')"
run_test "paths_only_reason" "uncategorized implementation file: apps/main.py" "$(printf '%s\n' "$paths_shape" | jq -r '.files[0].reasons[0]')"

cat > "$paths_root/.ai-dev-workflow.yaml" <<'YAML'
guardrails:
  risk_paths:
    - glob: "**"
      risk: low
      reason: "Project ordinary files"
YAML
paths_case protected_floor_ignores_low_map '["auth/x.py"]' '["high",[["auth/x.py","high",true]]]'
paths_case mapped_low '["apps/main.py"]' '["low",[["apps/main.py","low",false]]]'
mapped_floor_out="$(paths_only '["auth/x.py"]')"
run_test "paths_only_floor_reason_last" "sensitive or broad file category: auth/x.py" "$(printf '%s\n' "$mapped_floor_out" | jq -r '.files[0].reasons[-1]')"
rm -f "$paths_root/.ai-dev-workflow.yaml"

jq -n '{changed_files: ["apps/main.py"]}' > "$TMP_ROOT/paths-only-flags.json"
printf '{"scope":"s"}\n' > "$TMP_ROOT/paths-only-why.json"
run_fails_contains "paths_only_rejects_pr" "--paths-only does not accept" "$CLASSIFIER" --paths-only --pr 42 --json
run_fails_contains "paths_only_rejects_why_safe" "--paths-only does not accept" "$CLASSIFIER" --paths-only --input "$TMP_ROOT/paths-only-flags.json" --why-safe-file "$TMP_ROOT/paths-only-why.json" --json
run_fails_contains "paths_only_rejects_merge_session" "--paths-only does not accept" "$CLASSIFIER" --paths-only --input "$TMP_ROOT/paths-only-flags.json" --merge-session "$TMP_ROOT/none" --json
run_fails_contains "paths_only_requires_json" "--paths-only requires --input <file> and --json" "$CLASSIFIER" --paths-only --input "$TMP_ROOT/paths-only-flags.json"
run_fails_contains "paths_only_requires_input" "--paths-only requires --input <file> and --json" "$CLASSIFIER" --paths-only --json
for rejected in "--pr 42" "--why-safe-file $TMP_ROOT/paths-only-why.json" "--merge-session $TMP_ROOT/none" "--no-json"; do
  status=0
  # shellcheck disable=SC2086 # intentional word splitting of the flag pair
  if [ "$rejected" = "--no-json" ]; then
    "$CLASSIFIER" --paths-only --input "$TMP_ROOT/paths-only-flags.json" >/dev/null 2>&1 || status=$?
  else
    "$CLASSIFIER" --paths-only --input "$TMP_ROOT/paths-only-flags.json" $rejected --json >/dev/null 2>&1 || status=$?
  fi
  run_test "paths_only_exit_64_${rejected%% *}" 64 "$status"
done
run_test "paths_only_ignores_max_risk" "medium" "$("$CLASSIFIER" --paths-only --input "$TMP_ROOT/paths-only-flags.json" --repo-root "$paths_root" --max-risk bogus --json | jq -r '.risk')"

# Regression: the default --input --json output keeps its keys and values; the
# additive files field of changed_file_risk never reaches it.
jq -n '{pr_number: 7, merge_state: "CLEAN", labels: ["ready-for-human-review"],
  status_checks: [{name: "guard", status: "COMPLETED", conclusion: "SUCCESS"}],
  changed_files: ["docs/a.md", "apps/main.py", "auth/x.py", "scripts/development-workflow/x.sh"],
  reviewer: {status: "clean", blocking_count: 0, unresolved_blocking_threads: 0}}' > "$TMP_ROOT/default-regression.json"
run_test "default_output_unchanged_by_files_field" \
  '{"pr_number":7,"title":null,"head_sha":null,"risk":"high","max_risk":"high","merge_permitted":true,"gate_reason":"assigned risk high is within max risk high","reasons":["low-risk docs or tests change: docs/a.md","uncategorized implementation file: apps/main.py","sensitive or broad file category: auth/x.py","workflow script or harness change: scripts/development-workflow/x.sh"],"blockers":[],"why_safe_to_merge":null,"read_only_guarantee":"No tracker status updates, labels, comments, reviewer-loop runs, CI polling, merges, issue closure, or branch deletion were performed."}' \
  "$("$CLASSIFIER" --input "$TMP_ROOT/default-regression.json" --repo-root "$paths_root" --max-risk high --json | jq -c .)"

run_test "no_mutating_gh_commands" "no" "$(
  grep -Eq '(^issue edit|^pr create|^pr merge|^project item-edit|^project item-add|^pr comment|^pr close|^pr edit|mutation)' "$CALL_LOG" && echo yes || echo no
)"

echo ""
echo "=== Summary ==="
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"

if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
