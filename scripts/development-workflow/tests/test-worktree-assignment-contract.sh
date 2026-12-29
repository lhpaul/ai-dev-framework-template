#!/usr/bin/env bash
# covers: docs/workflow/development-workflow/protocols/03-implement-development-protocol.md
# covers: docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md
# covers: docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md
# covers: docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md
# covers: docs/workflow/development-workflow/protocols/95-run-epic-protocol.md
# covers: docs/workflow/development-workflow/integrations/cursor-dispatch-profiles.md
# covers: docs/workflow/development-workflow/guardrails-enforcement.md
# covers: .claude/agents/product-manager.md .cursor/agents/product-manager.md
# covers: .claude/agents/tech-lead.md .cursor/agents/tech-lead.md
# covers: .claude/agents/spec-reviewer.md .cursor/agents/spec-reviewer.md
# covers: .claude/agents/implementation-plan-reviewer.md .cursor/agents/implementation-plan-reviewer.md
# covers: .claude/agents/code-reviewer.md .cursor/agents/code-reviewer.md
# covers: .claude/agents/developer.md .cursor/agents/developer.md
# covers: .claude/agents/item-orchestrator.md .cursor/agents/item-orchestrator.md
# covers: .claude/agents/automated-reviewer-loop.md .cursor/agents/automated-reviewer-loop.md
# covers: .codex/skills/workflow-*/SKILL.md .codex/skills/workflow-*/agents/openai.yaml
# covers: scripts/development-workflow/workflow-lib.sh .ai-dev-workflow.yaml
#
# #1745: the worktree assignment, not BATCH_CONTEXT, decides where an agent
# works. The rule is one marked block in Protocol 91, copied word for word into
# every contract that can work in a worktree. This suite compares the copies and
# lists every other use of the marker, so a new dependency on it fails.
#
#   T1  every copy of the block equals Protocol 91's
#   T2  the table has the expected rows and outcomes
#   T3  the block, the short form and the self-check lists keep their content
#   T4  the handoff texts and the short form are where they must be
#   T5  every other line that names the marker is on the list below
#   T6  no isolation text groups the states false and absent
#   T7  the main checkout return rule depends on the assignment
#   T8  the inline fix steps, the self-check title and the Cursor page
#   T9  the closing check of the main checkout runs only in a batch
#
# T5 and T6 read this template's exact wording and are skipped downstream.
# SURFACE_ROOT points the checks at another checkout.
set -euo pipefail
SCRIPT_ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)"
ROOT=${SURFACE_ROOT:-"$SCRIPT_ROOT"}

python3 - "$ROOT" "$SCRIPT_ROOT" <<'PY'
import pathlib, re, shutil, subprocess, sys, tempfile

root = pathlib.Path(sys.argv[1]).resolve()
script_root = pathlib.Path(sys.argv[2]).resolve()

DOCS = 'docs/workflow/development-workflow/'
P03 = DOCS + 'protocols/03-implement-development-protocol.md'
P90 = DOCS + 'protocols/90-batch-orchestrate-work-protocol.md'
P91 = DOCS + 'protocols/91-orchestrate-work-protocol.md'
P93 = DOCS + 'protocols/93-automated-reviewer-loop-protocol.md'
P95 = DOCS + 'protocols/95-run-epic-protocol.md'
CURSOR_PAGE = DOCS + 'integrations/cursor-dispatch-profiles.md'
GUARDRAILS = DOCS + 'guardrails-enforcement.md'
LIB = 'scripts/development-workflow/workflow-lib.sh'
CONFIG = '.ai-dev-workflow.yaml'


def agents(name):
    return [f'.claude/agents/{name}.md', f'.cursor/agents/{name}.md']


def skill(name):
    return f'.codex/skills/workflow-{name}/SKILL.md'


def prompt(name):
    return f'.codex/skills/workflow-{name}/agents/openai.yaml'


ITEM_ORCHESTRATORS = agents('item-orchestrator') + [skill('item-orchestrator')]
REVIEWER_LOOPS = agents('automated-reviewer-loop') + [skill('reviewer-loop')]
RETURN_RULE_FILES = agents('developer') + [skill('implementer')] + ITEM_ORCHESTRATORS
BLOCK_COPIES = (
    [path for name in ('product-manager', 'tech-lead', 'spec-reviewer',
                       'implementation-plan-reviewer', 'code-reviewer', 'developer')
     for path in agents(name)]
    + [skill(name) for name in ('spec-writer', 'plan-writer', 'spec-reviewer', 'plan-reviewer',
                                'code-reviewer', 'design-reviewer', 'implementer')]
    + ITEM_ORCHESTRATORS
)
PROMPTS = [prompt(name) for name in ('implementer', 'item-orchestrator', 'plan-writer',
                                     'reviewer-loop', 'spec-writer')]
