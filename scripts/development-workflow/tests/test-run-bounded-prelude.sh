#!/usr/bin/env bash
# test-run-bounded-prelude.sh - Fixture tests for shared bounded prelude output shape.
# covers: scripts/development-workflow/run-bounded-prelude.sh
# covers: scripts/development-workflow/run-epic-scope-resolver.sh
# covers: scripts/development-workflow/workflow-lib.sh
# covers: scripts/development-workflow/tests/test-bounded-prelude-performance.py
# covers: scripts/development-workflow/run-epic-risk-classifier.sh
# covers: scripts/development-workflow/workflow-risk-paths.py
# covers: docs/workflow/development-workflow/guardrails.md docs/workflow/development-workflow/guardrails-enforcement.md
# covers: docs/workflow/development-workflow/bounded-run-prelude.md docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
HELPER="$REPO_ROOT/scripts/development-workflow/run-epic-policy-recommender.sh"
PRELUDE="$REPO_ROOT/scripts/development-workflow/run-bounded-prelude.sh"
ITEM_RESOLVER="$REPO_ROOT/scripts/development-workflow/run-item-scope-resolver.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

pass=0
fail=0

run_test() {
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    pass=$((pass + 1))
    printf 'ok %s\n' "$name"
  else
    fail=$((fail + 1))
    printf 'FAIL %s expected=%s actual=%s\n' "$name" "$expected" "$actual"
  fi
}

write_fixture() {
  local name="$1" json="$2"
  local path="$TMP_ROOT/${name}.json"
  printf '%s\n' "$json" >"$path"
  printf '%s\n' "$path"
}

item_scope='{
  "scopeSource": "item",
  "epicNumber": null,
  "itemInput": "1049",
  "resolvedIssueNumber": 1049,
  "baseBranch": "develop-orchestration-command-refactor",
  "baseAmbiguous": false,
  "baseReason": "shared integration branch label",
  "policy": {"delegateReview": false, "mayMerge": false, "mayStartBacklog": false, "maxRisk": "low"},
  "groups": {
    "eligible": [{"number": 1049, "title": "Shared bounded prelude", "status": "Backlog", "type": "Workflow", "labels": [], "body": "workflow orchestration"}],
    "blocked": [], "already_merged": [], "in_review": [], "ambiguous": [], "out_of_scope": []
  },
  "items": [{"number": 1049, "title": "Shared bounded prelude", "status": "Backlog", "type": "Workflow", "labels": [], "body": "workflow orchestration"}]
}'

item_fixture="$(write_fixture item-scope "$item_scope")"
policy_out="$(AI_DEV_WORKFLOW_CONFIG_FILE="$REPO_ROOT/.ai-dev-workflow.yaml" \
  "$HELPER" --scope "$item_fixture" --original-command "/run-item 1049" \
  --delegate-review --may-merge --may-start-backlog true --max-risk medium --json)"

run_test "item_policy_copy_paste" "true" "$(printf '%s\n' "$policy_out" | jq -r '(.copyPasteCommand | test("/run-item 1049"))')"
run_test "item_policy_delegate" "true" "$(printf '%s\n' "$policy_out" | jq -r '.effectivePolicy.delegateReview')"

run_test "prelude_help" "0" "$( "$PRELUDE" --help >/dev/null; echo 0)"
run_test "items_resolver_internal_env_set" "yes" "$(
  grep -Fq 'RUN_EPIC_SCOPE_RESOLVER_INTERNAL_ITEMS=1' "$PRELUDE" && echo yes || echo no
)"
run_test "confirmation_summary_includes_base_reason" "yes" "$(
  grep -Fq 'Base reason' "$PRELUDE" && echo yes || echo no
)"
run_test "confirmation_summary_includes_base_warning" "yes" "$(
  grep -Fq 'Base warning' "$PRELUDE" && echo yes || echo no
)"

run_fails() {
  local name="$1" expected="$2"
  shift 2
  set +e
  local out status
  out="$("$@" 2>&1)"
  status=$?
  set -e
  if [ "$status" -ne 0 ] && grep -Fq -- "$expected" <<<"$out"; then
    pass=$((pass + 1))
    printf 'ok %s\n' "$name"
  else
    fail=$((fail + 1))
    printf 'FAIL %s status=%s\n%s\n' "$name" "$status" "$out"
  fi
}

run_fails "reject_epic_and_issue" "not --epic with item flags" \
  "$PRELUDE" --original-command "/run-item 1" --epic 1047 --issue 1049
run_fails "reject_multiple_item_flags" "exactly one item target flag" \
  "$PRELUDE" --original-command "/run-item 1" --issue 1049 --branch feature/1049-x

guardrails_config="$TMP_ROOT/ai-dev-workflow-linear-guardrails.yaml"
cat > "$guardrails_config" <<'YAML'
schema_version: 2
review:
  on_draft:
    runner:
      - codex
issue_tracker:
  provider: linear
guardrails:
  mode: assisted
  backlog_start:
    allow_without_confirmation: true
  stages:
    spec:
      may_open_pr: true
      may_merge_pr: false
      max_merge_risk: low
    plan:
      may_open_pr: true
      may_merge_pr: false
      max_merge_risk: low
    implementation:
      may_open_pr: true
      may_merge_pr: false
      max_merge_risk: low
