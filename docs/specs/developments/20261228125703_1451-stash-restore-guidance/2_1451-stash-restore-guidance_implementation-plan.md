# Stash guidance for another item's uncommitted work — Implementation Plan

**Spec**: none (Refactor). The brief is issue #1451 plus the maintainer decision of 2026-12-28 recorded below, which replaces the decision of 2026-12-02 on the issue.
**Smoke test runbook**: [runbook](../../../testing/workflow/1451-stash-restore-guidance.smoke-test.md)

---

## Summary

**Approach**: Protocol 91 gets one canonical section that says what a runner does when the checkout it is about to switch holds uncommitted changes that are not its own: work in a separate worktree, or stop and ask the human when no worktree can be used. Agents never stash. Protocol 03 and the six agent and skill copies of the main-tree return rule drop their stash wording and point to that section. One test suite keeps the copies consistent.

**Estimated complexity**: S

**Rationale**: wording changes in eight guidance files, plus one test suite and one changelog fragment. No script behavior changes.

**Dependencies**: None.

### Goals

| Goal | Source |
| --- | --- |
| G1. Another item's uncommitted work leads to a separate worktree | Issue body; decisions of 2026-12-02 and 2026-12-28 |
| G2. When no separate worktree can be used, the agent stops and asks; it never stashes | Decision of 2026-12-28 |
| G3. One change updates every copy consistently | Decision of 2026-12-02, unchanged |

### Maintainer decision of 2026-12-28

**Decision**: remove the stash fallback entirely. If another item has uncommitted work and a separate worktree cannot be used, the agent stops and asks. `.claude/settings.json` stays unchanged.

**What it replaces**: the decision of 2026-12-02 allowed a stash when it could not be avoided, provided the run restored it before the terminal summary or stopped and asked. That part no longer applies. Preferring a worktree, and one change for every copy, still do.

**Context from plan review**: the review found no fully safe way to restore a stash automatically. Every worktree shares one stash list, and `git stash drop` removes an entry by its position in that list. When another session changes the list at the same moment, git can remove that session's entry while it reports ours, so someone's work leaves the list without notice.

---

## Verification Log

| Check | Command / query | Result |
| --- | --- | --- |
| Repo revision | `git rev-parse --short origin/develop` | `f719feb2` |
| S1: every stash mention in guidance, configuration and scripts | `git grep -niE 'stash' f719feb2 -- .claude .cursor .codex docs/workflow scripts AGENTS.md REVIEW.md` | Classified in the table below |
| S2: every copy of the main-tree return rule | `git grep -nE 'Main-tree return rule' f719feb2 -- .` | The six agent and skill files listed as "Permits stash" below; no protocol contains the rule |
| S3: Codex skills seen from `.agents/skills/` | `git ls-files -s .agents/skills/workflow-implementer .agents/skills/workflow-item-orchestrator` | Both are symlinks (mode `120000`) to `.codex/skills/`, so they need no separate edit |
| Documentation outside the workflow folder | `git grep -ni -e 'stash' -e 'main-tree return' f719feb2 -- docs/project docs/best-practices AGENTS.md` | No hits |
| Open pull requests that edit the eight guidance files | `gh pr list --state open --limit 100 --json number,files`, filtered by those paths, on 2026-12-28 | One: #2388 (#2216) edits Protocol 91, only in the design review parts of Step 7a. This plan edits Steps 2 and 3, so the changes do not overlap |
| S5: isolation rules limited to batch runs | `git grep -n 'BATCH_CONTEXT=true' f719feb2 -- docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` and the same search in the three item-orchestrator files | Protocol 91 limits these to batch runs: the pre-mutation self-check, "Worktree Git Discipline", the Write and Edit path rule, the stage-agent handoff and the Step 7 fixer handoff. The item-orchestrator files repeat all but the last; the Codex skill has no separate git discipline or path rule |
| S4: git behavior the rule depends on | Disposable repository with two worktrees, git 2.56.0; `do_drop_stash` in `builtin/stash.c` at tag `v2.56.0` | See "Git facts" |

### Classification of the S1 hits

