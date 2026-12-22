# Smoke Test Runbook: `feat/` branch consumers

**Feature**: `feat/` behaves like `feature/` in workflow scripts (#2146)
**Spec**: none (Refactor)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

## Prerequisites

- [ ] A clone of this repository on the implementation branch

## Test Data

| Item | Value |
| --- | --- |
| Local test branch | `feat/999999-smoke` (delete afterwards) |

## Smoke Test Steps

### Step 1: Router accepts the branch

1. Run `git branch feat/999999-smoke`.
2. Run `bash scripts/development-workflow/run-work-router.sh feat/999999-smoke`.

**Expected result**: the token is classified as a branch, not rejected.

### Step 2: State discovery lists it

1. Run `bash scripts/development-workflow/discover-workflow-state.sh`.

**Expected result**: the branch appears under `workflow branches`.

### Step 3: Clean up

1. Run `git branch -D feat/999999-smoke`.