YAML

github_config="$TMP_ROOT/ai-dev-workflow-github.yaml"
cat > "$github_config" <<'YAML'
schema_version: 2
issue_tracker:
  provider: github_projects
YAML

absent_guardrails_config="$TMP_ROOT/ai-dev-workflow-linear-no-guardrails.yaml"
cat > "$absent_guardrails_config" <<'YAML'
schema_version: 2
review:
  on_draft:
    runner:
      - codex
issue_tracker:
  provider: linear
YAML

invalid_guardrails_config="$TMP_ROOT/ai-dev-workflow-invalid-guardrails.yaml"
cat > "$invalid_guardrails_config" <<'YAML'
schema_version: 2
issue_tracker:
  provider: linear
guardrails:
  mode: assisted
  stages:
    implementation:
      max_merge_risk: extreme
YAML

stage_guardrails_config="$TMP_ROOT/ai-dev-workflow-stage-guardrails.yaml"
cat > "$stage_guardrails_config" <<'YAML'
schema_version: 2
issue_tracker:
  provider: linear
guardrails:
  mode: assisted
  stages:
    spec:
      may_merge_pr: false
      max_merge_risk: low
    plan:
      may_merge_pr: true
      max_merge_risk: high
    implementation:
      may_merge_pr: true
      max_merge_risk: high
YAML

linear_prelude_out="$(AI_DEV_WORKFLOW_CONFIG_FILE="$guardrails_config" \
  "$PRELUDE" --original-command "/run-item LEA-185" --issue LEA-185 --json)"
run_test "linear_issue_identifier_resolves" "LEA-185" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.scope.resolvedIssueIdentifier')"
run_test "guardrails_section_present" "present" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.guardrails.section')"
run_test "guardrails_backlog_start_applied" "true" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.effectivePolicy.mayStartBacklog')"
run_test "guardrails_merge_stays_false" "false" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.effectivePolicy.mayMerge')"
run_test "guardrails_implementation_merge_reported" "false" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.guardrails.stages.implementation.may_merge_pr')"
run_test "guardrails_policy_source_reported" "guardrails" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.fieldSources.mayStartBacklog')"
run_test "guardrails_policy_not_marked_explicit" "false" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.confirmationReason | test("policy values are explicit")')"
run_test "confirmation_summary_exists" "true" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.confirmationSummary.title == "Run item policy confirmation"')"
run_test "confirmation_summary_scope_lines" "true" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.confirmationSummary.scopeLines | any(test("Resolved item"))')"
run_test "confirmation_summary_base_reason_line" "true" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.confirmationSummary.scopeLines | any(test("Base reason"))')"
run_test "confirmation_summary_policy_lines" "true" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.confirmationSummary.policyLines | any(test("May start Backlog.*guardrails"))')"
run_test "confirmation_summary_copy_paste" "true" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.confirmationSummary.copyPasteLine | test("/run-item LEA-185")')"
run_test "confirmation_summary_read_only" "true" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.confirmationSummary.readOnlyLine | test("No tracker updates")')"
run_test "confirmation_summary_binding" "RUN_ITEM_POLICY_CONFIRMED" "$(printf '%s\n' "$linear_prelude_out" | jq -r '.policyRecommendation.confirmationSummary.invocationBinding.stateName')"

linear_prelude_text="$(AI_DEV_WORKFLOW_CONFIG_FILE="$guardrails_config" \
  "$PRELUDE" --original-command "/run-item LEA-185" --issue LEA-185)"
run_test "text_output_prints_confirmation_summary" "true" "$(
  grep -Fq 'Run item policy confirmation' <<<"$linear_prelude_text" &&
  grep -Fq 'Effective policy:' <<<"$linear_prelude_text" &&
  grep -Fq 'Copy-paste equivalent:' <<<"$linear_prelude_text" &&
  echo true || echo false
)"

linear_target_prelude_out="$(AI_DEV_WORKFLOW_CONFIG_FILE="$guardrails_config" \
  "$PRELUDE" --original-command "/run-item LEA-185" --target LEA-185 --json)"
run_test "linear_target_identifier_resolves" "LEA-185" "$(printf '%s\n' "$linear_target_prelude_out" | jq -r '.scope.resolvedIssueIdentifier')"

linear_resolver_text="$(AI_DEV_WORKFLOW_CONFIG_FILE="$guardrails_config" \
  "$ITEM_RESOLVER" --issue LEA-185)"
run_test "linear_resolver_text_defers_tracker" "true" "$(grep -q 'TRACKER_READ_DEFERRED=yes' <<<"$linear_resolver_text" && echo true || echo false)"

linear_resolver_json="$(AI_DEV_WORKFLOW_CONFIG_FILE="$guardrails_config" \
  "$ITEM_RESOLVER" --issue LEA-185 --json)"
