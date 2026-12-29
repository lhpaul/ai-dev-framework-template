# Smoke Test Runbook: Agent guidance contradictions

**Feature**: Agent guidance: remove five contradictions
**Spec**: [spec](../../specs/developments/20261228163957_2351-agent-guidance-contradictions/1_2351-agent-guidance-contradictions_specs.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of the implementation branch, with `origin/develop` fetched
- [ ] The implementation plan open, for its file lists and wording

There is no application to start and no data to load. Every step is a reading
of the changed files or a read-only command.

---

## Smoke Test Steps

### Step 1: Authors return to their dispatcher (P1)

**Maps to**: AC1, AC2, AC3

1. Read the description and body of `product-manager` and `tech-lead` in
   `.claude/agents/` and `.cursor/agents/`.
2. Read the two Cursor commands, the Cursor `workflow` rule and the two Codex
   writer skills that the plan lists under P1.
3. Look at the diff of those files.

**Expected result**: the agents open the draft pull request, return, and do not
review their own work; none says it runs the gate or resolves readiness. They
return the branch, the pull request, that the gate has not run, and the next
step. The other files state both cases, dispatched and direct. The rule's
original bullet is unchanged. No `tools` or `model` line is in the diff.

### Step 2: `/run-epic` asks for an epic (P2)

**Maps to**: AC4, AC5

1. Read `/run-epic` in `.claude/commands/`, `.cursor/commands/` and
   `.agents/skills/run-epic/`, including `agents/openai.yaml`.
2. Run `./scripts/development-workflow/run-work-router.sh --epic <n>` with the
   number of any open epic.

**Expected result**: every file requires `--epic` and names `/run-items` for
lists; none offers `--items` or an item list. The files that mention
`/run-work <epic-number>` say it prints a command and changes nothing, and the
router output agrees: `redirect_epic` with a `/run-epic` command.

### Step 3: Tracker Classification gives one answer (P3)

**Maps to**: AC6

1. Read Tracker Classification in both `orchestrator` agents, first as a
   consumer repository and then as the template.

**Expected result**: a consumer gets `Workflow`; the template gets `Feature`,
`Bug` or `Refactor`. The last classification sentence starts with "In a
framework-mode repository,".

### Step 4: `/code-review` uses the review contract (P4)

**Maps to**: AC7, AC8, AC9, AC10

1. Read `.claude/commands/code-review.md` from start to end.
2. Check that it still does each of these: checks eligibility before reviewing
   and before posting, names the repository that owns the change, links each
   finding to exact lines, posts a comment, and neither edits code nor pushes.
3. Compare its `allowed-tools` with `origin/develop`.

**Expected result**: `REVIEW.md` and the relevant `CLAUDE.md` files are named
together wherever requirements are mentioned, and a missing `REVIEW.md` has an
instruction. Tests required by `REVIEW.md` are not a false positive. No model
or number of agents is fixed. The bar to report a finding is stated. "Avoid
emojis" is there and the formats have none. A review with no confirmed finding
posts "No issues found". The allowed tools are the same.

### Step 5: Merge-session rules live in one place (P5)

**Maps to**: AC11, AC12, AC13, AC14

1. Run `grep -rl -e 'Freeze the entire selected ordered set' -e 'Deferred reports quota/reset' .claude .cursor .agents .codex`.
   Each text belongs to one of the two copied paragraphs.
2. Open the pointer link from one file in `.claude/`, `.cursor/`, `.agents/`
   and `.codex/`.
3. Run `git diff origin/develop...HEAD -- docs/workflow/development-workflow/protocols/94-batch-merge-protocol.md`.
4. Go through the statement match table in the pull request, row by row,
   against section 3.6.
5. Look at the diff of the P5 files.

**Expected result**: the search prints nothing. Each link opens Protocol 94
section 3.6. The Protocol 94 diff only adds lines. Every row has its match.
Apart from the P2 and P3 changes, only the two copied paragraphs were replaced;
the instructions that belong to one file are still there.

### Step 6: Nothing else changed

**Maps to**: AC15, AC16

1. Run `git diff --stat origin/develop...HEAD`.
2. Run the tests and lints of the plan's Implementation Order.

**Expected result**: only the files the plan lists, Protocol 94 and the release
note are in the diff, with no script, test or configuration file. All tests and
lints pass.

---

## Assertions Checklist

- [ ] AC1, AC2, AC3: authors return to their dispatcher; tools and models unchanged
- [ ] AC4, AC5: `/run-epic` requires `--epic`; `/run-work` prints a command
- [ ] AC6: Tracker Classification gives one answer in each kind of repository
- [ ] AC7, AC8, AC9, AC10: `/code-review` follows the contract and does not contradict itself
- [ ] AC11, AC12, AC13, AC14: one place for the merge-session rules, nothing lost
- [ ] AC15, AC16: existing tests and lints pass; no other file changed

---

## Known Limitations

- Step 4 reads the command. Running `/code-review` on a pull request posts a
  real comment, so it is optional.
