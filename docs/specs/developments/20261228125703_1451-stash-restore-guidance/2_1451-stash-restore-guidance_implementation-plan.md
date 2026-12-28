# Stash guidance for another item's uncommitted work — Implementation Plan

**Spec**: none (Refactor). The brief is issue #1451 plus the maintainer decision of 2026-12-02 recorded there.
**Smoke test runbook**: [runbook](../../../testing/workflow/1451-stash-restore-guidance.smoke-test.md)

---

## Summary

**Approach**: Protocol 91 gets one canonical section that says what a runner does when the checkout it is about to switch holds uncommitted changes: work in a separate worktree first; stash only when that is impossible; restore that exact stash before the terminal summary, or stop and ask the human. Protocol 03 and the six agent and skill copies of the main-tree return rule drop their own stash wording and point to that section. One test suite keeps the copies consistent and runs the documented commands.

**Estimated complexity**: S

**Rationale**: wording changes in eight guidance files, plus one test suite and one changelog fragment. No script behavior changes.

**Dependencies**: None.

### Goals from the brief

| Goal | Source |
| --- | --- |
| G1. Prefer worktree isolation over stashing another item's uncommitted work | Issue body and decision of 2026-12-02 |
| G2. If a stash is unavoidable, restore it before the terminal summary | Issue body and decision of 2026-12-02 |
| G3. If it cannot be restored, fail closed and ask the human | Issue body and decision of 2026-12-02 |
| G4. One change updates every copy consistently | Decision of 2026-12-02 |

---

## Verification Log

| Check | Command / query | Result |
| --- | --- | --- |
| Repo revision | `git rev-parse --short origin/develop` | `f719feb2` |
| S1: every stash mention in guidance, configuration and scripts | `git grep -niE 'stash' f719feb2 -- .claude .cursor .codex docs/workflow scripts AGENTS.md REVIEW.md` | Classified in the table below |
| S2: every copy of the main-tree return rule | `git grep -nE 'Main-tree return rule' f719feb2 -- .` | The six agent and skill files listed as "Permits stash" below; no protocol contains the rule |
| S3: Codex skills seen from `.agents/skills/` | `git ls-files -s .agents/skills/workflow-implementer .agents/skills/workflow-item-orchestrator` | Both are symlinks (mode `120000`) to `.codex/skills/`, so they need no separate edit |
| S4: git behavior the rule depends on | Disposable repository with two worktrees, git 2.56.0, bash and zsh | See "Git facts" |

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

Each was observed in the S4 run, and each shapes the restore steps:

- The stash list is shared by every worktree of a repository, so `stash@{0}` may belong to another session.
- `git stash push` on a clean tree creates nothing and still exits 0. A paired `git stash pop` then takes someone else's entry.
- `git stash apply --index <commit>` accepts the entry's commit id. `git stash drop <commit>` does not; it needs the `stash@{n}` form.
- `git stash drop` prints the commit it removed, and `git stash store` can put that commit back.
- `git stash push` fails when the checkout has unmerged paths.

---

## Factual claim evidence

**Rule 6 — scoped obligations**

| Obligation | Scope | Discharge point |
| --- | --- | --- |
| Use a separate worktree | A run without `BATCH_CONTEXT=true` whose checkout has changes that are not its own | Before the run's first branch switch |
| Restore the stash | A run that created a stash entry under row 6 of the decision table | Before the Work Item Runner Summary, on every terminal path |
| Stop and ask | Rows 5, 7 and 9 of the decision table | At the failing step; the summary reports it |

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the plan changes guidance text and adds a test; it relies on no environment target, linked resource or configuration value. No open pull request at plan time edits the eight guidance files.

---

## Decision table (normative)

The implementer moves this table into the canonical section of Protocol 91. Definitions:

- **Uncommitted changes**: modified, staged or untracked files that git does not ignore.
- **Own changes**: changes this run made for its own item. Anything else is not own: another item's work, the person's work, a mix, or changes whose origin the run cannot establish.
- **Start**: before the run's first branch switch. **Return**: when the run is about to leave its item branch at the end.

Rows are read top to bottom; the first match applies.

