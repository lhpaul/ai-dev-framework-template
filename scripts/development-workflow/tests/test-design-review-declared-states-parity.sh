#!/usr/bin/env bash
# test-design-review-declared-states-parity.sh - Surface parity for the
# declared-state smoke steps and design review (#2213, BR15, AC11): every
# design review surface (Claude Code, Cursor, and the Codex/DSH skill) and
# every smoke tester surface (Claude Code, Cursor agent and command) carries
# each declared-state rule and points at the protocol text; the plan-writer
# surfaces require declared-state runbook steps; Protocols 02, 04 and 91, the
# runbook template and mockup-framework.md carry their sections.
#
# This is a doc-consistency check: it detects a surface that drops a rule, not
# whether a reviewer or tester follows it. Every path resolves under
# DESIGN_REVIEW_PARITY_ROOT (default: this repository), so a planted-removal
# run can point it at a mutated copy of the files and prove the suite fails.
# A failure names the surface, the rule and the missing tokens.
#
# In a consumer repository (template.is_template not true) the Claude Code and
# Cursor copies may carry local steps: only their declared-state text must
# match, and the run prints a SCOPED line (#2365).
#
# covers: .claude/agents/design-reviewer.md
# covers: .cursor/agents/design-reviewer.md
# covers: .codex/skills/workflow-design-reviewer/SKILL.md
# covers: .agents/skills/workflow-design-reviewer/SKILL.md
# covers: .claude/agents/smoke-tester.md
# covers: .cursor/agents/smoke-tester.md
# covers: .cursor/commands/smoke-tester.md
# covers: .claude/agents/tech-lead.md
# covers: .cursor/agents/tech-lead.md
# covers: .cursor/commands/generate-implementation-plan.md
# covers: .codex/skills/workflow-plan-writer/SKILL.md
# covers: docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md
# covers: docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md
# covers: docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
# covers: docs/workflow/development-workflow/templates/smoke-test-runbook-template.md
# covers: docs/workflow/development-workflow/mockup-framework.md
# duration: 5

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
ROOT="${DESIGN_REVIEW_PARITY_ROOT:-$REPO_ROOT}"

if [ ! -d "$ROOT" ]; then
  echo "FAIL: DESIGN_REVIEW_PARITY_ROOT is not a directory: $ROOT"
  exit 1
fi

PASS_COUNT=0
FAIL_COUNT=0

pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

DESIGN_SURFACES=(
  .claude/agents/design-reviewer.md
  .cursor/agents/design-reviewer.md
  .codex/skills/workflow-design-reviewer/SKILL.md
)
SMOKE_SURFACES=(
  .claude/agents/smoke-tester.md
  .cursor/agents/smoke-tester.md
  .cursor/commands/smoke-tester.md
)
PLAN_SURFACES=(
  .claude/agents/tech-lead.md
  .cursor/agents/tech-lead.md
  .cursor/commands/generate-implementation-plan.md
  .codex/skills/workflow-plan-writer/SKILL.md
)

