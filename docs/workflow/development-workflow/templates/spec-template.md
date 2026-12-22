# [Feature Name] — Spec

<!-- Depends on: list feature slugs this depends on (e.g. "feature-a, feature-b"), then remove this comment.
     If there are no dependencies, remove the "Depends on" line entirely. -->

**Depends on**: [feature-slug-1, feature-slug-2]

---

## Overview

<!-- Replace this comment with 2-4 sentences describing what this feature does and why it exists.
     Use product and user language — no API field names, database column names, JSON keys, or code symbols.
     Technical identifiers belong in the implementation plan, not the spec. -->

---

## Use Cases

### Use Case 1: [Name]

**Actor**: [Who initiates this action — user role]
**Preconditions**: [What must be true before this action can happen]

**Steps**:

1. [Step 1]
2. [Step 2]
3. ...

**Postconditions**: [What is true after the action succeeds]

**Information shown**:

- [What data the user sees on screen]

**Actions available**:

- [What the user can do from this state]

**Considerations**:

- [Edge cases, error states, or special scenarios]

---

### Use Case 2: [Name]

<!-- Repeat structure above for each use case -->

---

## Business Rules

- [Rule 1: an invariant that must always be true]
- [Rule 2]

---

## UX Rules

<!-- Delete this section if no UI is involved -->

- [UX rule 1: e.g., empty state shows X message]
- [UX rule 2: e.g., loading state must be shown while data fetches]

---

## Design References

<!-- Delete this section unless .ai-dev-workflow.yaml has a design block that
workflow_design_opt_in reports as Opted in (Protocol 01, "Design references
(opted-in repositories)"). List every screen and state this item affects, by
the ids its manifest spells, one row each. State id is a state of that screen,
or `whole screen`. The link opens the mockup's index.html, relative to this
spec, followed by #screen=<screen_id>&state=<state_id>, or #screen=<screen_id>
for a whole screen, for example
[open](../../../../design/mockups/web/index.html#screen=login-email&state=invalid).
Every row must resolve: run design-reference-check.sh spec on this file. Cite
the mockup; never copy it into assets/. When the item changes no screen,
delete the table and write the line "No screens affected." instead. -->

| Mockup | Screen id | State id | Link | What changes |
| --- | --- | --- | --- | --- |
| [mockups/app] | [screen_id] | [state_id or whole screen] | `[open](<path>/index.html#screen=<screen_id>&state=<state_id>)` | [What changes on this screen or state] |

<!-- No screens affected. -->

---

## Statuses / Enum Values

<!-- Delete this section if no statuses or enums are introduced -->

| Code value | Display label | Description   |
| ---------- | ------------- | ------------- |
| `pending`  | Pending       | [Description] |
| `active`   | Active        | [Description] |

**Valid transitions**:

- `pending` → `active` when [trigger]
- `active` → [next] when [trigger]

---

## Operational Visibility

<!-- Delete this section if this feature has no background/system-initiated actions -->

- **Logs**: [What is logged and where]
- **Notifications**: [Who is notified and when]
- **Audit trail**: [What events are recorded]

---

## Acceptance Criteria

<!-- Each criterion must be testable — a human can verify it by following a smoke test. -->

- [ ] [Criterion 1: e.g., "A user with role X can create a Y by doing Z. The created Y appears in the list."]
- [ ] [Criterion 2]
- [ ] [Criterion 3]

---

## Out of Scope (MVP)

<!-- Explicitly list what is NOT included in this iteration. -->

- [Out of scope item 1]
- [Out of scope item 2]

---

## Open Questions

<!-- List unresolved questions here. When all questions are answered, delete this entire section — the heading and everything below it. Do NOT replace it with a placeholder comment such as "No open questions at this time". -->

1. [Question 1]
2. [Question 2]
