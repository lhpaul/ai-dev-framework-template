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
| Documentation outside the workflow folder | `git grep -ni -e 'stash' -e 'main-tree return' f719feb2 -- docs/project docs/best-practices AGENTS.md` | No hits |
| Open pull requests that edit the eight guidance files | `gh pr list --state open --limit 100 --json number,files`, filtered by those paths, on 2026-12-28 | None. Open at that time: #2377, #2380 and this plan's #2386 |
| Completion self-check and the current branch | Read `repository.branch` in `scripts/development-workflow/item-completion-self-check.sh` | It accepts the item branch or the expected base, and reports a discrepancy for any other branch |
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
- `git stash drop` prints the commit it removed, in the user's language, and `git stash store` can put that commit back.
- `git stash push` fails when the checkout has unmerged paths.
- The entry is self-describing. Its first parent is the commit the stash was taken on, its second parent holds the index, and its subject reads `On <branch>: <message>`. A restore can therefore be checked without any saved shell state.
- `git stash apply` refuses to overwrite an existing untracked file, exits non-zero and keeps the entry.
- `git worktree add` fails when the branch is already checked out in another worktree.

---

## Factual claim evidence

**Rule 1 — sampling record for the output of `git stash drop`**

- **Producer**: git, in `do_drop_stash` of `builtin/stash.c`. The text is translated, so it varies with the user's language.
- **Population and window**: the message as printed by git 2.56.0 in 20 languages, captured on 2026-12-28.
- **Occurrences and variants**: 20 real outputs, one per language, in 20 languages; `es` and `pt_BR` share one wording, so there are 19 variants. New wordings were still appearing at the end of the sample.
- **Locators**: the outputs are embedded below. To capture one again, run `LC_ALL=en_US.UTF-8 LANGUAGE=<language> git stash drop 'stash@{0}'` in a disposable repository. The source strings are found with `git grep -A1 'msgid "Dropped %s (%s)"' v2.56.0 -- po` in a clone of the git repository.
- **Part relied on**: exactly one full commit id appears in the text. The words, their order and the punctuation are not relied on.
- **Other outputs**: git publishes no contract for this text. If no single commit id can be read, the run goes to row 10 and the report quotes the output as printed.
- **Adequacy**: the language is the known source of variation, and the sample shows the same single commit id across wordings that differ in word order, script and punctuation. The design does not need the sample to be a complete list of languages: it relies only on a single commit id being present, and any other output goes to row 10. The text is read after every drop. An unexpected format therefore stops the run even after a normal restore, which is the safe side: the files are already restored, and a person checks which entry was removed.

```text
en: Dropped stash@{0} (a0181d0e47a139f1bda141176330c55e1a1a5251)
af: stash@{0} (aff9a92bff2827dc083c90336b52608f9d54dbe4) laat val
bg: Изтрито: „stash@{0}“ (bef0725a63f4e8d17b571fcdc40899bfa7f05f12)
ca: Descartada stash@{0} (df7ff8614aced125ccccf6d9858827fc1a5fa9ee)
de: stash@{0} (a39f0e19d13a237e60a643bf7822fe95e13b90b1) gelöscht
es: Descartado stash@{0} (5d0ffdbfed520b24daeddd9f4f6dc18fc5f78ea3)
fr: stash@{0} supprimé (8d4b5556738b487f3367827e93a638fc43d4e8a1)
ga: Scaoil stash@{0} (1c5f95ce5a81b974ea49fd3769c7983669676eb7)
id: stash@{0} (2a4af011b5d266a2b1c7b7b2cf94fa9d810083a5) dijatuhkan
it: Ho scartato stash@{0} (726354ce6e66895cc48e0f9600d85f2366cab5a3)
pl: Porzucono stash@{0} (dfabcf59468937ec453985328e5a6e3385bec696)
pt_BR: Descartado stash@{0} (beca55104365830aa4baeb19aec898bf8b5b8d0b)
pt_PT: Descartei stash@{0} (85e19cca5e6a30cd47ebda1848c7eaf55efffd93)
ru: Отброшено stash@{0} (c5f32416bbc872dfcd976cb1461d5d9f22b9379c)
sv: Kastade stash@{0} (826170a41db2e0f1ac4a1137e0e3344a11c376fc)
tr: stash@{0} bırakıldı (fc9d94552cb27b163ce6ce4797e58fcc0c605a1f)
uk: Скинуто stash@{0} (f47dfd8476494ec47e80aa07d2673f781515af04)
vi: Đã xóa stash@{0} (5b21f8d323417cba5bd4d148a905e46db0df7736)
zh_CN: 丢弃了 stash@{0}（40ec03f7e5195f53df74a9f4c8f1bec1220357ff）
zh_TW: 捨棄了 stash@{0}（deb21810372ff387b42972a9c0b083eb05b9899e）
```