# Rule tables (plan P10). Parallel arrays keep Bash 3.2 compatibility: each
# rule label has a '|'-separated token list at the same index.
DESIGN_RULES=(
  'opt-in read first (BR1, BR14)'
  'declared set read and checked (BR2, BR3)'
  'every declaration at every declared viewport (BR4)'
  'canonical address, controls off (BR5)'
  'reached only when the mockup reports it (BR6, D9)'
  'compared at the same size (BR7)'
  'unreachable design is Blocked, never approved (BR8, D4)'
  'a difference from the declaration is a finding (BR9)'
  'no affected screen and Fast Track behave as today (BR11)'
  'compared by eye; console and accessibility on every page (BR13, D5)'
  'no browser provider: Skipped, naming what was not compared (row 6, D12)'
  'declared-states table in the comment (AC5)'
  'both screenshots side by side (AC5)'
  'section heading points at Protocol 91'
  'the conformance check runs and is stated once (#2216)'
  'the declared state is reached only by the runbook step (#2216)'
  'not compared unless result row 10 (#2216)'
  'Stopped is Blocked, Finding is Needs Revision, Skipped is Skipped (#2216)'
  'no pixel comparison; the check never decides how the screen looks (#2216)'
  'the runbook and the named previews are inputs (#2216)'
  'the comment names what was compared (#2216)'
  'a case the check does not cover keeps the earlier rules (#2216)'
)
DESIGN_TOKENS=(
  'workflow_design_opt_in'
  'design-reference-check'
  'every declared viewport'
  '#screen=|chrome=off'
  'data-mockup-ready|data-mockup-error|data-mockup-screen'
  'same size'
  'Blocked|never Approved'
  'What changes'
  'No screens affected'
  'by eye|every implementation page opened'
  'not compared'
  'Implementation address'
  'both screenshots side by side'
  'Declared states (opted-in repositories)'
  'mockup-conformance.sh|mockup-framework.md#implementation-conformance|readCase'
  'following the runbook step and nothing else'
  '`Not compared: <cause>`|Differs only under result row 10'
  'Stopped|conformance result is a Finding|conformance result is Skipped'
  'No pixel threshold or image difference is used|never decides how the screen looks'
  '`ITEM_RUNBOOK`|the smoke runbook the plan links|when it names several applications|the preview of each one by name'
  '`Conformance`|`**Conformance**` line'
  'cannot be brought to the declared state is Differs|in a case the check does not cover a page could not be opened or asks for a login without a session'
)
SMOKE_RULES=(
  'opt-in read first (BR1, BR14)'
  'declared set read and checked (BR2, BR3)'
  'every declaration at every declared viewport (BR4)'
  'canonical address, controls off (BR5)'
  'reached only when the mockup reports it (BR6, D9)'
  'compared at the same size (BR7)'
  'unreachable design is BLOCKED, never PASS (BR8, D4)'
  'a difference from the declaration is a finding (BR9)'
  'runbook covers the declared set (BR10)'
  'no affected screen and Fast Track behave as today (BR11)'
  'compared by eye (BR13, D5)'
  'section heading points at Protocol 04 section 3b'
  'the conformance check runs and is stated once (#2216)'
  'the declared state is reached only by the runbook step (#2216)'
  'not compared unless result row 10 (#2216)'
  'Finding is FAIL and Stopped is BLOCKED (#2216)'
  'a missing prerequisite is a dash, never PASSED (#2216)'
  'a case the check does not cover keeps the earlier rules (#2216)'
)
SMOKE_TOKENS=(
  'workflow_design_opt_in'
  'design-reference-check'
  'every declared viewport'
  '#screen=|chrome=off'
  'data-mockup-ready|data-mockup-error|data-mockup-screen'
  'same size'
  'BLOCKED|never PASS'
  'What changes'
  'runbook incomplete'
  'No screens affected'
  'by eye'
  'Declared-state steps (opted-in repositories)'
  'mockup-conformance.sh|Implementation conformance'
  'following the runbook step and nothing else'
  '`Not compared: <cause>`|FAIL only under result row 10'
  'A Finding is FAIL|every Stopped result is BLOCKED'
  'result row 8|write a dash|never PASSED'
  'a state that cannot be reached is FAIL|leave the step to the by-eye result'
)

# Surface text is wrapped, so compare with runs of whitespace collapsed.
flat() {
  tr '\n\t' '  ' < "$1" | tr -s ' '
}

# check_rule <file> <rule label> <'|'-separated tokens> — every token of the
# rule appears in the file; a failure names the rule and the missing tokens.
check_rule() {
  local file="$1" rule="$2" tokens="$3" text token missing=""
  local -a list
  if [ ! -f "$ROOT/$file" ]; then
    fail "$file is missing (rule: $rule)"
    return 0
  fi
  text="$(flat "$ROOT/$file")"
  IFS='|' read -r -a list <<< "$tokens"
  for token in ${list[@]+"${list[@]}"}; do
    case "$text" in
      *"$token"*) ;;
      *) missing="${missing}${missing:+, }'$token'" ;;
    esac
  done
  if [ -z "$missing" ]; then
    pass "$file carries rule: $rule"
  else
    fail "$file drops rule: $rule (lacks $missing)"
  fi
}