HANDOFF_PROMPTS = [prompt('item-orchestrator'), prompt('reviewer-loop')]
COVERED = ([P03, P90, P91, P93, P95, CURSOR_PAGE, GUARDRAILS, LIB]
           + BLOCK_COPIES + REVIEWER_LOOPS + PROMPTS)

START = '<!-- worktree-assignment:start -->'
END = '<!-- worktree-assignment:end -->'

HANDOFF = '''When you work in a worktree, in a batch or not, give every agent you dispatch `isolation: "worktree"`, the resolved absolute worktree path, the expected branch and the mutation classification. Give the artifact repo root and the approved base branch too to every agent that may make changes, fixers included. Pass `BATCH_CONTEXT=true` only when this run is part of a batch; never set it to turn on the worktree limits.'''
BRANCH_SKIP = '''Your worktree `<worktree-path>` is already on branch `<branch>`. Do NOT run `git checkout develop`, `git checkout -b`, `git switch`, `git reset`, or `git restore` from the main repo root. Confirm `pwd -P` equals `<worktree-path>` or begins with `<worktree-path>/` before any git state-changing command.'''
SHORT_FORM = '''The worktree assignment decides where you work, not BATCH_CONTEXT. An empty value counts as missing, and a branch or a base alone is not an assignment. With isolation: "worktree" and the worktree path, in a batch or not, pass the isolation self-check before any change: expected branch, artifact repo root, approved base branch and mutation classification present, the worktree path absolute, pwd -P equal to the worktree path or inside it, and HEAD on the expected branch. BATCH_CONTEXT is exempt from that list because it does not decide where you work. A worktree that does not exist fails the self-check; do not use the main checkout instead. Then write only inside the worktree, never run git checkout, git switch, git reset or git restore against the main checkout, and skip the branching steps of the stage protocol. Stop before any change when the self-check fails, when only one of the two values is present, when isolation has another value, or when neither is present and BATCH_CONTEXT is true or unrecognized. Stop with unclear_requirements and name the item, each missing, unrecognized or mismatched value, and what the dispatcher must correct; when a person started you directly, ask them for the missing values. If something may already have changed outside the worktree, escalate for human inspection and repair nothing. When neither is present, an explicit BATCH_CONTEXT=false says this is not a batch run and an absent one says nothing about a batch; in both cases work in the main checkout, unless you created or entered the item's own worktree yourself: then set the supporting fields yourself and follow the worktree rules with the values of that worktree. A read-only agent continues without changing anything where these rules stop others; with the wrong directory or branch it reads only through the worktree path and reports the mismatch, and it stops when the assigned worktree does not exist or holds another branch. Without a classification, act as an agent that may make changes.'''
RUNNER_SENTENCE = '''In a batch, this runner creates the assigned worktree when it does not exist yet: first check that its path is absolute and that every supporting field is present, then create it as Protocol 91 Step 3 says, then check the directory and the branch.'''
RUNNER_RULE_REFERENCE = 'follow the runner rule of Protocol 91 "Worktree assignment"'
CLOSING_LIMIT = ('- **Closing check, only in a batch (`BATCH_CONTEXT=true`)**. Outside a batch, do not '
                 'check, switch or correct the main checkout')
LIST_EXEMPTION = ('`BATCH_CONTEXT` is exempt from this list: it does not decide where the agent works, '
                  'so its absence never stops an agent that has a complete assignment.')

# T2: what each row of the table must say. Rows are in the order of the block.
TABLE = [
    ('`isolation: "worktree"` and the path', 'Any value, or absent',
     'Work in the worktree: pass the self-check, then keep the worktree limits'),
    ('Only one of the two, or any other `isolation` value', 'Any value, or absent',
     'Incomplete assignment: stop and report'),
    ('Neither', '`true`', 'Batch run without an assignment: stop and report'),
    ('Neither', '`false`',
     'The dispatcher said this is not a batch run: work in the main checkout'),
    ('Neither', 'Absent', 'Nothing was said about a batch: work in the main checkout'),
    ('Neither', 'Any other value', 'Unclear handoff: stop and report'),
]