| Files | What the text does | This plan |
| --- | --- | --- |
| `.claude/agents/item-orchestrator.md`, `.cursor/agents/item-orchestrator.md`, `.claude/agents/developer.md`, `.cursor/agents/developer.md`, `.codex/skills/workflow-item-orchestrator/SKILL.md`, `.codex/skills/workflow-implementer/SKILL.md` | **Permits stash** in the main-tree return rule, with no restore duty (the two orchestrator agents say "unstash if needed") | Changed |
| Protocol 91, Protocol 03, and a second passage in the three item-orchestrator files | Forbids stashing, among other repairs, when a mutation may have leaked outside the assigned worktree | That passage stays as it is; Protocols 91 and 03 gain the new rule |
| Protocol 90, `integrations/cursor-my-machines.md`, `scripts/development-workflow/README.md` | Forbids stashing, or says a script never stashes | Unchanged; already stricter |
| `sync-template` command and skill copies, `workflow-hub-setup.md`, `cross-repo-pr-flow.md` | Tells the person to commit or stash their own changes | Unchanged; the person acts on their own work |
| `.claude/settings.json` | Pre-approves `git stash` commands | Unchanged; see "Open question" |

The brief counts Protocols 91 and 03 among the copies. At this revision neither permits a stash; they are in scope because the canonical rule and its pointer belong there.

### Git facts

- The stash list is shared by every worktree of a repository, so `stash@{0}` may belong to another session.
- `git stash push` on a clean tree creates nothing and still exits 0. A paired `git stash pop` then takes someone else's entry.
- `git stash drop` accepts only a position (`stash@{n}`), and prints the commit it read before the removal.
- `git worktree add` fails when the branch is already checked out in another worktree.

---

## Factual claim evidence

**Rule 6 — scoped obligations**

| Obligation | Scope | Discharge point |
| --- | --- | --- |
| Use a separate worktree | A run without `BATCH_CONTEXT=true` whose checkout has changes that are not its own | Before the run's first branch switch |
| Write only inside the worktree | Every agent of a row 2 or row 5 run, including stage and fixer agents | Before each `Write` or `Edit` call; the runner puts the worktree path in every handoff |
| Stop and ask | Rows 6 and 7 of the decision table | At the failing step; the summary, or the stage agent's report, carries it |

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the plan changes guidance text and adds a test; it relies on no environment target, linked resource or configuration value. The one open pull request that edits a guidance file, #2388, touches other sections of it.

---

## Decision table (normative)

The implementer moves this table into the canonical section of Protocol 91. Definitions:

- **Uncommitted changes**: modified, staged or untracked files that git does not ignore.
- **Own changes**: changes this run made for its own item. Anything else is not own: another item's work, the person's work, or changes whose origin the run cannot establish.
- **Start**: before the run's first branch switch. **Return**: when the run is about to leave its item branch at the end.
- **No worktree can be used**: the human required this checkout, or `git worktree add` still fails after the runner corrected the path, the refs and the choice of recipe.

Rows are read top to bottom; the first match applies.

| # | When | Checkout state | Action | Outcome |
| --- | --- | --- | --- | --- |
| 1 | Any | The run has `BATCH_CONTEXT=true` | Existing isolation rules apply | Continue or stop as those rules say |
| 2 | Start | The item's branch is already checked out in another worktree | Work in that worktree, once the existing branch-reuse validation accepts the branch. After a checkpoint pause, the existing Checkpoint-Resume Gate decides first | Continue |
| 3 | Start or return | No uncommitted changes | Switch branches as today | Continue |
| 4 | Start or return | All changes are own | Commit them by explicit path, then read the table again. If the checkout is not on the item's branch, or the changes cannot be committed, go to row 7 | Continue |
| 5 | Start | Some changes are not own, and a worktree can be used | Create a worktree for this item with the existing Case A, B or C recipe, and work there. Leave the original checkout untouched | Continue |
| 6 | Start | Some changes are not own, and no worktree can be used | Leave the checkout as it is: do not switch, commit or discard | Stop and ask |
| 7 | Return, or from row 4 | Uncommitted changes remain that are not own or cannot be committed | On the item's branch, commit any own changes by explicit path. Leave the rest as it is: do not switch or discard | Stop and ask |

**No stash**: in every row, an agent does not run `git stash` to set changes aside, whether they are its own or not. Own work is committed; other work is left where it is.

**Stop and ask** uses the existing `unclear_requirements` stop condition, because the run needs a human decision about work it does not own or cannot commit. The final state is "waiting on human decision", never "ready for human review", even when the pull request itself is ready. The report names the item, the checkout and its current branch, and the affected paths. For row 6 it also says why no worktree can be used. It then asks the human how to proceed: for example, commit or move those changes, or allow a worktree.

