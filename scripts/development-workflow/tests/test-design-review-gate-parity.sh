#!/usr/bin/env bash
# test-design-review-gate-parity.sh - Surface parity for the UX/design gate of
# the review contract (#2212, BR13, AC1, AC11, AC12, AC14): REVIEW.md holds the
# gate section with its tables, output line and reviewer rules; every plan
# review and code review surface (Claude Code, Cursor, and the Codex/DSH
# skills) and both review wrapper protocols carry the pointer paragraph;
# Protocol 91 Step 7a carries the hosted-reviewer paragraph and the read-only
# reviewer sentence; and
# mockup-framework.md has its subsection.
#
# This is a doc-consistency check: it detects a surface that drops the gate,
# not whether a reviewer applies it. Every path resolves under
# DESIGN_GATE_PARITY_ROOT (default: this repository), so a planted-removal run
# can point it at a mutated copy of the files and prove the suite fails. A
# failure names the file and what it lacks.
#
# covers: REVIEW.md
# covers: .claude/agents/implementation-plan-reviewer.md
# covers: .claude/agents/code-reviewer.md
# covers: .cursor/agents/implementation-plan-reviewer.md
# covers: .cursor/agents/code-reviewer.md
# covers: .cursor/commands/review-implementation-plan.md
# covers: .cursor/commands/review-code.md
# covers: .codex/skills/workflow-plan-reviewer/SKILL.md
# covers: .codex/skills/workflow-code-reviewer/SKILL.md
# covers: .agents/skills/workflow-plan-reviewer/SKILL.md
# covers: .agents/skills/workflow-code-reviewer/SKILL.md
# covers: docs/workflow/development-workflow/protocols/02-review-implementation-plan-protocol.md
# covers: docs/workflow/development-workflow/protocols/03-review-implementation-protocol.md
# covers: docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
# covers: docs/workflow/development-workflow/mockup-framework.md
# duration: 5

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
ROOT="${DESIGN_GATE_PARITY_ROOT:-$REPO_ROOT}"

if [ ! -d "$ROOT" ]; then
  echo "FAIL: DESIGN_GATE_PARITY_ROOT is not a directory: $ROOT"
  exit 1
fi

PASS_COUNT=0
FAIL_COUNT=0

pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

REVIEW=REVIEW.md
P91=docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
FRAMEWORK=docs/workflow/development-workflow/mockup-framework.md
SECTION='UX/Design Gate (opted-in repositories)'
OUTPUT_LINE='`UX/design gate: <result>`'
CHECKLIST_LINK='[UX/Design Gate](#uxdesign-gate-opted-in-repositories)'

SURFACES=(
  .claude/agents/implementation-plan-reviewer.md
  .claude/agents/code-reviewer.md
  .cursor/agents/implementation-plan-reviewer.md
  .cursor/agents/code-reviewer.md
  .cursor/commands/review-implementation-plan.md
  .cursor/commands/review-code.md
  .codex/skills/workflow-plan-reviewer/SKILL.md
  .codex/skills/workflow-code-reviewer/SKILL.md
  docs/workflow/development-workflow/protocols/02-review-implementation-plan-protocol.md
  docs/workflow/development-workflow/protocols/03-review-implementation-protocol.md
)