**Rule 6 — scoped obligations**

| Obligation | Scope | Discharge point |
| --- | --- | --- |
| Use a separate worktree | A run without `BATCH_CONTEXT=true` whose checkout has changes that are not its own | Before the run's first branch switch |
| Restore the stash | The runner or agent that created the entry under row 7, and nobody else | On every terminal path: a runner restores after the completion self-check and before the Work Item Runner Summary; a directly invoked stage agent restores before it returns to its caller |
| Stop and ask | Rows 6, 8 and 10 of the decision table | At the failing step; the summary, or the stage agent's report, carries it |

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the plan changes guidance text and adds a test; it relies on no environment target, linked resource or configuration value. The Verification Log shows no open pull request that edits the eight guidance files.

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
| 1 | Any | The run has `BATCH_CONTEXT=true` | Existing isolation rules apply; never stash | Continue or stop as those rules say |
| 2 | Start | The item's branch is already checked out in another worktree | Work in that worktree, once the existing branch-reuse validation accepts the branch. After a checkpoint pause, the existing Checkpoint-Resume Gate decides first | Continue |
| 3 | Start or return | No uncommitted changes, and no stash of this run is outstanding | Switch branches as today | Continue |
| 4 | Start or return | All changes are own | Commit them by explicit path, then read the table again. If the checkout is not on the item's branch, or the changes cannot be committed, go to row 8 | Continue |
| 5 | Start | Some changes are not own, and a worktree can be used | Create a worktree for this item with the existing Case A, B or C recipe, and work there. Leave the original checkout untouched | Continue |
| 6 | Start | Some changes are not own, no worktree can be used, and a merge, rebase, cherry-pick or revert is in progress | Do not stash or switch branches | Stop and ask |
| 7 | Start | Some changes are not own, and no worktree can be used | Stash as described below, then switch. If the stash fails or does not produce exactly one entry, go to row 10. If the checkout is still not clean after the stash (git skips nested repositories, for example), or the switch fails, restore at once and go to row 10 | Continue, with a restore owed |
| 8 | Return, or from row 4 | Uncommitted changes remain that are not own or cannot be committed | On the item's branch, commit any own changes by explicit path. Leave the rest as it is: do not switch, stash or discard | Stop and ask |
| 9 | Return | No uncommitted changes, and a stash of this run is outstanding | Restore as described below, and end on the original branch instead of the integration branch. If any step fails, go to row 10 | Continue |
| 10 | Only from rows 7 and 9 | The stash, the switch, the restore or the recovery of another session's entry did not complete, or the removed entry could not be identified | Keep any entry that exists; do not retry, clean up or drop | Stop and ask |

**Stop and ask** uses the existing `unclear_requirements` stop condition, because the run needs a human decision about work it does not own. The final state is "waiting on human decision", never "ready for human review", even when the pull request itself is ready. The report names the item, the original branch and the affected paths. If the run ever created an entry, the report also gives its commit id and tag, and the recovery command: `git stash apply --index <commit>` while the entry exists, or `git stash store -m "On <branch>: <tag>" <commit>` when the entry is gone but the commit is not. When row 7 already restored the work, the report says so and gives no recovery command. When a restore failed partway, it says that the checkout may hold part of the restored files.

**Who restores**: the runner or agent that created the entry. In a row 7 run, the runner tells every stage agent that a restore is owed by the runner. A stage agent dispatched that way stays on the item branch and returns, because restoring earlier would mix the other item's changes into later review fixes.

