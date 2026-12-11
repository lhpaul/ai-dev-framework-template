# Swap-time guidance for expensive reviewers — Spec

---

## Overview

Operators sometimes swap the ready-phase reviewer while a run is in progress,
usually because the current reviewer is out of quota. Swapping to an expensive
reviewer, which today means Codex GitHub, only works when the local AI reviewer
is also configured, short of forcing a single run. Issue #1813 reported that missing this precondition made the
swap a silent dead end. PR #2218 (#1817) fixed the silence: the reviewer loop
now stops on its first evaluation with a distinct configuration-error
escalation, and the reviewer configuration guide, the Codex GitHub guide and
Protocol 93 document it.

What is still missing is guidance at the moment of the swap. The provider
contingency playbook, where an operator goes when a reviewer is unavailable,
does not mention the precondition, the escalation the operator will see, or the
ways out. This spec adds that guidance and makes sure no workflow document still
describes the old behavior, where the loop deferred until its budget ran out.

---

## Use Cases

### Use Case 1: Swap the ready-phase reviewer to an expensive reviewer

**Actor**: Operator (a human maintainer or an orchestrating agent acting for one)
recovering from an unavailable reviewer.
**Preconditions**: The configured ready-phase reviewer cannot review (for
example, its quota is exhausted), and the operator opens the provider
contingency playbook to choose a replacement.

**Steps**:

1. The operator reads the playbook's guidance on swapping a reviewer.
2. Before changing configuration, the operator learns that an expensive reviewer
   needs the local AI reviewer configured in the draft or ready reviewer list,
   unless the operator forces a single run.
3. The operator picks one of the documented options and makes the change.
4. The operator re-runs the reviewer loop on the same pull request head.

**Postconditions**: The operator either has a configuration the loop can run, or
has knowingly chosen a one-off forced run and recorded why on the pull request.

**Information shown**:

- That Codex GitHub is the only expensive reviewer today, with a pointer to the
  authoritative list.
- The precondition: the local AI reviewer must be configured, and an expensive
  reviewer only runs once the local reviewer is clean on the current head. The
  one exception is a forced run, which skips this precondition for that run
  only.
- The escalation the loop reports when the precondition is missing.

**Actions available**:

- Add the local AI reviewer to the configuration alongside the expensive
  reviewer.
- Choose a reviewer that is not expensive, or drop the expensive one.
- Force a single justified run of the expensive reviewer.

**Considerations**:

- A swap can be made in the shared repository configuration or in a local
  override. The precondition applies to the effective configuration either way.
- The loop reads the shared configuration from the pull request's base branch,
  plus any local override. A shared-configuration change committed only on the
  pull request's own branch does not change what the loop sees for that pull
  request.

---

### Use Case 2: Recover after the configuration-error escalation

**Actor**: Operator.
**Preconditions**: The operator already swapped to an expensive reviewer without
the local AI reviewer, and the loop stopped with the configuration-error
escalation.

**Steps**:

1. The operator searches the playbook for the escalation reason the loop
   printed and finds it.
2. The operator learns that this is a repository configuration error, not a
   pull request defect, and that re-running the loop unchanged produces the same
   result.
3. The operator applies one of the documented options and re-runs the loop.

**Postconditions**: The pull request is reviewed by a configured reviewer, or the
forced run is justified on the pull request.

**Information shown**:

- That the stop costs no deferral rounds and that the loop did not mark the
  pull request ready.
- The same options as Use Case 1.

**Actions available**:

- The options from Use Case 1.

**Considerations**:

- A configured local reviewer whose evidence is missing or stale is a different
  case. The loop still defers it within its bounded budget, and the playbook must
  not describe that case as a configuration error.

---

## Business Rules

- The guidance must match the reviewer loop's current behavior. Unless the
  operator forces the expensive reviewer, a missing local AI reviewer stops the
  loop on its first evaluation with a configuration-error escalation. It never
  defers, and it never escalates by exhausting the deferral budget.
- No workflow document may still say that a missing local AI reviewer leads to
  repeated deferrals until the cap. The issue's original option "let the deferral
  budget run out" no longer exists and must not be offered.
- The playbook links to the existing authoritative descriptions, the reviewer
  configuration guide, the Codex GitHub guide and Protocol 93, instead of
  restating the full gate contract.
