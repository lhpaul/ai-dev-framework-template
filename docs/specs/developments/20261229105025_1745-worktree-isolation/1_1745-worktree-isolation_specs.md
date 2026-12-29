# Worktree Assignment Decides Isolation — Spec

---

## Overview

Agents that work in a separate worktree must write only inside it. Today most agent contracts apply that limit only when the handoff also says the run is part of a batch. When the batch marker is missing, an agent that was given a worktree can fall through to the rules for the main checkout, switch its branch, and break every other run that shares it. This change makes the worktree assignment itself decide: an agent that receives one stays inside it, whatever the batch marker says. The marker keeps only its batch-specific meaning.

In this document:

- **Handoff** is the set of instructions and values one agent passes to another when it dispatches it.
- **Isolation flag** is the value `isolation: "worktree"` in a handoff.
- **Worktree assignment** is the isolation flag together with the worktree path. An agent has one when it receives both in a handoff. A runner also has one when it creates or enters the item's own worktree by itself; the values are then those of that worktree.
- **Supporting fields** are the expected branch, the artifact repository root, the approved base branch and the mutation classification.
- **Batch marker** is `BATCH_CONTEXT`. It can be true, explicitly false, or absent.
- **Main checkout** is the repository's shared working copy, as opposed to a worktree.
- **Worktree limits** are the isolation self-check, the ban on branch-changing and restoring commands outside the worktree, skipping the branching steps that the worktree already satisfies, and the rule that every Write and Edit call targets a path inside the worktree. Their content stays as it is today; this change only decides when they apply.

