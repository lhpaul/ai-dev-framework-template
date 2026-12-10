#!/usr/bin/env bash
# test-design-reference-surface-parity.sh - Surface parity for design
# references in specs and plans (#2209, BR14, AC12): every spec-writer and
# plan-writer surface (Claude, Cursor, Codex and DSH) carries the same design
# reference rules and points at the protocol text, and Protocols 01 and 02,
# both templates and mockup-framework.md carry their sections (AC4, AC5).
#
# This is a doc-consistency check: it detects a surface that drops the rules,
# not whether an author follows them. Every path resolves under
# DESIGN_REFERENCE_PARITY_ROOT (default: this repository), so a planted-removal
# run can point it at a mutated copy of the files and prove the suite fails.
#
# covers: .claude/agents/product-manager.md
# covers: .cursor/agents/product-manager.md
# covers: .cursor/commands/generate-new-feature.md
# covers: .codex/skills/workflow-spec-writer/SKILL.md
# covers: .agents/skills/workflow-spec-writer/SKILL.md
# covers: .claude/agents/tech-lead.md
# covers: .cursor/agents/tech-lead.md
# covers: .cursor/commands/generate-implementation-plan.md
# covers: .codex/skills/workflow-plan-writer/SKILL.md
# covers: .agents/skills/workflow-plan-writer/SKILL.md
# covers: docs/workflow/development-workflow/protocols/01-generate-spec-protocol.md
# covers: docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md
# covers: docs/workflow/development-workflow/templates/spec-template.md
# covers: docs/workflow/development-workflow/templates/implementation-plan-template.md
# covers: docs/workflow/development-workflow/mockup-framework.md
# duration: 5

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
ROOT="${DESIGN_REFERENCE_PARITY_ROOT:-$REPO_ROOT}"

PASS_COUNT=0
FAIL_COUNT=0

pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

SPEC_SURFACES=(
  .claude/agents/product-manager.md
  .cursor/agents/product-manager.md
  .cursor/commands/generate-new-feature.md
  .codex/skills/workflow-spec-writer/SKILL.md
)
PLAN_SURFACES=(
  .claude/agents/tech-lead.md
  .cursor/agents/tech-lead.md
  .cursor/commands/generate-implementation-plan.md
  .codex/skills/workflow-plan-writer/SKILL.md
)
SPEC_TOKENS=(
  'Design references'
  'design-reference-check.sh spec'
  '#screen=<screen_id>&state=<state_id>'
  'never substitute'
  'Design references (opted-in repositories)'
  'workflow_design_opt_in'
)
PLAN_TOKENS=(
  'Design mapping'
  'design-reference-check.sh plan'
  'Undeclared reference'
  'never substitute'
  'Design mapping (opted-in repositories)'
  'workflow_design_opt_in'
)

# Surface text is wrapped, so compare with runs of whitespace collapsed.
flat() {
  tr '\n\t' '  ' < "$1" | tr -s ' '
}

# assert_tokens <label> <file> <token>... — every token appears in the file.
assert_tokens() {
  local label="$1" file="$2" text token missing=""
  shift 2
  if [ ! -f "$ROOT/$file" ]; then
    fail "$label: $file is missing"
    return
  fi
  text="$(flat "$ROOT/$file")"
  for token in "$@"; do
    case "$text" in
      *"$token"*) ;;
      *) missing="${missing}${missing:+, }'$token'" ;;
    esac
  done
  if [ -z "$missing" ]; then
    pass "$label: $file"
  else
    fail "$label: $file lacks $missing"
  fi
}

for file in ${SPEC_SURFACES[@]+"${SPEC_SURFACES[@]}"}; do
  assert_tokens "spec surface carries the design reference rules" "$file" ${SPEC_TOKENS[@]+"${SPEC_TOKENS[@]}"}
done
for file in ${PLAN_SURFACES[@]+"${PLAN_SURFACES[@]}"}; do
  assert_tokens "plan surface carries the design mapping rules" "$file" ${PLAN_TOKENS[@]+"${PLAN_TOKENS[@]}"}
done

