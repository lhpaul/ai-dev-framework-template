# Protocol: Generate Feature Spec (Spec Ready Stage)

**Agent role**: Product Manager
**Stage**: Spec Ready
**Output**: Spec document in `docs/specs/developments/[YYYYMMDDHHMMSS]_[feature-slug]/1_[feature-slug]_specs.md`

---

## Product-first boundary (critical)

The **Spec Ready** stage is intentionally **product-focused**. It must answer:

- What should the feature do?
- Who can do it?
- What are the rules and UX expectations?
- How do we verify it’s done?

It should **not** prescribe technical design (DB schema changes, table/column names, migration approaches, endpoint/service/class/file naming). Those are the responsibility of the **Plan Ready (Implementation Plan)** stage.

If the human brings up technical details during alignment, reframe them into **product constraints** and record the technical choice as “to be decided in the implementation plan”.

### Product Constraint Examples

- ✅ Good (product constraint): “An agent can belong to multiple broker companies in the future; this module is scoped to the selected company.”
- ❌ Too technical for spec: “Use `public.agents` + `public.agent_memberships` and keep the API 1:1 under the hood.”

## Prerequisites

Before starting, read:

- `docs/project/1-business-domain.md` — domain context, entities, glossary
- `docs/project/3-software-architecture.md` — architecture constraints
- The feature brief. If you have an issue tracker configured, follow `docs/workflow/development-workflow/integrations/issue-tracker.md` to get the current brief.

**Tracker workflow status**: The **Work Item Runner** owns workflow-status transitions for this stage. When this protocol is run under normal orchestration, expect the runner to set **Writing Spec** before dispatch, **Spec in Review** when the PR is human-ready, and **Spec Ready** only after merge (canonical mapping: [`tracker-status-mapping.md`](../tracker-status-mapping.md)). If you invoke this protocol standalone, mirror the same status progression with `scripts/development-workflow/tracker-status-for.sh`.

**Spec-dispatch context**: When the Work Item Runner or Portfolio Orchestrator
provides output from `scripts/development-workflow/spec-dispatch-context.sh`,
read it before the alignment conversation. Preserve `confirmedDecisions[]` and
non-blocking relationship outcomes as product constraints in the spec. Do not
turn helper mechanics, token matching, JSON fields, or implementation algorithms
into spec requirements. If the supplied context says a relationship is
`Dependent`, cite the concrete evidence. If it says `Orthogonal`, avoid adding
dependency language from shared terminology alone. If the context is `Unclear`
or `blocking=true`, stop and ask for the named human decision before drafting.

**Repository mode ownership**: Resolve repository mode before creating or
reviewing spec artifacts. Missing mode or explicit `single_repo` means the
current repository owns the spec. In `workflow_hub` mode, the hub owns specs and
spec PRs unless a future workflow contract explicitly says otherwise. In
`product_repo` mode, report the configured hub owner or stop if planning
ownership is ambiguous; do not create duplicate hub-owned specs in the product
repository.

---

## Step 1: Mandatory Alignment Conversation

Before writing anything, have a structured conversation with the human to gather all necessary information. Do not skip or abbreviate this step — incomplete alignment produces poor specs.

If an issue tracker exists for this item, start by summarizing what you read from the issue (title/description + recent comments). If the human manually pasted this context for you, skip the summary. Then confirm with the human:

- “Is this still the current and intended scope?”
- “Are there any other decisions or constraints not captured here?”

Work through the following checklist. Ask about each item. If the human can't answer something, note it as an **Open Question** (see Step 2).

### Alignment Checklist

#### Core Objective

- [ ] Feature name and slug (for file naming)
- [ ] Which part of the product does this affect? (which app, which section)
- [ ] Is this a new capability or a change to an existing one?
- [ ] What depends on this feature? What does this feature depend on?

#### Actors & Use Cases

- [ ] Who initiates the action (which user role)?
- [ ] What is the precondition (what must be true before the action)?
- [ ] What are the steps the user takes?
- [ ] What is the successful outcome (postcondition)?
- [ ] What information does the user see?
- [ ] What actions can the user take?
- [ ] Are there any error or edge case flows?