**Decision this spec implements** (Luis, 2026-12-29, recorded in #1745): the worktree assignment decides. It replaces the issue's original first acceptance criterion, which asked an agent to stop when it received isolation values without the marker.

---

## Use Cases

### Use Case 1: Dispatch an agent into a worktree outside a batch

**Actor**: Work Item Runner handling a single item
**Preconditions**: The item has its own worktree. The run is not part of a batch.

**Steps**:

1. The runner dispatches a stage or fixer agent with the worktree assignment and the supporting fields. The batch marker is explicitly false or absent.
2. The agent runs the isolation self-check before its first change.
3. The agent does its work inside the worktree.

**Postconditions**: All changes are in the worktree, on the expected branch. The main checkout is on the same branch, with the same files, as before.

**Considerations**:

- The agent does not switch the main checkout back to the integration branch at the end, because it never worked there.
- The agent does not behave as part of a batch.

---

### Use Case 2: Dispatch an agent into a worktree in a batch

**Actor**: Portfolio Orchestrator, or a Work Item Runner it dispatched
**Preconditions**: The run is part of a batch, and the item has its assigned worktree.

**Steps**:

1. The dispatcher passes the worktree assignment, the supporting fields and the batch marker set to true.
2. The agent runs the isolation self-check and works inside the worktree.

**Postconditions**: Same as today. The batch-specific behavior also applies.

**Considerations**:

- If the dispatcher forgets the marker, the worktree limits still apply. Only the batch-specific behavior is lost.
- The runner that receives the batch's assigned path creates the worktree there when it does not exist yet, as today, and then runs the self-check.

---

### Use Case 3: Receive an incomplete assignment

**Actor**: Agent that may change files, branches, pull requests or tracker state
**Preconditions**: The handoff has the isolation flag without the path, the path without the flag, or both without one of the supporting fields.

**Steps**:

1. The agent finds the missing value before its first change.
2. The agent stops and reports to whoever dispatched it.

**Postconditions**: Nothing was changed, in the worktree or in the main checkout.

**Information shown**:

- The item, the name of each missing value, and that the dispatcher must send the handoff again with the full assignment.

---

### Use Case 4: Work in the main checkout

**Actor**: Agent started directly by a person, or dispatched by a single-item runner that works in the main checkout
**Preconditions**: The agent has no worktree assignment, the handoff has neither the isolation flag nor a worktree path, and the batch marker is explicitly false or absent.

**Steps**:

1. The agent creates or uses the item's branch in the main checkout.
2. Before returning, it switches the main checkout back to the integration branch.

**Postconditions**: Same as today.

---

## Business Rules

### What decides where an agent works

- **BR1**: The worktree limits apply whenever the agent has a worktree assignment, whether the batch marker is true, explicitly false or absent.
- **BR2**: An agent with a worktree assignment never follows the rules for the main checkout, including the rule to switch it back to the integration branch before returning.
- **BR3**: The decision follows this table. The rows do not overlap: rows 1 and 2 do not depend on the marker, and rows 3 to 6 split on it.

| # | Isolation flag and worktree path | Batch marker | Outcome | Required next action |
| --- | --- | --- | --- | --- |
| 1 | The flag has its recognized value and the path is present | Any | Work in the worktree | Run the self-check (BR4), then continue under the worktree limits |
| 2 | Only one is present, or the flag has an unrecognized value, with or without a path | Any | Incomplete assignment | Stop before any change and report (BR6) |
| 3 | Neither present | True | Batch run without an assignment | Stop before any change and report (BR6) |
| 4 | Neither present | Explicitly false | Work in the main checkout | The dispatcher stated that this is not a batch run. Continue under the main checkout rules |
| 5 | Neither present | Absent | Work in the main checkout | Nothing was said about a batch, so the run is not treated as one. Continue under the main checkout rules |
| 6 | Neither present | Unrecognized value | Unclear handoff | Stop before any change and report (BR6) |

- **BR4**: In row 1 the self-check keeps its current content: every supporting field is present, the current directory is the worktree path or inside it, and the current branch is the expected one. If any part fails, the agent stops before any change and reports. If something may already have been changed outside the worktree, it escalates to a person and repairs nothing by itself. In a batch, the runner responsible for creating the worktree first checks that the worktree path is absolute and that every supporting field is present. If any of these fails, it stops and creates nothing. Otherwise it creates the worktree when it does not exist yet, and then checks the directory and the branch. In every other case a worktree path that does not exist fails the self-check; the agent does not move to the main checkout instead.
- **BR5**: An empty value counts as missing. The only recognized value of the isolation flag is `worktree`, and the only recognized values of the marker are true and false. In row 1 an unrecognized marker value does not stop the agent, and does not turn on batch-specific behavior. A worktree path that is not absolute fails the self-check.
- **BR6**: A stop report names the item, each missing or mismatched value, and what the dispatcher must correct. It uses the stop conditions that exist today; this change adds none.
- **BR7**: The supporting fields alone are not a worktree assignment. A handoff may name a branch or a base for work in the main checkout.
- **BR8**: When a person starts an agent directly without mentioning a worktree, no assignment is needed and row 5 applies. When the person gives only part of an assignment, the agent stops and asks for the rest.
- **BR9**: The stops in rows 2, 3 and 6 apply to agents that may make changes. An agent whose handoff classifies it as read-only continues there without changing anything. In row 1, a missing supporting field does not stop it either, and a read-only agent whose directory or branch does not match reads only through the assigned path and reports the mismatch, or stops if the path is not there or holds another branch. An agent with no classification is treated as one that may make changes.

### What the batch marker still means

- **BR10**: The batch marker controls only batch-specific behavior. This includes skipping the per-item policy confirmation, creating the worktree at the path the batch assigned, the optional permission check at the start of a dispatched run, the check for a stale In Development status, the extra tracker line in preflight stop messages, the reminder that the regression label step is mandatory, and leaving the retrospective suggestion and the Fleet report to the parent run.
- **BR11**: Every list of values that must be present before the first change states that the batch marker is exempt, and why: the marker does not decide where the agent works, so its absence is not a reason to stop an agent that has a complete assignment.
- **BR12**: Contract text never groups "false or absent" as the sign that there is no isolation. The sign is that the agent has no worktree assignment. The meaning of an explicit false and of an absent marker are stated separately, as in rows 4 and 5.

### Passing the assignment on

- **BR13**: An agent that works in a worktree gives the full assignment, the expected branch and the mutation classification to every agent it dispatches. It also gives the artifact repository root and the approved base branch to every one that may make changes, including agents that fix review or CI findings.
- **BR14**: The batch marker is passed on as true only when the run is part of a batch. It is never set to true just to turn on the worktree limits.
- **BR15**: The instruction that tells an agent its branch already exists, and which commands not to run, is included whenever an assignment is passed. It does not claim that the run is a batch when it is not.
- **BR16**: The check before an inline review fix applies whenever the runner works in a worktree, not only in a batch.

### Consistency

- **BR17**: The Claude, Cursor and Codex versions of the same role state the same rule and lead to the same outcome for every row of BR3. The design reviewer is the one exception: only its Codex version states isolation rules today, and the other two receive the limits through the handoff instructions (BR13, BR15).
- **BR18**: A batch handoff that is complete today gives the same result after the change, and so does a run without any part of an assignment and without a marker, or with the marker explicitly false. A repository that receives this change through template sync has no setting to add. If it has its own dispatch text that passes only part of an assignment outside a batch, or an unrecognized marker value without an assignment, those runs now stop and name the problem; the release note says so.

---

## Places To Cover

The rule must hold in every place below. The list comes from the repository-wide search recorded in #1745. How each place is worded, and whether it states the rule or points to one shared statement of it, is decided in the implementation plan.

| Place | What must follow the new rule |
| --- | --- |
| Protocol 91 | "Batch context indicator", the pre-mutation self-check, "Worktree Git Discipline", the Write and Edit path rule, the stage-agent handoff, the fixer handoff, and the check before inline fixes |
| Protocol 93 | The check before inline fixes, and "Worktree discipline for fixer agents" |
| Protocol 03 | The isolation assignment paragraph and the four "Worktree context" notes |
| Cursor dispatch profiles | "Batch-context marker honesty" and the two later mentions of #1745 as an open gap |
| Item orchestrator: Claude, Cursor and Codex | Worktree git discipline, the self-check, the path rule, the handoff requirement, the main checkout return rule, and the note on finding the main checkout from inside a worktree. The Codex version has no path rule today and gains one |
| Reviewer loop: Claude, Cursor and Codex | What is passed to a fixer agent |
| Product manager, tech lead, spec reviewer, implementation plan reviewer and code reviewer: Claude and Cursor (10 files) | The self-check and the write limit |
| Developer: Claude and Cursor, and the Codex implementer | The branch-skip rule, the self-check, the write limit and the main checkout return rule |
| Codex spec writer, plan writer, spec reviewer, plan reviewer, code reviewer and design reviewer (6 files) | The self-check, and the write limit that these files do not state today |
| Default prompts of the Codex implementer, item orchestrator, plan writer, reviewer loop and spec writer (5 files) | The same rules in short form |
| Protocol 90 | The statement that the marker is what activates worktree isolation, and the required values in the self-check of its inline fallback |
| Protocol 95 | The sentence that says isolation works through the marker |

**Checked, no change needed**: how Protocols 90 and 95 assign worktrees, the rule in Protocol 91 that a batch worktree uses the path the batch assigned, and the uses of the marker for reporting, tracker status and the Fleet summary. The test data with copies of the default prompts (`1993-selected-yaml-parity.json`) is pinned to an older commit by its test, so it stays as it is.

The issue lists Protocols 90 and 95 as needing no change. Their dispatch rules do not change, but the three passages above say that the marker activates or is required for isolation, which would contradict this rule.

---

## Acceptance Criteria

- [ ] **AC1**: Given a complete worktree assignment, received in a handoff or established by the runner itself, each contract in "Places To Cover" leads to the worktree limits in all three cases: marker true, marker explicitly false, and marker absent. None of them leads to the main checkout rules.
- [ ] **AC2**: Given a handoff with only the isolation flag, only the worktree path, or an unrecognized flag value, an agent that may make changes stops before its first change and names the missing or unrecognized value, for every value of the marker. A read-only agent continues without making any.
- [ ] **AC3**: Given a worktree assignment without one of the supporting fields, or with the wrong directory or branch, an agent that may make changes stops before its first change and names the problem, for every value of the marker. A read-only agent follows BR9.
- [ ] **AC4**: Given a handoff where neither the isolation flag nor the worktree path is present, and the marker is set to true or to an unrecognized value, an agent that may make changes stops before its first change, and a read-only agent continues without making any.
- [ ] **AC5**: The contract text describes an explicit false and an absent marker separately, with the intended behavior of each. No contract in "Places To Cover" uses "false or absent" as the sign that there is no isolation.
- [ ] **AC6**: Every list of values required before the first change says that the batch marker is exempt and gives the reason.
- [ ] **AC7**: The rule to return the main checkout to the integration branch applies only when the agent has no worktree assignment, in every file that contains it.
- [ ] **AC8**: The requirements for stage-agent and fixer handoffs include what BR13 lists whenever the dispatching agent works in a worktree, in a batch or not, and allow the marker to be true only in a batch.
- [ ] **AC9**: The check before an inline review fix, in Protocols 91 and 93, applies to every run that works in a worktree.
- [ ] **AC10**: Every place in "Places To Cover" follows the rule. A new repository-wide search for the marker, leaving out past records and the pinned test data, finds no place where worktree limits depend on it, and each remaining use is batch-specific behavior.
- [ ] **AC11**: The Claude, Cursor and Codex versions of each role give the same outcome for each row of BR3, with the design reviewer exception in BR17.
- [ ] **AC12**: The cases that BR18 says are unchanged behave as they do today, including a batch runner that receives a path where the worktree does not exist yet and creates it. That runner creates it only after checking that the path is absolute and every supporting field is present, and checks the directory and the branch afterwards; if a value is missing or the path is not absolute, it stops and creates nothing. The batch-specific behavior in BR10 is unchanged.
- [ ] **AC13**: The Cursor dispatch profiles page describes the new behavior and no longer lists #1745 as an open gap.
- [ ] **AC14**: An automated check fails when one of the covered contracts makes the worktree limits depend on the batch marker again. The existing test suites that read the changed files pass.
- [ ] **AC15**: Outside a batch, an agent with a complete worktree assignment (row 1) whose path does not exist stops, whether it is read-only or may make changes, and does not work in the main checkout. A path without the flag follows AC2.
- [ ] **AC16**: The release note tells downstream repositories that a partial assignment outside a batch, or an unrecognized marker value without an assignment, now stops the run.
- [ ] **AC17**: A handoff that names only supporting fields, such as a branch or a base, with no isolation flag, no worktree path and no marker, continues in the main checkout.
- [ ] **AC18**: When a person starts an agent directly with only part of an assignment, the agent asks for the rest before its first change.

---

## Out of Scope (MVP)

- What a run does when the main checkout holds another item's uncommitted work, and any wording about stashing. That is #1451 (PR #2386), which waits for this change.
- The contradictions in agent guidance covered by #2351, which also waits for this change.
- When a worktree must be created. It stays mandatory for batch runs that make changes and optional for direct single-item runs.
- How batch and epic runs assign worktrees. Only the passages of Protocols 90 and 95 named above change.
- Blocking a wrong write or branch switch with a tool or hook. The limits remain instructions that agents follow.
- Adding isolation rules to contracts that have none today, such as the smoke tester and the Claude and Cursor design reviewers.
- Past specs, plans, test runbooks and changelog entries that describe the earlier behavior.
