# Shared Bounded Run Prelude

Read-only helpers that unify scope resolution, repository guardrails snapshot,
and policy/checkpoint recommendation for **`/run-item`**, **`/run-items`**, and
**`/run-epic`** before any artifact mutation.

Related:

- [`protocols/95-run-epic-protocol.md`](protocols/95-run-epic-protocol.md) — epic bounded runs
- [`protocols/91-orchestrate-work-protocol.md`](protocols/91-orchestrate-work-protocol.md) — single-item control loop (after prelude)
- [`guardrails-enforcement.md`](guardrails-enforcement.md) — effective guardrails layering
- Spec: [`../../specs/developments/20260625150000_1048-orchestration-command-refactor/1_1048-orchestration-command-refactor_specs.md`](../../specs/developments/20260625150000_1048-orchestration-command-refactor/1_1048-orchestration-command-refactor_specs.md)

---

## Scripts

| Script | Purpose |
| ------ | ------- |
| `run-bounded-prelude.sh` | **Primary entry** — scope + guardrails + policy recommender JSON |
| `run-item-scope-resolver.sh` | Resolve one non-epic target to recommender-compatible scope (`scopeSource=item`) |
| `run-epic-scope-resolver.sh` | Epic scope (`scopeSource=epic`); `--items` is an internal-only flag |
| `run-epic-policy-recommender.sh` | Policy, checkpoints, and copy-paste command (shared) |

---

## Usage

**Single item** (issue, branch, PR, development folder, or router token):

```bash
./scripts/development-workflow/run-bounded-prelude.sh \
  --original-command "/run-item 1049" \
  --issue 1049 \
  --delegate-review --may-merge --may-start-backlog true --max-risk medium \
  --json
```

**Epic**:

```bash
./scripts/development-workflow/run-bounded-prelude.sh \
  --original-command "/run-epic issues 1047" \
  --epic 1047 \
  --delegate-review --may-merge --may-start-backlog true --max-risk medium \
  --json
```

**Explicit item list**:

```bash
./scripts/development-workflow/run-bounded-prelude.sh \
  --original-command "/run-items 1049 1050" \
  --items "1049,1050" \
  --delegate-review --may-merge --may-start-backlog true --max-risk medium \
  --json
```

The JSON output includes:

- `scope` — full resolver payload (`groups`, `items`, `baseBranch`, `policy` flags)
- `scope.items[].prEvidenceUnavailable` — `true` when the resolver could not
  complete the item's PR lookup (for example, a rate-limited or failed
  `gh search prs` / `gh pr view` call), or ran none (Linear deferred
  placeholder). Then an empty `pullRequests` list is not proof that no PR
  exists, and callers must treat PR evidence as unavailable. `false` means the
  lookup completed. `pullRequests` keeps its `{open, merged}` shape; a scope
  without the field reads as `false`.
- `scope.baseReason`, `scope.baseWarnings`, and `scope.baseValidation` — the
  selected base branch rationale, visible fallback warnings, and read-only
  remote-branch validation result
- `guardrails` — repository `guardrails` snapshot (`mode`, `backlog_start`)
- `policyRecommendation` — same shape as `run-epic-policy-recommender.sh` alone
- `policyRecommendation.confirmationSummary` — operator-facing summary lines for
  resolved scope, effective policy, field sources, checkpoints, copy-paste
  equivalent, read-only guarantee, and the Protocol 91 invocation binding.
