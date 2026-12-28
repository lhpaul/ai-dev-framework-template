# Agent guidance: remove five contradictions — Spec

## Overview

An audit in a consumer repository found five places where the agent and command
files disagree with the tools an agent has, with a protocol, or with
themselves. An agent that follows such a file does the wrong thing, or has to
guess which instruction wins.

This item corrects the wording so each file says what the protocols already
say. It adds no rule, removes no rule and changes no script, permission, tool
list or configuration. The five points are independent: each has its own
section, rules and acceptance criteria, and any of them can be dropped at
review without touching the others.

Source: issue #2351. All five points were checked against `develop` at
`d7936f47` and all five are still present.

## What Is Present Today

The issue checked only the Claude Code files. This table adds the other tools.

| Point | Claude Code | Cursor | Codex and shared skills |
| --- | --- | --- | --- |
| P1. Authoring roles told to run a reviewer gate | `product-manager` and `tech-lead` agents | The same two agents, the `generate-new-feature` and `generate-implementation-plan` commands, and the `workflow` rule | `workflow-spec-writer` and `workflow-plan-writer` skills |
| P2a. `/run-epic` offers `--items` | `run-epic` command: its description and two responsibilities | Not present, already corrected | `run-epic` skill metadata (`agents/openai.yaml`) offers an "explicit item list"; the skill text is already correct |
| P2b. `/run-work` "will route to this protocol automatically" | `run-epic` command | `run-epic` command | `run-epic` skill |
| P3. Framework-only sentence with no condition | `orchestrator` agent | `orchestrator` agent | Not present |
| P4. Code review ignores `REVIEW.md` | `code-review` command | Not present: `review-code` uses `REVIEW.md` | Not present: the `code-review` skill leads to `REVIEW.md` |
| P5. Copied "Merge-session admission" section | 8 files | 7 files | 8 files |

The 23 files of P5 carry the same two paragraphs, word for word apart from the
link path:

- **Claude Code (8)**: agents `orchestrator` and `item-orchestrator`; commands
  `batch-merge`, `post-merge-cleanup`, `run-epic`, `run-item` and `run-items`;
  skill `post-merge-cleanup`, which the issue does not list.
- **Cursor (7)**: the same two agents and five commands.
- **Shared skills (3)**: `run-epic`, `run-item` and `run-items`.
- **Codex skills (5)**: `batch-merge`, `post-merge-cleanup`,
  `workflow-implementer`, `workflow-item-orchestrator` and
  `workflow-orchestrator`. The shared skills folder reaches these through
  links, so they are corrected once.

The two paragraphs are about 1.6 KB per file. The larger sizes in the issue
include instructions that belong to each file and stay.

## Decisions to Confirm at Spec Review

The issue leaves two choices open (C1 and C2), and checking the files raised a
third (C3). This spec recommends one option for each. None is approved until
Luis confirms it by approving this spec; choosing the alternative changes only
the rules and criteria of that point.

### C1: who runs the reviewer gate (P1)

- **Recommended: the author returns to its dispatcher.** The agent opens the
  draft pull request, returns, and does not review its own spec or plan.
  Protocols 01 and 02 (Step 6) already give the review gate, the reviewer loop,
  CI and readiness to the Work Item Runner, which can dispatch the reviewer. No
  tool list changes.
- **Alternative: give both agents the tool to dispatch other agents.** This
  widens the permissions of two agents in every consumer, and puts the gate in
  two places, because the Work Item Runner runs it too. It would also need
  Protocols 01 and 02 to change.
- **Effect to be aware of**: with the recommended option, an agent that today
  reviews its own work and goes on to readiness stops at the draft pull
  request. That is what the protocols already ask for.

### C2: emojis in the code review comment (P4)

- **Recommended: keep "Avoid emojis" and remove the three emojis from the
  comment format.** The attribution line stays without its icon, and the
  request for feedback names the reactions in words. The review summary that
  Protocol 91 Step 7a defines uses no emojis either, and nothing in the
  repository reads these characters from the comment.
- **Alternative: drop the rule and keep the format.** Posted comments would
  look exactly as today.

### C3: what the code review says when it finds nothing (P4)

The command contradicts itself here too, which the issue does not mention: one
step says to stop without a comment when no finding passes the bar, and the
comment format defines a "No issues found" comment for that case.

- **Recommended: post the "No issues found" comment.** The format exists for
  this case, and a silent end looks the same as a review that never ran.
- **Alternative: stop without a comment**, and remove that format.

## Use Cases

