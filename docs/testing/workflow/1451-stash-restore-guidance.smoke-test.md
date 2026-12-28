# Smoke Test Runbook: Stash guidance for another item's uncommitted work

**Feature**: Stash guidance for another item's uncommitted work (#1451)
**Plan**: [implementation plan](../../specs/developments/20261228125703_1451-stash-restore-guidance/2_1451-stash-restore-guidance_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

G1–G3 are the goals listed in the plan. "The table" is the decision table in Protocol 91, "Uncommitted work rule".

---

## Prerequisites

- [ ] A checkout of the implementation branch
- [ ] git and bash
- [ ] An empty scratch directory outside any repository you care about

Never run Steps 3 to 6 in a real checkout: they create branches and leave uncommitted changes.

---

## Smoke Test Steps

### Step 1: The automated suite passes

**Maps to**: G3

1. Run `bash scripts/development-workflow/tests/test-stash-guidance.sh`.

**Expected result**: every check reports PASS and the command exits 0.

### Step 2: The copies agree

**Maps to**: G2, G3

1. Run `git grep -niE 'stash' -- .claude/agents .cursor/agents .codex/skills docs/workflow/development-workflow/protocols`.
2. Open each main-tree return rule in the results.

**Expected result**: the six copies say the same things: skip the rule in an own worktree, commit own work and switch, and stop and ask when changes that are not own remain. They link to the canonical section. None offers a stash. The passages that forbid stashing after a suspected leak are unchanged.

### Step 3: A separate worktree leaves the other item's work alone

**Maps to**: G1

1. In the scratch directory, create a repository with a local bare `origin` that has its `develop` branch. Its first commit includes a `.gitignore` with the line `.claude/worktrees/`, so that the new worktree does not show up as an untracked file.
2. Check out a branch `feature/1-other`. Modify a tracked file, stage a new file and leave another file untracked. Save the output of `git status --porcelain`.
3. Acting as the runner for a second item, read the table and carry out the matching row. Then add a file for the second item, as a stage agent would, following the write rules.
4. Read what the guidance tells the runner to pass to an agent that fixes review findings.

**Expected result**: row 5 matches. The second item has its own worktree, `git stash list` is empty, and the first checkout is on the same branch with the same status output. The added file is inside the new worktree. The guidance gives the fixing agent the worktree path and tells it to write only there.

### Step 4: No worktree can be used, so the run stops

**Maps to**: G2

1. Start from the state of Step 3, item 2. Assume the human required this checkout, so no separate worktree can be used.
2. Acting as the runner for the second item, read the table and carry out the matching row.

**Expected result**: row 6 matches. The guidance leads to a stop with `unclear_requirements` and a final state of "waiting on human decision". The report names the item, the checkout and its branch, the affected paths and why no worktree can be used, and asks how to proceed. The checkout has the same branch and status output as before, and `git stash list` is empty.

### Step 5: Changes that are not own at the end of a run

**Maps to**: G2

1. In a new repository like the one in Step 3, item 1, create a branch for the second item, and commit a file on it. Then modify a tracked file, as if another session had done it.
2. Acting as the runner for the second item, follow the table for the return.

**Expected result**: row 7 matches. The run stays on the item's branch, leaves the modified file as it is, creates no stash, and stops and asks. It does not print a "ready" summary.

### Step 6: A resumed run finds its own worktree

**Maps to**: G1

1. Repeat Step 3, then start over as a new session for the second item in the first checkout.

**Expected result**: row 2 matches. The run continues in the existing worktree, creates no stash, and leaves the first checkout as it was.

### Last Step: Clean up

- Delete the scratch directory you created.

---

## Assertions Checklist

- [ ] G1: another item's uncommitted work leads to a separate worktree
- [ ] G2: when no separate worktree can be used, the run stops and asks, and never stashes
- [ ] G3: Protocol 91 holds the rule, and Protocol 03 and the six copies point to it consistently

---

## Known Limitations

- Steps 3 to 6 check that the guidance leads a reader to the right action. They do not prove that a given model follows it.
