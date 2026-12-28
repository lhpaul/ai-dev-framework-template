#!/usr/bin/env bash
# test-tracker-config-root.sh — tracker reads follow the target repository's
# config (#1806).
#
# The scripts run from a disposable copy (the "host" checkout) whose config
# names board 11, and read disposable target repositories that name board 22.
# A fake gh records which board and which Type field each read asks for, so
# every case asserts both the result and where it came from. Nothing here reads
# or changes the real config, and each case has its own fixtures and log.
#
# Usage: bash scripts/development-workflow/tests/test-tracker-config-root.sh
# covers: scripts/development-workflow/workflow-lib.sh
# covers: scripts/development-workflow/list_open_framework_items.sh
# covers: scripts/development-workflow/framework-mode-backlog-type-gate.sh
# covers: scripts/development-workflow/workflow-batch-plan.sh
# covers: scripts/development-workflow/workflow-next-action.sh
# covers: scripts/development-workflow/discover-workflow-state.sh

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
SOURCE_DIR="$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)"

unset GITHUB_PROJECT_NUMBER GITHUB_PROJECT_OWNER AI_DEV_WORKFLOW_CONFIG_FILE \
  WORKFLOW_MERGE_BUDGET_SESSION WORKFLOW_MERGE_BUDGET_OWNER_ROOT \
  WORKFLOW_TARGET_GITHUB_REPO WORKFLOW_GH_ITEM_LIST_FALLBACK GH_REPO
export WORKFLOW_SKIP_FETCH=1

TMP_ROOT="$(mktemp -d)"
TMP_ROOT="$(CDPATH='' cd -- "$TMP_ROOT" && pwd -P)"
cleanup() {
  python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "${TMP_ROOT:?}"
}
trap cleanup EXIT

PASS_COUNT=0
FAIL_COUNT=0