# check_design_surfaces, check_smoke_surfaces — apply every rule of the class
# to every surface of the class.
check_design_surfaces() {
  local file i
  for file in ${DESIGN_SURFACES[@]+"${DESIGN_SURFACES[@]}"}; do
    i=0
    while [ "$i" -lt "${#DESIGN_RULES[@]}" ]; do
      check_rule "$file" "${DESIGN_RULES[$i]}" "${DESIGN_TOKENS[$i]}"
      i=$((i + 1))
    done
  done
}
check_smoke_surfaces() {
  local file i
  for file in ${SMOKE_SURFACES[@]+"${SMOKE_SURFACES[@]}"}; do
    i=0
    while [ "$i" -lt "${#SMOKE_RULES[@]}" ]; do
      check_rule "$file" "${SMOKE_RULES[$i]}" "${SMOKE_TOKENS[$i]}"
      i=$((i + 1))
    done
  done
}

check_design_surfaces
check_smoke_surfaces

# The Codex/DSH skill acts only with the design block (D7).
check_rule .codex/skills/workflow-design-reviewer/SKILL.md \
  'does nothing without the design block (D7)' 'does nothing'

for file in ${PLAN_SURFACES[@]+"${PLAN_SURFACES[@]}"}; do
  check_rule "$file" 'plan writes declared-state runbook steps (BR10)' 'declared-state step'
done

# The opt-in is read first: each design review and smoke surface names
# workflow_design_opt_in before its first chrome=off.
assert_order() {
  local file="$1" first="$2" second="$3" text before
  [ -f "$ROOT/$file" ] || return 0
  text="$(flat "$ROOT/$file")"
  case "$text" in
    *"$second"*) ;;
    *)
      fail "reads the opt-in first: $file lacks '$second'"
      return 0
      ;;
  esac
  before="${text%%"$second"*}"
  case "$before" in
    *"$first"*) pass "reads the opt-in first: $file" ;;
    *) fail "reads the opt-in first: $file names '$second' before '$first'" ;;
  esac
}
for file in ${DESIGN_SURFACES[@]+"${DESIGN_SURFACES[@]}"} ${SMOKE_SURFACES[@]+"${SMOKE_SURFACES[@]}"}; do
  assert_order "$file" 'workflow_design_opt_in' 'chrome=off'
done

# Canonical sections exist.
assert_heading() {
  local file="$1" heading="$2"
  if [ -f "$ROOT/$file" ] && grep -Fqx -- "$heading" "$ROOT/$file"; then
    pass "$file has '$heading'"
  else
    fail "$file lacks the heading '$heading'"
  fi
}
P02=docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md
P04=docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md
P91=docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
RUNBOOK_TEMPLATE=docs/workflow/development-workflow/templates/smoke-test-runbook-template.md
FRAMEWORK=docs/workflow/development-workflow/mockup-framework.md
assert_heading "$P04" '### 3b. Declared-state steps (opted-in repositories)'
assert_heading "$P02" '### Declared-state steps (opted-in repositories)'
assert_heading "$P91" '#### Declared states (opted-in repositories)'
assert_heading "$RUNBOOK_TEMPLATE" '### Declared states (opted-in repositories only)'
assert_heading "$FRAMEWORK" '### Smoke and design review'

# The runner's readiness hold and the Skipped rule live in Protocol 91 (BR12).
check_rule "$P91" 'the runner never changes or accepts Blocked (BR12, D10)' \
  'never changes a Blocked verdict'
check_rule "$P91" 'a later Skipped does not clear an earlier hold (BR12)' \
  'does not clear an earlier'
check_rule "$P91" 'opted-in items with a spec or plan are reviewed without frontend files (D8)' \
  'even when no frontend file changed'

# The conformance check (#2216): the contract states it once, the plan and the
# template carry the lines a step needs, and both protocols apply its results.
assert_heading "$FRAMEWORK" '## Implementation conformance'
assert_heading "$FRAMEWORK" '### Conformance results'
for file in "$P02" "$RUNBOOK_TEMPLATE"; do
  check_rule "$file" 'the declared-state step says how to reach the state (#2216)' \
    'Route|Application|How to reach it|Visible sign|Leave out|Not a web application'
done
for file in "$P04" "$P91"; do
  check_rule "$file" 'the conformance result prevails in a covered case (#2216)' \
    'mockup-framework.md#implementation-conformance|prevail over any earlier sentence'
  check_rule "$file" 'not compared unless result row 10 (#2216)' '`Not compared: <cause>`|result row 10'