**Order at the end of a runner's run**: run the completion self-check while the item branch is still checked out, then restore under row 9, then print the summary with the captured self-check output. The self-check would report a discrepancy on the original branch.

**Interrupted runs**: before its first branch switch, a resumed run looks for entries with its own item's tag. One match means a restore is owed: the return rows apply before new work starts. More than one match is a stop, as in row 10. This check comes before the table. A batch run that finds such an entry does not restore it; it reports it to the Portfolio Orchestrator.

### Stash and restore

The entry itself is the record. Its message is `adf-stash/<item>/<UTC time>-<process id>`, and the run finds it by the full item identifier between slashes, so item `2` never matches item `12`. The original commit and branch come from the entry. Right after stashing, the run also prints the commit id, the tag and the branch, so that it can still report them if the entry disappears. The run never uses `git stash pop`, a bare `git stash`, or a remembered `stash@{n}`.

The protocol documents this as separate blocks, because a branch switch and all the item's work happen between them, and shell variables do not survive that gap.

```bash
# Illustrative — adapt during implementation. Verified in bash and zsh.

# Block 1: stash
git stash push -u -m "adf-stash/$ITEM/$(date -u +%Y%m%dT%H%M%SZ)-$$"

# Block 2: find the entry (used after block 1, before block 3, and on resume)
SHA=$(git stash list --format='%H %gs' |
  awk -v p="adf-stash/$ITEM/" 'index($0, ": " p) { print $1 }')
# exactly one line expected; otherwise row 10

# Block 3: restore, on the original branch with a clean tree
# Untracked files: compare the entry's third parent with the checkout
untracked_ok() {
  git rev-parse -q --verify "$SHA^3" >/dev/null || return 0 # none were stashed
  tmp_index=$(git rev-parse --path-format=absolute --git-path adf-stash-check-index)
  if GIT_INDEX_FILE="$tmp_index" git read-tree "$SHA^3" &&
    GIT_INDEX_FILE="$tmp_index" git diff --quiet --; then same=0; else same=1; fi
  rm -f "${tmp_index:?}"
  return "$same"
}
# Drop, then compare the removed commit with ours. If they differ, put it back
drop_own() {
  OUT=$(git stash drop "$1") || return 1
  printf '%s\n' "$OUT"
  GONE=$(grep -oE '[0-9a-f]{40,64}' <<<"$OUT") || return 1
  case "$GONE" in
    "$SHA") return 0 ;;          # ours was removed
    *[!0-9a-f]*) return 1 ;;     # more than one id: cannot tell which
  esac
  git stash store -m "$(git log -1 --format=%s "$GONE")" "$GONE" &&
    grep -qx "$GONE" <<<"$(git stash list --format='%H')" &&
    echo "PUT BACK $GONE, which is not this run's entry $SHA"
}
[ "$(git rev-parse HEAD)" = "$(git rev-parse "$SHA^1")" ] &&
  git stash apply --index "$SHA" &&
  git diff --quiet "$SHA" -- && git diff --cached --quiet "$SHA^2" -- && untracked_ok &&
  SEL=$(git stash list --format='%gd %H' | awk -v s="$SHA" '$2 == s { print $1 }') &&
  drop_own "$SEL"
```

The last command of block 3 is one chain, so the drop is reached only after the tracked files, the index and the untracked files all match the entry by path, content and mode. A non-zero exit leads to row 10 with the entry kept, including when the branch gained commits since the stash. If the checkout was on a detached commit, "original branch" means that commit.

Another session can add or remove entries between the lookup and the drop, so the selector may name someone else's entry by then. The run always reads the removed commit from the output of `git stash drop` and compares it with its own. That its own entry is no longer listed proves nothing, because another session may have removed it. If the commits differ, the run puts the other entry back under its original message, so its owner can still find it by tag, and checks that the entry is listed again.

- **Put back and listed**: the run does not try to drop again and continues, because its files are already restored. The report names both commits. If this run's entry is still listed, the report says that it is a leftover whose work is already restored, and gives the commands to find and drop it. If it is no longer listed, the report says that another session removed it.
- **Not put back**: row 10 applies. The stop report names the other entry's commit, its message and the `git stash store` command that recovers it, and says that this run's own files are restored.
- **Removed commit not readable**: row 10 applies. The stop report quotes the output of `git stash drop` as printed, says that the removed entry could not be identified and may belong to another session, and says that this run's own files are restored.
- **Nothing dropped**: when the drop itself fails, for example because this run's entry is already gone, row 10 applies. The stop report says that this run's own files are restored.

