# Record the model used in workflow PR bodies — Spec

---

## Overview

Workflow pull requests do not record which AI model produced them. The
framework routes stages and agents to different models, and runners can
override that routing for a single run. Once a pull request merges, nobody can
tell which model wrote the change. Retrospectives therefore cannot connect
review rounds, reviewer findings or post-merge defects to the model that
produced the work.

This feature adds a **Model Used** section to the pull requests that workflow
agents open during implementation. The section names the runner, the model and
the reasoning effort when known, and says how the model was known. One shared
definition describes the section and how to produce it, so that other stages
can adopt it later without inventing a second format. Retrospectives can read
the section back.

**Delivery split (operator decision, 2026-12-11)**: this item covers the
pull requests opened by the implementation stage (Protocol 03) and the shared
definition. Spec pull requests (Protocol 01) and plan pull requests
(Protocol 02) are deferred to follow-up #2316, because epic #1470 is editing
those protocols. #2111 is still closed by its implementation pull request; the
remaining stages are tracked by #2316.

---

## Use Cases

### Use Case 1: An agent opens an implementation pull request

**Actor**: The implementing agent (the developer role, or a parent running the
implementation stage inline), on any supported runner: Claude Code, Cursor,
Codex, DSH or another runner that follows the protocols.
**Preconditions**: The agent has finished the implementation and is about to
open the draft pull request, on any implementation path: full pipeline,
refactor, fast track or hotfix, including the hotfix backport pull request.

**Steps**:

1. The agent determines which runner it is running in and which model it is
   running as, using the shared definition's rules for that runner.
2. The agent produces the Model Used section with the shared mechanism.
3. The agent includes the section in the pull request description and opens
   the pull request.

**Postconditions**: The pull request description contains exactly one Model
Used section with one entry for the authoring stage.

**Information shown**:

- The stage that contributed (for example, Implementation).
- The runner (for example, Claude Code).
- The model identifier, exactly as the runner exposes it (for example,
  `claude-opus-5-5`).
- The reasoning effort when the runner reports it or the invocation sets it;
  otherwise "not reported".
- How the model was known: reported by the runner, configured, or unknown.

**Actions available**:

- None beyond opening the pull request. The section never asks a human to act.

**Considerations**:

- When the implementing agent is a dispatched subagent, the entry describes
  that subagent's model, not the parent's.

---

### Use Case 2: The agent cannot tell which model it is

**Actor**: The implementing agent.
**Preconditions**: The runner does not expose the exact model, for example
because the agent's configured model setting delegates the choice to the runner
(such as an automatic or inherited setting) and nothing reports the result.

**Steps**:

1. The agent follows the shared definition's rules and finds no reported or
   configured exact model.
2. The agent records the model as Unknown, with a short reason.
3. The agent opens the pull request as normal.

**Postconditions**: The pull request carries a Model Used entry that says
Unknown and why. Nothing else in the run changes.

**Information shown**:

- The runner, when known.
- Unknown, with a reason such as "runner did not expose the model" or "only a
  tier is configured".
- The configured setting, when one exists (for example, an automatic setting
  or a tier name), labelled as a setting and not as a model.

**Actions available**:

- None. Unknown is a valid, complete entry.

**Considerations**:

- The agent never guesses. A tier name, a template default or a model table in
  the documentation is not evidence of which model ran.

---

### Use Case 3: A different model adds commits to an open pull request

**Actor**: Any agent that pushes commits to an open workflow implementation
pull request: a review-fix pass during the internal review gate or the
automated reviewer loop, or a later run that resumes the item.
**Preconditions**: The contributing agent's stage, runner and model are not
already listed in the pull request's Model Used section.

**Steps**:

1. The agent pushes its commits.
2. The agent adds one entry for its own contribution, naming its stage (for
   example, Review fix), runner and model, following the same rules as Use
   Case 1 and Use Case 2.

**Postconditions**: The section lists every distinct contributor that
authored commits on the pull request, each with the stage it contributed to.

**Information shown**:

- One entry per distinct contributor, in the order they first contributed. A
  contributor is distinct when its stage, runner or model differs from every
  listed entry. The same model contributing in a second stage therefore gets a
  second entry.

**Actions available**:

- None.

**Considerations**:

- A contributor whose stage, runner and model already appear does not add a
  duplicate entry. "How known" is not part of the comparison: the same model
  recorded once as Reported by runner and once as Configured is the same
  contributor. For Unknown entries, "model" compares as Unknown, so a second
  Unknown contributor in the same stage on the same runner adds no entry.
- When the pull request has no Model Used section (for example, it was opened
  before this feature), the contributor adds the section with its own entry
  only. It never invents an entry for the original author.
- When the existing section cannot be read, the contributor leaves the
  description unchanged and reports the problem in its run summary. It does not
  stop the run.
- Reviewers that only comment and push no commits are not contributors and are
  not listed. The reviewer loop already records them elsewhere.

---

### Use Case 4: A retrospective reads the model back