| # | When | Checkout state | Action | Outcome |
| --- | --- | --- | --- | --- |
| 1 | Any | The run has `BATCH_CONTEXT=true` | Existing isolation rules apply; never stash | Continue or stop as those rules say |
| 2 | Start or return | No uncommitted changes, and no stash of this run is outstanding | Switch branches as today | Continue |
| 3 | Start or return | All changes are own | Commit them by explicit path, then read the table again. If the checkout is not on the item's branch, or the changes cannot be committed, go to row 7 | Continue |
| 4 | Start | Some changes are not own, and a worktree can be created | Create a worktree for this item from `origin/<base>` with the existing Case A, B or C recipe, and work there. Leave the original checkout untouched | Continue |
| 5 | Start | Some changes are not own, no worktree can be used, and a merge, rebase, cherry-pick or revert is in progress | Do not stash or switch branches | Stop and ask |
| 6 | Start | Some changes are not own, and no worktree can be used | Stash with the record described below, then switch. If the stash fails, or does not produce exactly one entry with this run's tag, go to row 9 | Continue, with a restore owed |
| 7 | Return, or from row 3 | Uncommitted changes remain that are not own or cannot be committed | Do not switch, stash or discard. Leave the checkout as it is | Stop and ask |
| 8 | Return | No uncommitted changes, and a stash of this run is outstanding | Switch to the branch where the stash was taken, restore it, and end there instead of on the integration branch. If the entry is missing, the branch cannot be checked out, or the restore fails or differs from the record, go to row 9 | Continue |
| 9 | Only from rows 6 and 8 | The stash or the restore did not complete | Keep any entry that exists; do not retry, clean up or drop | Stop and ask |

"No worktree can be used" means that `git worktree add` failed or that the human required this checkout.

**Stop and ask** uses the existing `unclear_requirements` stop condition, because the run needs a human decision about work it does not own. The final state is "waiting on human decision", never "ready for human review", even when the pull request itself is ready. The stop message names the item, the original branch, the affected paths and, when an entry exists, its commit id, tag and the exact restore command.

**Interrupted runs**: a resumed run looks for entries with its own item's tag before its first branch switch. One match means a restore is owed, and the return rows (3, 7, 8 and 9) apply before new work starts. More than one match is a stop.

### The stash record

At row 6 the run records the original branch, the output of `git status --porcelain`, a unique tag (`<item>-<UTC time>-<process id>`) and the commit id of the entry carrying that tag. All later steps use the commit id. The run never uses `git stash pop`, a bare `git stash`, or a remembered `stash@{n}`.

```bash
# Illustrative — adapt during implementation. Verified in bash and zsh.
git stash push -u -m "$TAG"
SHA=$(git stash list --format='%H %gs' |
  awk -v t="$TAG" 'substr($0, length($0) - length(t) + 1) == t { print $1 }')
# exactly one line expected; otherwise row 9

# Restore, on the original branch with a clean tree:
git stash apply --index "$SHA"
# compare git status --porcelain with the recorded output; a difference is row 9
SEL=$(git stash list --format='%gd %H' | awk -v s="$SHA" '$2 == s { print $1 }')
git stash drop "$SEL"
# the printed commit must be $SHA; if not, put the printed commit back with
# git stash store, leave this run's entry in place, and report it
```

The last check exists because another session can add an entry between the lookup and the drop. The restored files are already in place at that point, so a mismatch is reported in the summary and is not a stop.

---

## Layer-by-Layer Changes

### Workflow protocols

- [ ] `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` (G1–G4)
  - Add `### Uncommitted work and stash rule` in Step 2, right after "Pre-dispatch branch check". It holds the decision table, the definitions, the stash record and the commands. The command block declares the `bash-zsh` shell contract.
  - "When not in batch dispatch" (Step 3): worktree creation stays optional for direct single-item runs, except where row 4 requires it.
  - Same place: say what a row 4 run passes to stage agents: the worktree path, expected branch, artifact repo root, approved base, mutation classification and `isolation: "worktree"`, plus the instruction that the branch already exists, so branching steps and the main-tree return do not apply. The run does not set `BATCH_CONTEXT=true`, which also controls batch reporting.
  - Resume Rules (Step 5): point to the interrupted-run rule.
  - Work Item Runner Summary (Step 6): add one line, `Stash: none`, `restored <commit> on <branch>`, or `NOT RESTORED <commit> from <branch>, <restore command>`.
- [ ] `docs/workflow/development-workflow/protocols/03-implement-development-protocol.md` (G4): next to the existing isolation paragraph, add a short paragraph that applies to every path: before a branching step in a checkout with uncommitted changes, follow the canonical section; never stash outside it.

### Agent and skill copies

In all six files, replace only the stash clause of the main-tree return rule (G2–G4). The replacement carries the same three points everywhere: commit own work by explicit path and then switch; otherwise follow the canonical section, linked by its anchor; restore any stash this run made before returning, or stop and ask. It also says that a run working in its own worktree skips the main-tree return.