### Use Case 1: An authoring agent finishes a spec or a plan

**Actor**: The agent that writes the spec or the plan
**Preconditions**: The document is written and its Document Quality Gate is
complete

**Steps**:

1. The agent opens the draft pull request.
2. If another session dispatched it, it returns the branch and the pull request
   to that dispatcher, says that the reviewer gate has not run, and stops.
3. The dispatcher runs the reviewer gate, the reviewer loop, CI and readiness.

**Postconditions**: The document was reviewed by the reviewer that Protocol 91
selects, not by the agent that wrote it.

**Considerations**:

- A person who calls the agent directly gets the same result: their session is
  the dispatcher. The agent's answer tells them that the gate is pending and
  that the next step is Protocol 91 from the draft pull request, so the pull
  request is not left waiting unnoticed.
- A Cursor command or a Codex skill can run in the person's own session, with
  no dispatcher. That session then continues with Protocol 91 from the draft
  pull request, as Protocols 01 and 02 say for standalone use.

### Use Case 2: An operator starts an epic run

**Actor**: Operator
**Preconditions**: The operator reads the `/run-epic` help or instructions

**Steps**:

1. The operator sees that `--epic` is required, and that an explicit list of
   items goes to `/run-items`.
2. An operator who starts with `/run-work <epic-number>` is told that it prints
   the `/run-epic` command to run and changes nothing.

**Postconditions**: The operator does not try an option Protocol 95 rejects,
and does not wait for a run that never starts.

### Use Case 3: An orchestrator classifies a framework item in a consumer

**Actor**: Orchestrator agent in a consumer repository
**Preconditions**: The item is about the AI development framework, its process
or its tooling

**Steps**:

1. The agent reads Tracker Classification.
2. It finds one instruction for consumer repositories, `Workflow`, and one that
   says it applies only to framework-mode repositories.

**Postconditions**: The item is classified as `Workflow`. In the template, a
framework-mode repository, it is still `Feature`, `Bug` or `Refactor`.

### Use Case 4: Someone asks Claude Code to review a pull request

**Actor**: Developer or agent that runs `/code-review`
**Preconditions**: The pull request is open and eligible for review

**Steps**:

1. The command reviews the change against `REVIEW.md` and the `CLAUDE.md` files
   that apply to the changed paths.
2. It verifies each finding before reporting it.
3. It posts one comment with the verified findings, or one that says there are
   none.

**Postconditions**: The command and the reviewer agents judge the pull request
by the same contract.

**Considerations**:

- Whoever runs the command decides whether to use helper agents, how many, and
  with which model. A small change can be reviewed with none.
- If the repository has no `REVIEW.md`, the comment says so and the review uses
  the `CLAUDE.md` files.

### Use Case 5: An agent is about to act on a merge

**Actor**: Any agent or command that merges, or follows up on a merge
**Preconditions**: Ordinary review, CI and readiness are complete

**Steps**:

1. The agent reads in its own file that it must follow Protocol 94 section 3.6
   first.
2. It opens that section and follows it, together with what its own file adds.

**Postconditions**: The merge runs under the same admission rules as today,
read from one place.

## Business Rules

### General

- **BR1**: Each point can be accepted, changed or dropped alone.
- **BR2**: Where several tools carry the same defect, all of them are corrected
  together and say the same thing.
- **BR3**: Only wording changes. Tool lists, model settings, permissions,
  scripts, tests, CI and configuration stay as they are.

### P1: reviewer gate

- **BR4**: The `product-manager` and `tech-lead` agents, in Claude Code and
  Cursor, say that they open the draft pull request, return to the dispatcher
  for the reviewer gate and readiness, and do not review their own spec or
  plan. This holds in the description and in the body. What they return names
  the branch and the pull request, says that the reviewer gate has not run, and
  gives Protocol 91 from the draft pull request as the next step.
- **BR5**: The two Cursor commands, the Cursor `workflow` rule and the two
  Codex writer skills keep both cases apart for specs and plans: when
  dispatched, the same as BR4; when run directly in a session, that session
  continues with Protocol 91 from the draft pull request. What the Cursor rule
  says about implementation work does not change.
- **BR6**: Who reviews is still decided by Protocol 91. This item does not
  change the reviewers, their order or their limits.

### P2: `/run-epic`

- **BR7**: Every `/run-epic` surface requires `--epic` and sends explicit item
  lists to `/run-items`. None offers `--items` or an explicit item list as
  input to `/run-epic`.