done
check_rule "$P04" 'the smoke results of the check (#2216)' \
  'The conformance result is a Finding|the conformance result is Stopped for any other reason|or Skipped under result row 5|stopped at its prerequisites'
check_rule "$P91" 'the design review verdicts of the check (#2216)' \
  'Any conformance result is Stopped|any conformance result is Skipped|Any conformance result is a Finding|Every conformance result is Conforms or Not applicable'
check_rule "$P91" 'the check runs from a base branch copy (#2216)' \
  'from a base branch, never from the pull request head|whole `scripts/development-workflow/` folder'
check_rule "$P91" 'the runner passes the runbook and named previews (#2216)' \
  '`ITEM_RUNBOOK`|the preview of each one by name'

# DSH and repo-scoped skills resolve to the Codex copy.
SKILL_ALIAS=.agents/skills/workflow-design-reviewer
if [ -L "$ROOT/$SKILL_ALIAS" ]; then
  pass "$SKILL_ALIAS is a symlink"
else
  fail "$SKILL_ALIAS is not a symlink"
fi
if [ -f "$ROOT/$SKILL_ALIAS/SKILL.md" ] &&
  [ -f "$ROOT/.codex/skills/workflow-design-reviewer/SKILL.md" ] &&
  cmp -s "$ROOT/$SKILL_ALIAS/SKILL.md" "$ROOT/.codex/skills/workflow-design-reviewer/SKILL.md"; then
  pass "$SKILL_ALIAS/SKILL.md resolves to the same text as the .codex copy"
else
  fail "$SKILL_ALIAS/SKILL.md does not resolve to the same text as the .codex copy"
fi

# In the template, Claude Code and Cursor bodies (below the frontmatter) stay
# identical, so the Codex skill's pointer to the shared procedure names one
# text. A consumer may add local steps to one copy, so there only the
# declared-state text this suite is about has to match (#2365).
body() {
  awk 'n >= 2 { print; next } /^---$/ { n++ }' "$1"
}
assert_same_body() {
  local first="$1" second="$2"
  if [ -f "$ROOT/$first" ] && [ -f "$ROOT/$second" ] &&
    [ -n "$(body "$ROOT/$first")" ] &&
    [ "$(body "$ROOT/$first")" = "$(body "$ROOT/$second")" ]; then
    pass "$first and $second have identical bodies"
  else
    fail "$first and $second bodies differ below the frontmatter"
  fi
}