run_test "linear_resolver_json_defers_tracker" "true" "$(printf '%s\n' "$linear_resolver_json" | jq -r '.trackerReadDeferred')"
run_test "linear_resolver_json_uses_backlog_placeholder" "Backlog" "$(printf '%s\n' "$linear_resolver_json" | jq -r '.items[0].status')"
# #1805: the deferred placeholder ran no PR lookup, so its empty PR list is not
# confirmed absence.
run_test "linear_resolver_json_pr_evidence_unavailable" "true" "$(printf '%s\n' "$linear_resolver_json" | jq -r '.items[0].prEvidenceUnavailable')"
run_test "linear_resolver_json_group_pr_evidence_unavailable" "true" "$(printf '%s\n' "$linear_resolver_json" | jq -r '.groups.eligible[0].prEvidenceUnavailable')"

linear_target_json="$(AI_DEV_WORKFLOW_CONFIG_FILE="$guardrails_config" \
  "$ITEM_RESOLVER" --target LEA-185 --json)"
run_test "linear_target_json_defers_tracker" "true" "$(printf '%s\n' "$linear_target_json" | jq -r '.trackerReadDeferred')"

absent_guardrails_out="$(AI_DEV_WORKFLOW_CONFIG_FILE="$absent_guardrails_config" \
  "$PRELUDE" --original-command "/run-item LEA-185" --issue LEA-185 --json)"
run_test "absent_guardrails_section_reported" "absent" "$(printf '%s\n' "$absent_guardrails_out" | jq -r '.guardrails.section')"
run_test "absent_guardrails_backlog_default_applied" "false" "$(printf '%s\n' "$absent_guardrails_out" | jq -r '.policyRecommendation.effectivePolicy.mayStartBacklog')"
run_test "absent_guardrails_review_default_applied" "false" "$(printf '%s\n' "$absent_guardrails_out" | jq -r '.policyRecommendation.effectivePolicy.delegateReview')"
run_test "absent_guardrails_merge_default_applied" "false" "$(printf '%s\n' "$absent_guardrails_out" | jq -r '.policyRecommendation.effectivePolicy.mayMerge')"
run_test "absent_guardrails_risk_default_applied" "low" "$(printf '%s\n' "$absent_guardrails_out" | jq -r '.policyRecommendation.effectivePolicy.maxRisk')"
run_test "absent_guardrails_policy_source_reported" "conservative-defaults" "$(printf '%s\n' "$absent_guardrails_out" | jq -r '.policyRecommendation.fieldSources.delegateReview')"

set +e
invalid_guardrails_out="$(AI_DEV_WORKFLOW_CONFIG_FILE="$invalid_guardrails_config" \
  "$PRELUDE" --original-command "/run-item LEA-185" --issue LEA-185 --json 2>"$TMP_ROOT/invalid-guardrails.stderr")"
invalid_guardrails_status=$?
set -e
run_test "invalid_guardrails_json_fails" "true" "$([ "$invalid_guardrails_status" -ne 0 ] && echo true || echo false)"
run_test "invalid_guardrails_json_detail" "true" "$(
  printf '%s\n' "$invalid_guardrails_out" | jq -r '.detail | test("configuration: guardrails validation error; key=guardrails")' 2>/dev/null || echo false
)"
run_test "invalid_guardrails_json_detail_sanitized" "false" "$(
  printf '%s\n' "$invalid_guardrails_out" | jq -r --arg path "$invalid_guardrails_config" '.detail | contains($path)' 2>/dev/null || echo true
)"

stage_guardrails_out="$(AI_DEV_WORKFLOW_CONFIG_FILE="$stage_guardrails_config" \
  "$PRELUDE" --original-command "/run-item LEA-185" --issue LEA-185 --json)"
run_test "stage_guardrails_active_merge_limit" "false" "$(printf '%s\n' "$stage_guardrails_out" | jq -r '.policyRecommendation.effectivePolicy.mayMerge')"
run_test "stage_guardrails_active_risk_limit" "low" "$(printf '%s\n' "$stage_guardrails_out" | jq -r '.policyRecommendation.effectivePolicy.maxRisk')"

multi_stage_scope="$(write_fixture multi-stage-scope '{
  "items": [
    {"number": 1, "status": "Spec Ready"},
    {"number": 2, "status": "In Development"}
  ]
}')"
multi_stage_guardrails='{
  "stages": {
    "spec": {"max_merge_risk": "low"},
    "plan": {"max_merge_risk": "medium"},
    "implementation": {"max_merge_risk": "high"}
  }
}'
multi_stage_max_risk="$(
  {
    awk '/^guardrails_scope_max_risk/ { in_func = 1 } in_func { print } in_func && /^}/ { exit }' "$PRELUDE"
    printf 'guardrails_scope_max_risk "$1" "$2"\n'
  } | bash -s -- "$multi_stage_guardrails" "$multi_stage_scope"
)"
run_test "stage_guardrails_multi_stage_max_risk_uses_highest" "high" "$multi_stage_max_risk"

run_fails "reject_linear_identifier_with_underscore" "invalid --issue identifier" \
  env AI_DEV_WORKFLOW_CONFIG_FILE="$guardrails_config" "$ITEM_RESOLVER" --issue A_B-123
run_fails "reject_whitespace_issue_identifier" "invalid --issue identifier" \
  env AI_DEV_WORKFLOW_CONFIG_FILE="$guardrails_config" "$ITEM_RESOLVER" --issue "   "
run_fails "reject_linear_identifier_for_non_linear_provider" "invalid --issue identifier" \
  env AI_DEV_WORKFLOW_CONFIG_FILE="$github_config" "$ITEM_RESOLVER" --issue LEA-185