# The surface paragraph reads the opt-in before it writes the section or runs
# the check (P13): the opt-in helper is named before the check command.
assert_order() {
  local file="$1" first="$2" second="$3" text before
  [ -f "$ROOT/$file" ] || return 0
  text="$(flat "$ROOT/$file")"
  case "$text" in
    *"$second"*) ;;
    *)
      fail "reads the opt-in before running the check: $file lacks '$second'"
      return 0
      ;;
  esac
  before="${text%%"$second"*}"
  case "$before" in
    *"$first"*) pass "reads the opt-in before running the check: $file" ;;
    *) fail "reads the opt-in before running the check: $file names '$second' before '$first'" ;;
  esac
}
for file in ${SPEC_SURFACES[@]+"${SPEC_SURFACES[@]}"}; do
  assert_order "$file" 'workflow_design_opt_in' 'design-reference-check.sh spec'
done
for file in ${PLAN_SURFACES[@]+"${PLAN_SURFACES[@]}"}; do
  assert_order "$file" 'workflow_design_opt_in' 'design-reference-check.sh plan'
done

# DSH and repo-scoped skills resolve to the Codex copies (V4).
assert_same_text() {
  local alias="$1" canonical="$2"
  if [ -f "$ROOT/$alias" ] && [ -f "$ROOT/$canonical" ] && cmp -s "$ROOT/$alias" "$ROOT/$canonical"; then
    pass "$alias resolves to the same text as $canonical"
  else
    fail "$alias does not resolve to the same text as $canonical"
  fi
}
assert_same_text .agents/skills/workflow-spec-writer/SKILL.md .codex/skills/workflow-spec-writer/SKILL.md
assert_same_text .agents/skills/workflow-plan-writer/SKILL.md .codex/skills/workflow-plan-writer/SKILL.md

# Protocols, templates and the framework reference carry their sections.
assert_heading() {
  local file="$1" heading="$2"
  if [ -f "$ROOT/$file" ] && grep -Fqx -- "$heading" "$ROOT/$file"; then
    pass "$file has '$heading'"
  else
    fail "$file lacks the heading '$heading'"
  fi
}
P01=docs/workflow/development-workflow/protocols/01-generate-spec-protocol.md
P02=docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md
SPEC_TEMPLATE=docs/workflow/development-workflow/templates/spec-template.md
PLAN_TEMPLATE=docs/workflow/development-workflow/templates/implementation-plan-template.md
FRAMEWORK=docs/workflow/development-workflow/mockup-framework.md
assert_heading "$P01" '### Design references (opted-in repositories)'
assert_heading "$P02" '### Design mapping (opted-in repositories)'
assert_heading "$SPEC_TEMPLATE" '## Design References'
assert_heading "$PLAN_TEMPLATE" '## Design Mapping'
assert_heading "$FRAMEWORK" '## Citing designs from specs and plans'

assert_tokens "Protocol 01 describes the section and both home rules (AC4)" "$P01" \
  'design-reference-check.sh spec' '#screen=<screen_id>&state=<state_id>' \
  'feature/<mockup-item-id>-<slug>-mockups' 'Refs #<issue-id>' 'Cite, never copy' \
  'never substitute' 'workflow_design_opt_in' 'CHECKED_CLEAN=true' \
  'mockup-framework.md#citing-designs-from-specs-and-plans'
assert_tokens "Protocol 02 describes the mapping (AC5)" "$P02" \
  'design-reference-check.sh plan' 'Undeclared reference' 'spec amendment' \
  'Refactor plans declare for themselves' 'never substitute' 'workflow_design_opt_in' \
  'CHECKED_CLEAN=true' 'mockup-framework.md#citing-designs-from-specs-and-plans'
assert_tokens "spec template carries the declaration table (AC4)" "$SPEC_TEMPLATE" \
  '| Mockup | Screen id | State id | Link | What changes |' '<!-- Delete this section unless .ai-dev-workflow.yaml has a design' \
  '#screen=<screen_id>&state=<state_id>' 'No screens affected.'
assert_tokens "plan template carries the mapping table (AC5)" "$PLAN_TEMPLATE" \
  '| Mockup | Screen id | State id | Link | Implementation paths | Tasks |' \
  '<!-- Delete this section unless .ai-dev-workflow.yaml has a design' 'No screens affected.'
assert_tokens "framework reference states the contract (P8)" "$FRAMEWORK" \
  '#screen=<screen_id>&state=<state_id>' 'feature/<mockup-item-id>-<slug>-mockups' \
  'Refs #<issue-id>' '### Spec pull request contents' 'Stage decision table' \
  'never copied' '(#2209)'

echo ""
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