**Actor**: The retrospective analyst (Protocol 06 or 06b).
**Preconditions**: The retrospective scope includes merged workflow pull
requests.

**Steps**:

1. The retrospective reads each pull request's Model Used section.
2. It reports, per pull request, the contributing stages, runners and models.
3. Where useful, it relates models to the review rounds and findings it already
   analyzes.

**Postconditions**: The retrospective's findings say which model produced each
analyzed pull request, or that the model was not recorded.

**Information shown**:

- Per pull request: each recorded entry, or "not recorded" when the pull
  request has no Model Used section, which includes every pull request created
  before this feature.

**Actions available**:

- None beyond the retrospective's existing actions.

**Considerations**:

- A malformed or partial section is reported as found but unreadable, never
  silently treated as Unknown or as not recorded.

---

## Business Rules

- **One shared definition.** A single framework document defines the section:
  its heading, the information each entry carries, the per-runner rules for
  knowing the model, the Unknown rule and the multi-contributor rule. A single
  shared mechanism produces the section. Protocol 03 refers to both and does
  not restate them. Protocols 01 and 02 will refer to the same definition when
  #2316 adopts it.
- **Heading.** The section heading is exactly `## Model Used`. Each pull
  request description has at most one such section. A description with more
  than one is treated as a section that cannot be read.
- **Model knowledge, in order of preference.**
  1. **Reported by the runner**: the runtime states the exact model the agent
     is running as. Examples: Claude Code tells the session its exact model
     identifier. A DSH parent records the provider and model it actually
     dispatched and passes them to the child it dispatches. The child records
     them as Reported by runner.
  2. **Configured**: no runtime report exists, but the agent's own definition
     or the invocation pins an exact model. Examples: a Claude Code or Cursor
     agent file that names a specific model, or a model selected explicitly for
     a Codex task or profile.
  3. **Unknown**: neither exists. This includes a configured setting that lets
     the runner choose (automatic, inherited) and a tier name with no exact
     model.
- **Never guess.** An entry never takes its model from a tier table, a
  template default or another agent's setting. It never takes it from a parent
  session that did not itself author the recorded commits either. A parent that
  runs the stage inline records its own model. A DSH child records the model
  its parent reports having dispatched, as the rule above allows.
- **Effort.** The reasoning effort is recorded when the runner reports it or
  it is set explicitly for this run. Explicit settings include an invocation
  option, an effort pinned in the agent's own definition, and the selected
  Codex profile or DSH route. Otherwise the entry says it was not reported. A
  tier name is not an effort.