# T3: (what it is, words in the block, words in the short form). None: block only.
CONTENT = [
    ('expected branch', '**Self-check**: the expected branch,', 'before any change: expected branch,'),
    ('artifact repo root', ', artifact repo root,', ', artifact repo root,'),
    ('approved base branch', ', approved base branch and mutation', ', approved base branch and mutation'),
    ('mutation classification', 'mutation classification are present', 'mutation classification present'),
    ('absolute worktree path', 'the worktree path is absolute', 'the worktree path absolute'),
    ('directory check', '`pwd -P` equals the worktree path or begins with it followed by `/`',
     'pwd -P equal to the worktree path or inside it'),
    ('branch check', '`git rev-parse --abbrev-ref HEAD` is the expected branch',
     'HEAD on the expected branch'),
    ('no branch commands against the main checkout',
     'never run `git checkout`, `git switch`, `git reset` or `git restore` against the main checkout',
     'never run git checkout, git switch, git reset or git restore against the main checkout'),
    ('writes only inside the worktree',
     'Every `Write` and `Edit` path begins with the worktree path followed by `/`',
     'write only inside the worktree'),
    ('what a stop report names',
     'Name the item, each missing, unrecognized or mismatched value, and what the dispatcher must correct',
     'name the item, each missing, unrecognized or mismatched value, and what the dispatcher must correct'),
    ('ask the person who started the agent',
     'When a person started you directly, ask them for the missing values',
     'when a person started you directly, ask them for the missing values'),
    ('when to escalate',
     'If something may already have changed outside the worktree, escalate for human inspection and repair nothing',
     'If something may already have changed outside the worktree, escalate for human inspection and repair nothing'),
    ('empty value', 'An empty value counts as missing', 'An empty value counts as missing'),
    ('branch or base alone', 'A branch or a base alone is not an assignment',
     'a branch or a base alone is not an assignment'),
    ('marker exemption and reason',
     '`BATCH_CONTEXT` is exempt from this list: it does not decide where you work',
     'BATCH_CONTEXT is exempt from that list because it does not decide where you work'),
    ('missing worktree', 'If the worktree does not exist, stop and do not use the main checkout instead',
     'A worktree that does not exist fails the self-check; do not use the main checkout instead'),
    ('read-only agents continue without changes',
     'does not stop you; continue without changing anything',
     'A read-only agent continues without changing anything where these rules stop others'),
    ('read-only agents stop without the worktree',
     'Stop if that path does not exist or holds another branch',
     'it stops when the assigned worktree does not exist or holds another branch'),
    ('no classification', 'Without a classification, act as an agent that may make changes',
     'Without a classification, act as an agent that may make changes'),
    ('worktree the agent entered by itself',
     "you created or entered the item's own worktree yourself",
     "you created or entered the item's own worktree yourself"),
    ('limit of the self-made assignment',
     'This never completes a partial handoff and never changes a row that says to stop', None),
]