# section <file> <heading line> - the text below the heading, up to the next
# heading of the same or a higher level. Fenced code is not read as headings.
section() {
  [ -f "$ROOT/$1" ] || return 0
  HEADING="$2" awk '
    BEGIN { want = ENVIRON["HEADING"]; match(want, /^#+/); level = RLENGTH }
    /^[ \t]*```/ { fence = !fence }
    !fence && /^#+ / {
      if (inside) { match($0, /^#+/); if (RLENGTH <= level) exit }
      else if ($0 == want) { inside = 1; next }
    }
    inside { print }
  ' "$ROOT/$1"
}

# paragraph <file> <start of its first line> - from that line to a blank line.
paragraph() {
  [ -f "$ROOT/$1" ] || return 0
  START="$2" awk '
    !inside && index($0, ENVIRON["START"]) == 1 { inside = 1 }
    inside && /^[ \t]*$/ { exit }
    inside { print }
  ' "$ROOT/$1"
}

# has <what> <text> <token>... - every token is in the text. Prose is wrapped,
# so runs of whitespace are collapsed first.
has() {
  local what="$1" text token missing=""
  text="$(printf '%s' "$2" | tr '\n\t' '  ' | tr -s ' ')"
  shift 2
  case "$text" in
    *[!\ ]*) ;;
    *)
      fail "$what is missing"
      return 0
      ;;
  esac
  for token in "$@"; do
    case "$text" in
      *"$token"*) ;;
      *) missing="${missing}${missing:+, }'$token'" ;;
    esac
  done
  if [ -z "$missing" ]; then
    pass "$what"
  else
    fail "$what lacks $missing"
  fi
}

# row <subsection> <row> - one line of that subsection of the gate is exactly
# the given table row.
row() {
  local text line
  text="$(section "$REVIEW" "### $1")"
  while IFS= read -r line; do
    if [ "$line" = "$2" ]; then
      pass "$REVIEW '$1' has the row '$2'"
      return 0
    fi
  done <<< "$text"
  fail "$REVIEW '$1' lacks the row '$2'"
}

# The gate section and the two checklist links (AC1).
has "$REVIEW section '$SECTION'" "$(section "$REVIEW" "## $SECTION")" \
  'workflow_design_opt_in' 'design-reference-check.sh' 'mockup-manifest-verify.sh' \
  'new detached checkout' 'CHECKED_HEAD' 'CHECKED_CLEAN=true' \
  '**The repository is opted in** (BR1)' '**The change touches the interface** (BR3)' \
  '**Automated reviewers** (BR12)' \
  'BR2:' 'BR4:' 'BR5:' 'BR6:' 'BR7:' 'BR8:' 'BR9:' 'BR10:' 'BR11:'
has "$REVIEW Plan Review Checklist link to the gate" \
  "$(section "$REVIEW" '## Plan Review Checklist')" "$CHECKLIST_LINK"
code_intro="$(section "$REVIEW" '## Code Review Checklist' | awk '!done && /^### / { done = 1 } !done { print }')"
has "$REVIEW Code Review Checklist introduction link to the gate" \
  "$code_intro" "$CHECKLIST_LINK" 'every pass evaluates'

# Who decides (AC11, D1).
has "$REVIEW automated-reviewer and hosted-reviewer rules" \
  "$(section "$REVIEW" '### Who decides the gate')" \
  '`coderabbit`' '`codex-github`' 'the agent conducting the session applies the gate' \
  'may report findings' 'do not decide the gate' \
  'never report it Blocked for being unable to run a check' 'does not satisfy the gate'

# Fail-closed readings of the evidence (BR11).
has "$REVIEW reading of a check that cannot run" \
  "$(section "$REVIEW" '### Reading the evidence')" \
  'A check that cannot run makes the gate Blocked.' 'exits 2' \
  '`section_missing`, `invalid_configuration`, `not_applicable` | Blocked' \
  '`invalid_configuration`, `not_opted_in` | Blocked' \
  '`INVENTORY_RESULT=cannot_check` means that manifest does not conform' \
  'prints no `INVENTORY_RESULT` is a check that could not run' \
  'Only `INVENTORY_RESULT=listed` is a usable inventory: any value other than it and the `cannot_check` above is also a check that could not run, so the gate is Blocked.'

# A read-only reviewer gets the checkout and outputs from its dispatcher.
has "$REVIEW read-only reviewer rule" \
  "$(section "$REVIEW" '### Reading the evidence')" \
  'For a reviewer dispatched read-only, the session that dispatches it makes the checkout' \
  "runs this section's commands" 'passes the checkout path and their outputs' \
  'does not report Blocked for being unable to make it' \
  'An output it needs and was not given is a check that could not run.' \
  "with the item's tracker type for a plan review" \
  'for a read-only reviewer still passes that answer on, and the reviewer writes no gate line'

# Every answer of the reference check and of the tree verification.
T='Reading the evidence'
row "$T" '| `resolved`, `no_screens` | The document was read |'
row "$T" '| `broken` | Blocked, one finding per `DECLARATION_<n>` that does not resolve |'
row "$T" '| `section_missing`, `invalid_configuration`, `not_applicable` | Blocked |'
row "$T" '| `undeclared_reference`, `mapping_incomplete` | Ordinary blocking finding per `ACTION` line (BR11) |'
row "$T" '| `conforms`, `no_mockups_found` | Passes |'
row "$T" '| `does_not_conform` | BR9 finding that names each `MANIFEST_<n>_PROBLEM` and each `UNREADABLE_FOLDER` |'
row "$T" '| `invalid_configuration`, `not_opted_in` | Blocked |'

# Every row of the path table and the mockup-only conditions (BR10, D10).
T="The item's path and documents"
row "$T" '| `feature/<id>-<slug>-mockups` (or `feat/`) that meets every mockup-only condition below | Mockup-only pull request (BR10) | None |'
row "$T" '| Any other `feature/*` or `feat/*` | Feature | Spec and plan |'
row "$T" '| `refactor/*` | Refactor | Plan |'
row "$T" '| `fix/*`, `hotfix/*` | Fast Track, hotfix | None |'
row "$T" '| Anything else | Other | None |'
has "$REVIEW mockup-only conditions and missing documents" "$(section "$REVIEW" "### $T")" \
  'the first match decides' 'the branch name ends in `-mockups` and `<id>` is its item' \
  '`DESIGN_HOME` is `product`' 'changes at least one design tree file and otherwise only `changelog.d/` fragments' \
  'item `<id>` has no spec or plan of its own' 'when that listing cannot be made, this condition fails' \
  'type cannot be read, expects a spec and a plan' \
  'never treated as Fast Track because that document cannot be found'

# Every row of the plan review table.
T='Plan review decision table'
row "$T" '| 1 | Not opted in | Nothing; no result line |'
row "$T" '| 2 | Invalid design block, or the opt-in cannot be read (BR1) | Blocked |'
row "$T" '| 3 | The declarations or the design section cannot be read (a missing design section included), the reference check cannot run, or, for a feature, the spec cannot be found or its check does not answer No screens affected or All references resolve (BR4, BR11) | Blocked; for every declaration that was read, BR5 and unlisted screens (BR7) are still judged (BR11) |'
row "$T" '| 4 | The reference check on the plan answers No screens affected, and the planned change does not touch the interface (BR3) | Result: No UI change |'
row "$T" '| 5 | Anything else | Reference check, BR5, BR7, and BR11 for each declaration |'

# Every row of the code review table.
T='Code review decision table'
row "$T" '| 1 | Not opted in | Nothing; no result line |'
row "$T" '| 2 | Invalid design block, or the opt-in cannot be read (BR1) | Blocked |'
row "$T" '| 3 | No spec or plan by path, and the change does not touch the interface (BR3) | Result: No UI change |'
row "$T" '| 4 | No spec or plan by path, and the change touches the interface (BR3) | BR8 and BR9 (BR10) |'
row "$T" '| 5 | Feature or refactor whose declarations or mapping cannot be read (a missing design section included), or whose reference check cannot run, or a feature whose spec cannot be found or whose spec check does not answer No screens affected or All references resolve (BR4, BR11) | Blocked; BR8 and BR9 are still checked, and for every declaration that was read, BR6 and unlisted screens (BR7) are still judged (BR11); recorded conformance results are still read |'
row "$T" '| 6 | Feature or refactor whose reference check on the plan answers No screens affected, and the change does not touch the interface (BR3) | Result: No UI change |'
row "$T" '| 7 | Anything else | Reference check, BR6, BR7, BR8, BR9, BR11 for each declaration, and recorded conformance results |'

# Every row of the gate result table, the severities and the output line.
T='Gate result and output'
row "$T" '| Blocked | Any Blocked finding | NEEDS REVISION |'
row "$T" "| Findings | Any other gate finding | Follows the contract's existing severity rules |"
row "$T" '| No UI change | Plan row 4, or code rows 3 and 6 | Decided by the rest of the review |'
row "$T" '| Passed | Any other case: the gate judged the change and found nothing | Decided by the rest of the review |'
row "$T" '| Any Blocked finding (labelled `Blocked`) | blocking |'
row "$T" '| Declaration with no implementation path or task (BR5) | blocking |'
row "$T" '| Declared change missing, or delivered elsewhere without a documented deviation (BR6) | blocking |'
row "$T" '| Unlisted screen or state the reviewer can name (BR7) | blocking |'
row "$T" '| Shared change whose affected screens cannot be determined (BR7) | important |'
row "$T" '| New or changed state no manifest holds (BR8) | blocking |'
row "$T" '| Manifest verification failed (BR9) | blocking |'
row "$T" '| Finding the design review recorded for the same commits | blocking |'
row "$T" '| Stopped result the design review recorded for the same commits (labelled `Blocked`) | blocking |'

# The gate reads the recorded conformance results and runs nothing (#2216).
has "$REVIEW rule on recorded conformance results" "$(section "$REVIEW" '### Gate rules')" \
  '**Recorded conformance results.**' '`## Design Review Summary`' '`**Conformance**` line' \
  'naming the reviewed commit and the commit this gate reads the design tree at' \
  'whose verdict is not `Skipped`' 'Skipped is never read as a pass' \
  'No such comment, or a verdict a human accepted, adds nothing' \
  'this is an exception to "A check that cannot run makes the gate Blocked"' \
  'does not run the application or the check' 'Plan review does not use these results'
has "$REVIEW comparison stays with the design review" "$(section "$REVIEW" '### Gate rules')" \
  'stays with the design review; this gate only reads the result it recorded'
has "$REVIEW gate output line" "$(section "$REVIEW" "### $T")" "$OUTPUT_LINE" \
  '`Passed`, `Findings`, `Blocked` or `No UI change`'

# Every internal review surface points at the gate (AC12, BR13).
for file in ${SURFACES[@]+"${SURFACES[@]}"}; do
  has "$file UX/design gate pointer" \
    "$(paragraph "$file" '**UX/design gate (opted-in repositories)**')" \
    'on every pass' "\`REVIEW.md\` → \`$SECTION\`" '`workflow_design_opt_in`' \
    "$OUTPUT_LINE" 'when the repository is not opted in, do nothing and write no gate line'
done

# DSH and repo-scoped skills resolve to the Codex copy.
for skill in workflow-plan-reviewer workflow-code-reviewer; do
  if [ -L "$ROOT/.agents/skills/$skill" ] &&
    [ -f "$ROOT/.codex/skills/$skill/SKILL.md" ] &&
    cmp -s "$ROOT/.agents/skills/$skill/SKILL.md" "$ROOT/.codex/skills/$skill/SKILL.md"; then
    pass ".agents/skills/$skill is a symlink to the .codex copy"
  else
    fail ".agents/skills/$skill is not a symlink to the .codex copy"
  fi
done

# The hosted-reviewer paragraph sits on the dispatch path (AC14).
dispatch="$(section "$P91" '### Reviewer dispatch map')"
hosted_start='**UX/design gate with a hosted reviewer**'
case "$dispatch" in
  *"$hosted_start"*) hosted="$(paragraph "$P91" "$hosted_start")" ;;
  *) hosted="" ;;
esac
has "$P91 hosted-reviewer paragraph in 'Reviewer dispatch map'" "$hosted" \
  '`coderabbit`' '`codex-github`' 'the agent conducting the session applies' \
  "\`REVIEW.md\` → \`$SECTION\`" "$OUTPUT_LINE" 'does not decide the gate' '`NEEDS REVISION`'

# The cross-runner paragraph, dispatched read-only, does the same.
cross_start='When a local-runtime reviewer does not match the driving runner'
case "$dispatch" in
  *"$cross_start"*) cross="$(paragraph "$P91" "$cross_start")" ;;
  *) cross="" ;;
esac
has "$P91 cross-runner paragraph hands over the gate evidence" "$cross" \
  'the parent also makes the detached checkout' "\`REVIEW.md\` → \`$SECTION\`" \
  "runs that section's commands" 'puts the checkout path and their outputs in the prompt' \
  "the item's tracker type for a plan review" \
  'answers `DESIGN_OPT_IN=not_opted_in`, it passes that answer alone' \
  'made where the reviewer can read it' 'use what it was given and not to make its own' \
  'also passes the design review comment' 'or says there is none'

# An accepted verdict is told to every reviewer (#2216).
accepted_start='**An accepted design review verdict**'
case "$dispatch" in
  *"$accepted_start"*) accepted="$(paragraph "$P91" "$accepted_start")" ;;
  *) accepted="" ;;
esac
has "$P91 accepted-verdict paragraph in 'Reviewer dispatch map'" "$accepted" \
  'tells every reviewer it dispatches' 'which verdict was accepted' 'never infers an acceptance'

has "$FRAMEWORK subsection '### UX/design gate'" \
  "$(section "$FRAMEWORK" '### UX/design gate')" \
  'REVIEW.md#uxdesign-gate-opted-in-repositories' 'Blocked, never approved' \
  'only reads a recorded' '(#implementation-conformance)'

echo ""
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
