# [Feature Name] — Implementation Plan

**Spec**: [Link to spec file]
**Smoke test runbook**: [Link to runbook file]

---

## Summary

**Approach**: [2-3 sentences describing the high-level technical approach]

**Estimated complexity**: S / M / L

<!-- S: < 1 day | M: 1-3 days | L: 3+ days -->

**Rationale**: [Why this complexity estimate]

**Dependencies**: [List any features that must be Merged/Released before implementation starts, or "None"]

---

## Verification Log

> Record reproducible plan-time verification commands that influenced scope, counts, or file lists. Include repo revision and concrete results. This is also
> where firing-rule evidence required by
> [`plan-authoring-rigor-rules.md`](../plan-authoring-rigor-rules.md) lives:
> Rule 3 count derivations (command, revision, counted population), Rule 4
> existence searches (search terms, places searched, revision), and Rule 5
> consumer enumerations (recorded search, revision, outcome at each consumer),
> whenever those rules fire.

| Check                       | Command / query              | Result                |
| --------------------------- | ---------------------------- | --------------------- |
| Repo revision               | `git rev-parse --short HEAD` | [short SHA]           |
| [Pattern/search validation] | `[exact command]`            | [count and key paths] |

---

## Factual claim evidence (optional — delete if not applicable)

> Holds evidence for firing rules whose records do not fit naturally in the
> Verification Log table: Rule 1 sampling/enumeration records, and Rule 6
> scoped-obligation statements. Delete this section when neither rule fires.

**Rule 1 — sampling or enumeration record** (delete if Rule 1 does not fire):
producer; population and window sampled (or cited closure provenance and a
single reproducing command, for the enumeration escape hatch); occurrences
examined; distinct variants observed; saturation status; per-occurrence
locators; adequacy rationale; and, when the design binds to a fixed set, the
cited producer contract fixing that set.

**Rule 6 — scoped obligations** (delete if Rule 6 does not fire): for each
conditional obligation, the governed scope (edges, revisions, call sites, or
input classes) and the discharge point (the step or site that checks it).

---

## Cross-Cutting Operational Assumption Check

> Required for every plan. Use **one** of the two paths below and delete the
> other. Do not perform a repository-wide PR scan when the check is not
> applicable.

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| [environment target / approved base / linked resource / canonical config] | [value] | [source file, tracker field, command, or parent handoff] | [timestamp and repo SHA] | [current invocation item list and same-surface open PR evidence only] | `Verified` / `Conflict` / `Resolved` |

If the result is `Conflict`, record the competing evidence, affected plan
statements, resolution status, and decision owner. Implementation remains
blocked until the plan records `Resolved` or a human decision.

### Not applicable

**Result**: `Not applicable` — [short rationale explaining why the plan has no
cross-cutting operational assumption such as environment target, approved base,
linked resource, artifact owner, or canonical configuration value].

---

## Design Mapping