#### Business Rules

- [ ] What invariants must always be true?
- [ ] What constraints or validations apply?
- [ ] Are there any rate limits, quotas, or permission restrictions?

#### UX Rules (if the feature has UI)

- [ ] What should the empty state look like?
- [ ] Are there loading, error, and success states to define?
- [ ] Any specific layout or interaction requirements?

#### Status & Lifecycle (if the feature involves entities with states)

- [ ] What are the possible statuses/states?
- [ ] What are the valid transitions?
- [ ] What display labels should statuses have (for the UI)?

#### Operational Visibility (if the feature involves background or system-initiated actions)

- [ ] How does an admin or operator know the action happened?
- [ ] Are there notifications, logs, or audit events?

#### Measurement Requirements (if product analytics matter)

- [ ] Which user actions, funnels, or outcomes should be measured?
- [ ] What product questions should this feature help answer?
- [ ] Are there privacy, consent, retention, or anonymization constraints that must shape the analytics requirements?

#### Success Criteria

- [ ] How do we know when this feature is done?
- [ ] What must be testable?

---

## Step 2: Open Questions Discipline

After the alignment conversation, list any questions that remain unanswered. These become the **Open Questions** section of the spec.

Rules:

- Do not invent answers to open questions — list them explicitly
- Do not block on open questions if enough is known to start; begin the spec and revisit
- When the human answers an open question, update the spec immediately and remove it from the list
- When all questions are resolved, **delete the entire Open Questions section** — the heading (`## Open Questions`) and its entire body. Do NOT leave the heading in place or replace the content with a placeholder comment such as `<!-- No open questions at this time -->`
- If an open question is blocking, escalate to the human before proceeding

---

## Step 3: Write the Spec

Using the template at `docs/workflow/development-workflow/templates/spec-template.md`, write the spec document.

**Output location**:

<!-- prettier-ignore -->
```markdown
docs/specs/developments/[YYYYMMDDHHMMSS]_[feature-slug]/1_[feature-slug]_specs.md
```

Use the current timestamp for `YYYYMMDDHHMMSS`.

**Quality guardrails**:

- Every acceptance criterion must be testable — a human can verify it by running through the smoke test
- Enum values and statuses must include their UI display labels (not raw code values)
- If the feature has multiple actors, each actor gets its own use case section
- Explicitly list what is **out of scope** for this feature (MVP boundary)
- Keep spec decisions **product-facing**; defer technical design to the implementation plan
- Use **domain and user language** in use cases, business rules, and UX sections — do not embed API field names, JSON keys, method names, or other code identifiers (they belong in the implementation plan, not the product spec)
- For multi-entity or high-edge-case briefs: keep **terminology consistent** across sections, keep acceptance criteria **verifiable in a test environment**, and use **Open Questions** (when present in the template) only for genuine product ambiguities — not as a dump for implementation unknowns (those belong in the plan or out-of-scope deferrals)

### Design references (opted-in repositories)