Known limit: a file that was staged as new and then deleted from the checkout comes back as present, because git does not record that deletion in the entry.

---

## Layer-by-Layer Changes

### Workflow protocols

- [ ] `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` (G1–G4)
  - Add `### Uncommitted work and stash rule` in Step 2, right after "Pre-dispatch branch check". It holds everything in the section above. The command blocks declare the `bash-zsh` shell contract.
  - "When not in batch dispatch" (Step 3): worktree creation stays optional for direct single-item runs, except where row 5 requires it. A row 5 run has no manifest, so it uses the section's existing suggested worktree path.
  - Same place: say what a row 2 or row 5 run passes to stage agents: the worktree path, expected branch, artifact repo root, approved base, mutation classification and `isolation: "worktree"`, plus the instruction that the branch already exists, so branching steps and the main-tree return do not apply. The run does not set `BATCH_CONTEXT=true`, which also controls batch reporting. A row 7 run passes the "restore is owed by the runner" instruction instead.
  - Main-tree check before worktree removal (Step 3): in a row 2 or row 5 run, the original checkout is expected to be on another branch, dirty, or both, and may change while its owner works. The four-case handling does not apply. The run only confirms that the original checkout is not on this item's branch, and never corrects it.
  - Resume Rules (Step 5): point to the interrupted-run rule.
  - Work Item Runner Summary (Step 6): state the order at the end of a run, and add one `Stash:` line with these forms: `none`; `restored <commit> on <branch>`; `restored <commit> on <branch>, entry left in place`; `not created, <reason>`; `NOT RESTORED <commit> from <branch>, <recovery command>`.
- [ ] `docs/workflow/development-workflow/protocols/03-implement-development-protocol.md` (G4): next to the existing isolation paragraph, add a short paragraph that applies to every path: before a branching step in a checkout with uncommitted changes, follow the canonical section; never stash outside it.

### Agent and skill copies

In all six files, edit the main-tree return rule as a whole (G2–G4), not only its stash clause, because the opening condition and the switch and verify steps would otherwise contradict rows 5, 8 and 9. After the edit, each copy says the same things:

1. The rule applies when the run works in the main checkout. A run in its own worktree skips it, whether or not `BATCH_CONTEXT` is present.
2. Commit own work by explicit path, then switch to the integration branch and verify, as today.
3. The exceptions are in the canonical section, linked by its anchor: when changes that are not own remain, do not switch; when this run owes a restore, restore and end on the original branch.
4. A stage agent told that the runner owes the restore stays on the item branch and returns.

- [ ] `.claude/agents/item-orchestrator.md`
- [ ] `.cursor/agents/item-orchestrator.md`
- [ ] `.codex/skills/workflow-item-orchestrator/SKILL.md`
- [ ] `.claude/agents/developer.md`
- [ ] `.cursor/agents/developer.md`
- [ ] `.codex/skills/workflow-implementer/SKILL.md`

The three item-orchestrator files also get one sentence for the start of the run (G1), since that is when the reported stash was made: uncommitted changes that are not this run's own mean a separate worktree, per the canonical section.

### Outcome at each consumer of the return rule

S2 is the consumer search. The rule is read in order: isolation context first, then the branch switch.

| Consumer | Batch run | Clean checkout | Someone else's changes, worktree used | Someone else's changes, stash used |
| --- | --- | --- | --- | --- |
| Three item-orchestrator files | Unchanged (row 1) | Unchanged (row 3) | Works in the worktree; no main-tree return | Creates the entry, runs the self-check, restores, ends on the original branch |
| Three developer and implementer files, dispatched by a runner | Unchanged (row 1) | Unchanged (row 3) | Receives the worktree; no main-tree return | Stays on the item branch and returns; does not restore |
| The same three files, invoked directly | Not applicable | Unchanged (row 3) | Applies the table itself through Protocol 03 | Creates and restores the entry before returning to the caller |