# T5: every line outside the block that names the marker. One entry per line:
# (file, words in the line, times the marker appears, why it may name it).
CONFIRM = 'skips the per-item confirmation'
TRACKER = 'extra tracker line in preflight stops'
PASSING = 'says when to pass the marker on'
EXEMPT = 'says the marker is exempt'
LABEL = 'reminder on the regression label'
STALE = 'check for a stale In Development status'
CREATE = 'creates the worktree at the path the batch assigned'
PERMISSION = 'optional permission check of a dispatched run'
CLOSING = 'closing check of the main checkout, only in a batch'
REDISPATCH = 'what a batch redispatch or a batch handoff carries'
FLEET = 'retrospective and Fleet report'
SHORT_REASON = 'short form: the marker does not decide'
MARKER_USES = [
    (P03, '`BATCH_CONTEXT` is exempt from this list: it does not decide where the agent', 1, EXEMPT),
    (P03, '**`BATCH_CONTEXT=true` note — Step 7b is mandatory in parallel dispatch**', 1, LABEL),
    (P90, '- `BATCH_CONTEXT=true` — required for explicit-list batch dispatch', 1, PASSING),
    (P90, '`BATCH_CONTEXT` is exempt from this list: it does not decide where the agent', 1, EXEMPT),
    (P90, 'redispatch / resume that same item', 2, REDISPATCH),
    (P90, '4. Redispatch / resume the Work Item Runner for that item to address the gap.', 2, REDISPATCH),
    (P90, 'included the required BATCH_CONTEXT=true branch-skip instruction', 1, REDISPATCH),
    (P90, 'send none: they carry `BATCH_CONTEXT=true`', 1, FLEET),
    (P91, '**Portfolio batch dispatch (`BATCH_CONTEXT=true`)**', 1, CONFIRM),
    (P91, 'handoff metadata will indicate `BATCH_CONTEXT=true`.', 1, PASSING),
    (P91, 'Only a run without `BATCH_CONTEXT=true` performs the Fleet start', 1, FLEET),
    (P91, '**Scope** (BR-7): This check applies **only** when', 2, STALE),
    (P91, "**When `BATCH_CONTEXT=true`**: If the item's tracker status is exactly", 1, STALE),
    (P91, '| `blocked` (`1`) | Blocked |', 1, TRACKER),
    (P91, '| `prerequisite-failed` (`2`) | Prerequisite not met |', 1, TRACKER),
    (P91, '| (tooling failure, exit `3`) |', 1, TRACKER),
    (P91, '`BATCH_CONTEXT=true` and this preflight stops the item as', 1, TRACKER),
    (P91, '- Omit the element when the handoff does not carry `BATCH_CONTEXT=true`,', 1, TRACKER),
    (P91,
     '**When dispatched as part of an explicit-list batch** (`BATCH_CONTEXT=true` in the handoff',
     1, CREATE),
    (P91, 'for a mutating batch dispatch. If `BATCH_CONTEXT=true`,', 1, CREATE),
    (P91, '`BATCH_CONTEXT` is exempt from this list: it does not decide where the agent', 1, EXEMPT),
    (P91, '- **Closing check, only in a batch (`BATCH_CONTEXT=true`)**', 1, CLOSING),
    (P91, '2. The assignment and its supporting fields. When you work in a worktree', 1, PASSING),
    (P91,
     '**Applies to**: Work Item Runner subagents dispatched as part of an explicit-list batch',
     1, PERMISSION),
    (P91, '`BATCH_CONTEXT` is not set or is `false`), do **not** suggest a retrospective', 1, FLEET),
    (P91, '**When `BATCH_CONTEXT=true`** (dispatched by the Portfolio Orchestrator): suppress', 1, FLEET),
    (P91, 'it. A run with `BATCH_CONTEXT=true` and any dispatched subagent skip it and', 1, FLEET),
    (P91, 'give every agent you dispatch `isolation: "worktree"`', 1, PASSING),
    (P91, '- `BATCH_CONTEXT=true` — only when this run is part of a batch', 1, PASSING),
    (P91,
     '**`BATCH_CONTEXT=true` — this step is mandatory and must not be skipped in parallel dispatch**',
     2, LABEL),
    (P93, '`BATCH_CONTEXT` is exempt from this list: it does not decide where the agent', 1, EXEMPT),
    (P93, 'give every agent you dispatch `isolation: "worktree"`', 1, PASSING),
    (CURSOR_PAGE, '- `BATCH_CONTEXT` (the batch-context marker), only when the run is part of a', 1, PASSING),
    (CURSOR_PAGE, 'even when the handoff **omits** `BATCH_CONTEXT`', 1, EXEMPT),
    (GUARDRAILS, 'carries `BATCH_CONTEXT=true`, and the stop is `reviewer_preflight_blocked`', 1, TRACKER),
    (GUARDRAILS, '`BATCH_CONTEXT=true`, including direct invocations.', 1, TRACKER),
    (LIB, '(its BATCH_CONTEXT equivalent), issue #1811', 1, STALE),
    ('.claude/agents/item-orchestrator.md',
     '1. Unless handoff metadata includes `BATCH_CONTEXT=true`',
     1, CONFIRM),
    ('.cursor/agents/item-orchestrator.md',
     '`BATCH_CONTEXT=true` is present, run the shared bounded prelude',
     1, CONFIRM),
    ('.claude/agents/item-orchestrator.md',
     'When `BATCH_CONTEXT=true` (portfolio batch dispatch from Protocol 90), skip',
     1, CONFIRM),
    ('.claude/agents/item-orchestrator.md',
     'proceed. When the handoff carries `BATCH_CONTEXT=true`, each of these stop',
     1, TRACKER),
    ('.claude/agents/item-orchestrator.md',
     'give every agent you dispatch `isolation: "worktree"`',
     1, PASSING),
    ('.cursor/agents/item-orchestrator.md',
     'When `BATCH_CONTEXT=true` (portfolio batch dispatch from Protocol 90), skip',
     1, CONFIRM),
    ('.cursor/agents/item-orchestrator.md',
     'proceed. When the handoff carries `BATCH_CONTEXT=true`, each of these stop',
     1, TRACKER),
    ('.cursor/agents/item-orchestrator.md',
     'give every agent you dispatch `isolation: "worktree"`',
     1, PASSING),
    (skill('item-orchestrator'), '2. Unless handoff metadata includes `BATCH_CONTEXT=true`', 1, CONFIRM),
    (skill('item-orchestrator'), '`BATCH_CONTEXT=true`, skip this per-item prelude', 1, CONFIRM),
    (skill('item-orchestrator'), 'give every agent you dispatch `isolation: "worktree"`', 1, PASSING),
    ('.claude/agents/automated-reviewer-loop.md',
     'give every agent you dispatch `isolation: "worktree"`',
     1, PASSING),
    ('.cursor/agents/automated-reviewer-loop.md',
     'give every agent you dispatch `isolation: "worktree"`',
     1, PASSING),
    (skill('reviewer-loop'), 'give every agent you dispatch `isolation: "worktree"`', 1, PASSING),
    (prompt('implementer'), 'Use $workflow-implementer to', 4, SHORT_REASON),
    (prompt('item-orchestrator'), 'Use $workflow-item-orchestrator to', 5, SHORT_REASON),
    (prompt('plan-writer'), 'Use $workflow-plan-writer to', 4, SHORT_REASON),
    (prompt('reviewer-loop'), 'Use $workflow-reviewer-loop to', 5, SHORT_REASON),
    (prompt('spec-writer'), 'Use $workflow-spec-writer to', 4, SHORT_REASON),
]

