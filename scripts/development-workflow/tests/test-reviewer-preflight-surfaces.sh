#!/usr/bin/env bash
# covers: scripts/development-workflow/reviewer_preflight.py
# covers: docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
# covers: .claude/agents/item-orchestrator.md .cursor/agents/item-orchestrator.md
# covers: docs/workflow/development-workflow/integrations/coderabbit.md
# covers: docs/workflow/development-workflow/guardrails-enforcement.md
# covers: docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md
#
# Reads reviewer_preflight.py's OUTCOME_LABELS / exit_code_for_outcome as the
# ground truth (per the review-code checklist item on citing script-emitted
# signal values from source, not memory) and asserts Protocol 91's "Reviewer
# preflight before child dispatch" section and both item-orchestrator agent
# mirrors state the same outcome codes, display labels, and exit codes — and
# that both agent mirrors require stopping on blocked / prerequisite-failed.
#
# #1809: also asserts the batch-dispatch tracker disclosure (the conditional
# fourth stop-message element) across Protocol 91, guardrails-enforcement.md
# § 5, Protocol 90 Step 2.5 / Step 3, and both agent mirrors.
set -euo pipefail
ROOT=${SURFACE_ROOT:-"$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)"}
python3 - "$ROOT" <<'PY'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1]).resolve()
engine = root / 'scripts/development-workflow/reviewer_preflight.py'
protocol = root / 'docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md'
agents = [
    root / '.claude/agents/item-orchestrator.md',
    root / '.cursor/agents/item-orchestrator.md',
]
coderabbit_doc = root / 'docs/workflow/development-workflow/integrations/coderabbit.md'
guardrails_doc = root / 'docs/workflow/development-workflow/guardrails-enforcement.md'
batch_protocol = root / 'docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md'

passed = 0
failed = []


def check(name, condition, detail=''):
    global passed
    if condition:
        passed += 1
        print(f'PASS: {name}', flush=True)
    else:
        failed.append(name)
        print(f'FAIL: {name}: {detail}', flush=True)


engine_src = engine.read_text()

# Ground truth: the OUTCOME_LABELS dict literal in reviewer_preflight.py.
labels_match = re.search(r'OUTCOME_LABELS = \{(.*?)\}', engine_src, re.S)
check('engine defines OUTCOME_LABELS', labels_match is not None, 'OUTCOME_LABELS dict not found')
outcome_labels = dict(re.findall(r'"([a-z-]+)":\s*"([^"]+)"', labels_match.group(1))) if labels_match else {}
check(
    'OUTCOME_LABELS has all five outcomes',
    set(outcome_labels) == {'passed', 'passed-unverified', 'blocked', 'prerequisite-failed', 'no-review-remaining'},
    outcome_labels,
)

exit_match = re.search(r'def exit_code_for_outcome.*?return \{(.*?)\}\[outcome\]', engine_src, re.S)
check('engine defines exit_code_for_outcome mapping', exit_match is not None, 'mapping not found')
exit_codes = dict(re.findall(r'"([a-z-]+)":\s*(\d+)', exit_match.group(1))) if exit_match else {}

protocol_text = protocol.read_text()
gate_section_match = re.search(
    r'### Reviewer preflight before child dispatch(.*?)\n### Existing-branch reuse validation',
    protocol_text,
    re.S,
)
check('Protocol 91 has the Reviewer preflight section', gate_section_match is not None)
gate_section = gate_section_match.group(1) if gate_section_match else ''

for outcome, label in outcome_labels.items():
    check(
        f'Protocol 91 states {outcome} -> {label!r}',
        f'`{outcome}`' in gate_section and label in gate_section,
        gate_section,
    )

for outcome, code in exit_codes.items():
    if outcome == 'no-review-remaining':
        # Documented as its own row with the same exit code as passed; a
        # single combined mention is acceptable as long as the code appears.
        pass
    check(
        f'Protocol 91 states {outcome} exit code {code}',
        f'`{code}`' in gate_section,
        gate_section,
    )

for mode in ('pre-dispatch', 'branch-resume', 'pr-resume'):
    check(f'Protocol 91 names --mode {mode}', mode in gate_section)

# Named-stop contract (guardrails-enforcement.md § 5 Stop-Message Contract):
# a Blocked/Prerequisite-not-met preflight stop must use one of the exact
# stop-condition strings recognized by § 4 Named Stop Conditions, not a
# generic "stop" description.
guardrails_text = guardrails_doc.read_text()
for stop_condition in (
    'reviewer_preflight_blocked',
    'reviewer_preflight_prerequisite_failed',
    'reviewer_preflight_tooling_failed',
):
    check(
        f'guardrails-enforcement.md defines {stop_condition}',
        f'`{stop_condition}`' in guardrails_text,
        guardrails_text,
    )
    check(
        f'Protocol 91 names the {stop_condition} stop condition',
        f'`{stop_condition}`' in gate_section,
        gate_section,
    )

