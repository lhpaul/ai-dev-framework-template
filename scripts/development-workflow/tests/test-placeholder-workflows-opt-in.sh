#!/usr/bin/env bash
# covers: .github/workflows/deploy.yml .github/workflows/e2e-regression.yml
# covers: docs/workflow/development-workflow/integrations/*.md
# covers: docs/workflow/development-workflow/protocols/*.md

set -euo pipefail

ROOT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$ROOT_DIR/scripts/development-workflow/workflow-lib.sh"
DEPLOY_WORKFLOW="$ROOT_DIR/.github/workflows/deploy.yml"
REGRESSION_WORKFLOW="$ROOT_DIR/.github/workflows/e2e-regression.yml"
DEPLOY_DOC="$ROOT_DIR/docs/workflow/development-workflow/integrations/ci-cd-deployment.md"
REGRESSION_DOC="$ROOT_DIR/docs/workflow/development-workflow/integrations/e2e-regression.md"
CI_DOC="$ROOT_DIR/docs/workflow/development-workflow/integrations/ci-enforcement.md"
PROTOCOL_05="$ROOT_DIR/docs/workflow/development-workflow/protocols/05-prepare-release-protocol.md"
PROTOCOL_90="$ROOT_DIR/docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md"
PROTOCOL_91="$ROOT_DIR/docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md"
PROTOCOL_92="$ROOT_DIR/docs/workflow/development-workflow/protocols/92-pr-readiness-signal-protocol.md"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_contains() {
  local file="$1"
  local pattern="$2"
  local message="$3"

  grep -Eq "$pattern" "$file" || fail "$message"
}

assert_not_contains() {
  local file="$1"
  local pattern="$2"
  local message="$3"

  if grep -Eq "$pattern" "$file"; then
    fail "$message"
  fi
}

# Concurrency (#2108): every `labeled` event starts a run, whichever label was
# added. Resolve the real group expression for each event, so that only a run
# that can produce a regression result may cancel another one.
# Defined outside the template guard below: test-consumer-tree-test-gating.sh
# finds that guard's `fi` by counting lines that start with `if`, Python's too.
check_regression_concurrency() {
  python3 -c 'import yaml' 2>/dev/null \
    || fail "PyYAML is required to read the regression workflow (python3 -m pip install pyyaml)"
  python3 - "$1" <<'PY'
import re
import sys

import yaml

TOKEN = re.compile(
    r"\s*(?:(?P<str>'(?:[^']|'')*')|(?P<op>\|\||&&|==|!=|[(),])|(?P<name>[A-Za-z_][\w.-]*))"
)
OPS = {"||": " or ", "&&": " and "}


def evaluate(expression, context):
    """Evaluate the GitHub expression subset the group uses.

    `||` and `&&` return an operand, as Python's `or` and `and` do. Any other
    syntax raises instead of being guessed at.
    """

    def lookup(path):
        value = context
        for key in path.split("."):
            value = value.get(key) if isinstance(value, dict) else None
        return value

    def format_(template, *args):
        return re.sub(r"\{(\d+)\}", lambda m: str(args[int(m[1])]), template)

    parts, position, expression = [], 0, expression.strip()
    while position < len(expression):
        match = TOKEN.match(expression, position)
        if not match:
            raise ValueError(f"unsupported expression syntax: {expression[position:]!r}")
        position = match.end()
        if match["str"]:
            parts.append(repr(match["str"][1:-1].replace("''", "'")))
        elif match["op"]:
            parts.append(OPS.get(match["op"], match["op"]))
        elif match["name"].lower() in ("true", "false", "null"):
            raise ValueError(f"unsupported literal: {match['name']}")
        elif match["name"] == "format":
            parts.append("format_")
        else:
            parts.append(f"lookup({match['name']!r})")
    return eval("".join(parts), {"__builtins__": {}}, {"lookup": lookup, "format_": format_})


def resolve(group, context):
    return re.sub(
        r"\$\{\{(.*?)\}\}",
        lambda m: str(evaluate(m[1], context) or ""),
        group,
        flags=re.S,
    )


def pr_event(action, run_id, label=None, number=7):
    event = {"action": action, "pull_request": {"number": number}}
    if label is not None:
        event["label"] = {"name": label}
    return {"github": {"event": event, "run_id": run_id, "ref": f"refs/pull/{number}/merge"}}


with open(sys.argv[1], encoding="utf-8") as handle:
    concurrency = yaml.safe_load(handle)["concurrency"]
group = concurrency["group"]

trigger = resolve(group, pr_event("labeled", 1, "ready-for-regression"))
dispatch = {
    "github": {"event": {}, "run_id": 5, "ref": "refs/heads/fix/x"},
    "inputs": {"pr_number": "7"},
}
ignored = resolve(group, pr_event("labeled", 2, "ready-for-human-review"))

checks = {
    "cancel-in-progress stays on": concurrency["cancel-in-progress"] is True,
    "ready-for-regression uses the PR group": trigger == "e2e-regression-7",
    "a new push shares the regression group": resolve(group, pr_event("synchronize", 3)) == trigger,
    "a reopen shares the regression group": resolve(group, pr_event("reopened", 4)) == trigger,
    "a pr-policy dispatch shares the regression group": resolve(group, dispatch) == trigger,
    "a repeated ready-for-regression shares the group": resolve(
        group, pr_event("labeled", 6, "ready-for-regression")
    ) == trigger,
    "another PR has its own group": resolve(
        group, pr_event("labeled", 8, "ready-for-regression", number=9)
    ) != trigger,
    "ready-for-human-review leaves the regression group": ignored != trigger,
    "a label that only starts like the trigger leaves it too": resolve(
        group, pr_event("labeled", 9, "ready-for-regression-2")
    ) != trigger,
    "two ignored labels do not share a group": ignored
    != resolve(group, pr_event("labeled", 10, "ready-for-human-review")),
}
failed = [name for name, passed in checks.items() if not passed]
for name in failed:
    print(f"FAIL: {name}", file=sys.stderr)
sys.exit(1 if failed else 0)
PY
}