MARKER = re.compile(r'(?<![A-Za-z0-9_])BATCH_CONTEXT(?![A-Za-z0-9_])')
GROUPED = re.compile(r'`?\bfalse\b`?,? or (?:is )?`?absent\b|\babsent`?,? or (?:is )?`?false\b')
ISOLATION_WORDS = re.compile(r'BATCH_CONTEXT|\bmarker\b|worktree|isolation', re.I)


def squash(text):
    return ' '.join(text.split())


def prompt_text(text):
    match = re.search(r'^  default_prompt: "(.*)"$', text, re.M)
    return re.sub(r'\\(["\\])', r'\1', match.group(1)) if match else ''


def between(text, start, end):
    """Text from the line that starts with `start` up to the next `end`."""
    match = re.search(r'^' + re.escape(start), text, re.M)
    if not match:
        return ''
    stop = re.search(end, text[match.end():], re.M)
    return text[match.start():match.end() + stop.start()] if stop else text[match.start():]


def block_of(text):
    if text.count(START) != 1 or text.count(END) != 1 or text.index(START) > text.index(END):
        return None
    return text[text.index(START):text.index(END) + len(END)]


def without_block(text):
    """Blank the block but keep the line numbers."""
    block = block_of(text)
    return text if block is None else text.replace(block, '\n' * block.count('\n'))


def sentences(text):
    """(line, sentence). Table rows, list items and paragraphs do not mix."""
    chunk, first = [], 0
    for number, line in enumerate(text.splitlines() + [''], 1):
        bare = re.sub(r'^\s*(?:>\s?)*', '', line).strip()
        if chunk and (not bare or re.match(r'(?:[-*]|\d+\.)\s|[|#]|```', bare)
                      or chunk[-1].startswith('|')):
            for sentence in re.split(r'(?<=[.!?])\s+', squash(' '.join(chunk))):
                yield first, sentence
            chunk = []
        if bare:
            first = first if chunk else number
            chunk.append(bare)


def template_mode(base):
    result = subprocess.run(
        ['bash', '-c', 'source "$1" && workflow_template_is_template "$2"', 'template-mode',
         str(script_root / LIB), str(base / CONFIG)],
        capture_output=True, text=True, check=True)
    return result.stdout.strip() == 'true'


