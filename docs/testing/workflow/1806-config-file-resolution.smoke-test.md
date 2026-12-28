# Smoke Test Runbook: Tracker reads follow the target repository's config

**Feature**: `--repo-root` selects the tracker config (#1806)
**Spec**: none (Refactor); see the [implementation plan](../../specs/developments/20261228200407_1806-config-file-resolution/2_1806-config-file-resolution_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

## Prerequisites

- [ ] A clone of this repository on the implementation branch, with `gh` authenticated
- [ ] `GITHUB_PROJECT_NUMBER` and `AI_DEV_WORKFLOW_CONFIG_FILE` are unset

All steps are read-only for GitHub.

## Test Data

Create a disposable target repository whose board number does not exist, so a read of the wrong board is easy to see. Run every step from the root of the clone, in the same shell.

<!-- workflow-shell-contract: bash-zsh -->
```bash
TARGET="$(mktemp -d)"
git -C "$TARGET" init -q
git -C "$TARGET" remote add origin "$(git remote get-url origin)"
printf 'issue_tracker:\n  provider: github_projects\n  project_number: 999999\ntemplate:\n  is_template: true\n' > "$TARGET/.ai-dev-workflow.yaml"
```

## Smoke Test Steps

### Step 1: The read uses the target's config

**Maps to**: brief, gap 2 (Type read)

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash -c 'source scripts/development-workflow/workflow-lib.sh; get_tracker_type_for_issue 1806'
bash -c 'source scripts/development-workflow/workflow-lib.sh; get_tracker_type_for_issue 1806 "$1"' _ "$TARGET/.ai-dev-workflow.yaml"
```

**Expected result**: the first command prints `Refactor`. The second prints no Type, because board 999999 does not exist.

### Step 2: The consumer lookup uses the target's config

**Maps to**: brief, gap 1 (consumer-mode list)

<!-- workflow-shell-contract: bash-zsh -->
```bash
printf 'issue_tracker:\n  provider: github_projects\n  project_number: 999999\n' > "$TARGET/.ai-dev-workflow.yaml"
bash scripts/development-workflow/list_open_framework_items.sh --repo-root "$TARGET"
```

**Expected result**: `FRAMEWORK_ITEMS_JSON=[]`, with a warning that the GitHub Project items could not be listed. Before the change there is no such warning, because this repository's board is read.

### Step 3: State discovery names the target's provider

**Maps to**: plan, Call sites

<!-- workflow-shell-contract: bash-zsh -->
```bash
printf 'issue_tracker:\n  provider: linear\n' > "$TARGET/.ai-dev-workflow.yaml"
bash scripts/development-workflow/discover-workflow-state.sh --repo-root "$TARGET"
```

**Expected result**: the issue tracker section says `Provider: linear`.

### Step 4: Runs without `--repo-root` are unchanged

**Maps to**: brief, no change for existing callers

1. Run `bash scripts/development-workflow/discover-workflow-state.sh`.

**Expected result**: the issue tracker section says `Provider: github_projects`.

### Step 5: Clean up

1. Run `echo "$TARGET"`, check that it is the temporary directory, and delete that directory.

## Assertions Checklist

- [ ] An explicit config file selects the board (Step 1)
- [ ] The consumer lookup follows `--repo-root` (Step 2)
- [ ] State discovery follows `--repo-root` (Step 3)
- [ ] Default runs are unchanged (Step 4)
