# Smoke Test Runbook: [Feature Name]

**Feature**: [Feature name]
**Spec**: [Link to spec]
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

Before running this smoke test:

- [ ] Application is running locally (or in staging)
- [ ] Database is seeded with the required test data (see Seed Data section)
- [ ] You are in a fresh session (logged out)

---

## Test Data

| Item               | Value                    |
| ------------------ | ------------------------ |
| Test user (role X) | `[email or username]`    |
| Test user (role Y) | `[email or username]`    |
| [Entity] ID        | `[ID or how to find it]` |
| Feature URL        | `[URL path]`             |

---

## Smoke Test Steps

### Step 0: Ensure logged out

- Navigate to the application
- If logged in, log out

### Step 1: Log in as [Actor]

- Navigate to `[login URL]`
- Log in as `[test user]`
- Verify: [what the user sees after login]

### Step 2: [Use Case Name]

**Maps to**: Acceptance Criterion N

1. [Action 1]
2. [Action 2]
3. ...

**Expected result**: [What the user should see / what should happen]

### Step 3: [Next Use Case or Flow]

1. [Action 1]
2. ...

**Expected result**: [Expected result]

<!-- Add steps for each use case and acceptance criterion -->

### Step N (optional): Design fidelity — expected vs actual

> Include this step **only** when the fidelity rules of
> `docs/workflow/development-workflow/design-assets.md` call for one (one step
> per snapshot or living design source). A state the spec declares in an
> opted-in repository is covered by the Declared states section instead. Omit
> entirely when none exist — do not invent a baseline.

**Maps to**: [Acceptance criterion for UI fidelity, if any]

1. Open the reference: a snapshot
   (`[filename(s) under tracker attachments and/or <dev-folder>/assets/]`), or a
   living design source opened in the repository at the branch under test
   (`[repository path]`, with `[screen_id]` and `[state_id]` when its manifest
   conforms)
2. Compare the implemented UI against that reference (lightweight visual check; not pixel diff).
3. Record PASS/FAIL with expected-vs-actual detail on failure.

**Expected result**: Implemented UI matches the named design reference for the
scoped surfaces; differences that matter for the acceptance criteria are absent.

### Declared states (opted-in repositories only)

<!-- Delete this section unless `workflow_design_opt_in` reports Opted in
(`DESIGN_OPT_IN=opted_in`) for the item's artifact repository. When the item
affects no screen, keep only the one line below and delete the step.
Otherwise delete that line and write one step per declaration, with one table
row per declared viewport (Protocol 02 Step 4, "Declared-state steps
(opted-in repositories)"). A mockup that declares no viewports gets one row,
`full window`, with no `viewport` in the address. Show addresses in code
spans, never as links. -->

No screens affected — no declared-state steps.

#### Step N: Declared state — `[mockup]` `[screen_id]` `[state_id or whole screen]`

**Maps to**: [Acceptance criterion]

| Viewport | Size | Mockup address |
| --- | --- | --- |
| `[viewport_id]` | `[width] × [height]` | `[design root][mockup]/index.html#screen=[screen_id]&state=[state_id]&viewport=[viewport_id]&chrome=off` |

<!-- Keep only the lines this step needs (Protocol 02 Step 4, "Declared-state
steps (opted-in repositories)", item 1). Name a test user or a secret, never its
value. -->

- **Route**: `[/route]`
- **Application**: [name]
- **How to reach it**: [test data, test user by name, actions or simulated answer]
- **Visible sign**: [what shows that the state was reached]
- **Leave out**: `[CSS selector]` — [reason]
- **Not a web application**: [what it is]

1. Open each mockup address and confirm the state is reached (Protocol 04 §3b).
2. Open the implementation at the step's `Route`, or at the manifest's route
   when the step has none, at the same size. Follow `How to reach it` and
   nothing else, and confirm the `Visible sign`.
3. Run the conformance check, then compare by eye, and record the result per
   viewport, following Protocol 04 §3b.

**Expected result**: [The declaration's "What changes" note]

### Last Step: Validate & Shut Down

- Verify all assertions in the checklist below are met
- Shut down the application

---

## Assertions Checklist

Each checkbox maps to an acceptance criterion from the spec.

- [ ] [Criterion 1: testable description]
- [ ] [Criterion 2: testable description]
- [ ] [Criterion 3: testable description]

---

## Seed Data Reference

The following seed data must be present:

| Entity   | Scenario               | How to load      |
| -------- | ---------------------- | ---------------- |
| [Entity] | [Scenario description] | `[seed command]` |

---

## Troubleshooting

| Symptom     | Likely cause | Fix          |
| ----------- | ------------ | ------------ |
| [Symptom 1] | [Cause]      | [How to fix] |
| [Symptom 2] | [Cause]      | [How to fix] |

---

## Known Limitations

<!-- Document any known issues with the smoke test itself (not the feature) -->

- [Limitation 1]