# The deploy.yml / e2e-regression.yml assertions below describe the
# *placeholder* workflows this template ships. A downstream consumer replaces
# both with real pipelines, so asserting placeholder shape there reports a red
# required check on an otherwise successful sync (#1631). The documentation
# assertions further down stay active everywhere: those files are
# template-owned and travel with the sync.
IS_TEMPLATE="$(workflow_template_is_template "$ROOT_DIR/.ai-dev-workflow.yaml")"
if [ "$IS_TEMPLATE" != "true" ]; then
  printf 'SKIP: placeholder deploy/e2e workflow assertions - template.is_template is not true (consumer repository)\n'
else

  assert_contains "$DEPLOY_WORKFLOW" '^[[:space:]]*workflow_dispatch:' \
    "deploy placeholder must remain manually runnable via workflow_dispatch"
  assert_contains "$DEPLOY_WORKFLOW" 'confirm_placeholder:' \
    "deploy placeholder must expose an explicit confirmation input"
  assert_contains "$DEPLOY_WORKFLOW" 'inputs\.confirm_placeholder == true' \
    "deploy placeholder jobs must require explicit confirmation"
  assert_not_contains "$DEPLOY_WORKFLOW" '^[[:space:]]*push:' \
    "deploy placeholder must not declare a default push trigger"
  assert_not_contains "$DEPLOY_WORKFLOW" "github\\.event_name == 'push'" \
    "deploy placeholder jobs must not contain push-event activation clauses"

  assert_contains "$REGRESSION_WORKFLOW" "ready-for-regression" \
    "regression placeholder must preserve ready-for-regression label semantics"
  assert_contains "$REGRESSION_WORKFLOW" '^[[:space:]]*workflow_dispatch:' \
    "regression placeholder must support explicit dispatch from pr-policy"
  assert_contains "$REGRESSION_WORKFLOW" 'pr_number:' \
    "regression placeholder dispatch must accept the PR number"
  assert_contains "$REGRESSION_WORKFLOW" 'head_sha:' \
    "regression placeholder dispatch must accept the PR head SHA"
  assert_contains "$REGRESSION_WORKFLOW" 'base_ref:' \
    "regression placeholder dispatch must accept the PR base branch"
  assert_contains "$REGRESSION_WORKFLOW" "github\\.event_name == 'workflow_dispatch'" \
    "regression placeholder must run when explicitly dispatched"
  assert_contains "$REGRESSION_WORKFLOW" "startsWith\\(inputs\\.base_ref, 'develop-'\\)" \
    "regression placeholder dispatch must preserve the integration-branch base gate"
  assert_contains "$REGRESSION_WORKFLOW" 'github\.sha' \
    "regression placeholder checkout must use the dispatch run SHA"
  assert_contains "$REGRESSION_WORKFLOW" "ENABLE_TEMPLATE_PLACEHOLDER_REGRESSION" \
    "regression placeholder must document the explicit opt-in variable in workflow logic"
  assert_contains "$REGRESSION_WORKFLOW" "vars\\.ENABLE_TEMPLATE_PLACEHOLDER_REGRESSION == 'true'" \
    "regression placeholder job must require the opt-in variable to be true"
  assert_contains "$REGRESSION_WORKFLOW" 'npx playwright install --with-deps chromium' \
    "regression placeholder still needs the browser install step for explicitly enabled placeholders"

  regression_if_line="$(grep -n "ENABLE_TEMPLATE_PLACEHOLDER_REGRESSION" "$REGRESSION_WORKFLOW" | head -1 | cut -d: -f1)"
  install_line="$(grep -n "npx playwright install" "$REGRESSION_WORKFLOW" | head -1 | cut -d: -f1)"
  [ -n "$regression_if_line" ] || fail "could not locate regression opt-in guard"
  [ -n "$install_line" ] || fail "could not locate Playwright install step"
  if [ "$regression_if_line" -ge "$install_line" ]; then
    fail "regression opt-in guard must appear before expensive browser install step"
  fi

  check_regression_concurrency "$REGRESSION_WORKFLOW" \
    || fail "regression concurrency group check failed (see above)"