# #1561 round-22 finding: the tooling-failure (exit 3) row must use its own
# distinct stop-condition name, not reuse reviewer_preflight_prerequisite_failed
# (reserved for OUTCOME=prerequisite-failed) — assert the exit-3 row's own
# text names the tooling-specific string and not the prerequisite-failed one.
exit3_row_match = re.search(r'\(tooling failure, exit `3`\).*', gate_section)
check('Protocol 91 has a tooling-failure (exit 3) row', exit3_row_match is not None, gate_section)
if exit3_row_match:
    exit3_row = exit3_row_match.group(0)
    check(
        'the exit-3 row names reviewer_preflight_tooling_failed',
        '`reviewer_preflight_tooling_failed`' in exit3_row,
        exit3_row,
    )
    check(
        'the exit-3 row does not reuse reviewer_preflight_prerequisite_failed as its own stop condition',
        # A clarifying cross-reference to the other name is fine (and
        # present, deliberately, to explain the distinction); what must not
        # recur is the exact "naming the exact stop condition
        # `reviewer_preflight_prerequisite_failed`" phrase this row used
        # pre-fix.
        'naming the exact stop condition `reviewer_preflight_prerequisite_failed`' not in exit3_row,
        exit3_row,
    )

for agent_path in agents:
    text = agent_path.read_text()
    section = text[text.find('reviewer-preflight.sh'):]
    check(f'{agent_path.name} references reviewer-preflight.sh', 'reviewer-preflight.sh' in text)
    check(
        f'{agent_path.name} requires stop on blocked',
        'blocked' in section and 'exit `1`' in section,
        section[:400],
    )
    check(
        f'{agent_path.name} requires stop on prerequisite-failed',
        'prerequisite-failed' in section and 'exit `2`' in section,
        section[:400],
    )
    check(
        f'{agent_path.name} requires stop on tooling failure (exit 3)',
        'exit `3`' in section,
        section[:600],
    )
    check(
        f'{agent_path.name} requires the report before item output',
        'before this item' in section,
        section[:400],
    )
    for mode in ('pre-dispatch', 'branch-resume', 'pr-resume'):
        check(f'{agent_path.name} names --mode {mode}', mode in section)

# #1809: batch-dispatch tracker disclosure. Protocol 90 Step 2.5 sets the
# item's tracker Status before Protocol 91's preflight runs, so the three
# preflight stops must disclose it under BATCH_CONTEXT=true (AC-1..AC-4).
DISCLOSURE = 'Batch-dispatch tracker disclosure'
check(
    'Protocol 91 preflight section defines the batch-dispatch tracker disclosure',
    f'**{DISCLOSURE}**' in gate_section
    and '`BATCH_CONTEXT=true`' in gate_section
    and '`STEP_2_5_TRACKER_TRANSITION`' in gate_section,
    gate_section[-3000:],
)
row_prefixes = {
    'blocked': '| `blocked` (`1`) |',
    'prerequisite-failed': '| `prerequisite-failed` (`2`) |',
    'tooling failure': '| (tooling failure, exit `3`) |',
    'passed': '| `passed` (`0`) |',
    'passed-unverified': '| `passed-unverified` (`0`) |',
    'no-review-remaining': '| `no-review-remaining` (`0`) |',
}
rows = {}
for name, prefix in row_prefixes.items():
    row = next((line for line in gate_section.splitlines() if line.startswith(prefix)), None)
    check(f'Protocol 91 has the {name} outcome row', row is not None, prefix)
    rows[name] = row or ''
for name in ('blocked', 'prerequisite-failed', 'tooling failure'):
    check(
        f'Protocol 91 {name} stop row requires the disclosure under BATCH_CONTEXT=true',
        DISCLOSURE in rows[name] and '`BATCH_CONTEXT=true`' in rows[name],
        rows[name],
    )
for name in ('passed', 'passed-unverified', 'no-review-remaining'):
    check(
        f'Protocol 91 {name} proceed row does not carry the disclosure',
        DISCLOSURE not in rows[name] and 'STEP_2_5_TRACKER_TRANSITION' not in rows[name],
        rows[name],
    )
disclosure_start = gate_section.find(f'**{DISCLOSURE}**')
disclosure_end = gate_section.find("This gate changes no reviewer gate's own behaviour")
disclosure = gate_section[disclosure_start:disclosure_end] if 0 <= disclosure_start < disclosure_end else ''
check('Protocol 91 disclosure paragraph sits before the "This gate changes no" paragraph', bool(disclosure))
for form in ('`advanced <prior> -> <resulting>`', '`unchanged <status>`', '`not-recorded`', 'not-on-board'):
    check(f'Protocol 91 disclosure defines the {form} form', form in disclosure, disclosure[:600])
