# Worktree Assignment Decides Isolation — Implementation Plan

**Spec**: [spec](1_1745-worktree-isolation_specs.md)
**Smoke test runbook**: [runbook](../../../testing/workflow/1745-worktree-isolation.smoke-test.md)

---

## Summary

**Approach**: write the rule once, as a marked block in Protocol 91, and copy that block word for word into every agent contract that can work in a worktree. A dispatched agent starts with no context, so a link alone is not enough. The other places point to the block or carry one fixed sentence. A new test suite compares the copies and lists every remaining use of the batch marker, so a new dependency on it fails.

**Estimated complexity**: M

**Rationale**: only contract text and one test suite change, but the text is spread over many files and three runners, and each edit must leave batch behavior as it is.

**Dependencies**: None. #1451 (PR #2386) and #2351 wait for this item. Their subjects stay out: this plan does not touch the wording about stashing.

---

## Verification Log

Searches and reads ran at `origin/develop` `7fd808b1`.

| ID | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Live uses of the marker | Search S1 | Every file listed is in [Layer-by-Layer Changes](#layer-by-layer-changes) or in [Marker uses that stay](#marker-uses-that-stay) |
| V2 | Isolation wording that does not name the marker | Search S2 | Adds the "expected worktree when known" handoff sentence in the three item orchestrators, and the `REVIEW.md` checks, which name no marker and stay true |
| V3 | "False or absent" as the sign of no isolation | `git grep -nE 'is .false. or absent' -- .claude .cursor .codex` | Six files: developer (Claude, Cursor), item orchestrator (Claude, Cursor, Codex) and the Codex implementer |
| V4 | Tests that pin the text to change | Search S3 | Only `test-reviewer-preflight-surfaces.sh`. It pins the tracker disclosure, which stays |
| V5 | Links to headings in the changed files | `git grep -n -e '#batch-context-indicator' -e '#worktree-isolation-for-batch-dispatch' -e '#worktree-discipline-for-fixer-agents' -e '#related-gaps' -e '#stage-handoff-metadata' 7fd808b1 -- . ':!docs/specs'` | Two, both to "Worktree isolation for batch dispatch" (Protocol 90 and `provider-contingency-runner-failover.md`). That heading stays |
| V6 | Codex skills seen by other runners | `ls -l .agents/skills` | The `workflow-*` entries are links to `.codex/skills/`, so they need no edit |
| V7 | Design opt-in | `workflow_design_opt_in "$PWD"` | `not_opted_in` |
| V8 | Suites before the change | `test-reviewer-preflight-surfaces.sh`, `test-cursor-dispatch-profile-pointers.sh`, `test-stage-role-permission-denial.sh`, `test-worktree-recipe.sh`, `test-workflow-agent-product-repo-guidance.sh`, `test-plan-authoring-rigor-mirror.sh`, `test-selected-private-yaml.sh` | All exit 0 |

S1, also the base of the AC10 search:

```bash
git grep -n BATCH_CONTEXT -- . ':!docs/specs' ':!docs/testing' ':!CHANGELOG.md' \
  ':!changelog.d' ':!scripts/development-workflow/tests'
```

S2:

```bash
git grep -niE 'expected.worktree|worktree.path|isolation: *.?worktree|isolation self-check|batch.context|main-tree' \
  -- docs .claude .cursor .codex .agents REVIEW.md AGENTS.md ':!docs/specs' ':!docs/testing'
```

S3:

```bash
git grep -nE 'BATCH_CONTEXT|isolation self-check|Related gaps|honesty|expected worktree when known|branch-skip|Main-tree return|Worktree discipline|Worktree context|Batch context indicator' \
  -- scripts/development-workflow/tests scripts/lint ':!scripts/development-workflow/tests/fixtures'
```

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the change sets no environment target, linked resource or configuration value.

---

## The Rule Text

These texts are final wording, not samples. Copy them as they are.

### The assignment block

It goes in the files listed in [Files that carry the block](#files-that-carry-the-block). The two comment lines are part of it.

```markdown
<!-- worktree-assignment:start -->
**Worktree assignment (read first)**: the worktree assignment decides where you
work. `BATCH_CONTEXT` does not. You have an assignment when the handoff carries
both `isolation: "worktree"` and the worktree path. Before the first file edit,
branch-changing command, commit, push, PR mutation, tracker mutation or handoff
to another agent, find the row for what the handoff carries:

| `isolation` and worktree path | `BATCH_CONTEXT` | What to do |
| --- | --- | --- |
| `isolation: "worktree"` and the path | Any value, or absent | Work in the worktree: pass the self-check, then keep the worktree limits |
| Only one of the two, or any other `isolation` value | Any value, or absent | Incomplete assignment: stop and report |
| Neither | `true` | Batch run without an assignment: stop and report |
| Neither | `false` | The dispatcher said this is not a batch run: work in the main checkout |
| Neither | Absent | Nothing was said about a batch: work in the main checkout |
| Neither | Any other value | Unclear handoff: stop and report |

An empty value counts as missing. A branch or a base alone is not an assignment.

If your row says to work in the main checkout but you created or entered the
item's own worktree yourself, you have an assignment with the values of that
worktree: set the supporting fields yourself, including the mutation
classification, and follow the first row. This never completes a partial handoff
and never changes a row that says to stop.

**Self-check**: the expected branch, artifact repo root, approved base branch
and mutation classification are present; the worktree path is absolute; `pwd -P`
equals the worktree path or begins with it followed by `/`; and
`git rev-parse --abbrev-ref HEAD` is the expected branch. `BATCH_CONTEXT` is
exempt from this list: it does not decide where you work, so its absence never
stops an agent that has a complete assignment. If any part fails, stop before
any change. If the worktree does not exist, stop and do not use the main
checkout instead; only the item runner of a batch creates it, as Protocol 91
Step 3 says. If something may already have changed outside the worktree,
escalate for human inspection and repair nothing.

**Worktree limits**: never run `git checkout`, `git switch`, `git reset` or
`git restore` against the main checkout. Skip the branching steps of the stage
protocol: the worktree is already on the expected branch. Every `Write` and
`Edit` path begins with the worktree path followed by `/`.

**Stop and report**: use `unclear_requirements`. Name the item, each missing,
unrecognized or mismatched value, and what the dispatcher must correct before
sending the handoff again. When a person started you directly, ask them for the
missing values.

**Read-only agents**: when the handoff classifies you as `read_only`, a "stop
and report" row or a missing self-check field does not stop you; continue
without changing anything. With an assignment and the wrong directory or branch,
read only through the worktree path and report the mismatch. Stop if that path
does not exist or holds another branch. Without a classification, act as an
agent that may make changes.
<!-- worktree-assignment:end -->
```

### The handoff sentence

It says what a runner passes on. It always goes together with [the branch-skip instruction](#the-branch-skip-instruction), in the files that T4 lists in [New suite](#new-suite).

> When you work in a worktree, in a batch or not, give every agent you dispatch `isolation: "worktree"`, the resolved absolute worktree path, the expected branch and the mutation classification. Give the artifact repo root and the approved base branch too to every agent that may make changes, fixers included. Pass `BATCH_CONTEXT=true` only when this run is part of a batch; never set it to turn on the worktree limits.

### The branch-skip instruction

It replaces the quoted instruction that starts with "BATCH_CONTEXT=true — the worktree is already on branch" (or "do NOT run" in the Codex orchestrator). Where a handoff text has no such instruction today, it is added with the words "Include this instruction:".

> Your worktree `<worktree-path>` is already on branch `<branch>`. Do NOT run `git checkout develop`, `git checkout -b`, `git switch`, `git reset`, or `git restore` from the main repo root. Confirm `pwd -P` equals `<worktree-path>` or begins with `<worktree-path>/` before any git state-changing command.

### The short form for default prompts

> The worktree assignment decides where you work, not BATCH_CONTEXT. An empty value counts as missing, and a branch or a base alone is not an assignment. With isolation: "worktree" and the worktree path, in a batch or not, pass the isolation self-check before any change: expected branch, artifact repo root, approved base branch and mutation classification present, the worktree path absolute, pwd -P equal to the worktree path or inside it, and HEAD on the expected branch. BATCH_CONTEXT is exempt from that list because it does not decide where you work. A worktree that does not exist fails the self-check; do not use the main checkout instead. Then write only inside the worktree, never run git checkout, git switch, git reset or git restore against the main checkout, and skip the branching steps of the stage protocol. Stop before any change when the self-check fails, when only one of the two values is present, when isolation has another value, or when neither is present and BATCH_CONTEXT is true or unrecognized. Stop with unclear_requirements and name the item, each missing, unrecognized or mismatched value, and what the dispatcher must correct; when a person started you directly, ask them for the missing values. If something may already have changed outside the worktree, escalate for human inspection and repair nothing. When neither is present, an explicit BATCH_CONTEXT=false says this is not a batch run and an absent one says nothing about a batch; in both cases work in the main checkout, unless you created or entered the item's own worktree yourself: then set the supporting fields yourself and follow the worktree rules with the values of that worktree. A read-only agent continues without changing anything where these rules stop others; with the wrong directory or branch it reads only through the worktree path and reports the mismatch, and it stops when the assigned worktree does not exist or holds another branch. Without a classification, act as an agent that may make changes.

The prompt of `workflow-item-orchestrator` adds this sentence after it:

> In a batch, this runner creates the assigned worktree when it does not exist yet: first check that its path is absolute and that every supporting field is present, then create it as Protocol 91 Step 3 says, then check the directory and the branch.

### What changes for each kind of handoff

"Today" is the behavior of the stage contracts at `7fd808b1`.

| Handoff to an agent that may make changes | Today | After |
| --- | --- | --- |
| Complete assignment, marker true | Self-check, worktree limits | Same |
| Complete assignment, marker false or absent (each on its own) | Main checkout rules | Self-check, worktree limits |
| Partial assignment, marker true | Stops | Stops, naming the missing value |
| Partial assignment, any other marker state | Main checkout rules | Stops |
| No assignment, marker true | Stops | Same |
| No assignment, marker false | Main checkout rules | Same |
| No assignment, marker absent | Main checkout rules | Same |
| No assignment, unrecognized marker | Not defined | Stops |

A runner that creates or enters the item's own worktree outside a batch follows the main checkout rules today, because it has no marker. After the change it follows the first row of the block.

---

## Layer-by-Layer Changes

Line numbers are at `7fd808b1`.

### Protocol 91

- [ ] New section `### Worktree assignment` right after "Batch context indicator" (502). It opens with one line saying this is the canonical copy and every other copy matches it, then the [assignment block](#the-assignment-block), then one runner rule: in a batch, the runner that creates the worktree checks first that the assigned path is absolute and that every supporting field is present. If not, it stops and creates nothing. After creating or entering the worktree, it checks the directory and the branch.
- [ ] 504–526, "Batch context indicator" — the marker says whether the run is part of a batch, and so whether the runner must create the worktree at the assigned path. It does not decide whether the worktree limits apply. The sentence "Missing isolation metadata is non-terminal for direct single-item runs" goes; the paragraph points to the new section. The Fleet sentence stays.
- [ ] 1302–1307, step 4 of the batch dispatch — put the path and field check of the runner rule before `git worktree add`, by reference. The commands stay.
- [ ] 1433–1466, self-check — the title becomes "mandatory with a worktree assignment". "from the Portfolio Orchestrator" becomes "in the handoff, or that this runner established". The list says that `BATCH_CONTEXT` is exempt and why. The stop report and the record in the summary stay.
- [ ] 1488–1506, stage-agent handoff — it applies when the runner works in a worktree, to every agent it dispatches, including the Step 7a reviewers. Item 2 becomes the [handoff sentence](#the-handoff-sentence) and item 3 the [branch-skip instruction](#the-branch-skip-instruction). Item 4 stays.
- [ ] 1508, "Critical: Worktree Git Discipline" — "(with a worktree assignment)" replaces the marker.
- [ ] 1629, Write and Edit path rule — the last bullet says it applies whenever the agent has a worktree assignment.
- [ ] 1661–1665 — creating a worktree stays optional for a direct single-item run. The sentence says "outside a batch" instead of naming the marker. Add that a run that uses one follows "Worktree assignment".
- [ ] 3323, inline fix — "If this runner works in a worktree, in a batch or not, complete the self-check".
- [ ] 3353–3366, fixer agents — the title drops "for batch dispatch"; the section opens with the handoff sentence, and the value list applies whenever the runner works in a worktree. `BATCH_CONTEXT=true` stays in the list as "only when this run is part of a batch". The last item becomes the branch-skip instruction.

### Protocols 93, 03, 90 and 95

- [ ] Protocol 93, 1212–1220 — same change as Protocol 91's inline fix. The condition is that the runner works in a worktree. The list of values drops the marker and says that it is exempt and why.
- [ ] Protocol 93, 1319–1325 — the title becomes "Worktree discipline for fixer agents". The section applies when the protocol runs in a worktree, and the handoff bullet becomes the handoff sentence and the branch-skip instruction, plus the existing path instruction.
- [ ] Protocol 03, 71–82 — replace the paragraph with a reference to Protocol 91 "Worktree assignment" that keeps the self-check content and the exemption.
- [ ] Protocol 03, 869, 1301, 1615 and 1942 — the title becomes "Worktree context (with a worktree assignment)". The branching commands to skip and the `git fetch origin` sentence stay. The partial list of checks is replaced by a reference to "Worktree assignment" in Protocol 91.
- [ ] Protocol 90, 1111–1112 — the marker is required so the runner applies the batch-specific behavior. The isolation assignment in the bullet above it is what turns on the worktree limits.
- [ ] Protocol 90, 1686–1691 — the required values of the inline fallback are the worktree assignment and the supporting fields. Say the marker is exempt and why.
- [ ] Protocol 95, 625–627 — "via the worktree assignment (`isolation: "worktree"` and the worktree path)".

### Files that carry the block

Outside Protocol 91, the block replaces the current self-check text and each file keeps one copy.

- [ ] `product-manager.md`, `tech-lead.md`, `spec-reviewer.md`, `implementation-plan-reviewer.md` and `code-reviewer.md`, in `.claude/agents/` and `.cursor/agents/` — replace the "BATCH_CONTEXT isolation self-check" paragraph.
- [ ] `developer.md` in both folders — replace the "BATCH_CONTEXT branch-skip rule" paragraph. Keep, right after the block, that `git fetch origin` is safe without the path check.
- [ ] `item-orchestrator.md` in both folders — the block replaces "Pre-mutation isolation self-check" and "Worktree Write/Edit path discipline". Add the runner rule by reference to Protocol 91. "Worktree git discipline" and the `--show-toplevel` note say "in a worktree" instead of the marker.
- [ ] `.codex/skills/<skill>/SKILL.md` for `workflow-spec-writer`, `workflow-plan-writer`, `workflow-spec-reviewer`, `workflow-plan-reviewer`, `workflow-code-reviewer`, `workflow-design-reviewer`, `workflow-implementer` and `workflow-item-orchestrator` — the numbered item becomes "Follow the worktree assignment rule at the end of this file before the first mutation", so the numbering stays. The block goes at the end of the file. This gives the write limit to the files that have none today. In `workflow-item-orchestrator`, the numbered item also refers to the runner rule in Protocol 91.

### Handoffs and the main checkout rule

- [ ] Item orchestrators, stage-agent handoff (Claude 200, Cursor 207, Codex item 9) — same change as Protocol 91's.
- [ ] Item orchestrators, "pass the expected branch, expected worktree when known, …" (Claude 48, Cursor 55, Codex item 13) — "expected worktree when known" becomes "the full worktree assignment when you work in a worktree". As it is, the sentence sends a path without the flag, which now stops the receiver.
- [ ] Main checkout return rule (the six files in V3) — the condition becomes "only when you have no worktree assignment", and the title drops the marker. The steps stay as they are, stash wording included.
- [ ] `automated-reviewer-loop.md` in both folders and `workflow-reviewer-loop/SKILL.md` — the fixer bullet becomes the handoff sentence and the branch-skip instruction.

### Default prompts

- [ ] `agents/openai.yaml` of `workflow-implementer`, `workflow-item-orchestrator`, `workflow-plan-writer` and `workflow-spec-writer` — the self-check sentences become the [short form](#the-short-form-for-default-prompts). In `workflow-reviewer-loop`, which has none today, the short form is added.
- [ ] The same file of `workflow-item-orchestrator` ("Every BATCH_CONTEXT=true stage-agent handoff must include…") and `workflow-reviewer-loop` — the handoff sentence and the branch-skip instruction. In the first, the checkpoint instruction applies to every stage-agent handoff.

Quotes inside a prompt are escaped as today.

### Cursor dispatch profiles

- [ ] 269–295 — in the metadata list the marker is present only when the run is part of a batch. The "Batch-context marker honesty" paragraph now says that the assignment decides, that an omitted marker loses only batch-specific behavior, and points to Protocol 91.
- [ ] 655–660 — remove the #1745 entry and the clause about it. Keep the pointer to the denial rule, under a title that no longer announces gaps.

### Marker uses that stay

They are batch-specific behavior (BR10) and do not change.

| File | Lines | Use |
| --- | --- | --- |
| Protocol 91 | 460 | Skips the per-item confirmation |
| Protocol 91 | 507, 509 | Says that the run is part of a batch, and that only other runs do the Fleet start check. The text around them changes as "Batch context indicator" says |
| Protocol 91 | 750, 752 | Stale In Development check |
| Protocol 91 | 932, 933, 935, 950, 994 | Tracker line in preflight stops |
| Protocol 91 | 1267, 1304 | Creates the worktree at the path the batch assigned |
| Protocol 91 | 1780 | Optional permission check |
| Protocol 91 | 1881, 1889, 1901 | Retrospective and Fleet report |
| Protocol 91 | 3474 | Reminder on the regression label |
| Protocol 03 | 1803 | Same reminder |
| Protocol 90 | 1731, 1852, 2299 | Batch redispatch and Fleet report |
| Protocol 90 | 2027 | Asks whether a batch handoff carried the marker and the branch-skip instruction. A batch handoff still carries both |
| Item orchestrators | Claude 18, 26, 76; Cursor 25, 33, 83; Codex 17, 33 | Confirmation and tracker line |
| `guardrails-enforcement.md` | 498, 507 | Tracker line |
| `workflow-lib.sh` | 3775 | Comment on the stale status check |

---

## Testing Strategy

**Test types**: contract tests on the text, the existing suites, and a manual walk through the handoff cases.

### New suite

`scripts/development-workflow/tests/test-worktree-assignment-contract.sh`, Bash with embedded Python like `test-reviewer-preflight-surfaces.sh`, with a `# covers:` line for every file it reads and the same `SURFACE_ROOT` override.

| ID | Check | Covers |
| --- | --- | --- |
| T1 | Each file that carries the block has exactly one, equal to Protocol 91's after joining white space | AC1, AC11 |
| T2 | The table in Protocol 91's block has the six rows of BR3, with the expected outcome for each | AC1, AC2, AC4, AC5 |
| T3 | The block and the short form each name every supporting field and require an absolute worktree path. They also state the two worktree limits (no branch commands against the main checkout, writes only inside the worktree), what a stop report names, when to escalate, and that an empty value counts as missing. Both name the marker exemption with its reason, the missing worktree case, the read-only rule, and the rule for a worktree the agent entered by itself; the block also states the limit of that rule. The self-check lists in Protocols 03, 90, 91 and 93 state the exemption with its reason | AC3, AC6, AC15 |
| T4 | The suite holds the list of files expected to carry each text. The handoff sentence and the branch-skip instruction are in Protocols 91 (both handoffs) and 93, the three item orchestrators, the three reviewer loops and the two prompts. The short form is in the five prompts, and the extra sentence in the item orchestrator's. The three item orchestrators refer to the runner rule | AC8, AC11, AC12 |
| T5 | In the covered files, every line outside the block that names `BATCH_CONTEXT` matches an entry of a list in the suite: file, a text in the line, times the marker appears, and reason. An entry that matches no line fails too | AC10, AC14 |
| T6 | No sentence that names `BATCH_CONTEXT`, the marker, a worktree or isolation groups the two states ("`false` or absent", either order, with or without backquotes, also across a line break). Protocol 91 uses the same words about a CodeRabbit setting (2413, 2433), and those must pass | AC5 |
| T7 | The return rule in the six files of V3 names the worktree assignment as its condition | AC7 |
| T8 | The condition of both inline fix steps is that the runner works in a worktree, and neither starts with "If `BATCH_CONTEXT=true`". The self-check title names the worktree assignment and not the marker. The Cursor page does not mention #1745 | AC9, AC13 |

T5 and T6 read the template's exact wording, so they run only when `workflow_template_is_template` says `true`. In a downstream repository the suite prints that it skipped them. A project that adds its own batch text to an agent file must not get a red test for it.

T5 cannot see a dependency written without the marker's name. T1, T4, T7 and T8 cover that for the passages that matter, because they require the right wording.

**Coverage intent**: one check per way the rule can be lost: a copy drifts, all copies change together, a new marker condition appears, or a handoff drops a value. The suite needs a small text scanner because AC14 asks for an automated check on prose. It compares exact texts and does not try to understand sentences.

### Planted violations

The suite copies the covered files to a temporary folder, changes one input, runs its own checks on the copy and expects the named check to fail. The unchanged copy must pass.

| Edge case | Input | Expected |
| --- | --- | --- |
| Clean tree | No change | All pass |
| Old rule comes back | "(`BATCH_CONTEXT=true` only)" added to the self-check title of Protocol 91 | T5 and T8 fail |
| Second marker in a listed line | A listed line gets another `BATCH_CONTEXT=true` | T5 fails |
| Stale list entry | A listed line is removed | T5 fails |
| Similar name | A line with `MY_BATCH_CONTEXT_ID` | Pass |
| Copy differs in one word | One agent file | T1 fails |
| Copy differs only in line breaks or indentation | One Codex file | Pass |
| Missing, repeated or reversed block comments | One agent file each | T1 fails |
| All copies changed the same way | Row 5 says stop, in every copy | T2 fails |
| Grouped states | "`false` or absent" on one line, "absent or false" across two lines | T6 fails |
| States in two table rows | The block itself | Pass |
| Same words about another setting | The CodeRabbit sentences of Protocol 91 | Pass |
| Limit gone | "This never completes a partial handoff…" removed from every copy of the block | T3 fails |
| Absolute path not required | "the worktree path is absolute" removed from every copy of the block; "the worktree path absolute" removed from the short form in the five prompts | T3 fails in both cases |
| Worktree limit gone | The ban on branch commands against the main checkout removed from every copy of the block; the same in the short form of the five prompts | T3 fails in both cases |
| Supporting field gone | The approved base removed from every copy of the block | T3 fails |
| Exemption gone outside the block | Protocol 93's inline step | T3 fails |
| Handoff text gone | The handoff sentence removed from one reviewer loop; the branch-skip instruction removed from another | T4 fails |
| One word changed | The short form in one prompt | T4 fails |
| Return rule back on the marker | One developer file | T7 fails |
| Inline step back on the marker | Protocol 93 | T8 fails |
| Closed gap listed again | "#1745" on the Cursor page | T8 fails |
| Downstream repository | `is_template: false`, extra marker line | T5 and T6 skipped, the rest pass |

The pull request also shows both directions on real input: the suite run on the contracts of `7fd808b1` fails, naming each file and line, and on the branch it passes.

### Existing suites

Run every suite that `select-test-suites.sh --changed-files` picks for the change, plus `test-check-sync-manifest-coverage.sh`. They are independent, so run them in groups at the same time. `test-pr-review-loop-*` can be sensitive to load: rerun a failing one alone before reading it as a regression.

**Smoke test runbook**: `docs/testing/workflow/1745-worktree-isolation.smoke-test.md`. It walks the handoff cases that a text check cannot prove: AC2, AC3, AC12, AC15, AC17 and AC18.

---

## Acceptance Criteria Map

| AC | Change | Evidence |
| --- | --- | --- |
| AC1, AC2, AC4, AC5 | Assignment block in every carrier; short form | T1, T2, T4, T6, runbook steps 3 and 4 |
| AC3, AC6, AC15 | Self-check paragraph of the block; Protocols 03, 90, 91, 93 | T3, runbook steps 3 and 4 |
| AC7 | Return rule | T7 |
| AC8 | Handoff sentence and branch-skip instruction | T4 |
| AC9 | Inline fix steps | T8 |
| AC10 | All of the above | T5, runbook step 2 |
| AC11 | Same text for the three runners | T1, T4 |
| AC12 | Runner rule; [Marker uses that stay](#marker-uses-that-stay) | T4, T5, `test-worktree-recipe.sh`, runbook step 5 |
| AC13 | Cursor dispatch profiles | T8 |
| AC14 | New suite | Planted violations; existing suites |
| AC16 | Release note | Runbook step 6 |
| AC17, AC18 | Last line under the table; "Stop and report" | T1, runbook step 4 |

### Decision-gate matrix

- **Inputs, outcomes and next actions**: the table in the assignment block, which is the spec's BR3.
- **Mirror surfaces**: the files in [Files that carry the block](#files-that-carry-the-block), the default prompts, and the handoff texts.
- **Examples**: Not applicable — no worked example is part of the changed text.

---

## Seed Data

None. The suite makes its own copies.

---

## Documentation Updates

- [ ] The workflow documents in [Layer-by-Layer Changes](#layer-by-layer-changes) are the change itself.
- [ ] `docs/project/`, `docs/best-practices/`, `AGENTS.md`, `REVIEW.md` — None. They do not describe the marker (V1), and the checks in `REVIEW.md` stay true (V2).

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A downstream repository has its own dispatch text that sends a partial assignment outside a batch, and its runs now stop | Low | Med | The stop is the behavior the spec asks for (BR18). It names the missing value, changes nothing, and the release note explains it |
| This repository's own handoffs send a partial assignment | Med | High | V2 found one such sentence, in the three item orchestrators, and this plan fixes it. The implementer repeats S2 on the final branch |
| An edit changes batch behavior by accident | Low | High | T5 pins every marker use that stays; runbook step 5 walks the batch cases |
| The block makes agent files longer | High | Low | It replaces existing text. One wording is cheaper to keep right than many |
| #1451, #2351 or #2216 (PR #2388) changes the same files first | Low | Low | The first two wait for this item. After any base merge, repeat S1 and run the new suite |

**Rollback**: revert the implementation pull request and add a release note. The change is text and one test suite, with no data or state to restore. Downstream repositories get the earlier text with their next template sync.

---

## Implementation Order

1. Create `fix/1745-worktree-isolation` from `develop`. Repeat S1 to S3. If a new place appears, add it to the matching section and say so in the pull request.
2. Write the new suite with its planted violations. Run it: the checks on the real files must fail.
3. Protocol 91.
4. The files that carry the block, then the handoff and main checkout texts, then the default prompts.
5. Protocols 93, 03, 90 and 95, then the Cursor page.
6. Run the new suite until it passes, then the existing suites, `markdownlint-cli2`, the heuristic lint and `workflow-shell-snippet-lint.py --base-ref origin/develop`.
7. Repeat S1 and S2 and classify every hit as covered, or as batch-specific behavior. Put that list in the pull request: it is the residual evidence for `scope-residual-gate.sh`.
8. Walk the runbook.
9. Add `changelog.d/1745.fixed.worktree-assignment-isolation.md` with this body:

   ```markdown
   - **The worktree assignment decides where an agent works** (#1745): an agent that receives `isolation: "worktree"` and the worktree path now stays inside that worktree whether `BATCH_CONTEXT` is true, false or missing. Before, a handoff without the marker could send it to the main checkout and switch its branch. `BATCH_CONTEXT` keeps only its batch-specific meaning, and complete batch handoffs and runs without a worktree work as before. **Check your own dispatch text**: outside a batch, a handoff with only one of the two values, another `isolation` value, or a missing expected branch, artifact repo root, approved base branch or mutation classification now stops before any change and names the problem. So does a handoff with neither value and a `BATCH_CONTEXT` other than true or false. No setting needs to be added.
   ```