- **BR8**: Every `/run-epic` surface that mentions `/run-work <epic-number>`
  says that it prints the `/run-epic` command to run and changes nothing.
- **BR9**: The internal use of an item list by the scripts, which Protocol 95
  describes, is not touched.

### P3: Tracker Classification

- **BR10**: In both `orchestrator` agents, the sentence that asks for
  `Feature`, `Bug` or `Refactor` starts by saying that it applies in a
  framework-mode repository. The rest of the section keeps its meaning.

### P4: `/code-review`

- **BR11**: The review contract is `REVIEW.md` plus the `CLAUDE.md` files that
  apply to the changed paths. Every part of the command that names only
  `CLAUDE.md` as the source of requirements names both, including the list of
  false positives and the "no issues" message.
- **BR12**: Something `REVIEW.md` requires, such as tests, is not discarded as
  a general quality remark.
- **BR13**: Every finding is verified against the code before it is reported.
  It is reported only if it is confirmed and either will be hit in practice or
  breaks an explicit requirement of `REVIEW.md` or a relevant `CLAUDE.md`.
  Unconfirmed findings, problems that were there before the change, and
  nitpicks are not reported.
- **BR14**: The command fixes no number of helper agents and names no model.
- **BR15**: Except for C2 and C3, what the command does stays the same: it
  checks eligibility before reviewing and again before posting, names the
  repository that owns the change, links each finding to the exact lines, posts
  a comment, and neither edits code nor pushes.
- **BR16**: The command does not contradict itself about emojis (C2) or about
  what happens when no finding is confirmed (C3). In the second case it posts
  the "No issues found" comment, unless Luis chooses the alternative in C3.

### P5: merge-session admission

- **BR17**: Protocol 94 section 3.6 is the one place that holds the rules. Each
  of the 23 files replaces its two copied paragraphs with a short instruction
  that links to it.
- **BR18**: The instruction keeps the moment and the reach of the rule: after
  ordinary review, CI and readiness, and before any merge-related change, which
  includes audit comments, holds, bypasses, the merge itself and its follow-up.
  It is an obligation, not a reference for further reading.
- **BR19**: No rule is lost or weakened. Every statement in the copied
  paragraphs is matched to one in section 3.6 before the copies are removed. A
  statement with no match is added to section 3.6 in the same change. One is
  already known: reporting the session recovery command together with the
  Ground-Truth Completion Verification before claiming any final outcome, which
  section 3.6 does not state for every outcome.
- **BR20**: What belongs to one file stays in it. This includes the commands
  that carry the merge session, the audit options of `run-epic`, the cleanup
  rules for an existing session and standalone cleanup, and the merge authority
  outcomes.

## Consumer Impact

These files are synced to consumer repositories, so the change was checked from
their side:

- **No action is needed after a sync.** No option, permission, tool or output
  that a consumer's automation reads is removed. Protocol 95 stopped offering
  `--items` for `/run-epic` in v0.34.0. The script behind the command still
  accepts it with a deprecation warning, and this item does not change that;
  whoever still uses it is directed to `/run-items`.
- **P3 corrects consumers directly**: they are the ones who read the
  conflicting sentence.
- **P5 relies on Protocol 94 being present.** The workflow documentation and
  the agent files are synced together, and today's copies already link to the
  same section.
- **A consumer that edited one of these files** sees the usual difference to
  review in its next sync.
- **Visible differences**: the two authoring agents stop at the draft pull
  request (C1), and `/code-review` can report findings based on `REVIEW.md`,
  posts no emojis (C2) and always posts a comment when it finishes a review
  (C3).

## Acceptance Criteria

### P1

- [ ] AC1: The description and body of `product-manager` and `tech-lead`, in
  Claude Code and Cursor, say to open the draft pull request, return to the
  dispatcher, and not review their own work. None says that the agent runs its
  reviewer gate or resolves readiness. Each says what the agent returns: the
  branch, the pull request, that the gate has not run, and the next step.
- [ ] AC2: The two Cursor commands, the Cursor `workflow` rule and the two
  Codex writer skills state both cases of BR5, and the rule's wording for
  implementation work is unchanged.
- [ ] AC3: The tool lists and model settings of those agents are unchanged.

### P2

- [ ] AC4: No `/run-epic` surface, including its description and metadata,
  offers `--items` or an explicit item list as its input. Each one names
  `/run-items` for that case.
- [ ] AC5: No surface says that `/run-work` routes to the epic protocol
  automatically. The three that said so now say that it prints the `/run-epic`
  command and changes nothing.

