# Testing Best Practices

## Testing Strategy

The testing strategy for this project — tools, tiers, when each runs, and how they relate — belongs in:

> `docs/project/3-software-architecture.md` → **Testing Strategy** section

Define it there during project setup. This file covers principles and conventions that apply regardless of which tier or tool you are working with.

## General Principles

- **Test behavior, not implementation** — tests should break when the behavior changes, not when the code is refactored
- **Readable tests are as important as readable code** — a test is documentation
- **One assertion per test** when possible — makes failures easier to diagnose
- **Tests must be deterministic** — a test that sometimes passes and sometimes fails is worse than no test
- **Don't delete tests to make the build pass** — fix the root cause

## What to Test

### Always test:

- Business logic and domain rules
- Edge cases (empty lists, null values, boundary conditions)
- Error handling paths (what happens when a dependency fails)

### Test selectively:

- Integration with external services (use mocks/stubs at the boundary)
- UI components (test interaction, not styling)

### Don't over-test:

- Simple getters/setters with no logic
- Framework code or third-party library internals
- Implementation details that may change during refactoring

## Smoke Tests

Smoke tests validate key user journeys in a running environment. They are defined in runbooks:

```
docs/testing/[app-or-section]/[feature-slug].smoke-test.md
```

See the [smoke test runbook template](../workflow/development-workflow/templates/smoke-test-runbook-template.md) for the standard format, and [docs/testing/README.md](../testing/README.md) for how to execute them in this repo.

Smoke tests should be run:

- Before every release
- After deploying to staging
- When investigating a reported production issue

The recommended approach is a **two-tier execution model**: a committed automated test suite (preferred) with ad-hoc scripts as a fallback when no spec exists yet. See `docs/project/3-software-architecture.md` → Testing Strategy.

## Filter-Schema Canary Tests

Any PR that adds a new filter parameter to a tool schema (Zod, JSON Schema, Joi, Pydantic, OpenAPI, or any equivalent contract-declaration mechanism) **must include a canary test** for each added filter before it may be merged.

**What a canary test must do**:

1. Call the tool with the new filter set to a value that narrows or alters the result set.
2. Call the tool again with the filter absent or set to a meaningfully different value.
3. Assert that the two result sets differ.

**Why**: A filter added to a schema is accepted by the API but may not be wired to the query builder's WHERE clause. Without a canary test, this silent no-op reaches production undetected.

**Exemption**: Modifying or removing an existing filter parameter without changing the schema contract does not trigger the canary obligation, though confirming existing tests still pass is encouraged.

**Framework-agnostic**: The requirement is satisfied regardless of language or test framework. The substance — two invocations, differing results — is what matters.

## Planted-Violation Proofs

Any PR that adds or materially modifies an automated check, guard, lint rule, or CI job **must prove it catches the violation it targets** before it may be merged. This mirrors and generalizes the Filter-Schema Canary Test requirement above beyond filter parameters.

**What a planted-violation proof must do**:

1. Plant the violation the check is meant to catch at a concrete file and line (a real or minimal representative example).
2. Run the check and show it fails against the planted violation, citing the file and line.
3. Remove the violation and run the check again, showing it now passes.

**Why**: A check that is declared but never exercised against a real failure case can silently do nothing — passing every PR by coincidence rather than by validation. Proving both directions (fails-when-present, passes-when-absent) is the only way to confirm a control actually works. This discipline traced multiple real defects during framework hardening work, including a base-10 parsing bug and destructive reset logic that a description-only review pass missed.

**Exemption**: Pure refactors of already-proven validation logic, with no behavior change, are exempt from re-proof; state the exemption rationale in the PR.

**Trigger- or gate-only changes**: some changes alter only *when* an existing check runs — its event types, `paths:` / `paths-ignore:` or branch filters, or a job-level `if:` — and touch no step, command, or assertion of the check. Such a change has no failing state: the gated job either runs or is skipped. The check's validation logic keeps its existing proof, and no failing-check run is required. Prove the new gate instead:

1. Show a live run where the gate must let the check run, and it runs.
2. Show a live run where the gate must skip the check, and it is skipped.
3. Hold everything else equal between the two runs and vary only the input the gate keys on: the pull request state or event for an event-type or job-level `if:` gate (the same plant in both runs), the changed path for a `paths:` / `paths-ignore:` filter (one plant the filter selects, one it does not), or the target branch for a branch filter. For example, a draft-only gate uses one file under a path the workflow's `paths:` filter selects, with the pull request first ready for review and then in draft.
4. Cite each gate location (file and line) and the run IDs in the PR. When a workflow-level filter (event or activity types, `paths:` / `paths-ignore:`, branch filters) must skip the check, GitHub creates no workflow run, so that direction has no run ID. Identify it instead by its commit SHA, event and, for an activity-type filter, the activity (for example a push while the pull request is a draft), and cite one run listing of that workflow file that covers both directions — it shows the run cited for the other direction and no run for the skip (for example `gh run list --workflow <file> --branch <head-branch>`, without `--branch` when the directions use different branches). A listing that does not also show the other direction's run, such as one for a wrong workflow file or branch or for a disabled workflow, does not prove the skip. A job-level `if:` skip still creates a run, so both of its directions cite run IDs.