# #1523: `label` is a jq-reserved keyword on jq 1.6; no /run-epic helper may
# bind it. Guards the rename from regressing on machines with newer jq.
reserved_label_count=0
for _f in run-bounded-prelude.sh run-epic-policy-recommender.sh run-epic-scope-resolver.sh; do
  _c=0 _st=0
  _c="$(grep -cE 'as [$]label\b|\([$]label\b|--arg label\b' "$SCRIPT_DIR/../$_f")" || _st=$?
  if [ "$_st" -gt 1 ]; then
    echo "FAIL: no_jq_reserved_label_bindings - grep failed ($_st) on $_f"; fail=$((fail + 1)); _c=0
  fi
  reserved_label_count=$((reserved_label_count + ${_c:-0}))
done
if [ "$reserved_label_count" -eq 0 ]; then
  echo "PASS: no_jq_reserved_label_bindings"; pass=$((pass + 1))
else
  echo "FAIL: no_jq_reserved_label_bindings - found $reserved_label_count bindings"; fail=$((fail + 1))
fi

# ---------------------------------------------------------------------------
# #1449 T3: expected merge risk decision (D7) and its inputs, extracted from
# the prelude and table-tested (same awk extraction as guardrails_scope_max_risk).
# ---------------------------------------------------------------------------
extract_prelude_function() {
  awk -v name="$1" '$0 ~ "^" name "\\(\\) \\{" { in_func = 1 } in_func { print } in_func && /^}/ { exit }' "$PRELUDE"
}
ER_SECTION_FN="$(extract_prelude_function expected_risk_section)"
ER_INPUTS_FN="$(extract_prelude_function expected_risk_inputs)"
run_test "er_section_function_extracted" "true" "$([ -n "$ER_SECTION_FN" ] && [ -n "$ER_INPUTS_FN" ] && echo true || echo false)"

er_section() {
  bash -c "$ER_SECTION_FN"$'\nexpected_risk_section "$1"' -- "$1"
}

POINTER="docs/workflow/development-workflow/guardrails.md#mapping-product-paths-to-low"
SHA="abcdef1234567890abcdef1234567890abcdef12"

# er_input <evidence-json> <classification-json|null> <delegated> <ceiling> <ceiling-source> <max-risk-line> <flag-given>
er_input() {
  jq -nc --argjson ev "$1" --argjson cls "$2" --argjson delegated "$3" --arg ceiling "$4" \
    --arg source "$5" --arg line "$6" --argjson flag "$7" \
    '{evidence: $ev, classification: $cls, delegatedMerge: $delegated,
      ceiling: {value: $ceiling, source: $source}, maxRiskLine: $line, maxRiskFlagGiven: $flag}'
}
ev_unknown() {
  jq -nc --arg code "$1" --arg detail "${2:-}" --argjson moved "${3:-false}" \
    '{status: "unknown", reasonCode: $code, reasonDetail: (if $detail == "" then null else $detail end),
      moved: $moved, source: {kind: "none"}, paths: []}'
}
EV_PR="$(jq -nc --arg sha "$SHA" '{status: "selected", reasonCode: null, reasonDetail: null, moved: false,
  source: {kind: "pull_request", number: 12, sha: $sha, name: null, path: null}, paths: ["x"]}')"
EV_BRANCH="$(jq -nc --arg sha "$SHA" '{status: "selected", reasonCode: null, reasonDetail: null, moved: false,
  source: {kind: "branch", number: null, sha: $sha, name: "fix/12-x", path: null}, paths: ["x"]}')"
EV_PLAN="$(jq -nc '{status: "selected", reasonCode: null, reasonDetail: null, moved: false,
  source: {kind: "plan", number: null, sha: null, name: null, path: "docs/specs/developments/f/2_x_implementation-plan.md"}, paths: ["x"]}')"
EV_MERGED='{"status":"already_merged","reasonCode":"already_merged","reasonDetail":null,"moved":false,"source":{"kind":"none"},"paths":[]}'
cls_file() { # <path> <risk> <reason> <floor>
  jq -nc --arg path "$1" --arg risk "$2" --arg reason "$3" --argjson floor "$4" \
    '{path: $path, risk: $risk, reasons: [$reason], floor: $floor}'
}
cls_of() { # <risk> <file-json>...
  local risk="$1"
  shift
  jq -nc --arg risk "$risk" '{risk: $risk, files: $ARGS.positional}' --jsonargs "$@"
}
F_UNCAT="$(cls_file apps/main.py medium "uncategorized implementation file: apps/main.py" false)"
F_AUTH="$(jq -nc '{path: "auth/x.py", risk: "high", reasons: ["project risk path rule **: Low: auth/x.py", "sensitive or broad file category: auth/x.py"], floor: true}')"
F_SCRIPT="$(cls_file scripts/development-workflow/x.sh medium "workflow script or harness change: scripts/development-workflow/x.sh" false)"
F_TESTWF="$(cls_file .github/workflows/test-unit.yml medium "test or lint CI workflow change: .github/workflows/test-unit.yml" false)"
F_DOCS="$(cls_file docs/a.md low "low-risk docs or tests change: docs/a.md" false)"