### P3

- [ ] AC6: In both `orchestrator` agents, the sentence starts with "In a
  framework-mode repository,". Read as a consumer, the section gives one
  answer: `Workflow`. Read as the template, it gives one answer: `Feature`,
  `Bug` or `Refactor`.

### P4

- [ ] AC7: The `code-review` command names `REVIEW.md` and the relevant
  `CLAUDE.md` files as its contract in every place BR11 lists, and says what
  happens when `REVIEW.md` is missing. Its list of false positives does not
  exclude something that `REVIEW.md` requires.
- [ ] AC8: The command names no model and no fixed number of agents, and states
  the bar of BR13: what must be true to report a finding, and what is never
  reported.
- [ ] AC9: The command keeps "Avoid emojis", and its comment formats contain
  none. If Luis chooses the alternative in C2, the rule is gone and the formats
  are unchanged.
- [ ] AC10: The command gives one instruction for a review with no confirmed
  finding: post the "No issues found" comment. If Luis chooses the alternative
  in C3, it says to stop without a comment and that format is gone. The
  behaviors listed in BR15 are still in the command, and its
  allowed tools are unchanged.

### P5

- [ ] AC11: None of the 23 files contains the two copied paragraphs. Each has
  the short instruction of BR18, with a link that opens Protocol 94 section
  3.6.
- [ ] AC12: The implementation pull request shows a table that matches every
  statement of the copied paragraphs to its place in section 3.6, including any
  added under BR19. No statement is left without a match.
- [ ] AC13: Section 3.6 loses no text. Its only changes, if any, are the
  additions of BR19.
- [ ] AC14: The file-specific instructions of BR20 are still in their files.

### All points

- [ ] AC15: The existing tests that read these files pass without being
  changed, and so do the Markdown lint, the Markdown heuristic lint and the
  workflow shell-snippet lint.
- [ ] AC16: The change touches only the files in "What Is Present Today",
  section 3.6 for BR19, and the release note.

## Brief Coverage

### Brief Objective List

| # | Objective (from #2351) |
| --- | --- |
| O1 | `product-manager` and `tech-lead` are not told to run a gate they cannot dispatch |
| O2 | `/run-epic` requires `--epic` and sends lists to `/run-items` |
| O3 | `/run-work <epic-number>` is described as printing the command to run |
| O4 | The framework-only sentence states its condition |
| O5 | `/code-review` reviews against `REVIEW.md` and the relevant `CLAUDE.md` files |
| O6 | Findings are verified; number and model of helper agents are left to the caller |
| O7 | The emoji rule and the comment format agree |
| O8 | The merge-session rule lives in Protocol 94 section 3.6, and each copy is replaced by a pointer plus what is specific to the file |
| O9 | The five points can be taken or dropped separately |
| O10 | Matching Cursor, shared and Codex surfaces are covered |
| O11 | No script changes |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, AC2, AC3, C1 |
| O2 | AC4 |
| O3 | AC5 |
| O4 | AC6 |
| O5 | AC7, AC10, C3 |
| O6 | AC8, BR13 |
| O7 | AC9, C2 |
| O8 | AC11, AC12, AC13, AC14 |
| O9 | BR1; separate criteria for each point |
| O10 | AC1, AC2, AC4, AC5, AC6, AC11 |
| O11 | AC15, AC16, BR3 |

### Deferral Notes

No objective of the issue is deferred. The first two entries under Out of Scope
are related findings that go beyond the issue; human confirmation is requested
at spec review.

## Out of Scope (MVP)

- **`AGENTS.md`** carries the P3 sentence and the P5 paragraphs too. The issue
  limits the scope to the per-tool folders, and each project owns that part of
  its `AGENTS.md`, so a sync would not deliver the correction. The GitHub
  Projects integration page has the P3 sentence as well. Proposed follow-up.
- **The same P5 paragraphs in workflow documents**: Protocols 03, 90, 91, 93
  and 95, the guardrails, workflow and Linear pages, and the scripts README.
  Proposed follow-up, once the pointer has been used in the agent files.
- An automated check that stops the copies from coming back. It would be a
  script change.
- The notice in the `/run-items` files that calls `/run-epic --items`
  deprecated. It matches what the script does and already points to
  `/run-items`.
- Changing Protocols 01, 02, 91, 95 or 96, or `REVIEW.md`.
- Changing how the reviewer gate, the merge session or the epic run works.
- The hosted Claude review workflow, which runs a published plugin and not this
  repository's `code-review` command.