- [ ] `.claude/agents/item-orchestrator.md`
- [ ] `.cursor/agents/item-orchestrator.md`
- [ ] `.codex/skills/workflow-item-orchestrator/SKILL.md`
- [ ] `.claude/agents/developer.md`
- [ ] `.cursor/agents/developer.md`
- [ ] `.codex/skills/workflow-implementer/SKILL.md`

The three item-orchestrator files also get one sentence for the start of the run (G1), since that is when the reported stash was made: uncommitted changes that are not this run's own mean a separate worktree, per the canonical section.

### Outcome at each consumer of the return rule

S2 is the consumer search. The rule is read in order: isolation context first, then the branch switch.

| Consumer | Batch run | Single run, clean checkout | Single run, someone else's changes |
| --- | --- | --- | --- |
| Three item-orchestrator files | Unchanged (row 1) | Unchanged (row 2) | Worktree at start; no main-tree return |
| Three developer and implementer files | Unchanged (row 1) | Unchanged (row 2) | Receives the worktree from the runner. Invoked directly, it applies the table itself through Protocol 03 |

### Tests

- [ ] `scripts/development-workflow/tests/test-stash-guidance.sh` (new), described next.

---

## Testing Strategy

**Test types**: one shell test suite, and the smoke runbook.

**Coverage intent**

1. **Copies agree**: each of the six copies and Protocol 03 links the canonical anchor, the anchor exists in Protocol 91, and none of the six still offers a stash as an alternative to committing. Fixed-string checks are enough; no parser is needed. The check must fail when run against the text at `f719feb2`.
2. **The documented commands work**: the suite extracts the command block from Protocol 91 and runs it in disposable repositories, as `test-worktree-recipe.sh` does for the worktree recipe. Classes to cover: staged, unstaged and untracked changes come back identical; an entry added later by another worktree survives; a clean tree yields no entry; unmerged paths make the stash fail.
3. **CI selects the suite**: a `# covers:` line for each of the eight guidance files.

Four input classes and one consistency check are proportionate: the commands handle work the run does not own, and each class matches a git fact above that would lose or misplace it.

**Existing suites**: run those that `select-test-suites.sh` selects for the changed files. Several of them check wording in the same agents and protocols.

**Smoke test runbook**: `docs/testing/workflow/1451-stash-restore-guidance.smoke-test.md`

---

## Seed Data

None. The tests and the runbook create disposable repositories.

---

## Documentation Updates

- [ ] None beyond the two protocols above. `docs/project/`, `docs/best-practices/` and `AGENTS.md` do not describe stash or main-tree return behavior.

---

## Out of scope

- `.claude/settings.json` and any other configuration.
- Guidance addressed to a person about their own changes, and text that already forbids stashing (see the S1 classification).
- What a missing `BATCH_CONTEXT` marker means to a stage agent, tracked in #1745.
- Enforcing the rule with a script or hook.

## Open question

**Should agents lose the stash fallback altogether?** A commenter on the issue (2026-12-22) proposes removing it and also removing the `git stash` pre-approval from `.claude/settings.json`, because the stash list is shared between worktrees. This is a suggestion, not a maintainer decision, and the plan does not adopt it: it keeps the fallback decided on 2026-12-02 and restores by commit id, which addresses the shared-list hazard. If the maintainer prefers removal, rows 8 and 9 and the stash record go away, and row 6 becomes a stop like row 5.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| Copies drift apart again | Med | Med | One canonical section, short pointers, and the consistency test |
| A stash hides files that a live session is still editing | Low | High | Allowed only when no worktree can be used; the start of the run is the only point where it can happen |
| A runner treats someone else's changes as its own | Low | High | Unknown origin counts as not own; own work is committed by explicit path |
| An existing wording test breaks | Med | Low | Run the selected suites before opening the pull request |

---

## Implementation Order

1. Write the new test suite and confirm it fails on the current text.
2. Add the canonical section to Protocol 91, then its four related edits.
3. Add the paragraph to Protocol 03.
4. Update the six agent and skill copies.
5. Run the new suite and the selected existing suites; confirm all pass.
6. Run the shell snippet linter: `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`.
7. Repeat search S1 and confirm that the only text allowing an agent to stash is the canonical section, apart from the `.claude/settings.json` entry.
8. Follow the smoke runbook.
9. Add `changelog.d/1451.changed.stash-restore-guidance.md`:

   ```markdown
   - **Agents no longer leave another item's work in a stash** (#1451): when the checkout holds changes that are not its own, a runner now works in a separate worktree. If it has to stash, it restores that exact entry before finishing, or stops and asks.
   ```