lines_of() { jq -r '.lines | join("\n")' <<<"$1"; }
has_line() { grep -Fqx -- "$2" <<<"$(lines_of "$1")" && echo true || echo false; }
has_text() { grep -Fq -- "$2" <<<"$(lines_of "$1")" && echo true || echo false; }

# AC1, row 9: exceeds with a flag ceiling, mappable path, pointer.
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$F_UNCAT")" true low invocation_flag low true)")"
run_test "er_ac1_first_line" "- Expected risk: medium; evidence: open pull request #12 at abcdef1; ceiling low (invocation flag); outcome: Exceeds max risk" "$(jq -r '.lines[0]' <<<"$out")"
run_test "er_ac1_outcome" "exceeds_max_risk" "$(jq -r '.expectedRisk.outcome' <<<"$out")"
run_test "er_ac1_stop_sentence" "true" "$(has_text "$out" "will stop for a human at the merge gate: expected medium is above ceiling low")"
run_test "er_ac1_flag_advice" "true" "$(has_text "$out" "re-run with --max-risk medium. Raising the ceiling widens what the runner may merge without a human.")"
run_test "er_ac1_contributing_reason" "true" "$(has_line "$out" "  - uncategorized implementation file: apps/main.py")"
run_test "er_ac1_pointer" "true" "$(has_text "$out" "$POINTER")"
run_test "er_ac1_no_floor_note" "false" "$(has_text "$out" "is a floor path")"
run_test "er_ac1_no_differs_note_with_flag" "false" "$(has_text "$out" "not the Max risk line")"
run_test "er_advisory_true" "true" "$(jq -r '.expectedRisk.advisory' <<<"$out")"
run_test "er_no_backticks" "false" "$(grep -Fq '`' <<<"$(lines_of "$out")" && echo true || echo false)"

# AC2, row 10: within.
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$F_UNCAT")" true medium invocation_flag medium true)")"
run_test "er_ac2_outcome_label" "Within max risk" "$(jq -r '.expectedRisk.outcomeLabel' <<<"$out")"
run_test "er_ac2_reminder" "true" "$(has_line "$out" "- The merge gate classifies the actual change at merge time; the change can still grow.")"
run_test "er_ac2_no_exceeds_wording" "false" "$(has_text "$out" "stop for a human")"
run_test "er_ac2_no_pointer" "false" "$(has_text "$out" "$POINTER")"

# AC3 / row 8: no evidence; hint and pointer only with a low ceiling.
out="$(er_section "$(er_input "$(ev_unknown no_evidence)" null true low invocation_flag low true)")"
run_test "er_ac3_first_line" "- Expected risk: unknown; evidence: none; ceiling low (invocation flag); outcome: Unknown" "$(jq -r '.lines[0]' <<<"$out")"
run_test "er_ac3_reason" "true" "$(has_line "$out" "- Reason: no implementation plan, branch or pull request yet")"
run_test "er_ac3_low_hint" "true" "$(has_text "$out" "uncategorized files default to medium")"
run_test "er_ac3_low_pointer" "true" "$(has_text "$out" "$POINTER")"
run_test "er_ac3_level_null" "null" "$(jq -r '.expectedRisk.level' <<<"$out")"
run_test "er_ac3_hint_flag" "true" "$(jq -r '.expectedRisk.lowCeilingHint' <<<"$out")"
out="$(er_section "$(er_input "$(ev_unknown no_evidence)" null true medium invocation_flag medium true)")"
run_test "er_ac3_medium_no_hint" "false" "$(has_text "$out" "uncategorized files default to medium")"
run_test "er_ac3_medium_no_pointer" "false" "$(has_text "$out" "$POINTER")"
out="$(er_section "$(er_input "$(ev_unknown plan_names_no_files)" null true low invocation_flag low true)")"
run_test "er_row8_plan_names_no_files_reason" "true" "$(has_line "$out" "- Reason: plan does not name the files to change")"
run_test "er_row8_plan_names_no_files_hint" "true" "$(has_text "$out" "uncategorized files default to medium")"

# AC6 / row 1: delegated merge off, even at high.
out="$(er_section "$(er_input "$EV_PR" "$(cls_of high "$F_AUTH")" false low invocation_flag low true)")"
run_test "er_ac6_not_compared" "- Expected risk: high; evidence: open pull request #12 at abcdef1; ceiling low (invocation flag); outcome: Not compared" "$(jq -r '.lines[0]' <<<"$out")"
run_test "er_ac6_reason" "true" "$(has_line "$out" "- Reason: a human merges in this run")"
run_test "er_ac6_no_exceeds" "false" "$(has_text "$out" "stop for a human")"
run_test "er_ac6_no_raise" "false" "$(has_text "$out" "--max-risk")"
run_test "er_ac6_reason_code" "delegated_merge_off" "$(jq -r '.expectedRisk.reasonCode' <<<"$out")"
out="$(er_section "$(er_input "$(ev_unknown product_repo_unresolved)" null false low guardrails low false)")"
run_test "er_row1_evidence_note" "true" "$(has_line "$out" "- Evidence note: product repository not resolved")"
run_test "er_row1_unknown_level_shown" "true" "$(has_text "$out" "- Expected risk: unknown; evidence: none")"
run_test "er_row1_no_hint" "false" "$(has_text "$out" "uncategorized files default to medium")"
out="$(er_section "$(er_input "$EV_MERGED" null false low invocation_flag low true)")"
run_test "er_row1_merged_note" "true" "$(has_line "$out" "- Evidence note: implementation change already merged; no implementation merge remains")"

