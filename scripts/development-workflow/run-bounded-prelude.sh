#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# A single supervisor owns the whole prelude deadline, including configuration
# resolution and shell builtins. Killing the session also stops stalled CLI
# descendants; a per-command timeout alone cannot bound folder extraction.
if [ "${_BOUNDED_PRELUDE_WORKER:-}" != "1" ]; then
  exec python3 - "$SCRIPT_DIR/run-bounded-prelude.sh" "$@" <<'PY_BUDGET'
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

# Unexpected supervisor errors must not render subprocess argv or source paths.
sys.excepthook = lambda *_: print("bounded-prelude: result=error stage=supervisor", file=sys.stderr)
raw_budget = os.environ.get("BOUNDED_PRELUDE_TIMEOUT_SECONDS", "90")
if len(raw_budget) > 4 or not raw_budget.isascii() or not raw_budget.isdecimal() or not 1 <= int(raw_budget) <= 3600:
    print("bounded-prelude: invalid timeout budget (expected 1..3600 seconds)", file=sys.stderr)
    sys.exit(64)
budget = int(raw_budget)
started = time.monotonic()
with tempfile.TemporaryDirectory(prefix="bounded-prelude-") as temp:
    stage_file = Path(temp) / "stage"
    stage_file.write_text("startup")
    trace_file = Path(temp) / "stages"
    trace_file.write_text("")
    env = dict(os.environ, _BOUNDED_PRELUDE_WORKER="1", _BOUNDED_PRELUDE_STAGE_FILE=str(stage_file),
               _BOUNDED_PRELUDE_TRACE_FILE=str(trace_file))
    process = subprocess.Popen(["bash", sys.argv[1], *sys.argv[2:]], env=env,
                               stdin=subprocess.DEVNULL, start_new_session=True)

    def stop_tree():
        # Always signal the group, even if its leader has already exited.
        for sig in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(process.pid, sig)
            except ProcessLookupError:
                pass
            if sig == signal.SIGTERM:
                time.sleep(0.1)
                # Reap an exited leader before signalling its group again
                # (macOS may return EPERM for an unreaped, zombie-only group).
                process.poll()
        process.wait()

    def interrupted(signum, _frame):
        stop_tree()
        sys.exit(128 + signum)

    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGINT, interrupted)
    try:
        result = process.wait(timeout=max(0, budget - (time.monotonic() - started)))
    except subprocess.TimeoutExpired:
        stop_tree()
        # Only fixed stage names cross this diagnostic boundary. No argv,
        # configuration bytes, remote output or user-supplied values are logged.
        stage = stage_file.read_text().strip()
        if stage not in {"startup", "configuration", "guardrails", "scope", "artifacts", "policy", "expected_risk", "output"}:
            stage = "unknown"
        print(f"bounded-prelude: result=timeout stage={stage} budget_seconds={budget}", file=sys.stderr)
        if "--json" in sys.argv[2:]:
            print(json.dumps({"stopCondition": "prelude_timeout", "stage": stage,
                              "budgetSeconds": budget,
                              "readOnlyGuarantee": "No tracker or artifact mutations were performed."}))
        sys.exit(124)
    # Fatal configuration errors have a strict metadata-only stderr contract.
    # Buffer progress until success; timeout already reports the last stage.
    if result == 0:
        print(trace_file.read_text(), end="", file=sys.stderr)
    sys.exit(result if result >= 0 else 128 - result)
PY_BUDGET
fi
unset _BOUNDED_PRELUDE_WORKER
prelude_stage() {
  printf '%s' "$1" > "$_BOUNDED_PRELUDE_STAGE_FILE"
  printf 'bounded-prelude: stage=%s elapsed_seconds=%s\n' "$1" "$SECONDS" >> "$_BOUNDED_PRELUDE_TRACE_FILE"
}
prelude_stage configuration
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/development-workflow/run-bounded-prelude.sh --original-command "<text>" [--json] \
    (--epic <issue> | --items <list> | --target <token> | --issue <n> | --branch <name> | --pr <n> | --development <path>) \
    [--base <branch>] [--delegate-review|--no-delegate-review] [--may-merge|--no-may-merge] \
    [--may-start-backlog <true|false>] [--max-risk <low|medium|high>] [--checkpoints-file <json-array>]

Read-only shared bounded prelude for /run-item and /run-epic: scope resolution,
repository guardrails snapshot, and policy/checkpoint recommendation. No tracker,
branch, PR, merge, or cleanup mutation.
Global deadline: BOUNDED_PRELUDE_TIMEOUT_SECONDS (default 90; range 1..3600).
Safe stage diagnostics go to stderr; timeout exits 124.

Item scope only (/run-item): the confirmation summary adds an advisory
"Expected merge risk" section (#1449). It predicts the implementation change's
risk from the open pull request, implementation branch or plan, classifies the
paths with the merge gate's own rules, and compares the result with the
implementation merge ceiling. The lookup is read-only (never fetches) and uses
at most min(30, budget/3, budget - elapsed - 5) seconds of the deadline; a
lookup that runs out reports "evidence lookup timed out". The section never
changes the policy, the copy-paste command or the confirmation, and never
fails the prelude. --epic and --items runs do not include it.
EOF
}

original_command=""
json_output=0
scope_epic_set=0
scope_items_set=0
item_selector_count=0
epic_number=""
items_arg=""
item_target=""
item_issue=""
item_branch=""
item_pr=""
item_development=""
base_override=""
delegate_review_override=""
may_merge_override=""
may_start_backlog_override=""
max_risk_override=""
checkpoints_file=""

error_exit() {
  echo "ERROR: $*" >&2
  exit 1
}

emit_guardrails_unreadable_stop() {
  local detail="${1:-}"
  local affected="${original_command:-unknown scope}"
  local human_action="fix the guardrails block in .ai-dev-workflow.yaml, then rerun the bounded command"
  if [ "$json_output" -eq 1 ]; then
    jq -nc --arg detail "$detail" --arg affected "$affected" --arg humanAction "$human_action" \
      '{stopCondition: "guardrails_config_unreadable", affectedWorkItem: $affected, humanActionRequired: $humanAction, readOnlyGuarantee: "No tracker updates, branch creation, PR edits, labels, comments, merges, issue closure, or branch deletion were performed.", detail: $detail}'
    exit 1
  fi
  printf "STOP: guardrail 'guardrails_config_unreadable' halted this run\n"
  printf 'Affected work item: %s\n' "$affected"
  printf 'Human action required: %s\n' "$human_action"
  if [ -n "$detail" ]; then
    printf '%s\n' "$detail" >&2
  fi
  exit 1
}