- `policyRecommendation.expectedRisk` — item scope only (`/run-item`): the
  advisory expected merge risk (#1449) as data, with `advisory: true`,
  `outcome` (`within_max_risk`, `exceeds_max_risk`, `unknown`,
  `not_compared`), `outcomeLabel`, `level`, `reasonCode`, `reason`, the
  evidence fields (`evidenceReasonCode`, `evidenceReasonDetail`,
  `evidenceMoved`, `evidenceReason`), `source` (`kind`, `text`, `number`,
  `sha`, `name`, `path`), `ceiling` (`value`, `source`, `text`),
  `maxRiskLine`, `delegatedMerge`, `contributingPaths`,
  `contributingPathsMore`, `mapPointer`, `floorNote` and `lowCeilingHint`.
- `policyRecommendation.confirmationSummary.expectedRiskLines` — item scope
  only: the plain-text lines of the "Expected merge risk" section, which the
  text output prints between the effective policy and the human checkpoints.
  `--epic` and `--items` output has neither field.

---

## Ordering: prelude vs. Cursor dispatch-profile declaration

In a Cursor environment, this shared prelude's read-only scope and policy
resolution (steps below) may complete **before** the dispatch-profile
declaration required by
[`integrations/cursor-dispatch-profiles.md`](integrations/cursor-dispatch-profiles.md).
The declaration itself must still appear **immediately before the first
mutating action** (branch create, file edit that changes tracked artifacts,
tracker mutation, PR open) — the prelude running first does not satisfy or
substitute for it. For `/run-work`, the declaration precedes reporting scan
results, not any mutation, because the scan never mutates. This ordering note
applies only in a Cursor environment; other runners are unaffected.

## Contract

1. **Read-only** — no tracker updates, branches, PRs, merges, or issue closure.
2. **One policy path** — single-item and explicit-list runs use the same
   recommender and checkpoint schema as `/run-epic` (no parallel autonomy
   system).
3. **Always-confirm** — `requiresConfirmation` is always `true`. The orchestrator
   must present `policyRecommendation.confirmationSummary` before any mutation.
   When all autonomy flags were provided explicitly in the invocation command,
   those explicit flags serve as the human's confirmation and the orchestrator
   may proceed immediately after printing the policy summary and recording the
   invocation-scoped confirmation binding. When any flag was inferred, scope is
   ambiguous, or pending checkpoints remain, the orchestrator must stop and wait
   for explicit human acceptance, checkpoint policy input, or re-invocation with
   corrected flags.
4. **Invocation-scoped continuation** — after confirmation, Protocol 91 records
   `RUN_ITEM_POLICY_CONFIRMED=true` with companion resolved-item and normalized
   selected-policy bindings. The binding satisfies only redundant prompts for
   the same item and policy. It never waives new guardrail stops, failed review,
   failed CI, risk violations, missing permissions, destructive-action stops, or
   pending checkpoints.
5. **Acceptance Criteria checkpoint signal** — populated Acceptance Criteria
   sections are normal issue structure and do not create a product checkpoint by
   themselves. Product checkpoints remain recommended for unresolved product
   language, open questions, empty Acceptance Criteria sections, and
   placeholder-only criteria such as `TBD` or `to be defined`.
6. **Data-model checkpoint signal** — incidental issue-body vocabulary such as
   `schema`, `database`, `SQL`, `persistent data`, or `data model` is not enough
   to create a technical checkpoint. Data-model checkpoints require an explicit
   migration/schema label, action-oriented title intent, or migration-specific
   body phrase such as `CREATE TABLE`, `ALTER TABLE`, `new column`, or
   `database migration`. The checkpoint reason must name the exact matched
   signal so the human can see why the checkpoint exists.
7. **Epic-like items** — `run-item-scope-resolver.sh` rejects epic issues; use
   `--epic` instead.
8. **Explicit-list base selection** — `--items` considers only the listed items.
   No integration labels resolve to `develop`. Partial or mixed
   `integration-branch:<slug>` coverage resolves to `develop` with a visible
   warning. A shared label may resolve to `develop-<slug>` only when the current
   repository remote confirms that branch exists; missing or unverifiable
   branches fall back to `develop` with a warning. In workflow-hub mode, product
   implementation base validation is deferred until the product repository is
   selected.
9. **Expected merge risk (advisory, `/run-item` only)** — for item scope, the
   summary adds an "Expected merge risk" section after "Effective policy". The
   prelude predicts the risk of the item's implementation change from the first
   evidence that applies: the single open implementation pull request (its
   changed files at its current head), else the single implementation branch
   with commits ahead of its base (after merged implementation pull requests,
   only follow-up branches ahead of the latest merge point), else the
   implementation plan (open plan pull request first, then the local plan;
   labeled "prediction"). It classifies those paths with the delegated merge
   gate's own rules (built-in categories, the project path risk map, and high
   floors) and compares the result with the implementation merge ceiling: the
   `--max-risk` flag when given, otherwise
   `guardrails.stages.implementation.max_merge_risk`. The outcome is "Within max
   risk", "Exceeds max risk" (naming the flag or guardrail that would raise the
   ceiling), "Unknown" with one reason, or "Not compared" (delegated merge off,
   or the implementation change is already merged). The lookup is read-only: it
   never fetches or updates local refs, and every external call shares a
   deadline of `min(30, budget / 3, budget - elapsed - 5)` seconds of the
   prelude budget; a lookup that runs out reports "evidence lookup timed out".
   In `workflow_hub` mode the prelude selects no product repository, so the
   reason is "product repository not resolved". The section is advisory: it
   never changes `requiresConfirmation`, the confirmation reason, the effective
   policy, the copy-paste equivalent or the invocation binding, never pauses
   the run, and never makes the prelude fail. Gate 5 classifies the real change
   at merge time and stays authoritative; confirming the summary does not waive
   a Gate 5 risk stop. To keep ordinary product files from defaulting to
   `medium`, see
   [Mapping product paths to low](guardrails.md#mapping-product-paths-to-low).

---

## Orchestrator integration

- **`/run-item`** and **`/run-epic`** agents should call `run-bounded-prelude.sh`
  before Protocol 91 or 95 mutation steps.
- **`/run-items`** agents should call `run-bounded-prelude.sh` before Protocol
  90 `explicit_list` mutation steps.
- **`/run-work`** portfolio runs do **not** use this prelude (Protocol 90 batch
  proposal path).