- Forcing an expensive reviewer is a one-off that must be justified on the pull
  request. The playbook must not present it as a standing configuration.
- The playbook must not tell the operator to apply readiness labels or remove
  failure labels by hand to get past the escalation.

---

## Acceptance Criteria

- [ ] AC1: The provider contingency playbook has a section on swapping a reviewer
  platform that states, before any configuration step, that an expensive reviewer
  (Codex GitHub today) needs the local AI reviewer configured in the draft or
  ready reviewer list of the effective configuration, unless the operator forces
  a single run. It also says that the effective configuration is the base
  branch's shared configuration plus any local override.
- [ ] AC2: That section names the escalation reason the loop prints when the
  precondition is missing, exactly as the loop prints it, so an operator can find
  the section by searching for it.
- [ ] AC3: That section lists three options: add the local AI reviewer, drop or
  replace the expensive reviewer, or force a single justified run. It also says
  that re-running the loop unchanged cannot clear the escalation.
- [ ] AC4: That section says the stop happens on the first evaluation, spends no
  deferral budget and does not mark the pull request ready. It keeps this
  case separate from a configured local reviewer with stale or missing evidence,
  which still defers.
- [ ] AC5: The playbook links to the reviewer configuration guide, the Codex
  GitHub guide and Protocol 93 for the full gate contract, and every link
  resolves.
- [ ] AC6: A search of the workflow documentation (`docs/workflow/`,
  `docs/testing/workflow/`), `AGENTS.md` and the agent, command and skill
  surfaces (`.claude/`, `.cursor/`, `.agents/`, `.codex/`) finds no text saying
  that a missing local AI reviewer causes deferral until the cap, and no text
  offering "let the deferral budget run out" as a way out. Historical records
  (changelog entries, retrospective metrics and earlier development folders) are
  excluded.
- [ ] AC7: The reviewer configuration guide still states the precondition at the
  point where reviewer lists are configured, consistent with the playbook
  wording. Edit it only if a wording conflict is found.

---

## Coverage Matrix

Brief objectives from issue #1813, mapped against what PR #2218 already
delivered:

| # | Brief objective | Coverage |
| --- | --- | --- |
| O1 | Document the gate's exit paths in the provider contingency playbook | AC1, AC2, AC3, AC4, AC5 |
| O2 | Document the exit paths in the reviewer configuration reference | Delivered by #2218 (reviewer configuration guide, Platform Configuration); verified by AC7 |
| O3 | Exit path (a): add the local AI reviewer | AC3 |
| O4 | Exit path (b): force the expensive reviewer | AC3 |
| O5 | Exit path (c): let the deferral budget run out | Superseded by #2218; AC6 makes sure no document still offers it |
| O6 | Make the precondition discoverable at swap time | AC1, AC2 |
| O7 | Alternatively, surface the precondition during configuration resolution | Out of Scope (see Deferral Note D1) |
| O8 | Fix the silent failure mode | Delivered by #2218 (first-evaluation configuration-error escalation) |

---

## Out of Scope (MVP)

- Changing the reviewer loop or the expensive-reviewer gate. #2218 already made
  the stop immediate and distinct.
- Changing the reviewer roster or its comments in the repository workflow
  configuration file. A follow-up recommendation is recorded in Deferral
  Note D2.
- A pre-dispatch configuration check that warns about the missing local reviewer
  before the loop runs (Deferral Note D1).
- A repository-level waiver that lets an expensive reviewer run without local
  evidence. That is a gate-semantics decision #2218 left open.
- The advisory-only fallback reviewer (#1594) and configurable reviewer timing
  (#1563). Both are orthogonal.

### Deferral Notes

- **D1 — surface the precondition during configuration resolution.** The brief
  offered this only as an alternative to documentation. Since #2218 the loop
  already reports the problem on its first evaluation, with a distinct reason and
  without spending budget. A pre-dispatch warning would add a code change and a
  new check outcome for a small gain over that. Human confirmation is not
  requested; it can be filed as its own item if wanted.
- **D2 — workflow configuration comment.** This repository's workflow
  configuration says Codex GitHub can be re-enabled by adding it back to the
  ready reviewer list. Without the local AI reviewer, that change now stops the
  loop with the configuration-error escalation. The roster section of that file is
  outside this item's authority, so the wording fix is recommended to a human
  maintainer rather than made here. Human confirmation is requested for that
  follow-up only.