# emit_misclassified_type_stop <issue> <reason_text>
#
# Single-item routing stop for #1583: a framework-mode repository's Backlog
# item is Type Workflow with no work started
# (framework-mode-backlog-type-gate.sh RESULT=stop). Modeled on
# emit_guardrails_unreadable_stop's shape (stopCondition / affectedWorkItem
# / humanActionRequired / readOnlyGuarantee).
emit_misclassified_type_stop() {
  local issue="$1"
  local reason_text="$2"
  local affected="#${issue}"
  local human_action="Re-classify issue #${issue} as Feature, Bug, or Refactor, then rerun."
  if [ "$json_output" -eq 1 ]; then
    jq -nc --arg detail "$reason_text" --arg affected "$affected" --arg humanAction "$human_action" \
      '{stopCondition: "missing_tracker_context", affectedWorkItem: $affected, humanActionRequired: $humanAction, readOnlyGuarantee: "No tracker updates, branch creation, PR edits, labels, comments, merges, issue closure, or branch deletion were performed.", detail: $detail}'
    exit 1
  fi
  printf "STOP: guardrail 'missing_tracker_context' halted this run\n"
  printf 'Affected work item: %s\n' "$affected"
  printf 'Human action required: %s\n' "$human_action"
  printf '%s\n' "$reason_text" >&2
  exit 1
}

require_value() {
  local option="$1"
  if [ "$#" -lt 2 ] || [ -z "${2:-}" ] || [ "${2#--}" != "$2" ]; then
    echo "$option requires a value." >&2
    usage >&2
    exit 64
  fi
}

sanitize_guardrails_parse_detail() {
  # This is an error boundary, not a configuration/source-content transport.
  printf 'configuration: guardrails validation error; key=guardrails\n'
}

read_guardrails_json() {
  local config_file py_result _py_exit err_file parse_detail
  if ! config_file="$(workflow_effective_config_file 2>/dev/null)"; then
    printf '%s\n' '{"section":"absent","mode":"manual","backlog_start":false,"stages":{"spec":{"may_open_pr":true,"may_merge_pr":false,"max_merge_risk":"low","required_evidence":[]},"plan":{"may_open_pr":true,"may_merge_pr":false,"max_merge_risk":"low","required_evidence":[]},"implementation":{"may_open_pr":true,"may_merge_pr":false,"max_merge_risk":"low","required_evidence":[]}},"stop_conditions":[],"audit":{"pr_disposition_record":"not_required","work_item_ledger_record":"not_required"}}'
    return 0
  fi

  _py_exit=0
  err_file="$(mktemp)"
  py_result="$(python3 - "$config_file" "$SCRIPT_DIR/workflow-config-resolver.py" 2>"$err_file" <<'PYEOF'
import importlib.util
import json
from pathlib import Path
import sys


DEFAULT_STAGE = {
    "may_open_pr": True,
    "may_merge_pr": False,
    "max_merge_risk": "low",
    "required_evidence": [],
}
DEFAULT_STAGES = {
    "spec": dict(DEFAULT_STAGE),
    "plan": dict(DEFAULT_STAGE),
    "implementation": dict(DEFAULT_STAGE),
}
DEFAULT_AUDIT = {
    "pr_disposition_record": "not_required",
    "work_item_ledger_record": "not_required",
}


def as_bool(value):
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        return value.strip().lower() == "true"
    return bool(value)


def default_guardrails(section="absent"):
    return {
        "section": section,
        "mode": "manual",
        "backlog_start": False,
        "stages": DEFAULT_STAGES,
        "stop_conditions": [],
        "audit": DEFAULT_AUDIT,
        # Internal (#1449); removed by the prelude right after reading.
        "explicit_stage_keys": {},
    }


try:
    sys.dont_write_bytecode = True
    resolver_path = Path(sys.argv[2])
    spec = importlib.util.spec_from_file_location("workflow_config_resolver", resolver_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"could not load {resolver_path}")
    resolver = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(resolver)
    cfg = resolver.parse_yaml_subset(Path(sys.argv[1]))
    guardrails = cfg.get('guardrails') if isinstance(cfg, dict) else None
    if not isinstance(guardrails, dict):
        print(json.dumps(default_guardrails()))
        sys.exit(0)
    mode = guardrails.get('mode', 'manual')
    if mode not in ('manual', 'assisted', 'delegated', 'autonomous'):
        raise ValueError(f"guardrails.mode must be manual, assisted, delegated, or autonomous, got {mode!r}")
    backlog_start_cfg = guardrails.get('backlog_start', {})
    if isinstance(backlog_start_cfg, dict):
        allow = backlog_start_cfg.get('allow_without_confirmation', False)
    else:
        allow = False
    stages_cfg = guardrails.get("stages", {})
    stages = {}
    explicit_stage_keys = {}
    for stage in ("spec", "plan", "implementation"):
        cfg_stage = stages_cfg.get(stage, {}) if isinstance(stages_cfg, dict) else {}
        explicit_stage_keys[stage] = sorted(str(key) for key in cfg_stage) if isinstance(cfg_stage, dict) else []
        stage_out = dict(DEFAULT_STAGE)
        if isinstance(cfg_stage, dict):
            if "may_open_pr" in cfg_stage:
                stage_out["may_open_pr"] = as_bool(cfg_stage["may_open_pr"])
            if "may_merge_pr" in cfg_stage:
                stage_out["may_merge_pr"] = as_bool(cfg_stage["may_merge_pr"])
            if "max_merge_risk" in cfg_stage:
                risk = cfg_stage["max_merge_risk"]
                if risk not in ("low", "medium", "high"):
                    raise ValueError(
                        f"guardrails.stages.{stage}.max_merge_risk must be low, medium, or high, got {risk!r}"
                    )
                stage_out["max_merge_risk"] = risk
            evidence = cfg_stage.get("required_evidence", [])
            stage_out["required_evidence"] = evidence if isinstance(evidence, list) else []
        stages[stage] = stage_out
    stops = guardrails.get("stop_conditions", [])
    audit_cfg = guardrails.get("audit", {})
    audit = dict(DEFAULT_AUDIT)
    if isinstance(audit_cfg, dict):
        audit["pr_disposition_record"] = audit_cfg.get("pr_disposition_record", "not_required")
        audit["work_item_ledger_record"] = audit_cfg.get("work_item_ledger_record", "not_required")
    print(json.dumps({
        "section": "present",
        "mode": mode,
        "backlog_start": as_bool(allow),
        "stages": stages,
        "stop_conditions": stops if isinstance(stops, list) else [],
        "audit": audit,
        # Internal (#1449): which stage keys the configuration sets. The
        # prelude copies the one flag it needs and removes this field, so the
        # .guardrails output keeps exactly its existing keys.
        "explicit_stage_keys": explicit_stage_keys,
    }))
except Exception as exc:
    formatter = getattr(locals().get("resolver"), "format_config_error", None)
    print(formatter(exc, key="guardrails") if formatter else "configuration: validation error", file=sys.stderr)
    sys.exit(2)
PYEOF
  )" || _py_exit=$?

  if [ "$_py_exit" -eq 2 ]; then
    parse_detail="$(awk 'BEGIN{out=""} {out = out (out == "" ? "" : " ") $0} END{print out}' "$err_file")" || parse_detail=""
    rm -f "$err_file"
    if [ -n "$parse_detail" ]; then
      sanitize_guardrails_parse_detail "$parse_detail" >&2
      return 2
    fi
    printf 'failed to read guardrails from workflow config\n' >&2
    return 2
  fi
  if [ "$_py_exit" -ne 0 ]; then
    rm -f "$err_file"
    printf 'unexpected guardrails parser failure\n' >&2
    return 2
  fi
  rm -f "$err_file"

  printf '%s\n' "$py_result"
}

