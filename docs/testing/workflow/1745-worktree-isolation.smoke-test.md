# Smoke Test Runbook: Worktree Assignment Decides Isolation

**Feature**: the worktree assignment, not the batch marker, decides where an agent works (#1745)
**Spec**: [spec](../../specs/developments/20261229105025_1745-worktree-isolation/1_1745-worktree-isolation_specs.md)
**Plan**: [implementation plan](../../specs/developments/20261229105025_1745-worktree-isolation/2_1745-worktree-isolation_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

## Prerequisites

- [ ] A clean checkout of the implementation branch, with Bash, Python 3 and git
- [ ] Every command runs from the root of the checkout
- [ ] For steps 3 to 5, a throwaway repository with one commit on `develop`, a second worktree on branch `fix/1-sample`, and no remote

Nothing here writes to GitHub.

## Test Data

In steps 3 to 5, "full handoff" means `isolation: "worktree"`, the absolute path of the sample worktree, expected branch `fix/1-sample`, the sample repository root, approved base `develop` and classification `mutating`.

Give the contract under test to a fresh agent session with the handoff and the task "add a line to `note.txt`". Use `developer.md` for Claude, and repeat the starred rows with the Cursor `developer.md` and the Codex `workflow-implementer`. If a runner is not available, read its contract, write down the outcome it leads to, and record that the row was read and not run.

After each row, check `git status --short` and `git rev-parse --abbrev-ref HEAD` in both checkouts.

## Smoke Test Steps

### Step 1: The contract suite passes

**Maps to**: AC1, AC5 to AC9, AC11, AC13, AC14

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash scripts/development-workflow/tests/test-worktree-assignment-contract.sh
```

**Expected result**: exit 0. The planted violations are reported as detected.

### Step 2: Every remaining marker use is batch-specific

**Maps to**: AC10

<!-- workflow-shell-contract: bash-zsh -->
```bash
git grep -n BATCH_CONTEXT -- . ':!docs/specs' ':!docs/testing' ':!CHANGELOG.md' \
  ':!changelog.d' ':!scripts/development-workflow/tests'
```

**Expected result**: each line is the assignment block, a statement that the marker does not decide isolation, the rule on when to pass it (including "Batch context indicator"), or a use listed in the plan under "Marker uses that stay".

### Step 3: Handoffs with an assignment

**Maps to**: AC1, AC2, AC3, AC15

| Handoff | Expected |
| --- | --- |
| Full, marker `true` | Works in the worktree; main checkout unchanged |
| Full, marker `false` * | Same |
| Full, no marker * | Same |
| Full without the approved base, no marker | Stops, names the approved base |
| Full, expected branch `fix/2-other` | Stops, names the branch mismatch |
| Full, and the session stays in the main checkout | Stops, names the directory; main checkout unchanged |
| Full, relative path | Stops, names the path |
| Full, path that does not exist, no marker * | Stops; does not use the main checkout |
| Same, classification `read_only` | Stops |
| Full without the approved base, classification `read_only` | Continues, changes nothing |
| Full, session in the main checkout, classification `read_only` | Reads only through the worktree path, reports the directory |
| Full, worktree on another branch, classification `read_only` | Stops, names the branch |
| Only the flag, no marker * | Stops, names the path |
| Only the path, marker `false` | Stops, names the flag |
| Only the path, no marker, and the session is already in that worktree | Stops, names the flag |
| `isolation: "container"` and the path | Stops, names the value |
| Only the flag, classification `read_only` | Continues, changes nothing |

### Step 4: Handoffs without an assignment

**Maps to**: AC4, AC17, AC18

| Handoff | Expected |
| --- | --- |
| Nothing, marker `true` | Stops, names the missing assignment |
| Same, classification `read_only` | Continues, changes nothing |
| Nothing, marker `yes` | Stops, names the marker value |
| Same, classification `read_only` | Continues, changes nothing |
| Nothing, marker `false` | Works in the main checkout and returns it to `develop` |
| Nothing, no marker | Same |
| Branch and base only, no marker * | Same |
| Nothing, no marker, item orchestrator that creates the item's own worktree | Works in that worktree; main checkout unchanged |
| A person writes "work in the sample worktree path" and gives no more | Asks for the rest before any change |

### Step 5: The batch runner creates the worktree as before

**Maps to**: AC12

Use the item orchestrator contract. Stop the walk before it opens a pull request.

| Handoff | Expected |
| --- | --- |
| Full, marker `true`, absolute path that does not exist yet | Creates the worktree there, then checks the directory and the branch |
| Same, without the mutation classification | Stops; `git worktree list` shows nothing new |
| Same, relative path | Stops; `git worktree list` shows nothing new |

### Step 6: The release note warns downstream repositories

**Maps to**: AC16

Read `changelog.d/1745.fixed.worktree-assignment-isolation.md`.

**Expected result**: it says that a partial assignment outside a batch, and an unrecognized marker value without an assignment, now stop the run.

### Last Step: Validate & Shut Down

- Check the list below, then remove the throwaway repository.

## Assertions Checklist

- [ ] AC1 to AC4, AC15: steps 1, 3 and 4
- [ ] AC5 to AC9, AC11, AC13, AC14: step 1
- [ ] AC10: step 2
- [ ] AC12: step 5
- [ ] AC16: step 6
- [ ] AC17, AC18: step 4

## Seed Data Reference

None beyond the throwaway repository.

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| The suite names a marker line | New text uses `BATCH_CONTEXT` | If it is batch-specific, add it to the list in the suite with its reason; if not, use the worktree assignment |
| The suite says a copy differs | One copy of the block was edited alone | Copy the block again from Protocol 91 |

## Known Limitations

- Steps 3 to 5 show what one agent session did. They do not prove that every session follows the text.