fi  # end placeholder-workflow assertions (template repositories only)

assert_contains "$DEPLOY_DOC" 'inactive by default|does not run on push by default' \
  "deployment docs must explain the inactive default"
assert_contains "$DEPLOY_DOC" 'confirm_placeholder' \
  "deployment docs must name the placeholder confirmation input"
assert_contains "$REGRESSION_DOC" 'ENABLE_TEMPLATE_PLACEHOLDER_REGRESSION' \
  "regression docs must name the opt-in variable"
assert_contains "$REGRESSION_DOC" 'PR_POLICY_REGRESSION_WORKFLOW' \
  "regression docs must name the dispatch workflow override variable"
assert_contains "$REGRESSION_DOC" 'PR_POLICY_REGRESSION_DISPATCH_ENABLED=false' \
  "regression docs must document the dispatch disable switch"
assert_contains "$REGRESSION_DOC" 'inactive by default|disabled by default' \
  "regression docs must explain the inactive default"
assert_contains "$CI_DOC" 'inactive placeholder|explicitly enabled placeholder' \
  "CI enforcement docs must distinguish readiness labels from placeholder activation"
assert_contains "$PROTOCOL_05" 'configured real regression|explicitly enabled placeholder' \
  "release protocol must preserve label-gated guidance for configured regression"
assert_contains "$PROTOCOL_90" 'configured real regression|explicitly enabled placeholder' \
  "batch orchestration protocol must preserve label-gated guidance for configured regression"
assert_contains "$PROTOCOL_91" 'configured real regression|explicitly enabled placeholder' \
  "orchestration protocol must preserve label-gated guidance for configured regression"
assert_contains "$PROTOCOL_92" 'configured real regression|explicitly enabled placeholder' \
  "readiness protocol must preserve label-gated guidance for configured regression"

printf 'placeholder workflow opt-in checks passed\n'