check() {
  local name="$1" expected="$2" actual="$3"
  if [ "$actual" = "$expected" ]; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name — expected '${expected}', got '${actual}'"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

# --- Fixtures --------------------------------------------------------------

HOST="$TMP_ROOT/host checkout"
HOST_SCRIPTS="$HOST/scripts/development-workflow"
mkdir -p "$HOST_SCRIPTS"
for entry in "$SOURCE_DIR"/*; do
  [ "$(basename "$entry")" = "tests" ] || cp -R "$entry" "$HOST_SCRIPTS/"
done
ln -s "$HOST" "$TMP_ROOT/host-link"

# write_config <file> <provider> <project-number> <type-field> [framework|hub]
# An empty number or Type field leaves that setting out.
write_config() {
  {
    [ "${5:-}" != "hub" ] || printf 'schema_version: 2\nmode: workflow_hub\n'
    printf 'issue_tracker:\n  provider: %s\n' "$2"
    [ -z "$3" ] || printf '  project_number: %s\n' "$3"
    [ -z "$4" ] || printf '  custom_fields:\n    type_field: "%s"\n' "$4"
    [ "${5:-}" != "framework" ] || printf 'template:\n  is_template: true\n'
    [ "${5:-}" != "hub" ] || printf 'workflow_hub:\n  product_repos:\n    - name: app\n      github_repo: acme/app\n      default_branch: main\n'
  } > "$1"
}

host_mode() { write_config "$HOST/.ai-dev-workflow.yaml" github_projects 11 "Tool Type" "$1"; }

# make_repo <dir> — git repository with one development folder that has no
# spec or plan (…501) and one that has a plan (…502).
make_repo() {
  local developments="$1/docs/specs/developments"
  mkdir -p "$developments/20260101000000_501-empty" "$developments/20260101000000_502-planned"
  git -C "$1" init -q -b main
  printf '# Plan\n' > "$developments/20260101000000_502-planned/2_502-planned_implementation-plan.md"
}
EMPTY_DEV="docs/specs/developments/20260101000000_501-empty"
PLANNED_DEV="docs/specs/developments/20260101000000_502-planned"

make_repo "$HOST"
host_mode framework

make_target() {
  make_repo "$TMP_ROOT/$1"
  write_config "$TMP_ROOT/$1/.ai-dev-workflow.yaml" "$2" "$3" "$4" "${5:-}"
}
make_target framework github_projects 22 "Target Type" framework
make_target consumer github_projects 22 "Target Type"
make_target hub github_projects 22 "Target Type" hub
make_target linear linear "" ""
make_repo "$TMP_ROOT/unconfigured"

FRAMEWORK_CFG="$TMP_ROOT/framework/.ai-dev-workflow.yaml"

# Another file for AI_DEV_WORKFLOW_CONFIG_FILE: today it selects only the Type
# field name of an unqualified read.
ENV_CFG="$TMP_ROOT/env.yaml"
write_config "$ENV_CFG" github_projects 33 "Env Type"

# --- Fake gh ---------------------------------------------------------------
# Issue Types by field: board 11 has Tool Type=Feature and Env Type=Bug, board
# 22 has Target Type=Workflow, and the generic Type of both is Refactor.

MOCK_BIN="$TMP_ROOT/bin"
export GH_LOG="$TMP_ROOT/gh.log"
mkdir -p "$MOCK_BIN"
cat > "$MOCK_BIN/gh" <<'MOCK_GH'
#!/usr/bin/env bash
args="$*"
arg_value() {
  local arg
  for arg in ${all[@]+"${all[@]}"}; do
    case "$arg" in "$1="*) printf '%s' "${arg#*=}"; return 0 ;; esac
  done
}
all=("$@")
named() { if [ -n "$1" ]; then printf '{"name":"%s"}' "$1"; else printf 'null'; fi; }
node() {
  printf '{"id":"ITEM_%s","project":{"id":"BOARD_%s","number":%s},"content":{"issueType":null},"status":{"name":"%s"},"configuredType":%s,"customType":null,"compactCustomType":null,"type":{"name":"Refactor"},"priority":null,"size":null}' \
    "$1" "$1" "$1" "$2" "$(named "$3")"
}
case "$args" in
  "auth status"*) ;;
  "repo view --json owner "*) printf 'acme\n' ;;
  "repo view --json name "*) printf 'tools\n' ;;
  "repo view"*) printf '{"nameWithOwner":"acme/tools"}\n' ;;
  "api graphql"*projectV2\(number*)
    number="$(arg_value projectNumber)"
    printf 'board=%s\n' "$number" >> "$GH_LOG"
    printf '{"data":{"user":{"projectV2":{"id":"BOARD_%s"}}}}\n' "$number"
    ;;
  "api graphql"*projectItems*)
    field="$(arg_value typeFieldName)"
    printf 'type_field=%s\n' "$field" >> "$GH_LOG"
    host_type="" target_type=""
    case "$field" in
      "Tool Type") host_type="Feature" ;;
      "Env Type") host_type="Bug" ;;
      "Target Type") target_type="${MOCK_TARGET_TYPE:-Workflow}" ;;
    esac
    printf '{"data":{"repository":{"issue":{"projectItems":{"nodes":[%s,%s],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}}\n' \
      "$(node 11 "In Development" "$host_type")" "$(node 22 Backlog "$target_type")"
    ;;
  "issue list"*)
    printf '[{"number":501,"title":"Item","labels":[],"createdAt":"2026-01-01T00:00:00Z","url":"https://github.com/acme/tools/issues/501"}]\n'
    ;;
  "project item-list "*)
    printf 'board=%s\n' "$3" >> "$GH_LOG"
    case "$3" in
      11) types='"tool Type":"Feature","env Type":"Workflow"' ;;
      22) types='"target Type":"Workflow"' ;;
      *) types='"type":"Workflow"' ;;
    esac
    printf '{"items":[{"content":{"number":501,"repository":"acme/tools","type":"Issue"},"status":"Backlog","title":"Item",%s}],"totalCount":1}\n' "$types"
    ;;
  "pr list"*) printf '[]\n' ;;
  *) printf 'unexpected=%s\n' "$args" >> "$GH_LOG"; exit 1 ;;
esac
MOCK_GH
chmod +x "$MOCK_BIN/gh"

# run <cwd> <command...> — sets OUT, RC and READS (the distinct boards
# and Type fields the command asked gh for).
run() {
  local cwd="$1"
  shift
  : > "$GH_LOG"
  RC=0
  OUT="$(cd "$cwd" && PATH="$MOCK_BIN:$PATH" "$@" 2>/dev/null)" || RC=$?
  READS="$(sort -u "$GH_LOG" | paste -sd ';' -)"
}

# lib <cwd> <function> [args...] — calls one workflow-lib.sh function under the
# shell options its callers use.
lib() {
  local cwd="$1"
  shift
  # shellcheck disable=SC2016 # expanded by the inner shell
  run "$cwd" bash -c 'set -euo pipefail; source "$1"; shift; "$@"' _ "$HOST_SCRIPTS/workflow-lib.sh" "$@"
}

field() { awk -F= -v key="$1" '$1 == key { sub(key "=", ""); print; exit }' <<< "$OUT"; }

HOST_READS="board=11;type_field=Tool Type"
ENV_READS="board=11;type_field=Env Type"
TARGET_READS="board=22;type_field=Target Type"

echo "=== workflow_target_config_file ==="
lib "$TMP_ROOT" workflow_target_config_file "$TMP_ROOT/framework"
check "target_file_other_repository" "0:$FRAMEWORK_CFG" "$RC:$OUT"
lib "$TMP_ROOT" workflow_target_config_file "$HOST"
check "target_file_script_checkout_is_empty" "0:" "$RC:$OUT"
lib "$TMP_ROOT" workflow_target_config_file "$TMP_ROOT/host-link"
check "target_file_symlink_to_script_checkout_is_empty" "0:" "$RC:$OUT"
lib "$TMP_ROOT" workflow_target_config_file "$TMP_ROOT/absent"
check "target_file_missing_root_never_means_script_checkout" "0:$TMP_ROOT/absent/.ai-dev-workflow.yaml" "$RC:$OUT"

echo "=== Argument contract: a config file selects every tracker setting ==="
lib "$TMP_ROOT" workflow_issue_tracker_provider_raw "$TMP_ROOT/linear/.ai-dev-workflow.yaml"
check "provider_from_file" "linear" "$OUT"
lib "$TMP_ROOT" workflow_issue_tracker_project_number "$FRAMEWORK_CFG"
check "project_number_from_file" "22" "$OUT"
lib "$TMP_ROOT" get_tracker_type_for_issue 501 "$FRAMEWORK_CFG"
check "type_from_file" "Workflow|$TARGET_READS" "$OUT|$READS"
lib "$TMP_ROOT" get_tracker_status_for_issue 501 "$FRAMEWORK_CFG"
check "status_from_file" "Backlog|$TARGET_READS" "$OUT|$READS"
lib "$TMP_ROOT" workflow_github_project_item_for_issue 501 22 "$FRAMEWORK_CFG"
check "item_type_field_from_file" "Workflow|$TARGET_READS" "$(jq -r .type <<< "$OUT")|$READS"
lib "$TMP_ROOT" list_open_workflow_type_issues "$FRAMEWORK_CFG"
check "list_from_file" "501|board=22" "$(jq -r '.[].number' <<< "$OUT")|$READS"
lib "$TMP_ROOT" get_tracker_status_for_issue 501 "$TMP_ROOT/linear/.ai-dev-workflow.yaml"
check "linear_status_is_deferred" "TRACKER_ACTION_REQUIRED=read_status|" "${OUT%% *}|$READS"

echo "=== Argument contract: environment variables ==="
AI_DEV_WORKFLOW_CONFIG_FILE="$ENV_CFG" lib "$TMP_ROOT" get_tracker_type_for_issue 501 "$FRAMEWORK_CFG"
check "config_env_ignored_with_file" "Workflow|$TARGET_READS" "$OUT|$READS"
AI_DEV_WORKFLOW_CONFIG_FILE="$ENV_CFG" lib "$TMP_ROOT" list_open_workflow_type_issues "$FRAMEWORK_CFG"
check "config_env_ignored_with_file_in_list" "501|board=22" "$(jq -r '.[].number' <<< "$OUT")|$READS"
GITHUB_PROJECT_NUMBER=11 lib "$TMP_ROOT" get_tracker_status_for_issue 501 "$FRAMEWORK_CFG"
check "project_number_env_wins_over_file" "In Development|board=11;type_field=Target Type" "$OUT|$READS"

echo "=== Argument contract: nothing falls back to the script checkout ==="
printf '' > "$TMP_ROOT/zero-length.yaml"
write_config "$TMP_ROOT/no-number.yaml" github_projects "" "Target Type"
write_config "$TMP_ROOT/bad-number.yaml" github_projects abc "Target Type"
for source in absent.yaml zero-length.yaml no-number.yaml bad-number.yaml; do
  lib "$TMP_ROOT" get_tracker_status_for_issue 501 "$TMP_ROOT/$source"
  check "status_reads_nothing_${source%.yaml}" "0:|" "$RC:$OUT|$READS"
  lib "$TMP_ROOT" get_tracker_type_for_issue 501 "$TMP_ROOT/$source"
  check "type_reads_nothing_${source%.yaml}" "0:|" "$RC:$OUT|$READS"
  lib "$TMP_ROOT" list_open_workflow_type_issues "$TMP_ROOT/$source"
  check "list_reads_nothing_${source%.yaml}" "0:[]|" "$RC:$OUT|$READS"
done
write_config "$TMP_ROOT/no-type-field.yaml" github_projects 22 ""
AI_DEV_WORKFLOW_CONFIG_FILE="$ENV_CFG" lib "$TMP_ROOT" get_tracker_type_for_issue 501 "$TMP_ROOT/no-type-field.yaml"
check "missing_type_field_uses_generic_fields" "Refactor|board=22;type_field=" "$OUT|$READS"

echo "=== Argument contract: omitted or empty keeps today's sources ==="
# From inside another repository: the script checkout's config still applies.
# A workflow hub depends on this when it works in a product checkout.
for extra in omitted empty; do
  args=()
  [ "$extra" = "omitted" ] || args=("")
  lib "$TMP_ROOT/framework" get_tracker_type_for_issue 501 ${args[@]+"${args[@]}"}
  check "type_${extra}_uses_script_checkout" "Feature|$HOST_READS" "$OUT|$READS"
  lib "$TMP_ROOT/framework" get_tracker_status_for_issue 501 ${args[@]+"${args[@]}"}
  check "status_${extra}_uses_script_checkout" "In Development|$HOST_READS" "$OUT|$READS"
  lib "$TMP_ROOT/framework" list_open_workflow_type_issues ${args[@]+"${args[@]}"}
  check "list_${extra}_uses_script_checkout" "[]|board=11" "$(jq -c . <<< "$OUT")|$READS"
  AI_DEV_WORKFLOW_CONFIG_FILE="$ENV_CFG" lib "$TMP_ROOT/framework" get_tracker_type_for_issue 501 ${args[@]+"${args[@]}"}
  check "type_${extra}_keeps_config_env_for_type_field" "Bug|$ENV_READS" "$OUT|$READS"
done

echo "=== Scripts: --repo-root naming another repository ==="
GATE_ARGS=(--issue 501 --status Backlog --artifact-stage "" --branch-pr-evidence none --caller scan)
export AI_DEV_WORKFLOW_CONFIG_FILE="$ENV_CFG"
run "$TMP_ROOT" "$HOST_SCRIPTS/list_open_framework_items.sh" --repo-root "$TMP_ROOT/consumer"
check "list_script_reads_target" "501|board=22" "$(field FRAMEWORK_ITEMS_JSON | jq -r '.[].number')|$READS"
run "$TMP_ROOT" "$HOST_SCRIPTS/framework-mode-backlog-type-gate.sh" ${GATE_ARGS[@]+"${GATE_ARGS[@]}"} --repo-root "$TMP_ROOT/framework"
check "gate_holds_on_target_type" "hold|$TARGET_READS" "$(field RESULT)|$READS"
MOCK_TARGET_TYPE=Feature run "$TMP_ROOT" "$HOST_SCRIPTS/framework-mode-backlog-type-gate.sh" ${GATE_ARGS[@]+"${GATE_ARGS[@]}"} --repo-root "$TMP_ROOT/framework"
check "gate_passes_on_reclassified_target_type" "pass|type_routes_today|$TARGET_READS" "$(field RESULT)|$(field REASON)|$READS"
run "$TMP_ROOT" "$HOST_SCRIPTS/workflow-batch-plan.sh" --repo-root "$TMP_ROOT/framework" "$EMPTY_DEV"
check "batch_plan_holds_on_target_status_and_type" "Backlog|hold-misclassified-type|applied|$TARGET_READS" \
  "$(field STATUS)|$(field NEXT_ACTION)|$(field MISCLASSIFIED_TYPE_CHECK)|$READS"
run "$TMP_ROOT" "$HOST_SCRIPTS/workflow-next-action.sh" --repo-root "$TMP_ROOT/hub" --development "$PLANNED_DEV"
check "next_action_routes_on_target_type" "hub_only|$TARGET_READS" "$(field ROUTING_OUTCOME_CODE)|$READS"
run "$TMP_ROOT" "$HOST_SCRIPTS/discover-workflow-state.sh" --repo-root "$TMP_ROOT/linear"
check "discover_names_target_provider" "1" "$(grep -c '^Provider: linear ' <<< "$OUT" || true)"
unset AI_DEV_WORKFLOW_CONFIG_FILE

echo "=== Scripts: targets without a usable GitHub board ==="
# The script checkout has a board number; a Linear target must not inherit it.
run "$TMP_ROOT" "$HOST_SCRIPTS/workflow-batch-plan.sh" --repo-root "$TMP_ROOT/linear" "$PLANNED_DEV"
check "batch_plan_linear_target_defers_status" "502|" "$(field TRACKER_STATUS_DEFERRED)|$READS"
mkdir -p "$TMP_ROOT/linear/docs/specs/developments/20260101000000_unnumbered"
run "$TMP_ROOT" "$HOST_SCRIPTS/workflow-batch-plan.sh" --repo-root "$TMP_ROOT/linear" docs/specs/developments/20260101000000_unnumbered
check "batch_plan_linear_target_keeps_unnumbered_folder" "0|unnumbered|" "$RC|$(field SLUG)|$(field SKIP_REASON)"
run "$TMP_ROOT" "$HOST_SCRIPTS/list_open_framework_items.sh" --repo-root "$TMP_ROOT/unconfigured"
check "list_script_unconfigured_target_reads_nothing" "ok|[]|" "$(field FRAMEWORK_ITEMS_LOOKUP_STATUS)|$(field FRAMEWORK_ITEMS_JSON)|$READS"
run "$TMP_ROOT" "$HOST_SCRIPTS/discover-workflow-state.sh" --repo-root "$TMP_ROOT/unconfigured"
check "discover_unconfigured_target_names_no_provider" "0:0" "$RC:$(grep -c '^Provider: ' <<< "$OUT" || true)"

echo "=== Scripts: a private local file in the target has no effect ==="
printf 'issue_tracker:\n  project_number: 44\n' > "$TMP_ROOT/framework/.ai-dev-workflow.local.yaml"
run "$TMP_ROOT" "$HOST_SCRIPTS/framework-mode-backlog-type-gate.sh" ${GATE_ARGS[@]+"${GATE_ARGS[@]}"} --repo-root "$TMP_ROOT/framework"
check "gate_ignores_target_private_file" "hold|$TARGET_READS" "$(field RESULT)|$READS"

echo "=== Scripts: default runs keep today's sources ==="
# Without --repo-root, with the script checkout as root, and with a symlink to
# it. AI_DEV_WORKFLOW_CONFIG_FILE still selects the Type field name.
export AI_DEV_WORKFLOW_CONFIG_FILE="$ENV_CFG"
for form in none checkout symlink; do
  root_args=()
  case "$form" in
    checkout) root_args=(--repo-root "$HOST") ;;
    symlink) root_args=(--repo-root "$TMP_ROOT/host-link") ;;
  esac
  host_mode framework
  run "$TMP_ROOT/framework" "$HOST_SCRIPTS/framework-mode-backlog-type-gate.sh" ${GATE_ARGS[@]+"${GATE_ARGS[@]}"} ${root_args[@]+"${root_args[@]}"}
  check "gate_default_$form" "pass|type_routes_today|$ENV_READS" "$(field RESULT)|$(field REASON)|$READS"
  run "$TMP_ROOT/framework" "$HOST_SCRIPTS/workflow-batch-plan.sh" ${root_args[@]+"${root_args[@]}"} "$EMPTY_DEV"
  check "batch_plan_default_$form" "applied|$ENV_READS" "$(field MISCLASSIFIED_TYPE_CHECK)|$READS"
  run "$TMP_ROOT/framework" "$HOST_SCRIPTS/discover-workflow-state.sh" ${root_args[@]+"${root_args[@]}"}
  check "discover_default_$form" "1" "$(grep -c '^Provider: github_projects ' <<< "$OUT" || true)"
  host_mode consumer
  run "$TMP_ROOT/framework" "$HOST_SCRIPTS/list_open_framework_items.sh" ${root_args[@]+"${root_args[@]}"}
  check "list_script_default_$form" "501|board=11" "$(field FRAMEWORK_ITEMS_JSON | jq -r '.[].number')|$READS"
  host_mode hub
  run "$TMP_ROOT/framework" "$HOST_SCRIPTS/workflow-next-action.sh" ${root_args[@]+"${root_args[@]}"} --development "$PLANNED_DEV"
  check "next_action_default_$form" "missing_target|$ENV_READS" "$(field ROUTING_OUTCOME_CODE)|$READS"
done
unset AI_DEV_WORKFLOW_CONFIG_FILE

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