- **Informational only.** The section never blocks anything. Its absence, an
  Unknown entry or a malformed section does not stop the internal review gate,
  the automated reviewer loop, CI, the readiness labels or the merge gate.
  Whether the pull-request quality gate (#2110) enforces the section is #2110's
  decision; this feature asks for no enforcement.
- **No private data.** Entries contain only public runner names, public model
  identifiers, effort levels and the stage name. They never contain account
  identifiers, API keys, quota details, local file paths or prompt content.
- **Contributors are appended, never rewritten.** A later contributor adds its
  own entry. It does not change or remove another contributor's entry. An agent
  may correct its own entry.
- **Unchanged otherwise.** Every other part of each implementation path's pull
  request description stays as it is today.

---

## Statuses / Enum Values

How an entry's model was known:

| Code value | Display label | Description |
| --- | --- | --- |
| `reported` | Reported by runner | The runtime stated the exact model. |
| `configured` | Configured | An exact model pin in the agent definition or invocation; nothing confirmed it at runtime. |
| `unknown` | Unknown | No exact model was available; the entry gives the reason. |

There are no transitions. An entry's value is fixed when the entry is written,
apart from the contributor correcting its own entry.

---

## Acceptance Criteria

- [ ] AC1: The framework has one shared definition of the Model Used section.
  It states the heading, the information in each entry (stage, runner, model,
  effort, how known), the three "how known" values with their display labels,
  the never-guess rule, the Unknown rule, the multi-contributor rule, the
  informational-only rule and the no-private-data rule.
- [ ] AC2: The shared definition says, for each of Claude Code, Cursor, Codex
  and DSH, where the agent finds its model and which result applies when the
  configured setting is automatic, inherited or a tier only. For DSH it says
  that the parent passes the provider and model it dispatched to the child. It
  also gives a rule for any other runner.
- [ ] AC3: A shared mechanism produces a correctly formatted Model Used section
  from the stage, runner, model, effort and how-known values. Given no model,
  it produces an Unknown entry with the supplied reason. It never fills a
  missing model from a default. It rejects a "how known" value outside the
  three defined values.
- [ ] AC4: The shared mechanism can add a contributor entry to an existing
  section without changing the entries already there. It adds nothing when an
  entry with the same stage, runner and model (Unknown counting as one model)
  is already listed, whatever its "how known" value. It adds an entry when only
  the stage differs. Given a description with no section, it adds a section
  holding only the new entry. Given a section it cannot read, including a
  description with more than one Model Used heading, it leaves the description
  unchanged and reports that result.
- [ ] AC5: The shared mechanism can read the entries back out of a pull request
  description. It distinguishes three results: entries found, no section (not
  recorded) and a section it cannot read. More than one Model Used heading
  counts as a section it cannot read.
- [ ] AC6: Protocol 03 requires the Model Used section in the pull request
  description on every implementation path (full pipeline, refactor, fast track,
  hotfix and the hotfix backport). It points to the shared definition and
  mechanism instead of restating them. The requirement covers the description
  however the pull request is opened, including a product-repository
  implementation pull request opened through the cross-repository flow in
  workflow-hub mode.
- [ ] AC7: The workflow surfaces that mirror Protocol 03's pull-request steps
  carry the same requirement and point to the same shared definition. These
  are the developer agent definitions for Claude Code and Cursor, the Codex and
  DSH implementer skill in each skill tree that ships it, and any command
  definition that restates Protocol 03's pull-request step.
- [ ] AC8: The guidance for every agent that pushes commits to an open
  workflow implementation pull request tells it to add its own contributor
  entry when its stage, runner and model are not already listed. This covers
  review-fix passes during the internal review gate and the automated reviewer
  loop, and resumed implementation runs. The guidance lives in the
  single-item orchestration protocol's review-fix steps, the automated
  reviewer loop protocol's fixer step, and every mirror surface of those steps
  (the code-reviewer agent definitions and the matching skills).
- [ ] AC9: The retrospective protocol reads the Model Used section of each
  analyzed pull request and reports its entries, "not recorded" or "unreadable"
  as AC5 defines them.
- [ ] AC10: No reviewer gate, CI check, readiness label rule or merge gate
  starts requiring or evaluating the section. A pull request with no section, or
  with only Unknown entries, completes the workflow exactly as it does today.
- [ ] AC11: The implementation pull request for this item carries its own Model
  Used section, produced with the shared mechanism, naming the runner and model
  that authored it.

---

## Out of Scope (MVP)

- **Spec and plan pull requests (Protocols 01 and 02)**, and their mirror
  surfaces (the product-manager and tech-lead agent, command and skill
  definitions). Deferred to #2316. *Deferral Note*: the brief asks for spec,
  plan and implementation pull requests. Protocols 01 and 02 are being edited
  by epic #1470, and the operator chose on 2026-12-11 to deliver the
  implementation stage and the shared definition now. #2316 depends on this
  item's shared definition and on #1470 releasing those protocols. Human
  confirmation: already given by the operator's scope decision.
- **Enforcement.** The pull-request quality gate (#2110) decides whether and
  how to enforce the section. *Deferral Note*: the brief asks whether #2110
  should enforce the section. The operator recommends informational now, and
  #2110 owns any enforcement. Human confirmation: already given.
- **Backfilling** existing or merged pull requests.
- **Release, backport-to-develop-from-release, graduation and post-merge QA fix
  pull requests** (Protocols 05, 05b and 08). They are not implementation-stage
  pull requests and can adopt the shared definition later.
- **Context window and tool-use details** (recorded by the reference project).
  The brief asks for runner, model and effort only.
- **Reviewer models** for reviewers that only comment. The reviewer loop
  already records which reviewers ran.
- **Human-authored entries** (the reference project's "None — human-authored").
  Workflow agents open these pull requests, and an entry is defined only for an
  agent contributor. A human may still edit the description; the read-back
  reports an entry outside the defined shape as a section it cannot read.
- **Changing any runner's model routing or agent model pins.**

---

## Coverage Matrix

| Brief objective | Covered by |
| --- | --- |
| Spec, plan and implementation PRs include a Model Used section with runner, model ID and effort when known | Implementation PRs: AC1, AC3, AC6, AC7, AC11. Spec and plan PRs: Out of Scope, deferred to #2316 |
| A PR produced across several models lists each contributor model by stage | AC4, AC8 (Use Case 3) |
| Retrospectives can read it back | AC5, AC9 (Use Case 4) |
| Open question: where the section lives (shared template or helper) | AC1 (shared definition) and AC3 (shared mechanism) |
| Open question: how an agent knows its model ID per runner, and what to write when it cannot | AC2, AC3 (Use Case 2, Business Rules) |
| Open question: whether #2110 enforces the section | AC10; Out of Scope (enforcement) |

---

## Assumptions

No human was available for the alignment conversation. These assumptions stand
in for it. The operator's scope decision of 2026-12-11 is recorded as a
confirmed decision, not an assumption.

1. Only agents that push commits count as contributors. Comment-only reviewers
   are excluded.
2. The hotfix backport pull request is in scope because Protocol 03 opens it.
3. Recording effort as "not reported" is preferable to leaving the field out,
   so that every entry has the same shape.
4. The section's heading matches the issue's wording, `## Model Used`, so
   #2110 and #2316 can find it by that exact name.
5. An Unknown entry is a complete, valid entry and needs no follow-up.