# declared_state_text <file> - the declared-state part of a reviewer or smoke
# tester body: the declared-state sections, each up to the next heading of the
# same or a higher level (headings inside code fences do not count), the
# verdict rows, the smoke tester's paragraph, and every single line about
# declarations or the opt-in in the other steps, including the inputs the
# runner passes for them and the comment's Blocked verdict.
declared_state_text() {
  body "$1" | awk '
    /^[[:space:]]*```/ { fence = !fence }
    !fence && /^#+ / {
      level = index($0, " ") - 1
      if (level <= section) section = 0
      if (/^## Step 0: / || /^## Step 0b: / || /^## Step 4a: / || /^### Declared States Section/)
        section = level
    }
    /^With declarations \(Step 4a\), apply / { verdict = 1 }
    /^\*\*Declared screen states \(opted-in repositories\)\.\*\*/ { paragraph = 1 }
    /^[[:space:]]*$/ { paragraph = 0 }
    section || verdict || paragraph || /With declarations \(/ ||
      /opted in to the HTML Mockup Framework/ || /opted in or has an invalid design block/ ||
      /may be empty under G6/ || /^- `ARTIFACT_REPO_ROOT`: / || /^- `ITEM_SPEC` and `ITEM_PLAN`: / ||
      /^- `ITEM_RUNBOOK`: / || /[|]Blocked>/ { print }
    /^Without declarations, / { verdict = 0 }
  '
}

# assert_same_declared_text <first> <second> <part>... - both files carry every
# named part and their declared-state text is identical.
assert_same_declared_text() {
  local first="$1" second="$2" text part
  shift 2
  if [ ! -f "$ROOT/$first" ] || [ ! -f "$ROOT/$second" ]; then
    fail "$first and $second declared-state text differs (a file is missing)"
    return 0
  fi
  text="$(declared_state_text "$ROOT/$first")"
  for part in "$@"; do
    case "$text" in
      *"$part"*) ;;
      *)
        fail "$first declared-state text lacks '$part'"
        return 0
        ;;
    esac
  done
  if [ "$text" = "$(declared_state_text "$ROOT/$second")" ]; then
    pass "$first and $second have identical declared-state text"
  else
    fail "$first and $second declared-state text differs"
  fi
}

# The checked tree's own configuration selects the comparison; a planted copy
# without one uses this repository's. A configuration that cannot be read or
# parsed is not a consumer: the whole bodies are compared. The mode reader alone
# prints false for a parse error, so a strict reader runs first.
MODE_CONFIG="$ROOT/.ai-dev-workflow.yaml"
[ -e "$MODE_CONFIG" ] || [ -L "$MODE_CONFIG" ] || MODE_CONFIG="$REPO_ROOT/.ai-dev-workflow.yaml"
IS_TEMPLATE="$(bash -c 'source "$1" && workflow_config_review_platforms "$2" >/dev/null &&
  workflow_template_is_template "$2"' _ \
  "$REPO_ROOT/scripts/development-workflow/workflow-lib.sh" "$MODE_CONFIG")" || IS_TEMPLATE=unknown
if [ "$IS_TEMPLATE" = "false" ]; then
  echo "SCOPED: consumer repository - only the declared-state text of the Claude Code and Cursor copies is compared"
  assert_same_declared_text .claude/agents/design-reviewer.md .cursor/agents/design-reviewer.md \
    '## Step 0: ' '## Step 0b: ' '## Step 4a: ' '### Declared States Section' \
    '**Blocked** (row 5)' '**Approved** (row 8)' 'Without declarations, ' \
    'may be empty under G6' '- `ARTIFACT_REPO_ROOT`: ' '- `ITEM_SPEC` and `ITEM_PLAN`: ' '- `ITEM_RUNBOOK`: ' '|Blocked>'
  assert_same_declared_text .claude/agents/smoke-tester.md .cursor/agents/smoke-tester.md \
    '**Declared screen states (opted-in repositories).**' 'BLOCKED per declaration and viewport'
else
  assert_same_body .claude/agents/design-reviewer.md .cursor/agents/design-reviewer.md
  assert_same_body .claude/agents/smoke-tester.md .cursor/agents/smoke-tester.md
fi

# Planted cases: this suite runs against a copy of the files it reads, as a
# consumer and as the template. A run that was given a root is itself such a
# run and plants nothing.
if [ -z "${DESIGN_REVIEW_PARITY_ROOT:-}" ]; then
  PLANT_DIR="$(mktemp -d)"
  trap 'rm -rf "$PLANT_DIR"' EXIT
  PLANT_ROOT="$PLANT_DIR/repo with spaces"
  CLAUDE_REVIEWER=.claude/agents/design-reviewer.md
  CURSOR_REVIEWER=.cursor/agents/design-reviewer.md
  CLAUDE_SMOKE=.claude/agents/smoke-tester.md
  CURSOR_SMOKE=.cursor/agents/smoke-tester.md

  # reset_plant <is_template> - an unmodified tree in that mode. Both copies of
  # a pair start from this repository's Claude Code text, so local steps a
  # consumer already has do not change the cases.
  reset_plant() {
    local file
    rm -rf "${PLANT_DIR:?}/repo with spaces"
    for file in ${DESIGN_SURFACES[@]+"${DESIGN_SURFACES[@]}"} \
      ${SMOKE_SURFACES[@]+"${SMOKE_SURFACES[@]}"} ${PLAN_SURFACES[@]+"${PLAN_SURFACES[@]}"} \
      "$P02" "$P04" "$P91" "$RUNBOOK_TEMPLATE" "$FRAMEWORK"; do
      mkdir -p "$PLANT_ROOT/$(dirname -- "$file")"
      cp "$REPO_ROOT/$file" "$PLANT_ROOT/$file"
    done
    cp "$PLANT_ROOT/$CLAUDE_REVIEWER" "$PLANT_ROOT/$CURSOR_REVIEWER"
    cp "$PLANT_ROOT/$CLAUDE_SMOKE" "$PLANT_ROOT/$CURSOR_SMOKE"
    mkdir -p "$PLANT_ROOT/.agents/skills"
    ln -s ../../.codex/skills/workflow-design-reviewer "$PLANT_ROOT/$SKILL_ALIAS"
    printf 'template:\n  is_template: %s\n' "$1" > "$PLANT_ROOT/.ai-dev-workflow.yaml"
  }
  # edit_plant <file> <sed script> - edits a planted file; the edit must apply.
  edit_plant() {
    sed "$2" "$PLANT_ROOT/$1" > "$PLANT_DIR/edited"
    if cmp -s "$PLANT_ROOT/$1" "$PLANT_DIR/edited"; then
      fail "planted edit did not apply to $1: $2"
    fi
    cp "$PLANT_DIR/edited" "$PLANT_ROOT/$1"
  }
  # expect_plant <name> <expected failures, one per line; empty for a pass>
  expect_plant() {
    local name="$1" expected="$2" output status=0 failures
    output="$(DESIGN_REVIEW_PARITY_ROOT="$PLANT_ROOT" bash "$SCRIPT_DIR/${0##*/}" 2>&1)" || status=$?
    failures="$(grep '^FAIL: ' <<< "$output" || true)"
    if [ "$failures" = "$expected" ] &&
      { { [ -z "$expected" ] && [ "$status" -eq 0 ]; } || { [ -n "$expected" ] && [ "$status" -eq 1 ]; }; }; then
      pass "planted: $name"
    else
      fail "planted: $name - exit $status, failures: ${failures:-none}"
    fi
  }
  add_local_steps() {
    edit_plant "$CLAUDE_REVIEWER" 's/^## Step 5: /## Step 4b: Local design tokens\
\
Check the local design tokens.\
\
&/'
    printf '\n## Local notes\n\nUse the local test accounts.\n' >> "$PLANT_ROOT/$CLAUDE_SMOKE"
  }

  reset_plant false
  expect_plant "consumer, identical copies pass" ""
  add_local_steps
  expect_plant "consumer, local steps in one copy pass" ""
  reset_plant true
  expect_plant "template, identical copies pass" ""
  add_local_steps
  expect_plant "template, local steps in one copy fail" \
    "FAIL: $CLAUDE_REVIEWER and $CURSOR_REVIEWER bodies differ below the frontmatter
FAIL: $CLAUDE_SMOKE and $CURSOR_SMOKE bodies differ below the frontmatter"

  # A malformed or unreadable configuration (a directory) does not narrow the check.
  reset_plant false
  add_local_steps
  printf 'template:\n  is_template: false\nbroken: [unclosed\n' > "$PLANT_ROOT/.ai-dev-workflow.yaml"
  expect_plant "malformed configuration, local steps in one copy fail" \
    "FAIL: $CLAUDE_REVIEWER and $CURSOR_REVIEWER bodies differ below the frontmatter
FAIL: $CLAUDE_SMOKE and $CURSOR_SMOKE bodies differ below the frontmatter"
  rm -f "${PLANT_DIR:?}/repo with spaces/.ai-dev-workflow.yaml"
  mkdir "$PLANT_ROOT/.ai-dev-workflow.yaml"
  expect_plant "unreadable configuration, local steps in one copy fail" \
    "FAIL: $CLAUDE_REVIEWER and $CURSOR_REVIEWER bodies differ below the frontmatter
FAIL: $CLAUDE_SMOKE and $CURSOR_SMOKE bodies differ below the frontmatter"

  # One declared-state rule changed in the Cursor copy of a consumer that also
  # has local steps: every place the selector covers, one at a time.
  REVIEWER_DIFFERS="FAIL: $CLAUDE_REVIEWER and $CURSOR_REVIEWER declared-state text differs"
  for plant in \
    's/^- \*\*Invalid configuration\*\*/- **Unusual configuration**/' \
    's/^- \*\*One or more declarations resolve\*\*/- **All declarations resolve**/' \
    's/^2\. \*\*Mockup side first, for every declaration/2. **Mockup side first, for some declarations/' \
    's/^- \*\*Blocked\*\* (row 5): any declaration/- **Blocked** (row 5): every declaration/' \
    's/^With declarations (Step 0b), skip this step/With declarations (Step 0b), run this step/' \
    's/^A Blocked comment adds one line per problem/A Blocked comment adds one line/' \
    's/^In a repository opted in to the HTML Mockup Framework, the item/In a repository opted in to the HTML Mockup Framework, an item/' \
    's/the repository is opted in or has an invalid design block/the repository is not opted in or has an invalid design block/' \
    's/|Blocked>$/>/' \
    '/^- `ITEM_SPEC` and `ITEM_PLAN`: /d' \
    '/^- `ARTIFACT_REPO_ROOT`: /d' \
    's/^\(- `ITEM_RUNBOOK`: the smoke runbook the plan links\), or `none`/\1/' \
    's/^4\. \*\*Run the check on both open pages/4. **Run the check on one page/' \
    's/; may be empty under G6//'; do
    reset_plant false
    add_local_steps
    edit_plant "$CURSOR_REVIEWER" "$plant"
    expect_plant "consumer, changed rule fails: $plant" "$REVIEWER_DIFFERS"
  done
  reset_plant false
  add_local_steps
  edit_plant "$CURSOR_SMOKE" 's/^incomplete, and you never write the missing step/incomplete, and you write the missing step/'
  expect_plant "consumer, changed smoke rule fails" \
    "FAIL: $CLAUDE_SMOKE and $CURSOR_SMOKE declared-state text differs"
  # A conformance rule dropped from one surface or document (#2216).
  SKILL=.codex/skills/workflow-design-reviewer/SKILL.md
  while IFS='~' read -r file plant expected; do
    [ -n "$file" ] || continue
    reset_plant false
    edit_plant "$file" "$plant"
    expect_plant "dropped conformance rule fails: $file: $plant" "FAIL: $file drops rule: $expected"
  done <<PLANTS
$SKILL~s/following the runbook step and nothing else/following any path/~the declared state is reached only by the runbook step (#2216) (lacks 'following the runbook step and nothing else')
$SKILL~s/it is Differs only under result/it is Differs under result/~not compared unless result row 10 (#2216) (lacks 'Differs only under result row 10')
$SKILL~s/any conformance result is Skipped/any page is missing/~Stopped is Blocked, Finding is Needs Revision, Skipped is Skipped (#2216) (lacks 'conformance result is Skipped')
$SKILL~s/and .ITEM_RUNBOOK. (/and (/~the runbook and the named previews are inputs (#2216) (lacks '\`ITEM_RUNBOOK\`')
.cursor/commands/smoke-tester.md~s/a state that cannot be reached is FAIL/it is skipped/~a case the check does not cover keeps the earlier rules (#2216) (lacks 'a state that cannot be reached is FAIL')
$SKILL~s/be opened or asks for a login without a session, or/be opened, or/~a case the check does not cover keeps the earlier rules (#2216) (lacks 'in a case the check does not cover a page could not be opened or asks for a login without a session')
.cursor/commands/smoke-tester.md~s/write a dash/write PASS/~a missing prerequisite is a dash, never PASSED (#2216) (lacks 'write a dash')
$P02~s/. .Visible sign. .*//~the declared-state step says how to reach the state (#2216) (lacks 'Visible sign')
$P04~s/or Skipped under result row 5/or Skipped/~the smoke results of the check (#2216) (lacks 'or Skipped under result row 5')
$P91~s/Any conformance result is Stopped, or a browser/A browser/~the design review verdicts of the check (#2216) (lacks 'Any conformance result is Stopped')
PLANTS
  # The same rule missing from both copies is not an agreement.
  reset_plant false
  for file in "$CLAUDE_REVIEWER" "$CURSOR_REVIEWER"; do
    edit_plant "$file" '/^- \*\*Approved\*\* (row 8)/d'
  done
  expect_plant "consumer, rule dropped from both copies fails" \
    "FAIL: $CLAUDE_REVIEWER declared-state text lacks '**Approved** (row 8)'"
else
  echo "SKIP: planted cases - DESIGN_REVIEW_PARITY_ROOT names the tree to check"
fi

echo ""
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