# AC7: floors and pointer.
out="$(er_section "$(er_input "$EV_PR" "$(cls_of high "$F_AUTH")" true medium invocation_flag medium true)")"
run_test "er_ac7_floor_only_note" "true" "$(has_line "$out" "- auth/x.py is a floor path; the project path risk map cannot lower it.")"
run_test "er_ac7_floor_only_no_pointer" "false" "$(has_text "$out" "$POINTER")"
run_test "er_ac7_floor_reason_used" "true" "$(has_line "$out" "  - sensitive or broad file category: auth/x.py")"
out="$(er_section "$(er_input "$EV_PR" "$(cls_of high "$F_UNCAT" "$F_AUTH")" true low invocation_flag low true)")"
run_test "er_ac7_floor_mixed_note" "true" "$(has_text "$out" "auth/x.py is a floor path")"
run_test "er_ac7_floor_mixed_no_pointer" "false" "$(has_text "$out" "$POINTER")"
run_test "er_ac7_floor_mixed_order" "sensitive or broad file category: auth/x.py|uncategorized implementation file: apps/main.py" \
  "$(jq -r '[.expectedRisk.contributingPaths[].reason] | join("|")' <<<"$out")"
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$F_SCRIPT" "$F_DOCS")" true low invocation_flag low true)")"
run_test "er_ac7_workflow_script_pointer" "true" "$(has_text "$out" "$POINTER")"
run_test "er_ac7_low_path_not_contributing" "1" "$(jq -r '.expectedRisk.contributingPaths | length' <<<"$out")"
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$F_TESTWF")" true low invocation_flag low true)")"
run_test "er_ac7_test_workflow_pointer" "true" "$(has_text "$out" "$POINTER")"

# AC16 and the other Unknown rows: reasons; no hint or pointer outside row 8.
for spec in \
  "evidence_timeout||false|evidence lookup timed out" \
  "evidence_unavailable|pull_request|false|pull request evidence unavailable" \
  "evidence_unavailable|branch|false|implementation branch cannot be read" \
  "evidence_unavailable|plan|false|implementation plan cannot be read" \
  "evidence_unavailable|internal|false|evidence could not be read" \
  "evidence_unavailable|pull_request|true|evidence moved during lookup" \
  "evidence_unavailable|plan|true|evidence moved during lookup" \
  "product_repo_unresolved||false|product repository not resolved" \
  "risk_map_invalid||false|path risk configuration cannot be read; the merge gate will stop on the same error until it is repaired" \
  "multiple_open_prs||false|more than one open implementation pull request" \
  "multiple_branches||false|more than one implementation branch" \
  "empty_change||false|implementation change has no changed files yet" \
  "unexpected_code||false|evidence could not be read"; do
  IFS='|' read -r code detail moved reason <<<"$spec"
  out="$(er_section "$(er_input "$(ev_unknown "$code" "$detail" "$moved")" null true low invocation_flag low true)")"
  run_test "er_unknown_${code}_${detail}_${moved}_reason" "true" "$(has_line "$out" "- Reason: $reason")"
  run_test "er_unknown_${code}_${detail}_${moved}_outcome" "unknown" "$(jq -r '.expectedRisk.outcome' <<<"$out")"
  run_test "er_unknown_${code}_${detail}_${moved}_no_hint" "false" "$(has_text "$out" "uncategorized files default to medium")"
  run_test "er_unknown_${code}_${detail}_${moved}_no_pointer" "false" "$(has_text "$out" "$POINTER")"
  run_test "er_unknown_${code}_${detail}_${moved}_gate_reminder" "true" "$(has_line "$out" "- The merge gate will classify the actual change.")"
done
out="$(er_section "$(er_input "$(ev_unknown empty_change)" null true low invocation_flag low true)")"
run_test "er_row7_gate_high_note" "true" "$(has_line "$out" "- The merge gate rates a change with no changed-file evidence as high.")"
out="$(er_section "$(er_input "$(ev_unknown evidence_unavailable pull_request true)" null true low invocation_flag low true)")"
run_test "er_moved_detail_kept" "pull_request|true" "$(jq -r '.expectedRisk | "\(.evidenceReasonDetail)|\(.evidenceMoved)"' <<<"$out")"

# Row 5: already merged, delegated on.
out="$(er_section "$(er_input "$EV_MERGED" null true low invocation_flag low true)")"
run_test "er_row5_not_compared" "not_compared" "$(jq -r '.expectedRisk.outcome' <<<"$out")"
run_test "er_row5_reason" "true" "$(has_line "$out" "- Reason: implementation change already merged; no implementation merge remains")"