json_get() {
  local json="$1" filter="$2"
  printf '%s\n' "$json" | jq -r "$filter"
}

guardrails_scope_may_merge() {
  local guardrails="$1" scope_file="$2"
  jq -nr --argjson guardrails "$guardrails" --slurpfile scope "$scope_file" '
    def infer_stage($status):
      ($status | ascii_downcase) as $s |
      if $s == "backlog" or ($s | test("(^|[^[:alnum:]])(writing spec|spec in review|spec ready|spec)([^[:alnum:]]|$)")) then "spec"
      elif $s | test("(^|[^[:alnum:]])(writing plan|plan in review|plan ready|plan)([^[:alnum:]]|$)") then "plan"
      elif $s | test("(^|[^[:alnum:]])(in development|development in review|development|implementing|implementation)([^[:alnum:]]|$)") then "implementation"
      else "implementation"
      end;
    [$scope[0].items[]? | infer_stage(.status // "")] | unique as $stages |
    if ($stages | length) == 0 then "false"
    elif all($stages[]; ($guardrails.stages[.].may_merge_pr // false) == true) then "true"
    else "false"
    end
  '
}

guardrails_scope_max_risk() {
  local guardrails="$1" scope_file="$2"
  jq -nr --argjson guardrails "$guardrails" --slurpfile scope "$scope_file" '
    def infer_stage($status):
      ($status | ascii_downcase) as $s |
      if $s == "backlog" or ($s | test("(^|[^[:alnum:]])(writing spec|spec in review|spec ready|spec)([^[:alnum:]]|$)")) then "spec"
      elif $s | test("(^|[^[:alnum:]])(writing plan|plan in review|plan ready|plan)([^[:alnum:]]|$)") then "plan"
      elif $s | test("(^|[^[:alnum:]])(in development|development in review|development|implementing|implementation)([^[:alnum:]]|$)") then "implementation"
      else "implementation"
      end;
    def rank($risk): {"low":1,"medium":2,"high":3}[$risk] // 1;
    [$scope[0].items[]? | infer_stage(.status // "")] | unique as $stages |
    if ($stages | length) == 0 then "low"
    else [$stages[] | ($guardrails.stages[.].max_merge_risk // "low")] | max_by(rank(.))
    end
  '
}

# Expected merge risk (#1449). Advisory only: nothing here changes the policy,
# the confirmation, the copy-paste command or the prelude's exit status.
EXPECTED_RISK_SHARE_MAX_SECONDS=30
EXPECTED_RISK_OUTPUT_RESERVE_SECONDS=5

# expected_risk_share_seconds: seconds of the global deadline the evidence
# lookup may use: min(30, floor(budget / 3), budget - elapsed - 5).
expected_risk_share_seconds() {
  local budget="${BOUNDED_PRELUDE_TIMEOUT_SECONDS:-90}" share remaining
  share=$(( budget / 3 ))
  if [ "$share" -gt "$EXPECTED_RISK_SHARE_MAX_SECONDS" ]; then
    share="$EXPECTED_RISK_SHARE_MAX_SECONDS"
  fi
  remaining=$(( budget - SECONDS - EXPECTED_RISK_OUTPUT_RESERVE_SECONDS ))
  if [ "$remaining" -lt "$share" ]; then
    share="$remaining"
  fi
  printf '%s\n' "$share"
}

# expected_risk_inputs <policy-file> <guardrails-json> <may-merge-source>
#   <max-risk-source> <max-risk-value> <implementation-max-risk-set>
# Prints {delegatedMerge, ceiling: {value, source}, maxRiskLine,
# maxRiskFlagGiven}. An empty source means the flag was explicit. A flag never
# grants merge that the guardrails mode forbids.
expected_risk_inputs() {
  local policy_file="$1" guardrails="$2" may_merge_source="$3" max_risk_source="$4"
  local max_risk_value="$5" impl_max_set="$6"
  jq -c --argjson g "$guardrails" --arg mayMergeSource "$may_merge_source" \
    --arg maxRiskSource "$max_risk_source" --arg maxRiskValue "$max_risk_value" \
    --arg implMaxSet "$impl_max_set" '
    .effectivePolicy as $p
    | (($g.mode // "manual") as $m | $m == "delegated" or $m == "autonomous") as $modeAllows
    | {
        delegatedMerge: (($p.delegateReview == true) and ($p.mayMerge == true) and $modeAllows
          and ($mayMergeSource == "" or ($g.stages.implementation.may_merge_pr == true))),
        ceiling: (
          if $maxRiskSource == "" then {value: $maxRiskValue, source: "invocation_flag"}
          elif ($g.section // "absent") == "present" then
            {value: ($g.stages.implementation.max_merge_risk // "low"),
             source: (if $implMaxSet == "true" then "guardrails" else "guardrails_default" end)}
          else {value: "low", source: "conservative_defaults"}
          end),
        maxRiskLine: ($p.maxRisk // "low"),
        maxRiskFlagGiven: ($maxRiskSource == "")
      }' "$policy_file"
}

# expected_risk_section <input-json>
# D7 decision over {evidence, classification, delegatedMerge, ceiling,
# maxRiskLine, maxRiskFlagGiven}; prints {expectedRisk, lines}. First match
# wins. The lines are plain text with no backtick characters.
expected_risk_section() {
  local input="$1"
  jq -c '
    def rank: {"low": 1, "medium": 2, "high": 3}[.] // 3;
    def short_sha: if type == "string" then .[0:7] else "unknown" end;
    def pointer: "docs/workflow/development-workflow/guardrails.md#mapping-product-paths-to-low";
    def known_codes: ["evidence_timeout", "evidence_unavailable", "product_repo_unresolved",
      "risk_map_invalid", "multiple_open_prs", "already_merged", "multiple_branches",
      "empty_change", "no_evidence", "plan_names_no_files"];
    def reason_for($code; $detail; $moved):
      if $code == "evidence_unavailable" and $moved then "evidence moved during lookup"
      elif $code == "evidence_timeout" then "evidence lookup timed out"
      elif $code == "evidence_unavailable" then
        ({"pull_request": "pull request evidence unavailable",
          "branch": "implementation branch cannot be read",
          "plan": "implementation plan cannot be read"}[$detail // "internal"] // "evidence could not be read")
      elif $code == "product_repo_unresolved" then "product repository not resolved"
      elif $code == "risk_map_invalid" then "path risk configuration cannot be read; the merge gate will stop on the same error until it is repaired"
      elif $code == "multiple_open_prs" then "more than one open implementation pull request"
      elif $code == "already_merged" then "implementation change already merged; no implementation merge remains"
      elif $code == "multiple_branches" then "more than one implementation branch"
      elif $code == "empty_change" then "implementation change has no changed files yet"
      elif $code == "no_evidence" then "no implementation plan, branch or pull request yet"
      elif $code == "plan_names_no_files" then "plan does not name the files to change"
      elif $code == "delegated_merge_off" then "a human merges in this run"
      else null end;
    def outcome_text:
      {"within_max_risk": "Within max risk", "exceeds_max_risk": "Exceeds max risk",
       "unknown": "Unknown", "not_compared": "Not compared"}[.];
    def ceiling_source_text:
      {"invocation_flag": "invocation flag",
       "guardrails": "guardrails stages.implementation.max_merge_risk",
       "guardrails_default": "default; stages.implementation.max_merge_risk not set",
       "conservative_defaults": "conservative defaults"}[.] // "unknown";

    . as $in
    | ($in.evidence // {}) as $ev
    | ($in.classification) as $cls
    | ($ev.moved == true) as $moved
    | (if $ev.status == "selected" and ($cls | type) == "object" then null
       elif $ev.status == "already_merged" then "already_merged"
       elif ($ev.reasonCode | type) == "string" and (known_codes | index($ev.reasonCode)) != null
            and $ev.status == "unknown" then $ev.reasonCode
       else "evidence_unavailable" end) as $evCode
    | (if $evCode == "evidence_unavailable" and ((known_codes | index($ev.reasonCode // "")) == null or $ev.status != "unknown")
       then "internal" else ($ev.reasonDetail // null) end) as $evDetail
    | (if $evCode == "evidence_unavailable" and $evDetail != "internal" then $moved else false end) as $evMoved
    | (if $evCode == null then $cls.risk else null end) as $level
    | (if $evCode == null then ($ev.source // {kind: "none"}) else {kind: "none"} end) as $src
    | (if $src.kind == "pull_request" then "open pull request #" + ($src.number | tostring) + " at " + ($src.sha | short_sha)
       elif $src.kind == "branch" then "implementation branch " + ($src.name | tostring) + " at " + ($src.sha | short_sha)
       elif $src.kind == "plan" then "implementation plan (prediction)"
       else "none" end) as $srcText
    | ($in.ceiling.value // "low") as $ceilingValue
    | ($in.ceiling.source // "conservative_defaults") as $ceilingSource
    | ("ceiling " + $ceilingValue + " (" + ($ceilingSource | ceiling_source_text) + ")") as $ceilingText
    | ($in.delegatedMerge == true) as $delegated
    | (if $delegated | not then {outcome: "not_compared", code: "delegated_merge_off", row: 1}
       elif $evCode == "evidence_timeout" then {outcome: "unknown", code: $evCode, row: 2}
       elif $evCode == "evidence_unavailable" or $evCode == "product_repo_unresolved" or $evCode == "risk_map_invalid" then {outcome: "unknown", code: $evCode, row: 3}
       elif $evCode == "multiple_open_prs" then {outcome: "unknown", code: $evCode, row: 4}
       elif $evCode == "already_merged" then {outcome: "not_compared", code: $evCode, row: 5}
       elif $evCode == "multiple_branches" then {outcome: "unknown", code: $evCode, row: 6}
       elif $evCode == "empty_change" then {outcome: "unknown", code: $evCode, row: 7}
       elif $evCode == "no_evidence" or $evCode == "plan_names_no_files" then {outcome: "unknown", code: $evCode, row: 8}
       elif ($level | rank) > ($ceilingValue | rank) then {outcome: "exceeds_max_risk", code: null, row: 9}
       else {outcome: "within_max_risk", code: null, row: 10}
       end) as $decision
    | (if $decision.row == 9 then
         [($cls.files // [])[]
          | select((.risk | rank) > ($ceilingValue | rank))
          | {path, risk, floor: (.floor == true),
             reason: (if .floor == true then (.reasons // [])[-1] else (.reasons // [])[0] end // ("path: " + .path))}]
         | sort_by([-(.risk | rank), .path])
       else [] end) as $contrib
    | ($contrib[0:5]) as $shown
    | ([($contrib | length) - 5, 0] | max) as $more
    | ($decision.row == 9 and ($contrib | any(.floor))) as $floorNote
    | (($decision.row == 9 and ($contrib | length) > 0 and ($floorNote | not))) as $rowPointer
    | ($decision.row == 8 and $ceilingValue == "low") as $hint
    | ($decision.code as $c | reason_for($c; $evDetail; $evMoved)) as $reason
    | (if $evCode == null then null else reason_for($evCode; $evDetail; $evMoved) end) as $evReason
    | ($delegated and $ceilingValue != ($in.maxRiskLine // "low")) as $ceilingDiffers
    | ([
        "- Expected risk: " + ($level // "unknown") + "; evidence: " + $srcText + "; " + $ceilingText
          + "; outcome: " + ($decision.outcome | outcome_text)
      ]
      + (if $decision.row == 1 then
           ["- Reason: a human merges in this run"]
           + (if $evReason != null then ["- Evidence note: " + $evReason] else [] end)
         elif $decision.row == 9 then
           ["- A delegated merge of this change will stop for a human at the merge gate: expected "
              + $level + " is above ceiling " + $ceilingValue + "."]
           + (if $ceilingSource == "invocation_flag" then
                ["- To avoid that, re-run with --max-risk " + $level
                   + ". Raising the ceiling widens what the runner may merge without a human."]
              else
                ["- To avoid that, raise stages.implementation.max_merge_risk to " + $level
                   + " in .ai-dev-workflow.yaml, or pass --max-risk " + $level
                   + " for one run. Raising the ceiling widens what the runner may merge without a human."]
              end)
           + (if ($shown | length) > 0 then ["- Contributing paths:"] else [] end)
           + [$shown[] | "  - " + .reason]
           + (if $more > 0 then ["  - and " + ($more | tostring) + " more"] else [] end)
           + (if $floorNote then
                [$shown[] | select(.floor) | "- " + .path + " is a floor path; the project path risk map cannot lower it."]
              else [] end)
           + (if $rowPointer then
                ["- To rate these paths lower, map them in the project path risk map: " + pointer]
              else [] end)
         elif $decision.row == 10 then
           ["- The merge gate classifies the actual change at merge time; the change can still grow."]
         else
           ["- Reason: " + $reason]
           + (if $decision.row == 5 then []
              else ["- The merge gate will classify the actual change."] end)
           + (if $decision.row == 7 then ["- The merge gate rates a change with no changed-file evidence as high."] else [] end)
           + (if $hint then
                ["- Hint: uncategorized files default to medium, so a delegated merge may stop for a human unless the repository maps those paths in its project path risk map or the ceiling is raised: " + pointer]
              else [] end)
         end)
      + (if $ceilingDiffers then
           ["- The implementation merge uses ceiling " + $ceilingValue + ", not the Max risk line ("
              + ($in.maxRiskLine // "low") + ")."]
           + (if ($in.maxRiskFlagGiven == true) | not then
                ["- The copy-paste equivalent pins --max-risk " + ($in.maxRiskLine // "low")
                   + ", which would become the ceiling if re-run; pass --max-risk " + $ceilingValue
                   + " to keep the current implementation ceiling."]
              else [] end)
         else [] end)
      | map(gsub("`"; "\u0027"))) as $lines
    | {
        expectedRisk: {
          advisory: true,
          outcome: $decision.outcome,
          outcomeLabel: ($decision.outcome | outcome_text),
          level: $level,
          reasonCode: $decision.code,
          reason: $reason,
          evidenceReasonCode: $evCode,
          evidenceReasonDetail: (if $evCode == null then null else $evDetail end),
          evidenceMoved: $evMoved,
          evidenceReason: $evReason,
          source: {kind: $src.kind, text: $srcText, number: ($src.number // null), sha: ($src.sha // null),
                   name: ($src.name // null), path: ($src.path // null)},
          ceiling: {value: $ceilingValue, source: $ceilingSource, text: $ceilingText},
          maxRiskLine: ($in.maxRiskLine // "low"),
          delegatedMerge: $delegated,
          contributingPaths: $shown,
          contributingPathsMore: $more,
          mapPointer: ($rowPointer or $hint),
          floorNote: $floorNote,
          lowCeilingHint: $hint
        },
        lines: $lines
      }
  ' <<<"$input"
}

# expected_risk_evidence_valid <evidence-json>: D8/D10 shape check of the
# evidence step's output before any use.
expected_risk_evidence_valid() {
  jq -e '
    def one_of($xs): . as $v | $xs | index([$v]) != null;
    type == "object" and has("evidence") and has("classification")
    and (.evidence | type) == "object"
    and (.evidence.status | one_of(["selected", "unknown", "already_merged"]))
    and ((.evidence.reasonCode | type) | one_of(["string", "null"]))
    and (.evidence.reasonDetail | one_of(["pull_request", "branch", "plan", "internal", null]))
    and (.evidence.moved | type) == "boolean"
    and (.evidence.source | type) == "object"
    and (.evidence.source.kind | one_of(["pull_request", "branch", "plan", "none"]))
    and (.evidence.paths | type) == "array"
    and (.classification == null
         or ((.classification | type) == "object"
             and (.classification.risk | type) == "string"
             and (.classification.files | type) == "array"
             and all(.classification.files[]; type == "object" and (.path | type) == "string" and (.risk | type) == "string")))
    and (if .evidence.moved then
           .evidence.status == "unknown" and .evidence.reasonCode == "evidence_unavailable"
           and (.evidence.reasonDetail | one_of(["pull_request", "plan"]))
         else true end)
  ' <<<"$1" >/dev/null
}

# expected_risk_attach <policy-file> <section-json>: adds expectedRisk and
# confirmationSummary.expectedRiskLines to the policy file.
expected_risk_attach() {
  local policy="$1" section="$2" next="$1.expected-risk"
  jq -c --argjson section "$section" \
    '.expectedRisk = $section.expectedRisk | .confirmationSummary.expectedRiskLines = $section.lines' \
    "$policy" > "$next" && mv "$next" "$policy"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --original-command)
      require_value "$@"
      original_command="$2"
      shift 2
      ;;
    --epic)
      require_value "$@"
      epic_number="$2"
      scope_epic_set=1
      shift 2
      ;;
    --items)
      require_value "$@"
      items_arg="$2"
      scope_items_set=1
      shift 2
      ;;
    --target)
      require_value "$@"
      item_target="$2"
      item_selector_count=$((item_selector_count + 1))
      shift 2
      ;;
    --issue)
      require_value "$@"
      item_issue="$2"
      item_selector_count=$((item_selector_count + 1))
      shift 2
      ;;
    --branch)
      require_value "$@"
      item_branch="$2"
      item_selector_count=$((item_selector_count + 1))
      shift 2
      ;;
    --pr)
      require_value "$@"
      item_pr="$2"
      item_selector_count=$((item_selector_count + 1))
      shift 2
      ;;
    --development)
      require_value "$@"
      item_development="$2"
      item_selector_count=$((item_selector_count + 1))
      shift 2
      ;;
    --base)
      require_value "$@"
      base_override="$2"
      shift 2
      ;;
    --delegate-review)
      delegate_review_override="true"
      shift
      ;;
    --delegate-review=*)
      delegate_review_override="${1#*=}"
      shift
      ;;
    --no-delegate-review)
      delegate_review_override="false"
      shift
      ;;
    --may-merge)
      may_merge_override="true"
      shift
      ;;
    --may-merge=*)
      may_merge_override="${1#*=}"
      shift
      ;;
    --no-may-merge)
      may_merge_override="false"
      shift
      ;;
    --may-start-backlog)
      require_value "$@"
      may_start_backlog_override="$2"
      shift 2
      ;;
    --max-risk)
      require_value "$@"
      max_risk_override="$2"
      shift 2
      ;;
    --checkpoints-file)
      require_value "$@"
      checkpoints_file="$2"
      shift 2
      ;;
    --json)
      json_output=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 64
      ;;
  esac
done

[ -n "$original_command" ] || error_exit "--original-command is required"

if [ "$scope_epic_set" -eq 1 ] && [ "$scope_items_set" -eq 1 ]; then
  error_exit "pass exactly one of --epic or --items, not both"
fi
if [ "$scope_epic_set" -eq 1 ] && [ "$item_selector_count" -gt 0 ]; then
  error_exit "pass exactly one scope selector group (--epic, --items, or one item target flag), not --epic with item flags"
fi
if [ "$scope_items_set" -eq 1 ] && [ "$item_selector_count" -gt 0 ]; then
  error_exit "pass exactly one scope selector group (--epic, --items, or one item target flag), not --items with item flags"
fi

scope_group_count=0
[ "$scope_epic_set" -eq 1 ] && scope_group_count=$((scope_group_count + 1))
[ "$scope_items_set" -eq 1 ] && scope_group_count=$((scope_group_count + 1))
[ "$item_selector_count" -gt 0 ] && scope_group_count=$((scope_group_count + 1))

if [ "$scope_group_count" -ne 1 ]; then
  error_exit "pass exactly one scope selector group (--epic, --items, or one item target flag)"
fi
if [ "$item_selector_count" -gt 1 ]; then
  error_exit "pass exactly one item target flag (--target, --issue, --branch, --pr, or --development)"
fi

if [ -z "${AI_DEV_WORKFLOW_CONFIG_FILE:-}" ]; then
  _resolved_config="$(workflow_effective_config_file 2>/dev/null)" || _resolved_config=""
  if [ -n "$_resolved_config" ]; then
    export AI_DEV_WORKFLOW_CONFIG_FILE="$_resolved_config"
  fi
fi

scope_mode=""
if [ "$scope_epic_set" -eq 1 ]; then
  scope_mode="epic"
elif [ "$scope_items_set" -eq 1 ]; then
  scope_mode="items"
else
  scope_mode="item"
fi

tmp_dir="$(mktemp -d)"
scope_file="$tmp_dir/scope.json"
policy_file="$tmp_dir/policy.json"
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

prelude_stage guardrails
guardrails_error_file="$tmp_dir/guardrails-error.txt"
if ! guardrails_json="$(read_guardrails_json 2>"$guardrails_error_file")"; then
  guardrails_detail="$(awk 'BEGIN{out=""} {out = out (out == "" ? "" : " ") $0} END{print out}' "$guardrails_error_file")" || guardrails_detail=""
  rm -f "$guardrails_error_file"
  if [ -n "$guardrails_detail" ]; then
    emit_guardrails_unreadable_stop "$guardrails_detail"
  else
    emit_guardrails_unreadable_stop "failed to read guardrails from workflow config"
  fi
fi
rm -f "$guardrails_error_file"
# #1449: copy the one explicit-key flag the expected-risk ceiling needs, then
# remove the internal field so every later use sees today's keys.
implementation_max_risk_set="false"
if ! implementation_max_risk_set="$(json_get "$guardrails_json" '(.explicit_stage_keys.implementation // []) | index("max_merge_risk") != null')" \
    || ! guardrails_json="$(jq -c 'del(.explicit_stage_keys)' <<<"$guardrails_json")"; then
  emit_guardrails_unreadable_stop "failed to read guardrails from workflow config"
fi
guardrails_section="$(json_get "$guardrails_json" '.section')"
guardrails_source="conservative-defaults"
if [ "$guardrails_section" = "present" ]; then
  guardrails_source="guardrails"
fi
may_start_backlog_source=""
delegate_review_source=""
may_merge_source=""
max_risk_source=""
if [ -z "$may_start_backlog_override" ]; then
  may_start_backlog_override="$(json_get "$guardrails_json" '.backlog_start | tostring')"
  may_start_backlog_source="$guardrails_source"
fi
if [ -z "$delegate_review_override" ]; then
  case "$(json_get "$guardrails_json" '.mode')" in
    assisted|delegated|autonomous) delegate_review_override="true" ;;
    *) delegate_review_override="false" ;;
  esac
  delegate_review_source="$guardrails_source"
fi

resolver_common=()
[ -n "$base_override" ] && resolver_common+=(--base "$base_override")
[ "$delegate_review_override" = "true" ] && resolver_common+=(--delegate-review)
[ "$may_merge_override" = "true" ] && resolver_common+=(--may-merge)
[ -n "$may_start_backlog_override" ] && resolver_common+=(--may-start-backlog "$may_start_backlog_override")
[ -n "$max_risk_override" ] && resolver_common+=(--max-risk "$max_risk_override")

prelude_stage scope
case "$scope_mode" in
  epic)
  if ! "$SCRIPT_DIR/run-epic-scope-resolver.sh" --epic "$epic_number" "${resolver_common[@]+"${resolver_common[@]}"}" --json > "$scope_file"; then
    error_exit "epic scope resolution failed"
  fi
    ;;
  items)
  if ! RUN_EPIC_SCOPE_RESOLVER_INTERNAL_ITEMS=1 "$SCRIPT_DIR/run-epic-scope-resolver.sh" --items "$items_arg" "${resolver_common[@]+"${resolver_common[@]}"}" --json > "$scope_file"; then
    error_exit "items scope resolution failed"
  fi
    ;;
  item)
    item_args=()
    [ -n "$item_target" ] && item_args+=(--target "$item_target")
    [ -n "$item_issue" ] && item_args+=(--issue "$item_issue")
    [ -n "$item_branch" ] && item_args+=(--branch "$item_branch")
    [ -n "$item_pr" ] && item_args+=(--pr "$item_pr")
    [ -n "$item_development" ] && item_args+=(--development "$item_development")
    if ! "$SCRIPT_DIR/run-item-scope-resolver.sh" "${item_args[@]+"${item_args[@]}"}" "${resolver_common[@]+"${resolver_common[@]}"}" --json > "$scope_file"; then
      error_exit "item scope resolution failed"
    fi
    ;;
esac

prelude_stage artifacts
# framework-mode-backlog-type-gate.sh wiring (#1583) — item scope only. The
# `items` and `epic` scope modes are deliberately not wired; see the plan's
# Out of Scope section (deferred to #1779).
if [ "$scope_mode" = "item" ] && [ "$(workflow_template_is_template)" = "true" ]; then
  fm_repo_root="$(workflow_repo_root)"
  fm_tracker_read_deferred="$(jq -r '.trackerReadDeferred // false' "$scope_file")"
  fm_issue_number="$(jq -r '.resolvedIssueNumber // .items[0].number // empty' "$scope_file")"
  if [ -n "$fm_issue_number" ] && [ "$fm_tracker_read_deferred" != "true" ]; then
    fm_status="$(jq -r '.items[0].status // ""' "$scope_file")"
    fm_type="$(jq -r '.items[0].type // ""' "$scope_file")"
    fm_prs_json="$(jq -c '.items[0].pullRequests // {open: [], merged: []}' "$scope_file")"
    # #1805: a failed resolver PR lookup is not confirmed absence. A scope
    # without the field (older resolver) keeps the prior `false` reading.
    fm_pr_evidence_unavailable="$(jq -r 'if .items[0].prEvidenceUnavailable == true then "true" else "false" end' "$scope_file")"

    # Resolve the item's development folder — the reverse of the mapping
    # extract_github_issue_number already provides (issue number from a
    # folder's contents). Zero matches means no development-folder
    # artifacts (fast-track work has none by design); exactly one match
    # supplies the artifact stage from workflow-next-action.sh; two or
    # more is ambiguous and the gate is skipped entirely (deterministic,
    # non-destructive — duplicate folders mean work exists somewhere).
    fm_matching_folders=()
    if [ -d "$fm_repo_root/docs/specs/developments" ]; then
      while IFS= read -r fm_folder; do
        [ -z "$fm_folder" ] && continue
        if [ "$(extract_github_issue_number "$fm_folder")" = "$fm_issue_number" ]; then
          fm_matching_folders+=("$fm_folder")
        fi
      done < <(find "$fm_repo_root/docs/specs/developments" -mindepth 1 -maxdepth 1 -type d | sort)
    fi

    if [ "${#fm_matching_folders[@]}" -le 1 ]; then
      fm_artifact_stage=""
      if [ "${#fm_matching_folders[@]}" -eq 1 ]; then
        fm_next_action_status=0
        fm_next_action_output="$("$SCRIPT_DIR/workflow-next-action.sh" --development "${fm_matching_folders[0]}" --repo-root "$fm_repo_root" 2>&1)" || fm_next_action_status=$?
        if [ "$fm_next_action_status" -eq 2 ]; then
          printf 'configuration: configuration validation error\n' >&2
          exit 2
        fi
        if [ "$fm_next_action_status" -eq 0 ]; then
          fm_artifact_stage="$(printf '%s\n' "$fm_next_action_output" | awk -F= '$1=="STATUS"{print $2; exit}')"
        fi
      fi

      fm_branch_pr_evidence="$(workflow_branch_pr_evidence_single_item "$fm_issue_number" "$fm_tracker_read_deferred" "$fm_prs_json" "$fm_pr_evidence_unavailable")"
      fm_gate_output="$("$SCRIPT_DIR/framework-mode-backlog-type-gate.sh" \
        --issue "$fm_issue_number" --status "$fm_status" --type "$fm_type" \
        --artifact-stage "$fm_artifact_stage" --branch-pr-evidence "$fm_branch_pr_evidence" \
        --caller single --repo-root "$fm_repo_root")"
      fm_result="$(printf '%s\n' "$fm_gate_output" | awk -F= '$1=="RESULT"{print $2; exit}')"
      if [ "$fm_result" = "stop" ]; then
        fm_reason_text="$(printf '%s\n' "$fm_gate_output" | sed -n 's/^REASON_TEXT=//p')"
        emit_misclassified_type_stop "$fm_issue_number" "$fm_reason_text"
      fi
    fi
  fi
fi

prelude_stage policy
if [ -z "$may_merge_override" ]; then
  may_merge_override="$(guardrails_scope_may_merge "$guardrails_json" "$scope_file")"
  may_merge_source="$guardrails_source"
fi
if [ -z "$max_risk_override" ]; then
  max_risk_override="$(guardrails_scope_max_risk "$guardrails_json" "$scope_file")"
  max_risk_source="$guardrails_source"
fi

policy_args=(
  --scope "$scope_file"
  --original-command "$original_command"
)
[ -n "$base_override" ] && policy_args+=(--base "$base_override")
[ -n "$delegate_review_override" ] && policy_args+=(--delegate-review="$delegate_review_override")
[ -n "$may_merge_override" ] && policy_args+=(--may-merge="$may_merge_override")
[ -n "$may_start_backlog_override" ] && policy_args+=(--may-start-backlog "$may_start_backlog_override")
[ -n "$max_risk_override" ] && policy_args+=(--max-risk "$max_risk_override")
[ -n "$checkpoints_file" ] && policy_args+=(--checkpoints-file "$checkpoints_file")
policy_args+=(--json)

if ! "$SCRIPT_DIR/run-epic-policy-recommender.sh" "${policy_args[@]+"${policy_args[@]}"}" > "$policy_file"; then
  error_exit "policy recommendation failed"
fi
policy_adjusted_file="$tmp_dir/policy.adjusted.json"
if ! jq -c \
  --arg mayStartBacklogSource "$may_start_backlog_source" \
  --arg delegateReviewSource "$delegate_review_source" \
  --arg mayMergeSource "$may_merge_source" \
  --arg maxRiskSource "$max_risk_source" \
  '
  def maybe_source($field; $source):
    if $source == "" then . else setpath(["fieldSources", $field]; $source) end;
  . as $policy
  | maybe_source("mayStartBacklog"; $mayStartBacklogSource)
  | maybe_source("delegateReview"; $delegateReviewSource)
  | maybe_source("mayMerge"; $mayMergeSource)
  | maybe_source("maxRisk"; $maxRiskSource)
  | if (
      [$mayStartBacklogSource, $delegateReviewSource, $mayMergeSource, $maxRiskSource]
      | any(. != "")
    ) and .confirmationReason == "policy values are explicit; review resolved policy and confirm before mutation" then
      .confirmationReason = "one or more autonomy policy values were resolved from repository guardrails or conservative defaults; review resolved policy and confirm before mutation"
    else . end
  ' "$policy_file" > "$policy_adjusted_file"; then
  error_exit "policy source adjustment failed"
fi
mv "$policy_adjusted_file" "$policy_file"

policy_summary_file="$tmp_dir/policy.summary.json"
if ! jq -c \
  --slurpfile scope "$scope_file" \
  --arg readOnly "No tracker updates, branch creation, PR edits, labels, comments, merges, issue closure, or branch deletion were performed." \
  '
  $scope[0] as $scopePayload |
  ($scopePayload.resolvedIssueNumber // $scopePayload.resolvedIssueIdentifier // $scopePayload.itemInput // $scopePayload.epicNumber // "unresolved") as $resolvedItem |
  ([
    $scopePayload.items[]?
    | select(((.number // .identifier // "") | tostring) == ($resolvedItem | tostring))
    | .title // empty
  ] | first) as $resolvedTitle |
  def bool_text($value): if $value then "true" else "false" end;
  def source_line($labelText; $value): "- " + $labelText + ": " + ($value | tostring);
  def checkpoint_line:
    "- #" + (.item_number | tostring) + " "
    + ((.stage // "stage") | tostring) + "/" + ((.domain // "domain") | tostring)
    + " [" + ((.satisfaction_state // "pending") | tostring) + "]: "
    + ((.required_human_action // .reason // "checkpoint requires human review") | tostring);
  .confirmationSummary = {
    title: (
      if ($scopePayload.scopeSource // .scope.source // "") == "item" then
        "Run item policy confirmation"
      else
        "Bounded run policy confirmation"
      end
    ),
    scopeLines: ([
      source_line("Scope"; ($scopePayload.scopeSource // .scope.source // "unknown")),
      source_line("Resolved item"; (
        ($resolvedItem | tostring)
        + if ($resolvedTitle // "") == "" then "" else " - " + ($resolvedTitle | tostring) end
      )),
      source_line("Base"; (.effectivePolicy.base // "ambiguous")),
      source_line("Base source"; (.fieldSources.base // "unknown")),
      source_line("Base reason"; ($scopePayload.baseReason // .scope.baseReason // "unknown"))
    ] + [
      ($scopePayload.baseWarnings // .scope.baseWarnings // [])[]?
      | source_line("Base warning"; .)
    ] + [
      if (($scopePayload.baseValidation // .scope.baseValidation // null) == null) then empty
      else source_line("Base validation"; (
        (($scopePayload.baseValidation // .scope.baseValidation).result // "not_applicable")
        + if ((($scopePayload.baseValidation // .scope.baseValidation).branch // "") == "") then ""
          else " for " + (($scopePayload.baseValidation // .scope.baseValidation).branch | tostring)
          end
      ))
      end
    ]),
    policyLines: [
      source_line("May start Backlog"; (bool_text(.effectivePolicy.mayStartBacklog) + " (" + (.fieldSources.mayStartBacklog // "unknown") + ")")),
      source_line("Delegated review"; (bool_text(.effectivePolicy.delegateReview) + " (" + (.fieldSources.delegateReview // "unknown") + ")")),
      source_line("May merge"; (bool_text(.effectivePolicy.mayMerge) + " (" + (.fieldSources.mayMerge // "unknown") + ")")),
      source_line("Max risk"; ((.effectivePolicy.maxRisk // "low") + " (" + (.fieldSources.maxRisk // "unknown") + ")"))
    ],
    checkpointLines: (
      if ((.effectivePolicy.checkpoints // []) | length) == 0 then
        ["- No human checkpoints selected."]
      else
        [.effectivePolicy.checkpoints[] | checkpoint_line]
      end
    ),
    continuationLines: [
      source_line("Requires confirmation"; (.requiresConfirmation | tostring)),
      source_line("Reason"; (.confirmationReason // "review resolved policy before mutation")),
      "- Confirmation is invocation-scoped to the resolved item and selected policy.",
      "- Confirmation does not waive new guardrail stops, failed review, failed CI, risk violations, or pending checkpoints."
    ],
    copyPasteLine: source_line("Copy-paste equivalent"; (.copyPasteCommand // "")),
    readOnlyLine: source_line("Read-only guarantee"; $readOnly),
    invocationBinding: {
      stateName: "RUN_ITEM_POLICY_CONFIRMED",
      item: ($resolvedItem | tostring),
      policy: {
        mayStartBacklog: .effectivePolicy.mayStartBacklog,
        delegateReview: .effectivePolicy.delegateReview,
        mayMerge: .effectivePolicy.mayMerge,
        maxRisk: .effectivePolicy.maxRisk,
        base: .effectivePolicy.base,
        checkpointCount: ((.effectivePolicy.checkpoints // []) | length)
      }
    }
  }
  ' "$policy_file" > "$policy_summary_file"; then
  error_exit "policy confirmation summary generation failed"
fi
mv "$policy_summary_file" "$policy_file"

if [ "$scope_mode" = "item" ]; then
  # #1449 advisory expected merge risk (D1-D3, D7, D8, D10). Every step is
  # guarded: a failure attaches a fixed fallback and never fails the prelude.
  prelude_stage expected_risk
  er_section=""
  er_share="$(expected_risk_share_seconds 2>/dev/null)" || er_share=0
  case "$er_share" in ''|*[!0-9-]*) er_share=0 ;; esac
  if [ "$er_share" -lt 1 ]; then
    er_evidence='{"evidence":{"status":"unknown","reasonCode":"evidence_timeout","reasonDetail":null,"moved":false,"source":{"kind":"none","number":null,"sha":null,"name":null,"path":null,"location":null},"paths":[]},"classification":null}'
  else
    er_now="$(date +%s 2>/dev/null)" || er_now=""
    case "$er_now" in ''|*[!0-9]*) er_now=0 ;; esac
    # Whole seconds: the floor can only shorten the share (bash 3.2 has no
    # EPOCHSECONDS).
    er_deadline=$(( er_now + er_share ))
    er_work="$tmp_dir/expected-risk"
    er_evidence=""
    if [ "$er_now" -gt 0 ] && mkdir -p "$er_work" \
        && er_base="$(jq -r '.effectivePolicy.base // "" | if type == "string" then . else "" end' "$policy_file" 2>/dev/null)" \
        && er_root="$(workflow_repo_root 2>/dev/null)"; then
      er_evidence="$(workflow_expected_risk_evidence "$scope_file" "$er_base" "$er_root" "$er_deadline" "$er_work" 2>/dev/null)" || er_evidence=""
    fi
  fi
  if expected_risk_evidence_valid "$er_evidence" 2>/dev/null \
      && er_inputs="$(expected_risk_inputs "$policy_file" "$guardrails_json" "$may_merge_source" \
        "$max_risk_source" "$max_risk_override" "$implementation_max_risk_set" 2>/dev/null)" \
      && er_input="$(jq -c --argjson inputs "$er_inputs" '. + $inputs' <<<"$er_evidence" 2>/dev/null)" \
      && er_section="$(expected_risk_section "$er_input" 2>/dev/null)" \
      && [ -n "$er_section" ] \
      && expected_risk_attach "$policy_file" "$er_section" 2>/dev/null; then
    :
  else
    # D10 fallback: constant jq -n arguments only; it does not read the ceiling.
    er_section="$(jq -nc '{
        expectedRisk: {advisory: true, outcome: "unknown", outcomeLabel: "Unknown", level: null,
          reasonCode: "evidence_unavailable", reason: "evidence could not be read",
          evidenceReasonCode: "evidence_unavailable", evidenceReasonDetail: "internal",
          evidenceMoved: false, evidenceReason: "evidence could not be read",
          source: {kind: "none", text: "none", number: null, sha: null, name: null, path: null},
          ceiling: {value: null, source: null, text: "ceiling unknown"}, maxRiskLine: null,
          delegatedMerge: null, contributingPaths: [], contributingPathsMore: 0,
          mapPointer: false, floorNote: false, lowCeilingHint: false},
        lines: ["- Expected risk: unknown; evidence: none; ceiling unknown; outcome: Unknown",
                "- Reason: evidence could not be read"]}' 2>/dev/null)" || er_section=""
    if [ -n "$er_section" ]; then
      # If even this fails, the policy file stays as it was (no section).
      expected_risk_attach "$policy_file" "$er_section" 2>/dev/null || true
    fi
  fi
fi

prelude_stage output
prelude_json="$(jq -nc \
  --slurpfile scope "$scope_file" \
  --slurpfile policy "$policy_file" \
  --argjson guardrails "$guardrails_json" \
  '{
    preludeVersion: 1,
    scope: $scope[0],
    guardrails: $guardrails,
    policyRecommendation: $policy[0],
    readOnlyGuarantee: "No tracker updates, branch creation, PR edits, labels, comments, merges, issue closure, or branch deletion were performed."
  }')"

if [ "$json_output" -eq 1 ]; then
  printf '%s\n' "$prelude_json"
  exit 0
fi

printf 'Bounded Run Prelude\n'
printf 'Scope source: %s\n' "$(jq -r '.scope.scopeSource' <<<"$prelude_json")"
printf 'Guardrails: section=%s mode=%s backlog_start=%s\n' \
  "$(jq -r '.guardrails.section' <<<"$prelude_json")" \
  "$(jq -r '.guardrails.mode' <<<"$prelude_json")" \
  "$(jq -r '.guardrails.backlog_start' <<<"$prelude_json")"
if [ "$(jq -r '.guardrails.section' <<<"$prelude_json")" = "absent" ]; then
  printf 'no `guardrails` section found; conservative defaults are in effect\n'
  printf 'Default guardrails: mode=manual; stages.*.may_open_pr=true; stages.*.may_merge_pr=false; stages.*.max_merge_risk=low; backlog_start.allow_without_confirmation=false; audit records not required\n'
fi
printf '\n'
jq -r '
  .policyRecommendation.confirmationSummary as $summary
  | $summary.title,
    "Scope:",
    ($summary.scopeLines[]),
    "Effective policy:",
    ($summary.policyLines[]),
    (if ($summary.expectedRiskLines | type) == "array" then
       "Expected merge risk:", ($summary.expectedRiskLines[])
     else empty end),
    "Human checkpoints:",
    ($summary.checkpointLines[]),
    "Continuation:",
    ($summary.continuationLines[]),
    $summary.copyPasteLine,
    $summary.readOnlyLine
' <<<"$prelude_json"