---

## Layer-by-Layer Changes

### Workflow protocols

- [ ] `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` (G1–G3)
  - Add `### Uncommitted work rule` in Step 2, right after "Pre-dispatch branch check". It holds everything in the section above.
  - "When not in batch dispatch" (Step 3): worktree creation stays optional for direct single-item runs, except where row 5 requires it. A row 5 run has no manifest, so it uses the section's existing suggested worktree path.
  - Same place: say what a row 2 or row 5 run passes to stage agents: the worktree path, expected branch, artifact repo root, approved base, mutation classification and `isolation: "worktree"`, plus the instruction that the branch already exists, so branching steps and the main-tree return do not apply. The run does not set `BATCH_CONTEXT=true`, which also controls batch reporting.
  - Same place: state that every agent of a row 2 or row 5 run, including the runner itself and an agent a person invokes directly, writes only inside the worktree. Every `Write` and `Edit` call targets a path under the worktree path. These existing rules then apply without the marker: the pre-mutation self-check, "Worktree Git Discipline", and the "Write and Edit paths inside a worktree" rule. Change the scope text of each one, which today says batch runs only, to "batch runs, and row 2 or row 5 runs".
  - "Fixer agent worktree isolation rule" (Step 7): extend it to row 2 and row 5 runs. Every agent sent to fix review or CI findings, from Step 7a, Step 7 or Step 8, receives the same values as a stage agent, plus the instruction to write only under the worktree path. An agent that dispatches a fixer itself, such as `automated-reviewer-loop`, passes them on. The `BATCH_CONTEXT=true` value and the mention of it in the branch-skip instruction stay batch only.
  - Main-tree check before worktree removal (Step 3): in a row 2 or row 5 run, the original checkout is expected to be on another branch, dirty, or both, and may change while its owner works. The four-case handling does not apply. The run only confirms that the original checkout is not on this item's branch, and never corrects it.
- [ ] `docs/workflow/development-workflow/protocols/03-implement-development-protocol.md` (G3): next to the existing isolation paragraph, add a short paragraph that applies to every path: before a branching step in a checkout with uncommitted changes, follow the canonical section; never stash.

### Agent and skill copies

In all six files, edit the main-tree return rule as a whole (G2, G3), not only its stash clause, because the opening condition and the switch and verify steps would otherwise contradict rows 5 and 7. After the edit, each copy says the same things:

1. The rule applies when the run works in the main checkout. A run in its own worktree skips it, whether or not `BATCH_CONTEXT` is present.
2. Commit own work by explicit path, then switch to the integration branch and verify, as today.
3. When changes that are not own remain, or own changes cannot be committed, do not switch, stash or discard: stop and ask, per the canonical section, linked by its anchor.

- [ ] `.claude/agents/item-orchestrator.md`
- [ ] `.cursor/agents/item-orchestrator.md`
- [ ] `.codex/skills/workflow-item-orchestrator/SKILL.md`
- [ ] `.claude/agents/developer.md`
- [ ] `.cursor/agents/developer.md`
- [ ] `.codex/skills/workflow-implementer/SKILL.md`

The three item-orchestrator files also get one sentence for the start of the run (G1), since that is when the reported stash was made: uncommitted changes that are not this run's own mean a separate worktree, or a stop when none can be used, per the canonical section. Where these files repeat the batch-only isolation rules (S5), extend their scope text in the same way as in Protocol 91, so that a row 2 or row 5 run writes only inside its worktree and passes the worktree path to every stage and fixer agent.

### Outcome at each consumer of the return rule

S2 is the consumer search. The rule is read in order: isolation context first, then the branch switch.

| Consumer | Batch run | Clean checkout | Someone else's changes at the start, worktree used | Someone else's changes at the start, no worktree | Someone else's changes at the return |
| --- | --- | --- | --- | --- | --- |
| Three item-orchestrator files | Unchanged (row 1) | Unchanged (row 3) | Works in the worktree; no main-tree return | Stops and asks before any dispatch (row 6) | Stays on the item branch, stops and asks (row 7) |
| Three developer and implementer files, dispatched by a runner | Unchanged (row 1) | Unchanged (row 3) | Receives the worktree; no main-tree return | Not dispatched | Stays on the item branch and reports to the runner, which stops and asks (row 7) |
| The same three files, invoked directly | Not applicable | Unchanged (row 3) | Applies the table itself through Protocol 03 | Stops and asks (row 6) | Stays on the item branch, stops and asks (row 7) |