check(
    'Protocol 91 disclosure reads the live Status with the read-only helper',
    '`get_tracker_status_for_issue`' in disclosure and '`TRACKER_ACTION_REQUIRED=`' in disclosure,
    disclosure[:600],
)
check(
    'Protocol 91 disclosure forbids the runner from performing the corrective action',
    'The runner performs neither corrective action' in disclosure,
    disclosure[:600],
)
check(
    'Protocol 91 disclosure is omitted without BATCH_CONTEXT=true (direct invocation unchanged)',
    'Omit the element' in disclosure and 'direct' in disclosure,
    disclosure[:600],
)

section5_match = re.search(r'\n## 5\. Stop-Message Contract\n(.*?)\n## 6\.', guardrails_text, re.S)
check('guardrails-enforcement.md has § 5 Stop-Message Contract', section5_match is not None)
section5 = section5_match.group(1) if section5_match else ''
BASELINE_ELEMENTS = """Every stop must include all three of the following in the stop message:

1. **The exact stop condition name** (using the string from the table in section
   4 above) — for example: `STOP: guardrail 'high_risk_change' halted this run`.
2. **The affected work item** — issue number, PR number, branch name, or
   development folder path.
3. **The human action required to unblock** — a concrete, actionable instruction,
   not a generic "resolve the issue".
"""
check(
    'guardrails-enforcement.md § 5 keeps the three baseline elements word for word',
    BASELINE_ELEMENTS in section5,
    section5[:800],
)
fourth_match = re.search(
    r'### Conditional fourth element[^\n]*\n(.*?)(?=\n### |\Z)', section5, re.S
)
check('guardrails-enforcement.md § 5 has a Conditional fourth element subsection', fourth_match is not None, section5[:800])
fourth = fourth_match.group(1) if fourth_match else ''
check(
    '§ 5 fourth element is scoped to BATCH_CONTEXT=true and the three preflight stops',
    '`BATCH_CONTEXT=true`' in fourth
    and all(f'`{s}`' in fourth for s in (
        'reviewer_preflight_blocked',
        'reviewer_preflight_prerequisite_failed',
        'reviewer_preflight_tooling_failed',
    )),
    fourth,
)
check(
    '§ 5 fourth element points to Protocol 91 for content, is omitted otherwise, and reaches the run summary',
    DISCLOSURE in fourth and 'omitted' in fourth and 'Stops / Blocked' in fourth,
    fourth,
)

batch_text = batch_protocol.read_text()
limitation = next(
    (line for line in batch_text.splitlines()
     if line.startswith("**Known limitation — this step runs before each item's own reviewer preflight**")),
    '',
)
check('Protocol 90 Step 2.5 has the Known limitation paragraph', bool(limitation))
check(
    'Protocol 90 Known limitation names all three preflight stops and points at the disclosure',
    '`blocked`' in limitation and '`prerequisite-failed`' in limitation
    and 'tooling failure' in limitation and DISCLOSURE in limitation
    and '`STEP_2_5_TRACKER_TRANSITION`' in limitation,
    limitation,
)
check(
    "Protocol 90 Known limitation no longer defers to the runner's own stop-and-report handling",
    "needs the runner's own stop-and-report handling" not in limitation,
    limitation,
)
step3_match = re.search(r'\n## Step 3: Build Parallel Batches\n(.*?)\n## Step 3\.3', batch_text, re.S)
check('Protocol 90 has Step 3', step3_match is not None)
step3 = step3_match.group(1) if step3_match else ''
check(
    'Protocol 90 Step 3 handoff carries STEP_2_5_TRACKER_TRANSITION with every value',
    '`STEP_2_5_TRACKER_TRANSITION=<value>`' in step3
    and all(v in step3 for v in (
        '`advanced <prior> -> <resulting>`',
        '`advanced not-on-board -> <resulting>`',
        '`unchanged <status>`',
        '`not-recorded`',
    ))
    and 'Every redispatch of the item' in step3,
    step3[:600],
)

mirror_sentences = []
for agent_path in agents:
    text = agent_path.read_text()
    section = text[text.find('reviewer-preflight.sh'):]
    sentence_match = re.search(r'When the handoff carries `BATCH_CONTEXT=true`, each of these stop\s+messages.*?\)\.', section, re.S)
    check(
        f'{agent_path.name} preflight text names the batch-dispatch tracker disclosure',
        sentence_match is not None and DISCLOSURE in sentence_match.group(0),
        section[:1200],
    )
    mirror_sentences.append(' '.join(sentence_match.group(0).split()) if sentence_match else None)
check(
    'both item-orchestrator mirrors carry the same disclosure sentence',
    len(mirror_sentences) == 2 and mirror_sentences[0] is not None and mirror_sentences[0] == mirror_sentences[1],
    mirror_sentences,
)

cr_text = coderabbit_doc.read_text()
check(
    'coderabbit.md states the branch-in-force resolution rule',
    ("pull request's own branch" in cr_text or "PR's own branch" in cr_text)
    and 'target' in cr_text,
)

print(f'\nPassed: {passed}')
print(f'Failed: {len(failed)}')
if failed:
    for name in failed:
        print(f'  - {name}')
    raise SystemExit(1)
PY
