# Smoke Test Runbook: Remove the Dead Verification Path

**Feature**: the reviewer loop has no verification path (#2238)
**Spec**: [spec](../../specs/developments/20261228162500_2238-remove-dead-verification-path/1_2238-remove-dead-verification-path_specs.md)
**Plan**: [implementation plan](../../specs/developments/20261228162500_2238-remove-dead-verification-path/2_2238-remove-dead-verification-path_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

## Prerequisites

- [ ] A clean checkout of the implementation branch, with Bash, Python 3, jq and git
- [ ] Every command runs from the root of the checkout

All steps are local. They use synthetic data, no reviewer and no GitHub write.

## Test Data

The suites create their own fixtures. Step 2 uses the fabricated texts in its commands.

## Smoke Test Steps

### Step 1: The removed names are gone

**Maps to**: AC1

<!-- workflow-shell-contract: bash-zsh -->
```bash
git grep -nE 'verification_only|verification_pending|verification_request_id|LOCAL_AI_REVIEWER_VERIFICATION_REQUEST_ID|review_evidence_verification|evidence_verification|EVIDENCE_VERIFICATION_JSON|evidence_verifier|EVIDENCE_VERIFIER|EVIDENCE_REVIEW_FAILED_HEAD|VERIFICATION_LOCAL_REVIEWER_STATE|workflow_review_evidence_ledger_proof|_pr_agent_local_pending|_pr_agent_verification_dead_end|pr_agent_verification_requires_local_reviewer' \
  -- . ':!docs/specs/developments' ':!CHANGELOG.md' ':!changelog.d' \
  ':!docs/testing/workflow/2238-remove-dead-verification-path.smoke-test.md'
```

**Expected result**: every line is in `scripts/development-workflow/tests/` and belongs to a test that proves BR5, BR7, BR8 or BR9.

### Step 2: The classifier gives the same verdicts

**Maps to**: AC4

<!-- workflow-shell-contract: bash-zsh -->
```bash
printf '### No major issues detected\n' |
  bash scripts/development-workflow/apply-readiness-labels.sh --inspect-pr-agent
printf '### No major issues detected\n### Verification status: pending\n' |
  bash scripts/development-workflow/apply-readiness-labels.sh --inspect-pr-agent
```

**Expected result**: `{"verdict": "clean"}` and `{"verdict": "escalate"}`, with no other field.

### Step 3: The loop, readiness and the local reviewer behave as before

**Maps to**: AC5 to AC12, AC14, AC15

These suites are independent. Several can run at the same time, except the last one: it runs alone, because its cases can fail under load.

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash scripts/development-workflow/tests/test-review-evidence-context.sh
bash scripts/development-workflow/tests/test-pr-review-loop-pr-agent-coderabbit.sh
bash scripts/development-workflow/tests/test-pr-review-loop-staged-gates.sh
bash scripts/development-workflow/tests/test-apply-readiness-labels.sh
bash scripts/development-workflow/tests/test-local-ai-reviewer.sh
bash scripts/development-workflow/tests/test-local-ai-reviewer-pr-review-loop-dispatch.sh
bash scripts/development-workflow/tests/test-local-claude-review-command.sh
bash scripts/development-workflow/tests/test-local-codex-review-command.sh
bash scripts/development-workflow/tests/test-local-http-review-command.sh
bash scripts/development-workflow/tests/test-local-finding-deferral.sh
bash scripts/development-workflow/tests/test-pr-agent-inline-code.sh
bash scripts/development-workflow/tests/test-pr-review-loop-human-override.sh
bash scripts/development-workflow/tests/test-pr-review-loop-finding-deferral.sh
```

**Expected result**: each one exits 0. The pull request also shows the two-revision comparison of the plan: on the base code, only the tests named `2238_removed_` fail.

### Step 4: The documentation describes what the workflow does

**Maps to**: AC13

1. Read "Published evidence and verification" in Protocol 93, "Ticket-analysis exception" in the PR-Agent guide, and the prompt and output sections of the local reviewer guide.
2. Run `bash scripts/development-workflow/pr-review-loop.sh --help` and `bash scripts/development-workflow/local-ai-reviewer.sh --help`. Both print the help and exit 2, as before this item.
3. Read the runbooks of #2061, #2064, #2070 and #2344.

**Expected result**: a request inside the validated ticket analysis is informational and any other one escalates to a human. No text describes a proof record, a pending verification or a latent path.

### Last Step: Record results

Record the commit, the commands and PASS or FAIL per step in the pull request.

## Assertions Checklist

- [ ] AC1: removed names appear only where the spec allows
- [ ] AC4: classifier verdicts unchanged
- [ ] AC5 to AC12, AC14, AC15: suites pass, and the two-revision comparison is recorded
- [ ] AC13: documentation and help agree with the behavior
- [ ] AC2, AC3: the pull request has the classification list, with no open Undetermined piece

## Seed Data

None.