def run_checks(base, is_template):
    """Return [(check id, message)] for every failed check."""
    failures = []

    def expect(check, condition, message):
        if not condition:
            failures.append((check, message))

    files = {}
    for path in COVERED:
        try:
            files[path] = (base / path).read_text(encoding='utf-8')
        except OSError as error:
            files[path] = ''
            failures.append(('T1', f'{path}: cannot be read ({error.strerror})'))
    flat = {path: squash(prompt_text(text) if path in PROMPTS else text)
            for path, text in files.items()}

    canonical = block_of(files[P91])
    expect('T1', canonical is not None, f'{P91}: needs exactly one worktree assignment block')
    for path in BLOCK_COPIES:
        copy = block_of(files[path])
        if copy is None:
            expect('T1', False, f'{path}: needs exactly one worktree assignment block')
        elif canonical is not None:
            expect('T1', squash(copy) == squash(canonical),
                   f'{path}: the block differs from Protocol 91; copy it again')

    rows = [tuple(squash(cell) for cell in line.strip().strip('|').split('|'))
            for line in (canonical or '').splitlines() if line.strip().startswith('|')][2:]
    expect('T2', len(rows) == len(TABLE), f'{P91}: the table has {len(rows)} rows, not {len(TABLE)}')
    for number, (row, wanted) in enumerate(zip(rows, TABLE), 1):
        expect('T2', row == wanted, f'{P91}: table row {number} is {row}, not {wanted}')

    block = squash(canonical or '')
    for name, in_block, in_short in CONTENT:
        expect('T3', in_block in block, f'{P91}: the block lost "{name}"')
        for path in PROMPTS:
            expect('T3', in_short is None or in_short in flat[path],
                   f'{path}: the short form lost "{name}"')
    lists = {
        P03: between(files[P03], '## Implementation-Start Operational', r'^## '),
        P90: between(files[P90], '### Inline fallback', r'^### '),
        P91: between(files[P91], '**Pre-mutation isolation self-check', r'^\*\*Runtime CWD guard'),
        P93: between(files[P93], '### Inline fix rule', r'^2\. Apply'),
    }
    for path, section in lists.items():
        expect('T3', LIST_EXEMPTION in squash(section),
               f'{path}: the self-check list does not say why the marker is exempt')

    for path in [P91, P93] + ITEM_ORCHESTRATORS + REVIEWER_LOOPS + HANDOFF_PROMPTS:
        times = 2 if path == P91 else 1
        for name, words in (('handoff sentence', HANDOFF), ('branch-skip instruction', BRANCH_SKIP)):
            found = flat[path].count(squash(words))
            expect('T4', found == times, f'{path}: has the {name} {found} times, not {times}')
    for path in PROMPTS:
        expect('T4', flat[path].count(squash(SHORT_FORM)) == 1,
               f'{path}: does not carry the short form word for word')
    expect('T4', squash(RUNNER_SENTENCE) in flat[prompt('item-orchestrator')],
           f'{prompt("item-orchestrator")}: lost the sentence about creating the batch worktree')
    for path in ITEM_ORCHESTRATORS:
        expect('T4', RUNNER_RULE_REFERENCE in flat[path],
               f'{path}: does not refer to the runner rule of Protocol 91')

    if is_template:
        unused = list(MARKER_USES)
        for path in COVERED:
            for number, line in enumerate(without_block(files[path]).splitlines(), 1):
                times = len(MARKER.findall(line))
                if not times:
                    continue
                entry = next((use for use in unused
                              if use[0] == path and use[1] in line and use[2] == times), None)
                if entry:
                    unused.remove(entry)
                else:
                    expect('T5', False, f'{path}:{number}: BATCH_CONTEXT use is not on the list: '
                                        f'{line.strip()[:110]}')
        for path, words, times, _reason in unused:
            expect('T5', False, f'{path}: no line matches the list entry "{words}" ({times}x)')

        for path in COVERED:
            for number, sentence in sentences(files[path]):
                expect('T6', not (GROUPED.search(sentence) and ISOLATION_WORDS.search(sentence)),
                       f'{path}:{number}: groups false and absent: {sentence[:110]}')

    for path in RETURN_RULE_FILES:
        rule = re.search(r'^.*\*\*Main-tree return rule.*$', files[path], re.M)
        expect('T7', rule is not None
               and '**Main-tree return rule (only when you have no worktree assignment)**' in rule.group(0)
               and not MARKER.search(rule.group(0)),
               f'{path}: the return rule must depend on having no worktree assignment')

    for path in (P91, P93):
        step = re.search(r'^1\. If .*$', between(files[path], '**When ALL criteria are met', r'^2\. '), re.M)
        expect('T8', step is not None
               and step.group(0).startswith('1. If this runner works in a worktree, in a batch or not,'),
               f'{path}: the inline fix check must apply whenever the runner works in a worktree')
    title = re.search(r'^\*\*Pre-mutation isolation self-check.*$', files[P91], re.M)
    expect('T8', title is not None and 'worktree assignment' in title.group(0)
           and not MARKER.search(title.group(0)),
           f'{P91}: the self-check title must name the worktree assignment, not the marker')
    expect('T8', '#1745' not in files[CURSOR_PAGE], f'{CURSOR_PAGE}: still lists #1745 as a gap')

    # The step that can switch the main checkout. Its first line holds the limit.
    closing = [(number, line) for number, line in enumerate(files[P91].splitlines(), 1)
               if 'verify the main working tree is still on the expected integration branch' in line]
    expect('T9', len(closing) == 1, f'{P91}: has the closing check {len(closing)} times, not 1')
    for number, line in closing:
        expect('T9', line.startswith(CLOSING_LIMIT),
               f'{P91}:{number}: the closing check must run only in a batch and leave the main '
               f'checkout alone outside one: {line.strip()[:110]}')
    return failures