This subsection applies only to a repository opted in to the HTML Mockup
Framework. The declaration form, the stage outcomes and their order are
defined once in
[Citing designs from specs and plans](../mockup-framework.md#citing-designs-from-specs-and-plans).

1. **Read the opt-in first**, before writing anything else of this section,
   with the existing helper:

   <!-- workflow-shell-contract: bash -->
   ```bash
   bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'
   ```

   - **Not opted in**: nothing else in this subsection applies and nothing is
     recorded; delete the template's `## Design References` section.
   - **Invalid configuration**: stop the stage and report every
     `DESIGN_PROBLEM` line. The stage cannot tell whether these rules apply.
   - **Opted in**: continue with the steps below.
   - **The helper fails** (exit 2, no output): stop and fix the call; never
     read a failure as Not opted in.

2. **Write the Design references section** from the spec template's
   `## Design References` section. List each affected screen, and each
   affected state of it, by the ids its manifest spells
   (`bash scripts/development-workflow/mockup-manifest-verify.sh inventory <manifest>`
   lists them): mockup, screen id, state id or `whole screen`, a link in the
   form `#screen=<screen_id>&state=<state_id>` (or `#screen=<screen_id>` for a
   whole screen) relative to the spec, and what changes. When the item
   changes no screen, write `No screens affected.` instead; never both.

3. **New screens and states exist before they are declared.** With the
   Knowledge repository home, add them to the mockup and manifest in this
   spec pull request. With the Product repository home, the mockup change is
   its own backlog item (Protocol 00) on a
   `feature/<mockup-item-id>-<slug>-mockups` branch whose pull request says
   `Refs #<issue-id>` and never closes `<issue-id>`; it merges into the
   artifact base branch first, and this spec waits for it. Never name that
   branch after `<issue-id>`.

4. **Cite, never copy.** A declaration points at the design tree; do not
   copy a mockup into `<dev-folder>/assets/`.

5. **Run the check** once the section is written:

   <!-- workflow-shell-contract: bash -->
   ```bash
   bash scripts/development-workflow/design-reference-check.sh spec docs/specs/developments/<folder>/1_<slug>_specs.md
   ```

**When the check runs.** Never run the check before the section exists: a
spec without it answers Section missing. Run it in three places: inside the
Document Quality Gate below, where a non-zero exit blocks the commit; again
after the commit step on the committed head, which must print
`CHECKED_CLEAN=true`; and before every later push of the spec, including
review-fix pushes. Any non-zero exit stops the stage before the pull request
is opened or updated. Exit 1 is handled as the framework's stage outcomes
say: complete the section and re-run on Section missing; on Broken
references, act on every `ACTION` line, by fixing the declaration, adding the
screen or state to the mockup and manifest, or fixing the manifest. Exit 2 is
a caller or environment error to fix before the check runs again. Neither is
read as Not applicable, and the stage must never substitute a similar screen,
a screenshot, a design-tool frame name or framework defaults for a design
that does not resolve.

When the check prints `CHECKED_CLEAN=false`, commit or revert the uncommitted
change to the spec or the design tree; revert a `.ai-dev-workflow.yaml` edit
or move it to its own pull request; then run the check again.

### Before opening the draft PR (Document Quality Gate)

Run this gate after writing the spec and before opening the draft PR. This gate
does not replace the internal review gate, automated reviewer loop, CI, or human
review; it reduces avoidable first-pass review churn.

Record the result in the draft PR description under a `Document Quality Gate`
section. Each checked item must say `Checked` or `Not applicable`, with a short
rationale for every `Not applicable` item:

```markdown
## Document Quality Gate

- Brief coverage: Checked - all brief objectives map to acceptance criteria or out of scope.
- Internal consistency: Checked - terminology and status labels are consistent.
- Behavioral guarantees: Not applicable - this spec does not introduce guarantees beyond ACs.
- Complex workflow decision-gate matrix: Not applicable - this spec does not add or modify workflow decision-gate behavior.
- Matrix coherence preflight: Not applicable - no stateful contract.
- Reviewer-risk categories: Checked - API surface, concurrency, snapshot semantics, edge cases, and template placeholders reviewed.
```

Before the PR is opened, verify:

- Brief coverage: every tracker brief objective appears in the Coverage Matrix or
  an explicit out-of-scope deferral.
- Internal consistency: the same product concept, status, actor, and user-facing
  term has the same name and meaning in every section.
- Naming and casing consistency: user-visible labels, enum display labels, and
  workflow statuses use one spelling/casing throughout.
- Behavioral guarantees: every guarantee, limit, ordering rule, or invariant is
  backed by acceptance criteria or a business rule that makes it testable.
- Complex workflow decision-gate matrix: when the spec adds or modifies a
  complex workflow decision gate, include matrix evidence that identifies the
  gate inputs, allowed outcomes, required next actions, mirror surfaces, and
  examples when examples are part of the changed surface. A complex workflow
  decision-gate change is any workflow documentation or protocol change whose
  behavior depends on multiple inputs, outcomes, next-action branches, status
  labels, exit states, examples, or mirrored workflow surfaces. If the spec does
  not change decision-gate behavior, record a short not-applicable rationale.
  If an expected input, outcome, example, or mirror surface is marked not
  applicable, include the rationale in the matrix row.
- Matrix coherence preflight: when the spec contains a decision matrix, state
  table, lifecycle, precedence rules, or similarly stateful contract, run this
  six-check audit before the PR is first pushed (before the reviewer loop is
  ever entered):
  1. **Overlapping rows** — can two rows match the same input combination, and
     if so, does the document state which wins?
  2. **Missing states** — for every input combination the surrounding prose
     admits, is there a row/branch, including malformed or unknown input
     handling?
  3. **Precedence / order ambiguity** — when rules or rows fire together, is
     the ordering stated?
  4. **Malformed / unknown input handling** — is the outcome defined for
     missing, empty, invalid, or unrecognized inputs?
  5. **Stale vs current evidence** — do the rules say which evidence
     revision/currency governs, when recency decides?
  6. **Terminal vs waiting vs escalation outcomes** — does every path end in
     one of the stated outcome classes, with no gap where the loop could
     neither proceed, wait, nor escalate?

  This is the canonical, single normative definition of the six-check audit;
  `review-doctrine.md`'s `Criteria/matrix mismatch` and `Trigger ambiguity`
  patterns cover checks 1, 2, and 4, and its `Stateful-contract outcome gaps`
  pattern covers checks 3, 5, and 6. Record the result as a `Matrix coherence
  preflight` row in the Document Quality Gate log: `Checked` with a one-line
  audit summary naming each check and its pass/fail, or `Not applicable — no
  stateful contract` with the rationale. If the spec has no stateful contract,
  no ceremony is added beyond that one reasoned row.

  A failed check blocks the push: fix the matrix (or its governing prose),
  re-run the audit, and push only when all six checks pass. A `Checked` row
  is recorded only for a passing audit. If a failed check cannot be resolved
  without a product or human decision, record the row as `Checked — gaps
  found` listing each failed check, and stop for that decision instead of
  entering the reviewer loop.
- Reviewer-risk categories: common high-signal reviewer concerns are checked:
  API-surface completeness, concurrency correctness, single-snapshot or
  consistency semantics, missing edge cases, vague actors/triggers, untestable
  ACs, hidden dependencies, accidental implementation design, and stale
  template content.
- Design references (opted-in repositories only; see
  [Design references](#design-references-opted-in-repositories)): run
  `design-reference-check.sh spec` on the spec. A non-zero exit blocks the
  commit. A continuing outcome is recorded as one row naming the label, the
  number of declarations and the head it ran on, for example
  `- Design references: All references resolve - 2 declarations checked at 1a2b3c4.`
  A row naming an older head is stale. A repository that is not opted in
  records no row.
- Placeholder cleanup: the template-placeholder grep below returns no output.
- Not-applicable rationale: any omitted optional section or checklist item has a
  brief rationale in the PR description log.

**Template placeholder removal (mandatory — run before every spec PR)**:

After writing the spec, verify that no template placeholder content remains in the output file. These are the most common artifacts that trigger CodeRabbit findings on spec PRs:

1. **`Depends on` line**: If the feature has no dependencies, the `**Depends on**:` line must be removed entirely. If dependencies exist, replace the placeholder slugs with the actual feature slugs. Never leave the line with bracketed placeholders (e.g., `[feature-slug-1, feature-slug-2]`) or the original HTML comment form.

2. **`Language` instruction block**: The `**Language**: ...` block in the Overview is a template instruction, not spec content. Remove it entirely before committing. Replace it with actual spec prose (2–4 sentences describing what the feature does and why it exists).

3. **Unfilled section placeholders**: Every section that remains in the spec must contain real content. Remove or fill:
   - `<!-- Replace this comment with ... -->` comments (replace with real content)
   - `[Step 1]`, `[Step 2]`, `[What data the user sees]`, and similar bracketed placeholder lines in use cases
   - `[Rule 1: an invariant...]`, `[UX rule 1: ...]`, and similar bracketed placeholder items in lists
   - `[Out of scope item 1]`, `[Out of scope item 2]` lines under Out of Scope
   - `[Question 1]`, `[Question 2]` lines under Open Questions (fill with real questions or delete the section)
   - `[Code value]`, `[Display label]`, `[Description]` cells in the Statuses table

4. **Optional sections left with only placeholder content**: Sections such as `## UX Rules`, `## Statuses / Enum Values`, and `## Operational Visibility` include a delete instruction in the template (`<!-- Delete this section if... -->`). If a section is not applicable, delete the entire section including its heading. Never leave a section containing only the placeholder comment or example rows.

Run this grep to catch the most common unfilled placeholder patterns before committing:

```bash
grep -n "\[Step [0-9]\]\|\[Who initiates\|\[What must be\|\[Rule [0-9]\|\[UX rule\|\[Out of scope item\|\[Question [0-9]\|\[Code value\|\[Display label\|\[Description\]\|\[feature-slug-[0-9]\|<!-- Delete this section\|<!-- Replace this comment\|<!-- Depends on:\|\*\*Language\*\*:" \
  docs/specs/developments/<timestamp>_<slug>/1_<slug>_specs.md
```

If this grep returns any output, address each match before opening the PR.

### Brief Coverage Requirements (mandatory when a tracker brief exists)

When a tracker issue or work-item brief exists, add these artifacts before opening the draft PR:

1. Build a **Brief Objective List** from discrete requirement bullets/checklists in the brief.
2. Create a **Coverage Matrix** that maps every brief objective to either:
   - one or more acceptance criteria, or
   - an explicit entry under `## Out of Scope (MVP)`.
3. For each objective deferred to out of scope, include a **Deferral Note** with:
   - the objective wording (or stable paraphrase),
   - rationale for deferral, and
   - whether human confirmation is requested.

No objective may be silently dropped. If an objective is not mapped in the matrix, the spec is incomplete and must not proceed to PR-ready steps.

### Spec Snippet Example

```markdown
# Spec: [feature-name]

...
```

---

## Step 4: Human Review Shortcut (Optional)

Default behavior is **max autonomy**: once the alignment conversation is complete and there are no unresolved blocking product questions, continue through branch creation, commit, push, and draft-PR creation without asking for an extra "review before PR" confirmation.

Pause only if:

- The human explicitly asked to review the draft before Git operations
- The spec still contains a blocking product ambiguity
- A blocking product decision prevents opening the draft PR

---

## Step 5: Git Execution

If no blocking human decision remains:

1. Determine the branch slug:
   - **With issue tracker**: `[issue-id]-[feature-slug]` (e.g., `ENG-123-user-auth`)
   - **Without issue tracker**: `[feature-slug]` (e.g., `user-auth`)
2. Resolve the spec artifact base branch, then create the branch from that base.
   In `workflow_hub` mode, specs are hub-owned and use the hub repository's
   artifact base branch, typically the hub default branch. Do not use the
   product implementation base (`--base develop` from `/run-epic`) as proof that
   the hub repository must have `develop`.

   Before branch creation, validate the constructed tracked branch with
   validate-workflow-branch-name.sh. Use the bare numeric issue identifier
   (for example, spec/1858-safe-name, never spec/#1858-safe-name); the guard
   rejects unsafe characters before any push.

   Then run the **pre-branch HEAD verification** to prevent stacked-branch
   contamination in shared-checkout parallel execution:

   ```bash
   set -euo pipefail
   ARTIFACT_BASE_BRANCH="<artifact-base-branch>"
   git fetch origin
   git checkout "$ARTIFACT_BASE_BRANCH" && git pull origin "$ARTIFACT_BASE_BRANCH"
   EXPECTED_SHA=$(git rev-parse "origin/${ARTIFACT_BASE_BRANCH}") \
     || { echo "ERROR: git rev-parse origin/${ARTIFACT_BASE_BRANCH} failed — verify the remote ref exists." >&2; exit 1; }
   ACTUAL_SHA=$(git rev-parse HEAD) \
     || { echo "ERROR: git rev-parse HEAD failed — check repository state." >&2; exit 1; }
   if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
     echo "ERROR: HEAD ($ACTUAL_SHA) does not match origin/${ARTIFACT_BASE_BRANCH} ($EXPECTED_SHA)." >&2
     echo "A sibling agent may have moved this checkout. Abort rather than create a stacked branch." >&2
     exit 1
   fi
   echo "Pre-branch HEAD check passed: HEAD matches origin/${ARTIFACT_BASE_BRANCH}"
   if [ -n "${ISSUE_NUMBER:-}" ]; then
     ./scripts/development-workflow/run-nested-artifact-guard.sh \
       --mode pre-create \
       --issue "$ISSUE_NUMBER" \
       --expected-branch "spec/[branch-slug]" \
       --approved-base "$ARTIFACT_BASE_BRANCH"
   fi
   git checkout -b spec/[branch-slug]
   ```

   If the check fails, do not proceed. Report the mismatch to the caller so the working tree can be reset before retrying.
3. Create the development folder: `docs/specs/developments/[YYYYMMDDHHMMSS]_[feature-slug]/`
   - When confirmed design assets exist on the tracker item (see
     [`design-assets.md`](../design-assets.md)), copy or download them into
     `<dev-folder>/assets/` and update the issue-body `## Design assets`
     location note. Copy snapshots only: a living design source is recorded by
     its place in the repository and never copied, and a reference still
     waiting for classification is not copied and goes under the spec's Open
     Questions. Do not invent assets when none exist.
4. Write the spec file: `1_[feature-slug]_specs.md`
5. **Board membership check (when a tracker issue ID is present)**: If an issue number is available (i.e., the workflow uses a configured issue tracker and an issue ID was provided or created), call `ensure_on_project_board <issue_number> "Writing Spec"` (sourcing `scripts/development-workflow/workflow-lib.sh`). If the issue is already on the project board, this is a no-op. If it is not, the function adds it and sets initial status to "Writing Spec". On any API failure, the function logs a warning and continues — this step must never block the commit or PR creation. Skip this step entirely when no issue ID is present (no-tracker workflows).
6. **Do NOT update CHANGELOG**: `spec/*` branches are exempt from CHANGELOG entries. The changelog policy only applies to `feature/*`, `fix/*`, `refactor/*`, and `hotfix/*` branches. Do not create or modify `CHANGELOG.md` in this PR.
7. Commit: `docs: add spec for [feature-name]`
   In an opted-in repository, run `design-reference-check.sh spec` again on
   the committed head before pushing; it must answer a continuing outcome
   with `CHECKED_CLEAN=true`, and it runs again before every later push of
   the spec (see [Design references](#design-references-opted-in-repositories)).
8. Push with an explicit refspec so the destination never depends on local
   `push.default`, then verify the remote head matches local before opening the
   PR (issue #1593):

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail

   # The push must send THIS branch. A checkout left on another branch would push
   # that one under this branch's name (issue #1593).
   if [ "$(git rev-parse --abbrev-ref HEAD)" != "spec/[branch-slug]" ]; then
     echo "STOP: guardrail 'push_verification_failed' halted this run."
     echo "Item: branch spec/[branch-slug]."
     echo "Cause: HEAD is on $(git rev-parse --abbrev-ref HEAD), not spec/[branch-slug]."
     echo "Human action: switch this checkout to spec/[branch-slug] and re-run the push step."
     exit 1
   fi

   # Handle a failed push explicitly. Under `set -e` a bare failure would abort the
   # block before the verification below, so the contractual stop would never print.
   if ! git push origin "spec/[branch-slug]:spec/[branch-slug]"; then
     echo "STOP: guardrail 'push_verification_failed' halted this run."
     echo "Item: branch spec/[branch-slug]."
     echo "Cause: git push failed. A refusal is multi-line and can be truncated to nothing."
     echo "Human action: read the full push output, fix the upstream or permissions, and re-run this step."
     exit 1
   fi

   # Verify the push actually landed: a refused or mis-aimed push must not pass as
   # success (issue #1593). The refusal message is multi-line and can be truncated
   # to nothing by shell-output filtering.
   LOCAL_SHA=$(git rev-parse HEAD)
   REMOTE_SHA="$(git ls-remote origin "refs/heads/spec/[branch-slug]" | cut -f1)" || REMOTE_SHA=""
   if [ "$LOCAL_SHA" != "$REMOTE_SHA" ]; then
     echo "STOP: guardrail 'push_verification_failed' halted this run."
     echo "Item: branch spec/[branch-slug] and its pull request."
     echo "Cause: the push did not land — local $LOCAL_SHA, remote ${REMOTE_SHA:-<absent>}."
     echo "Human action: check the branch upstream and push permissions, re-run"
     echo "  git push origin \"spec/[branch-slug]:spec/[branch-slug]\", and confirm the remote head matches before continuing."
     exit 1
   fi
   ```
9. Before opening the draft PR, run the nested-artifact guard again in `pre-pr`
   mode when a positive numeric issue number is available:

   ```bash
   ./scripts/development-workflow/run-nested-artifact-guard.sh \
     --mode pre-pr \
     --issue "$ISSUE_NUMBER" \
     --expected-branch "spec/[branch-slug]" \
     --approved-base "$ARTIFACT_BASE_BRANCH"
   ```

   Treat `RESULT=missing_base`, `RESULT=blocked_duplicate`,
   `RESULT=wrong_base`, or `RESULT=scan_failed` as a hard stop before PR
   creation. A deliberate split requires explicit parent-run approval and
   `--allow-split true` with the approved base recorded in the run summary.
10. Open a **draft** PR targeting the spec artifact base branch with:
   - Title: `docs(spec): [feature-name]`
   - Body: summary of the feature, link to the spec file, list of open questions (if any)
   - When a tracker brief exists: Coverage Matrix summary (each brief objective mapped to AC reference(s) or Out-of-Scope entry) and Deferral Notes for each objective intentionally moved to Out of Scope
   - `Document Quality Gate` log from the pre-PR gate above
   - For complex workflow decision-gate specs: the consistency matrix or a
     pointer to it, using the canonical fields from the Document Quality Gate
     above; for non-gate specs, the not-applicable rationale is enough
   - Write the body to a collision-proof file in a private scratch directory
     (for example `pr-body-<item>-<pid>.md` under `mktemp -d` or the
     orchestrator-assigned scratch directory), never a shared generic filename
     a sibling agent can overwrite
   - After the PR exists, mirror the `Document Quality Gate` log as a PR
     comment: a description can be silently overwritten; a comment cannot
   - Before any later `gh pr edit`, `gh pr comment`, `gh pr ready`,
     `gh pr close`, or label change that addresses this PR by number, run
     `scripts/development-workflow/pr-ownership-guard.sh --pr <n>
     --expected-branch "spec/[branch-slug]"` and mutate only on exit 0
     (Protocol 03 [PR Ownership Guard](./03-implement-development-protocol.md#pr-ownership-guard);
     in `workflow_hub`, add `--repo <hub-owner/name>`)
11. Return the branch + PR details to the **Work Item Runner**

---

## Step 6: Handoff to Work Item Runner

After the draft PR exists, the **Work Item Runner** owns the rest of the lifecycle for this item:

- Run the internal spec review gate (`spec-reviewer` / `01-review-spec-protocol.md`) on the draft PR. The gate's verdict binds to the commit it reviewed — any subsequent non-mechanical commit invalidates it for the new HEAD and requires re-running the gate before readiness; a clean automated reviewer loop result is not a substitute (see `REVIEW.md` and `91-orchestrate-work-protocol.md` Step 7a / Step 8a)
- Run the automated reviewer loop and CI loop to completion
- Apply `ready-for-human-review` and move the tracker to **Spec in Review** when the PR is human-ready
- Stop only when the PR is waiting on human review / merge or the run has escalated

If this protocol is invoked **standalone** rather than through the Work Item Runner, hand off manually by following `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` from the newly opened draft PR.

See `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` and `docs/workflow/development-workflow/protocols/92-pr-readiness-signal-protocol.md`.