### Tests

- [ ] `scripts/development-workflow/tests/test-stash-guidance.sh` (new), described next.

---

## Testing Strategy

**Test types**: one shell test suite, and the smoke runbook.

**Coverage intent**

1. **Copies agree**: each of the six copies and Protocol 03 links the canonical anchor, the anchor exists in Protocol 91, and none of the six still offers a stash. Text that forbids stashing, old or new, must not trip the check. Fixed-string checks are enough; no parser is needed. The check must fail when run against the text at `f719feb2`.
2. **Writes stay in the worktree**: the Write and Edit path rule and the fixer isolation rule in Protocol 91, and the isolation rules in the three item-orchestrator files, name the single-item runs that use a worktree. Fixed-string checks here too.
3. **CI selects the suite**: a `# covers:` line for each of the eight guidance files.

This volume is proportionate: the change is wording only, and the realistic failure is one copy drifting from the others. The worktree recipe that row 5 uses already has its own suite, `test-worktree-recipe.sh`.

**Existing suites**: run those that `select-test-suites.sh` selects for the changed files. Several of them check wording in the same agents and protocols.

**Smoke test runbook**: `docs/testing/workflow/1451-stash-restore-guidance.smoke-test.md`

---

## Seed Data

None. The runbook creates a disposable repository.

---

## Documentation Updates

- [ ] None beyond the two protocols above. `docs/project/`, `docs/best-practices/` and `AGENTS.md` do not describe stash or main-tree return behavior.

---

## Out of scope

- `.claude/settings.json` and any other configuration. The decision of 2026-12-28 leaves that file unchanged.
- Stash entries that earlier runs left behind. A person decides what to do with them.
- Guidance addressed to a person about their own changes, and text that already forbids stashing (see the S1 classification).
- What a missing `BATCH_CONTEXT` marker means to a stage agent, tracked in #1745.
- Protocols 01 and 02, which also switch branches in the main checkout. A runner applies the table before it dispatches them; running them by hand is not covered.
- Enforcing the rule with a script or hook.

## Open question

**Should `git stash` also lose its pre-approval in `.claude/settings.json`?** A commenter on the issue (2026-12-22) suggested removing the `Bash(git stash:*)` entry, so that an agent that ignores the guidance is asked first. This is a suggestion, not a maintainer decision. The plan does not adopt it: the decision of 2026-12-28 leaves the file unchanged. Until it changes, the rule rests on the guidance alone. The same comment suggested dropping the stash fallback, which the maintainer has since decided.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| Copies drift apart again | Med | Med | One canonical section, short pointers, and the consistency test |
| An agent stashes anyway, because the command is still pre-approved | Low | High | The canonical section and every copy forbid it, and no copy offers it; see "Open question" |
| Runs stop more often than before | Low | Low | A stop happens only when no worktree can be used, and the report says what the human can do |
| An agent of a single-item run writes into the other item's checkout | Med | High | The write rules cover these runs, and every stage and fixer handoff carries the worktree path |
| A runner treats someone else's changes as its own | Low | High | Unknown origin counts as not own; own work is committed by explicit path |
| An existing wording test breaks | Med | Low | Run the selected suites before opening the pull request |

---

## Reversal

Reverting the implementation pull request restores the previous guidance in full; it changes no data, configuration or script behavior. Runs already in progress keep the text they loaded. Repositories that already synced the template need the same revert through their next sync.

---

## Implementation Order

1. Write the new test suite and confirm it fails on the current text.
2. Add the canonical section to Protocol 91, then its related edits.
3. Add the paragraph to Protocol 03.
4. Update the six agent and skill copies.
5. Run the new suite and the selected existing suites; confirm all pass.
6. Run the shell snippet linter: `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`.
7. Repeat search S1 and confirm that no text allows an agent to stash, apart from the `.claude/settings.json` entry.
8. Follow the smoke runbook.
9. Add `changelog.d/1451.changed.stash-restore-guidance.md`:

   ```markdown
   - **Agents no longer leave another item's work in a stash** (#1451): when the checkout holds changes that are not its own, a runner now works in a separate worktree, or stops and asks when it cannot use one. Agents no longer stash.
   ```