# Source labels.
out="$(er_section "$(er_input "$EV_BRANCH" "$(cls_of low "$F_DOCS")" true low invocation_flag low true)")"
run_test "er_branch_label" "implementation branch fix/12-x at abcdef1" "$(jq -r '.expectedRisk.source.text' <<<"$out")"
out="$(er_section "$(er_input "$EV_PLAN" "$(cls_of low "$F_DOCS")" true low invocation_flag low true)")"
run_test "er_plan_label" "implementation plan (prediction)" "$(jq -r '.expectedRisk.source.text' <<<"$out")"

# Five-path cap: highest risk first, then path ascending, then "and N more".
many=("$F_AUTH")
for name in g f e d c b; do many+=("$(cls_file "apps/$name.py" medium "uncategorized implementation file: apps/$name.py" false)"); done
out="$(er_section "$(er_input "$EV_PR" "$(cls_of high ${many[@]+"${many[@]}"})" true low invocation_flag low true)")"
run_test "er_cap_order" "auth/x.py apps/b.py apps/c.py apps/d.py apps/e.py" "$(jq -r '[.expectedRisk.contributingPaths[].path] | join(" ")' <<<"$out")"
run_test "er_cap_more_line" "true" "$(has_line "$out" "  - and 2 more")"
run_test "er_cap_more_count" "2" "$(jq -r '.expectedRisk.contributingPathsMore' <<<"$out")"

# Exceeds with no per-file entries above the ceiling: no empty "Contributing paths:" header.
out="$(er_section "$(er_input "$EV_PR" '{"risk":"high","files":[]}' true low invocation_flag low true)")"
run_test "er_exceeds_empty_contrib_outcome" "exceeds_max_risk" "$(jq -r '.expectedRisk.outcome' <<<"$out")"
run_test "er_exceeds_empty_contrib_no_header" "false" "$(has_line "$out" "- Contributing paths:")"
run_test "er_exceeds_nonempty_contrib_header" "true" "$(has_line "$(er_section "$(er_input "$EV_PR" "$(cls_of high "$F_AUTH")" true low invocation_flag low true)")" "- Contributing paths:")"

# Backticks in a path never reach the section.
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$(cls_file 'apps/a`b.py' medium 'uncategorized implementation file: apps/a`b.py' false)")" true low invocation_flag low true)")"
run_test "er_backtick_path_sanitized" "false" "$(grep -Fq '`' <<<"$(lines_of "$out")" && echo true || echo false)"

# AC13: guardrails ceiling differs from the Max risk line.
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$F_UNCAT")" true medium guardrails low false)")"
run_test "er_ac13_within" "Within max risk" "$(jq -r '.expectedRisk.outcomeLabel' <<<"$out")"
run_test "er_ac13_ceiling_text" "true" "$(has_text "$out" "ceiling medium (guardrails stages.implementation.max_merge_risk)")"
run_test "er_ac13_differs_note" "true" "$(has_line "$out" "- The implementation merge uses ceiling medium, not the Max risk line (low).")"
run_test "er_ac13_copy_paste_note" "true" "$(has_line "$out" "- The copy-paste equivalent pins --max-risk low, which would become the ceiling if re-run; pass --max-risk medium to keep the current implementation ceiling.")"
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$F_UNCAT")" true low guardrails low false)")"
run_test "er_ac13_exceeds" "Exceeds max risk" "$(jq -r '.expectedRisk.outcomeLabel' <<<"$out")"
run_test "er_ac13_guardrail_advice" "true" "$(has_text "$out" "raise stages.implementation.max_merge_risk to medium in .ai-dev-workflow.yaml, or pass --max-risk medium for one run")"
run_test "er_ac13_exceeds_no_differs_note" "false" "$(has_text "$out" "not the Max risk line")"
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$F_UNCAT")" true low guardrails_default low false)")"
run_test "er_guardrails_default_text" "true" "$(has_text "$out" "ceiling low (default; stages.implementation.max_merge_risk not set)")"
out="$(er_section "$(er_input "$EV_PR" "$(cls_of medium "$F_UNCAT")" true medium guardrails low true)")"
run_test "er_ac13_flag_given_no_copy_paste_note" "false" "$(has_text "$out" "copy-paste equivalent pins")"