ROOT_IS_TEMPLATE = template_mode(root)
if not ROOT_IS_TEMPLATE:
    print('SKIP: T5 and T6 run only in the template repository')
real = run_checks(root, ROOT_IS_TEMPLATE)
for check, message in real:
    print(f'FAIL: {check}: {message}')
if real:
    print(f'\nContracts: {len(real)} failed. Planted violations not run.')
    raise SystemExit(1)
print('PASS: the contracts follow the worktree assignment rule')

if not ROOT_IS_TEMPLATE:
    print('SKIP: planted violations use the wording of the template repository')
    raise SystemExit(0)

# ── Planted violations ──────────────────────────────────────────────────────
work_dir = tempfile.TemporaryDirectory(prefix='worktree-assignment.')
work = pathlib.Path(work_dir.name)
for path in sorted(set(COVERED + [CONFIG])):
    (work / path).parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(root / path, work / path)

ALL_BLOCKS = [P91] + BLOCK_COPIES
DEVELOPER = '.claude/agents/developer.md'
bad = 0


def swap(old, new, count=1):
    """Replace words that may be split across lines."""
    pattern = re.compile(r'\s+'.join(re.escape(word) for word in old.split()))

    def edit(text):
        text, done = pattern.subn(lambda _match: new, text, count=count)
        assert done, f'planted edit found nothing: {old!r}'
        return text
    return edit


def append(line):
    return lambda text: text + line + '\n'


def drop_line(words):
    def edit(text):
        kept = [line for line in text.splitlines(True) if words not in line]
        assert len(kept) == len(text.splitlines()) - 1, words
        return ''.join(kept)
    return edit


def reverse_comments(text):
    return text.replace(START, '@').replace(END, START).replace('@', END)


def rewrap(text):
    block = block_of(text)
    return text.replace(block, block.replace('\n', '\n   ').replace('you work. ', 'you\n   work. '))


def case(name, wanted, *edits):
    """Apply (paths, edit) pairs to the copy and compare the failed check ids."""
    global bad
    before = {}
    for paths, edit in edits:
        for path in paths:
            text = (work / path).read_text(encoding='utf-8')
            before.setdefault(path, text)
            changed = edit(text)
            assert changed != text, f'{name}: no change in {path}'
            (work / path).write_text(changed, encoding='utf-8')
    failures = run_checks(work, template_mode(work))
    for path, text in before.items():
        (work / path).write_text(text, encoding='utf-8')
    got = {check for check, _message in failures}
    if got == set(wanted):
        print(f'PASS: planted: {name} -> {", ".join(sorted(got)) or "no failure"}')
    else:
        bad += 1
        print(f'FAIL: planted: {name}: expected {sorted(wanted)}, got {failures}')


case('clean tree', [])
case('old rule comes back in the self-check title', ['T5', 'T8'],
     ([P91], swap('mandatory with a worktree assignment**',
                  'mandatory with a worktree assignment** (`BATCH_CONTEXT=true` only)')))
case('second marker in a listed line', ['T5'],
     ([P91], swap('**Portfolio batch dispatch (`BATCH_CONTEXT=true`)**',
                  '**Portfolio batch dispatch (`BATCH_CONTEXT=true`)** `BATCH_CONTEXT=true`')))
