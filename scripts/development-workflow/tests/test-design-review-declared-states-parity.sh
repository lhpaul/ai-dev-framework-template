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

# Claude Code and Cursor bodies (below the frontmatter) stay identical, so the
# Codex skill's pointer to the shared procedure names one text.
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
assert_same_body .claude/agents/design-reviewer.md .cursor/agents/design-reviewer.md
assert_same_body .claude/agents/smoke-tester.md .cursor/agents/smoke-tester.md

echo ""
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
