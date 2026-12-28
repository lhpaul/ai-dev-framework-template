# Smoke Test Runbook: Stash guidance for another item's uncommitted work

**Feature**: Stash guidance for another item's uncommitted work (#1451)
**Plan**: [implementation plan](../../specs/developments/20261228125703_1451-stash-restore-guidance/2_1451-stash-restore-guidance_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

G1–G4 are the goals listed in the plan. "The table" is the decision table in Protocol 91, "Uncommitted work and stash rule".

---

## Prerequisites

- [ ] A checkout of the implementation branch
- [ ] git, bash and zsh
- [ ] An empty scratch directory outside any repository you care about

Never run Steps 3 to 6 in a real checkout: they create and remove stash entries.

---

## Smoke Test Steps

### Step 1: The automated suite passes

**Maps to**: G2, G4

1. Run `bash scripts/development-workflow/tests/test-stash-guidance.sh`.

**Expected result**: every check reports PASS and the command exits 0.

### Step 2: The copies agree

**Maps to**: G3, G4

1. Run `git grep -niE 'stash' -- .claude/agents .cursor/agents .codex/skills docs/workflow/development-workflow/protocols`.
2. Open each main-tree return rule in the results.

**Expected result**: the six copies say the same things: skip the rule in an own worktree, commit own work and switch, follow Protocol 91 for the exceptions, and leave a runner's stash to the runner. They link to the canonical section. None offers a plain "commit or stash". The passages that forbid stashing after a suspected leak are unchanged.

### Step 3: A separate worktree leaves the other item's work alone

**Maps to**: G1

1. In the scratch directory, create a repository with one commit and a local bare `origin` that has its `develop` branch.
2. Check out a branch `feature/1-other`. Modify a tracked file, stage a new file and leave another file untracked. Save the output of `git status --porcelain`.
3. Acting as the runner for a second item, read the table and carry out the matching row.

**Expected result**: row 5 matches. The second item has its own worktree, `git stash list` is empty, and the first checkout is on the same branch with the same status output.

### Step 4: An unavoidable stash comes back

**Maps to**: G2

1. Start from the state of Step 3, item 2. Assume the human required this checkout, so row 7 matches.
2. Run the documented stash commands. Then create a branch for the second item and commit a file.
3. From another worktree of the same repository, modify a file and run `git stash push -m "other session"`.
4. Follow row 9 with the documented restore commands.

**Expected result**: the checkout is back on `feature/1-other` with the saved status output, and `git stash list` shows only `other session`.

### Step 5: A restore that cannot be done stops the run

**Maps to**: G3

1. Repeat Step 4 up to item 2. Record the entry's commit id, then remove that entry with `git stash drop` to simulate its loss.
2. Follow the table for the return.

**Expected result**: the restore cannot find the entry, so row 9 leads to row 10. The guidance leads to a stop with `unclear_requirements`, a final state of "waiting on human decision", and a report naming the item, original branch, paths, commit id, tag and the `git stash store` recovery command. It does not lead to `git stash pop` or to a "ready" summary.

### Step 6: A resumed run finds its own worktree

**Maps to**: G1

1. Repeat Step 3, then start over as a new session for the second item in the first checkout.

**Expected result**: row 2 matches. The run continues in the existing worktree, creates no stash, and leaves the first checkout as it was.

### Last Step: Clean up

- Delete the scratch directory you created.

---

## Assertions Checklist

- [ ] G1: another item's uncommitted work leads to a separate worktree, not a stash
- [ ] G2: an unavoidable stash is restored exactly before the terminal summary
- [ ] G3: a stash that cannot be restored stops the run and asks the human
- [ ] G4: Protocol 91 holds the rule, and Protocol 03 and the six copies point to it consistently

---

## Known Limitations

- Steps 3 to 6 check that the guidance leads a reader to the right action. They do not prove that a given model follows it.