# Delegated-merge and ceiling inputs (AC6, AC13).
er_inputs() { # <effective-policy-json> <guardrails-json> <may-merge-source> <max-risk-source> <max-risk-value> <impl-set>
  local policy="$TMP_ROOT/er-policy.json"
  jq -nc --argjson p "$1" '{effectivePolicy: $p}' > "$policy"
  bash -c "$ER_INPUTS_FN"$'\nexpected_risk_inputs "$@"' -- "$policy" "$2" "$3" "$4" "$5" "$6"
}
G_DELEGATED='{"section":"present","mode":"delegated","stages":{"implementation":{"may_merge_pr":true,"max_merge_risk":"medium"}}}'
G_NO_IMPL_MERGE='{"section":"present","mode":"delegated","stages":{"implementation":{"may_merge_pr":false,"max_merge_risk":"medium"}}}'
G_ASSISTED='{"section":"present","mode":"assisted","stages":{"implementation":{"may_merge_pr":true,"max_merge_risk":"medium"}}}'
G_ABSENT='{"section":"absent","mode":"manual","stages":{"implementation":{"may_merge_pr":false,"max_merge_risk":"low"}}}'
P_ON='{"delegateReview":true,"mayMerge":true,"maxRisk":"low"}'
run_test "er_inputs_flag_without_delegated_review" "false" "$(er_inputs '{"delegateReview":false,"mayMerge":true,"maxRisk":"low"}' "$G_DELEGATED" "" "" low true | jq -r '.delegatedMerge')"
run_test "er_inputs_stage_without_merge" "false" "$(er_inputs "$P_ON" "$G_NO_IMPL_MERGE" guardrails guardrails low true | jq -r '.delegatedMerge')"
run_test "er_inputs_assisted_with_may_merge_flag" "false" "$(er_inputs "$P_ON" "$G_ASSISTED" "" "" low true | jq -r '.delegatedMerge')"
run_test "er_inputs_explicit_flag_in_delegated_mode" "true" "$(er_inputs "$P_ON" "$G_NO_IMPL_MERGE" "" "" low true | jq -r '.delegatedMerge')"
run_test "er_inputs_guardrail_grant" "true" "$(er_inputs "$P_ON" "$G_DELEGATED" guardrails guardrails low true | jq -r '.delegatedMerge')"
run_test "er_inputs_ceiling_flag" '[{"value":"high","source":"invocation_flag"},true]' "$(er_inputs "$P_ON" "$G_DELEGATED" "" "" high true | jq -c '[.ceiling, .maxRiskFlagGiven]')"
run_test "er_inputs_ceiling_guardrails" '[{"value":"medium","source":"guardrails"},false,"low"]' "$(er_inputs "$P_ON" "$G_DELEGATED" guardrails guardrails low true | jq -c '[.ceiling, .maxRiskFlagGiven, .maxRiskLine]')"
run_test "er_inputs_ceiling_guardrails_default" '{"value":"low","source":"guardrails_default"}' "$(er_inputs "$P_ON" '{"section":"present","mode":"delegated","stages":{"implementation":{"may_merge_pr":true,"max_merge_risk":"low"}}}' guardrails guardrails low false | jq -c '.ceiling')"
run_test "er_inputs_ceiling_conservative" '{"value":"low","source":"conservative_defaults"}' "$(er_inputs "$P_ON" "$G_ABSENT" conservative-defaults conservative-defaults low false | jq -c '.ceiling')"

# End-to-end: the guardrails source is guardrails_default when the section is
# present but stages.implementation.max_merge_risk is not set, and the
# internal explicit_stage_keys never reaches the .guardrails output.
default_ceiling_config="$TMP_ROOT/ai-dev-workflow-default-ceiling.yaml"
cat > "$default_ceiling_config" <<'YAML'
schema_version: 2
issue_tracker:
  provider: linear
guardrails:
  mode: delegated
  stages:
    implementation:
      may_merge_pr: true
YAML
default_ceiling_out="$(AI_DEV_WORKFLOW_CONFIG_FILE="$default_ceiling_config" \
  "$PRELUDE" --original-command "/run-item LEA-185" --issue LEA-185 --delegate-review --may-merge --json 2>/dev/null)"
run_test "er_e2e_guardrails_default_source" "guardrails_default|low" "$(jq -r '.policyRecommendation.expectedRisk.ceiling | "\(.source)|\(.value)"' <<<"$default_ceiling_out")"
run_test "er_e2e_guardrails_keys_unchanged" '["audit","backlog_start","mode","section","stages","stop_conditions"]' "$(jq -c '.guardrails | keys' <<<"$default_ceiling_out")"
run_test "er_e2e_linear_pr_evidence_unavailable" "pull request evidence unavailable" "$(jq -r '.policyRecommendation.expectedRisk.reason' <<<"$default_ceiling_out")"
run_test "er_e2e_lines_in_summary" "true" "$(jq -r '.policyRecommendation.confirmationSummary.expectedRiskLines | type == "array" and length > 1' <<<"$default_ceiling_out")"
default_ceiling_text="$(AI_DEV_WORKFLOW_CONFIG_FILE="$default_ceiling_config" \
  "$PRELUDE" --original-command "/run-item LEA-185" --issue LEA-185 --delegate-review --may-merge 2>/dev/null)"
run_test "er_e2e_text_section_order" "Effective policy:|Expected merge risk:|Human checkpoints:" "$(
  grep -E '^(Effective policy|Expected merge risk|Human checkpoints):$' <<<"$default_ceiling_text" | paste -sd'|' -
)"

# AC9 / D12: documentation surfaces link the guardrails note.
DOCS_DIR="$REPO_ROOT/docs/workflow/development-workflow"
run_test "er_doc_guardrails_heading" "true" "$(grep -Fqx '### Mapping product paths to low' "$DOCS_DIR/guardrails.md" && echo true || echo false)"
for doc in "$DOCS_DIR/protocols/91-orchestrate-work-protocol.md" "$DOCS_DIR/bounded-run-prelude.md" "$DOCS_DIR/guardrails-enforcement.md"; do
  run_test "er_doc_link_$(basename "$doc")" "true" "$(grep -Fq 'guardrails.md#mapping-product-paths-to-low' "$doc" && echo true || echo false)"
done

printf '\nResults: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

# Keep the synthetic deadline/search/extractor regressions in the selected CI suite.
python3 "$SCRIPT_DIR/test-bounded-prelude-performance.py"