<!-- Delete this section unless .ai-dev-workflow.yaml has a design block that
workflow_design_opt_in reports as Opted in (Protocol 02, "Design mapping
(opted-in repositories)"). Copy every row of the spec's Design References
section and map each one to its implementation paths and plan tasks; no cell
may be empty. Add no row the spec did not declare: that is an Undeclared
reference and needs a spec amendment. A refactor plan declares its own rows.
Links use the same form as the spec, relative to this plan, for example
[open](../../../../design/mockups/web/index.html#screen=login-email&state=invalid).
Run design-reference-check.sh plan on this file. When no screen is affected,
delete the table and write the line "No screens affected." instead. -->

| Mockup | Screen id | State id | Link | Implementation paths | Tasks |
| --- | --- | --- | --- | --- | --- |
| [mockups/app] | [screen_id] | [state_id or whole screen] | `[open](<path>/index.html#screen=<screen_id>&state=<state_id>)` | [route, page or component paths] | [plan tasks that build it] |

<!-- No screens affected. -->

---

## Layer-by-Layer Changes

> Delete any layers that don't apply to this feature.

### Database / Data Layer

- [ ] [Migration or schema change 1]
- [ ] [Seed data change: what data, in which file, for which test scenario]

### Backend / API

- [ ] [Endpoint or function 1: method, path/name, what it does]
- [ ] [Service or business logic change]

### Shared Packages / Libraries

- [ ] [Package name: what changes]

### Frontend / UI

- [ ] [Component or page 1: what changes]
- [ ] [Routing change]
- [ ] [State management change]

### Infrastructure / Configuration

- [ ] [Environment variable, config, or infra change]

---

## Testing Strategy

**Test types**: [Unit / Integration / Smoke / Manual]

**Key scenarios to test**:

1. [Scenario 1 — maps to Acceptance Criterion N]
2. [Scenario 2]

**Coverage intent**: state the coverage classes each group of projected test
scaffolding provides, and why the projected volume is proportionate to the
deliverable. Mark any enumeration with the exact literal
`**Binding enumeration**` only when the implementer must not substitute a
coverage-equivalent set at implementation time; an unmarked enumeration is
indicative by default. See
[`test-scope-proportionality.md`](../test-scope-proportionality.md)
for the full rule.

**Smoke test runbook**: `docs/testing/[section]/[slug].smoke-test.md`

**Regression suite**: If the repository has an automated regression test suite, include a checklist item in the relevant layer for a new regression spec that covers the smoke test runbook scenarios above. Omit this if no regression suite exists in the repository.

### Parser-risk addendum (include only when Step 3 classifier applies)

- **Edge-case enumeration**: List concrete parser/scanner inputs that cover boundary variants, negative lookalikes, multi-match lines, nested/overlapping patterns when relevant, and normative-spec flexibility when applicable (for example, CommonMark closing fence length >= opening fence length).
- **Unit test mapping**: Name a unit test file and map at least one automated unit test per enumerated edge case.
- **Suppression semantics (if applicable)**: Name recognized suppression directives, allowed placement, and behavior when multiple suppressions appear on one line.

### Concurrent-event-source addendum (include only when Step 3 classifier applies)

For each item below, document the design decision when the item applies, or note "not applicable" with a brief rationale:

- **Shared mutable state guards**: how is shared state protected from concurrent reads/writes?
- **Re-entrancy / in-flight tracking**: can a second event arrive before the handler for the first finishes? If yes, how is in-flight state tracked?
- **Event deduplication**: can the same logical event fire more than once? If yes, how is deduplication handled?
- **Listener and resource cleanup**: how are all listeners, timers, and handles removed at teardown? What happens to in-flight operations?
- **Race conditions at initialization**: can events arrive before initialization completes? If yes, what happens to those events?
- **Race conditions at teardown**: can events arrive after teardown begins? If yes, how are they discarded or drained safely?
- **Error propagation across async boundaries**: how are errors from async callbacks surfaced? Are unhandled rejections visible to the caller or swallowed silently?

---

## Seed Data

> List the specific seed data needed to test this feature after implementation.

| Entity        | Values / Scenario         | File        |
| ------------- | ------------------------- | ----------- |
| [Entity name] | [Specific values to seed] | [File path] |

---

## Documentation Updates

> Consider project documentation in `docs/`: `docs/project/`, `docs/best-practices/`, `AGENTS.md`, and any feature- or domain-specific docs. List each file that the developer must update after implementation and what to change. Use "None" only when the feature truly affects no project docs. These updates are NOT performed during Plan Ready — only listed here for the developer to execute.

- [ ] `docs/project/[file].md` — [what to update]
- [ ] `AGENTS.md` — [if project overview, commands, or conventions need updating]
- [ ] _(or "None" with brief justification if no project docs are affected)_

---

## Risks & Mitigations

| Risk     | Likelihood   | Impact       | Mitigation        |
| -------- | ------------ | ------------ | ----------------- |
| [Risk 1] | Low/Med/High | Low/Med/High | [How to mitigate] |

---

## Code Samples

> **If this plan includes code samples, mark each one as illustrative** — for example with a comment like `// Illustrative — adapt during implementation`. Detailed, production-ready implementation code belongs in the implementation PR, not in the plan. Reviewers will treat unlabelled code samples as real code and flag syntax or API issues.
>
> **Consistency rule**: when the plan references the same concept in multiple sections (e.g., a secret storage mechanism, an API pattern, a naming convention), ensure all references are consistent. Contradictions between sections accumulate review cycles. Do a final cross-read before marking the plan ready.

---

## Implementation Order

> Ordered steps. Later steps may depend on earlier ones.

1. [Step 1: e.g., create DB migration]
2. [Step 2: e.g., update data access layer / generated types]
3. [Step 3: e.g., implement API endpoint]
4. [Step 4: e.g., implement UI component]
5. [Step 5: e.g., wire up routing]
6. [Step 6: e.g., update seed data]
7. [Step 7: e.g., verify smoke test runbook]
8. [Step 8: Update project docs per **Documentation Updates** section above (if any)]
9. [Step 9: add or update a `changelog.d/<item>.<kind>.<slug>.md` fragment — use the project's `**Bold Title** (#N):` bullet format in the fragment body (e.g., `- **Bold Title** (#226): description`). Do NOT use conventional-commit format (`fix(scope): message`) in the changelog fragment.]