Reviewers recognise the case from the diff: for the check concerned it touches only trigger keys (`on:` event types, `paths:` / `paths-ignore:`, branch filters) and job-level `if:` keys, and no `run:`, `uses:`, or step `name:` / `with:`. If the diff also changes a step, command, or assertion, the full planted-violation proof above applies. The variant changes only the form of the evidence; whether the check may be skipped where it now skips is still reviewed on its merits.

See `REVIEW.md` → Code Review Checklist → Pass 2 → "PRs that add or modify an automated check, guard, lint rule, or CI job" for the reviewer-facing enforcement of this rule.

For a worked instance of this rule — a regex-based key-extraction scanner, its full edge-case table, and a named dynamic-key concatenation gap (`t('x.' + k)`) that a naive first version missed and a fix closed with documented regression cases — see [Key-extraction scanner and the dynamic-key pitfall](https://github.com/lhpaul/ai-dev-framework-template/blob/main/docs/best-practices/stack/i18n.md#key-extraction-scanner-and-the-dynamic-key-pitfall) in the template's i18n guide. The link points to the template because `docs/best-practices/stack/` is project-specific and is not synced to other repositories.

## Live-Validate New or Changed GraphQL Queries

Any PR that adds or changes a `gh api graphql` query literal under `scripts/`
must run that query live against a real GitHub repository or PR at least once
before the PR is trusted on a green mocked suite alone.

**Why**: `gh` is mocked in this repo's workflow test harnesses under
`scripts/development-workflow/tests/` (for example
`test-apply-readiness-labels.sh`), and a mocked `gh` accepts any query
text — well-formed or not. #1828 shipped a query with one extra closing brace
in `apply-readiness-labels.sh`; the mocked suite stayed green while GitHub
rejected the query on every real call, escalating
`codex-occupancy-timeline-fetch-failed` on every `codex-github` PR. Neither the
tests nor the code review for the PR that introduced it caught this, because
nothing in the loop ever sent the query to GitHub.

**What "live-validate" means**: exercise the calling script's normal code path
against a real PR or repository (a draft PR in a scratch repo is sufficient),
or invoke the query directly, e.g. `gh api graphql -f query='...' -f
owner=<owner> -f repo=<repo> ...`, and confirm GitHub returns data rather than
a GraphQL parse or validation error. A delimiter-balance lint (see
`scripts/lint/lint-graphql-query-literals.py`) is necessary but not
sufficient — it proves the literal's braces/brackets/parens are well-nested,
not that the query matches GitHub's current schema (field names, argument
types, and deprecations all pass a delimiter check while still being rejected
live).

**Exemption**: a change that only reformats or re-indents an existing,
already-validated query (no field, argument, or structural change) does not
require re-validation.

## Test-Scope Proportionality

When the test scaffolding you ship (fixture manifests, proof-cycle lists, case
tables, scenario enumerations) removes at least one item the plan projected
(an addition-only delta does not trigger this; a net-even or net-larger swap
that drops a projected item does): if the plan marked that enumeration with
the exact literal `**Binding enumeration**`, restore the listed item, or
obtain a human decision to amend the plan, before opening the PR — a
deviation record cannot authorize removing a binding item, regardless of
whether the substitution is coverage-equivalent. Otherwise, when the
deviation is coverage-equivalent, write a `## Test-Scope Deviation Record` in
the PR description before opening the PR: which plan enumeration was
reduced, what was delivered instead, the coverage classes retained and which
tests exercise them, the coverage argument, and residual risk accepted (or
"None identified"). A plan enumeration is indicative by default and binds
only when marked with that exact literal; a delta that changes observable
behavior or drops acceptance-criterion coverage is unaffected by this rule
and stays governed by Pass 1's unchanged spec/plan compliance check
regardless of test counts.

See `docs/workflow/development-workflow/test-scope-proportionality.md` for the
full rule, the Gate A / Gate B decision matrices, and a worked example, and
`REVIEW.md` → Code Review Checklist → Pass 1 for the reviewer-facing
enforcement of this rule.

## Test Data and Seed Data

- Tests that require data should use deterministic seed data, not random values
- Seed data should cover all scenarios, roles, and statuses (see `docs/project/4-database-model.md`)
- Never use production data in tests

### E2E Fixture Contract

When this repository has a committed, non-placeholder E2E/functional test suite (i.e., `docs/testing/README.md` Section 2's committed-spec path is filled in and the E2E CI job runs real tests, not a template placeholder), every feature PR extends the suite's seed/fixture data with that feature's edge cases in the same PR — keeping the functional suite able to reach the new states the feature introduces.

The fixture's initial state must be **deterministic and versioned**: rebuilding it from the same seed inputs produces a byte-identical result, and the fixture change ships in the same PR as the code change it supports (not a manual, undocumented data edit).

**Not applicable** when no committed E2E suite exists yet (e.g., this template's placeholder `E2E regression (placeholder)` CI job, before a real suite replaces it) — record the not-applicable rationale explicitly rather than silently skipping the check. Once a real suite exists, this requirement is active: extend the fixture in the same PR rather than silently skipping fixture work.

See `REVIEW.md` → Code Review Checklist → Pass 2 → "PRs that add a feature (when a committed E2E suite exists)" for the reviewer-facing enforcement of this rule.

## Running Tests

```bash
# Run all tests
[command]

# Run a specific test file
[command path/to/test]

# Run tests in watch mode
[command --watch]
```

## CI Integration

All tests run automatically on every pull request. A PR cannot be merged if:

- Any test fails
- Test coverage drops below the configured threshold (if applicable)