### Tests

- [ ] `scripts/development-workflow/tests/test-stash-guidance.sh` (new), described next.

---

## Testing Strategy

**Test types**: one shell test suite, and the smoke runbook.

**Coverage intent**

1. **Copies agree**: each of the six copies and Protocol 03 links the canonical anchor, the anchor exists in Protocol 91, and none of the six still offers a stash as an alternative to committing. Fixed-string checks are enough; no parser is needed. The check must fail when run against the text at `f719feb2`.
2. **The documented commands work**: the suite extracts the command blocks from Protocol 91 and runs them in disposable repositories, as `test-worktree-recipe.sh` does for the worktree recipe. Classes to cover:
   - staged, unstaged and untracked changes come back identical after a branch switch in between;
   - an entry added later by another worktree survives, and an item whose number contains this one's is not matched;
   - a clean tree yields no entry, and unmerged paths make the stash fail;
   - a failed switch, or a checkout that is not clean after the stash, is followed by a complete restore;
   - a restore blocked by an untracked file, or by a branch that moved, exits non-zero and keeps the entry;
   - a changed or missing untracked file is detected before the drop;
   - a drop that removed another entry puts it back with its message, and exits non-zero when that fails;
   - the same holds when another session removes this run's entry between the lookup and the drop, so that the selector names someone else's entry and this run's entry is no longer listed: the other entry must be back in the list;
   - a drop whose output holds no commit id, or more than one, exits non-zero;
   - a normal restore and both races work when git prints another language;
   - a branch already checked out in a worktree makes `git worktree add` fail, which is row 2 and not a reason to stash.
3. **CI selects the suite**: a `# covers:` line for each of the eight guidance files.

This volume is proportionate: the commands handle work the run does not own, and each class matches a way to lose, misplace or hide it.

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
- Protocols 01 and 02, which also switch branches in the main checkout. A runner applies the table before it dispatches them; running them by hand is not covered.
- Enforcing the rule with a script or hook.

## Open question

**Should agents lose the stash fallback altogether?** A commenter on the issue (2026-12-22) proposes removing it and also removing the `git stash` pre-approval from `.claude/settings.json`, because the stash list is shared between worktrees. This is a suggestion, not a maintainer decision, and the plan does not adopt it: it keeps the fallback decided on 2026-12-02 and restores by commit id, which addresses the shared-list hazard. If the maintainer prefers removal, rows 9 and 10 and the stash commands go away, and row 7 becomes a stop like row 6.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| Copies drift apart again | Med | Med | One canonical section, short pointers, and the consistency test |
| A stash hides files that a live session is still editing | Low | High | Allowed only when no worktree can be used; the start of the run is the only point where it can happen |
| A runner treats someone else's changes as its own | Low | High | Unknown origin counts as not own; own work is committed by explicit path |
| An existing wording test breaks | Med | Low | Run the selected suites before opening the pull request |

---

## Reversal

Reverting the implementation pull request restores the previous guidance in full; it changes no data, configuration or script behavior. Runs already in progress keep the text they loaded. A stash entry created under the new rule outlives a revert, so before reverting, run `git stash list` once per clone and restore any `adf-stash/` entry by hand. Repositories that already synced the template need the same revert through their next sync.

---

## Implementation Order

1. Write the new test suite and confirm it fails on the current text.
2. Add the canonical section to Protocol 91, then its related edits.
3. Add the paragraph to Protocol 03.
4. Update the six agent and skill copies.
5. Run the new suite, the selected existing suites and `test-no-pipe-fed-quiet-grep.sh`, which reads the shell blocks of the workflow documents; confirm all pass.
6. Run the shell snippet linter: `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`.
7. Repeat search S1 and confirm that the only text allowing an agent to stash is the canonical section, apart from the `.claude/settings.json` entry.
8. Follow the smoke runbook.
9. Add `changelog.d/1451.changed.stash-restore-guidance.md`:

   ```markdown
   - **Agents no longer leave another item's work in a stash** (#1451): when the checkout holds changes that are not its own, a runner now works in a separate worktree. If it has to stash, it restores that exact entry before finishing, or stops and asks.
   ```