case('stale list entry', ['T5'], ([P91], drop_line('**Portfolio batch dispatch (`BATCH_CONTEXT=true`)**')))
case('new marker line', ['T5'], ([DEVELOPER], append('With `BATCH_CONTEXT=true`, stay in the worktree.')))
case('similar name', [], ([P91], append('`MY_BATCH_CONTEXT_ID` is another variable.')))
case('copy differs in one word', ['T1'],
     ([DEVELOPER], swap('decides where you work.', 'says where you work.')))
case('copy differs only in line breaks and indentation', [], ([skill('implementer')], rewrap))
case('missing block comment', ['T1', 'T5'], ([DEVELOPER], swap(END, '')))
case('repeated block', ['T1', 'T5'], (['.cursor/agents/developer.md'], lambda text: text + block_of(text) + '\n'))
case('reversed block comments', ['T1', 'T5'], ([skill('plan-writer')], reverse_comments))
case('empty file', ['T1'], ([skill('spec-reviewer')], lambda _text: ''))
case('white space only file', ['T1'], ([skill('spec-reviewer')], lambda _text: ' \n\t\n'))
case('every copy says stop in the absent row', ['T2'],
     (ALL_BLOCKS, swap('Nothing was said about a batch: work in the main checkout',
                       'Nothing was said about a batch: stop and report')))
case('grouped states on one line', ['T6'],
     ([DEVELOPER], append('Without a worktree the flag is `false` or absent.')))
case('grouped states across two lines', ['T6'],
     ([DEVELOPER], append('Without isolation the flag is absent or\nfalse.')))
case('grouped words about another setting', [],
     ([P91], append('Convert the PR when that setting is `false` or absent.')))
case('limit of the self-made assignment gone', ['T3'],
     (ALL_BLOCKS, swap('This never completes a partial handoff and never changes a row that says to stop.', '')))
case('absolute path not required in the block', ['T3'],
     (ALL_BLOCKS, swap('the worktree path is absolute;', '')))
case('absolute path not required in the short form', ['T3', 'T4'],
     (PROMPTS, swap('the worktree path absolute,', '')))
case('main checkout ban gone from the block', ['T3'],
     (ALL_BLOCKS, swap('never run `git checkout`, `git switch`, `git reset` or `git restore` '
                       'against the main checkout.', '')))
case('main checkout ban gone from the short form', ['T3', 'T4'],
     (PROMPTS, swap('never run git checkout, git switch, git reset or git restore '
                    'against the main checkout,', '')))
case('approved base gone from the block', ['T3'],
     (ALL_BLOCKS, swap(', approved base branch and mutation', ' and mutation')))
case('exemption gone from the inline step of Protocol 93', ['T3', 'T5'],
     ([P93], swap(LIST_EXEMPTION, '')))
case('handoff sentence gone from a reviewer loop', ['T4', 'T5'],
     (['.claude/agents/automated-reviewer-loop.md'], swap(HANDOFF, '')))
case('branch-skip instruction gone from a reviewer loop', ['T4'],
     ([skill('reviewer-loop')], swap(BRANCH_SKIP, '')))
case('one word changed in one short form', ['T4'],
     ([prompt('spec-writer')], swap('Then write only inside', 'Now write only inside')))
case('return rule back on the marker', ['T5', 'T7'],
     ([DEVELOPER], swap('rule (only when you have no worktree assignment)', 'rule (BATCH_CONTEXT=false)')))
case('inline step back on the marker', ['T5', 'T8'],
     ([P93], swap('1. If this runner works in a worktree, in a batch or not,', '1. If `BATCH_CONTEXT=true`,')))
case('closing check without the batch limit', ['T5', 'T9'],
     ([P91], swap('- **Closing check, only in a batch (`BATCH_CONTEXT=true`)**.', '- **Closing check**.')))
case('closing check silent about runs outside a batch', ['T9'],
     ([P91], swap('Outside a batch, do not check, switch or correct the main checkout: '
                  'a person or another run may be using it.', '')))
case('closing check gone', ['T5', 'T9'],
     ([P91], drop_line('- **Closing check, only in a batch')))
case('closed gap listed again', ['T8'], ([CURSOR_PAGE], append('- **#1745** is open.')))
case('downstream repository with its own marker text', [],
     ([CONFIG], lambda text: re.sub(r'(?m)^(\s+is_template:\s*)true\b', r'\1false', text)),
     ([DEVELOPER], append('With `BATCH_CONTEXT=true`, the isolation flag is `false` or absent.')))

print(f'\nPlanted violations: {"all detected" if not bad else f"{bad} wrong"}')
raise SystemExit(1 if bad else 0)
PY
