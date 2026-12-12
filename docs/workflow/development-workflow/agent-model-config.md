# AI Agent Model Configuration

This document explains the _model tier_ assigned to each agent, the rationale behind each choice, and how to override them when needed.

This template is designed to be **LLM-provider agnostic**. The concrete model IDs you use will depend on:

- Which provider(s) you have access to (Anthropic, OpenAI, Google, etc.)
- Which agent runner you use (Claude Code, Codex, Cursor, CI runner, etc.)
- Your cost/latency targets and context-window needs

---

## Model Tiers

Use a small set of tiers and map them to your provider’s current model lineup.

- **`economy`**: fast + cheap; good for mechanical coordination and checklist-style work
- **`balanced`**: general-purpose; best cost/quality default for most writing + coding tasks
- **`premium`**: highest reasoning reliability; reserve for architecture and high-leverage planning

If you prefer different names (`small/medium/large`, `fast/standard/pro`, etc.), keep the same intent.

---

## Agent Assignments (Tier-Based)

| Agent                          | Tier       | Rationale                                                                                                                                                                                                                                                                                                                                                  |
| ------------------------------ | ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `orchestrator`                 | `economy`  | **Portfolio Orchestrator**. Reads state, builds batches, and dispatches Work Item Runners; mechanical coordination that should stay fast and cheap.                                                                                                                                                                                                        |
| `item-orchestrator`            | `balanced` | **Work Item Runner**. Single-item control loop supervises review-fix-review cycles where parsing findings, determining correct fixes, and verifying them requires capable reasoning. Economy models struggle with multi-step reasoning in fix loops; balanced (sonnet minimum) is required.                                                                |
| `automated-reviewer-loop`      | `economy`  | Runs review + CI loop for a PR; mechanical coordination like the orchestration agents, no deep reasoning required.                                                                                                                                                                                                                                         |
| `product-manager`              | `premium`  | Spec writing is the highest-leverage task in the pipeline — a weak spec cascades into worse plans and worse implementations. While the spec template provides scaffolding, the creative and judgment-heavy work of capturing requirements, edge cases, and acceptance criteria benefits from deeper reasoning that a premium model provides more reliably. |
| `spec-reviewer`                | `balanced` | Review against a checklist. A balanced model is well within the capability required.                                                                                                                                                                                                                                                                       |
| `tech-lead`                    | `premium`  | Architecture decisions and implementation planning are the highest-reasoning tasks in the workflow. A weak plan is expensive to fix downstream — this is where a premium model pays for itself.                                                                                                                                                            |
| `implementation-plan-reviewer` | `balanced` | Validating a plan against a spec and codebase is review work; no architectural invention required.                                                                                                                                                                                                                                                         |
| `developer`                    | `balanced` | Code generation at scale. A balanced model is typically the cost/quality sweet spot for coding tasks, especially with a strong spec + plan.                                                                                                                                                                                                                |
| `code-reviewer`                | `balanced` | Code review against known standards and a completed spec. A balanced model is capable here.                                                                                                                                                                                                                                                                |
| `project-setup`                | `balanced` | Structured onboarding conversation with clear protocol guidance. A balanced model is sufficient.                                                                                                                                                                                                                                                           |
| `smoke-tester`                 | `balanced` | Executes the smoke test runbook using browser automation. A balanced model is sufficient for following step-by-step testing instructions.                                                                                                                                                                                                                  |
| `retrospective`                | `balanced` | **Retrospective Analyst**. Reads PR metadata and git history, synthesizes findings across multiple PRs, and identifies workflow patterns; the synthesis and pattern-recognition work requires a capable model — economy tier produces shallow, low-signal retrospectives.                                                                                  |

### Runner Notes

Use the tier names as stable policy and map them to whatever your current runner and provider support.

- In Claude Code, map the tier to the model family or explicit model ID configured in `.claude/agents/*.md`.
- In Cursor, set `.cursor/agents/*.md` to `auto` for ordinary QA agents, pin `composer-2.5` for coordination loops and for code implementation and review, and pin a high-reasoning model for agents that author or review specs and plans. Those `model:` fields are the source of truth for Cursor runs (see "Cursor model source of truth" below).
- In Codex, keep skills tier-based (`economy`, `balanced`, `premium`) and explicitly select a supported task model/effort or dispatch a configured native role. Skill prose does not enforce a model. See [Codex model routing](integrations/codex-model-routing.md).
- In DSH, optional `models.dsh.tiers` and `models.dsh.roles` map this canonical catalogue to child routes. Before each fresh dispatch, the parent resolves the role, passes provider/model and configured reasoning_effort when the frozen session allowlist permits them, and records SOURCE/file/tier plus actual dispatch. Disabled selection or an exact-pair denial produces a visible inherited fallback. No policy inherits the session; the headless default remains separately pinned by its profile/overlay. DSH has no in-repo per-role agent files. See [`integrations/dsh.md`](integrations/dsh.md#project-role-and-tier-routing).

Activation requires the exact `# adf-models-dsh: v1` first physical line and
`# adf-models-dsh: end` close in each contributing file. Bare policy without
that opener remains inactive legacy data. Inside, use the documented strict
subset: two-space block mappings, known keys, one-line quoted/bare strings and
`{}` only. Lists with or without indentation, nonempty flow collections,
multiline values, tags/directives, duplicates and wrong types fail closed.
`validate`, `model-route` and `model-routes` share the same policy reading path
and first CODE/FILE/FIELD/MESSAGE error, exit 2 and empty stdout. The legacy tail
and unactivated files retain the existing dependency-free reading contract.
See the [format and activation guide](integrations/dsh.md#explicit-activation-and-strict-format).

YAML anchors, aliases and merge keys are unsupported in `models.dsh`; use explicit block mappings. Unsupported node syntax fails closed before dispatch. The activated strict parser does not apply YAML reference/merge semantics, and quoted scalar characters remain ordinary text.
- In any runner, prefer keeping the tier intent stable even when provider model names change.

### Claude Code model defaults (template)

Claude Code agents pin concrete model IDs in `.claude/agents/*.md`.

| Tier | Claude Code `model` (template default) | Used for |
| ---- | -------------------------------------- | -------- |
| `economy` | `claude-haiku-4-5-20251001` | Portfolio orchestration and mechanical reviewer-loop coordination |
| `balanced` | `claude-sonnet-5` | Implementation, review, setup, QA, smoke testing, item orchestration, and retrospectives |
| `premium` | `claude-opus-5` | Spec writing and technical planning |

### Codex model selection

Codex skills store recommended tiers rather than model pins. Map each tier to models available in your active account/provider catalog; select effort separately according to the model and task. The Agent Assignments table above remains the role policy.

Use [Codex role and model routing](integrations/codex-model-routing.md) for the audited skill surfaces, task/profile examples, opt-in native reviewer configuration, explicit dispatch and optional Responses router requirements. A task invocation selects its own model; a custom-agent file applies only to the named spawned role. These are separate from skill metadata.

The adapter's version-labeled smoke evidence does not establish live router or cross-provider role parity. #1760 remains an independent OpenCode adapter track; the separate reviewer-effort variable in #1895 is outside the Codex guidance change.

### Cursor model source of truth

For Cursor runs, the `model:` field in each checked-in `.cursor/agents/<agent>.md`
file is authoritative. The "Cursor model defaults (template)" table below is
the template's starting point and an example of the tier split. It does not
override a repository's local pins, and it does not describe what a downstream
repository actually runs.

Downstream repositories may pin other model families, such as Grok, Composer,
or a provider-specific ID the template never ships. Those pins must be honored
as written, including a checked-in `inherit`. No table in this document, the
Claude Code defaults table included, is a substitute for the value an agent
file resolves to.

Before dispatching a Cursor stage subagent, an orchestrating role (`/run-item`,
`/run-items`, `/run-epic`, the item or portfolio orchestrator, or a parent
running inline) resolves the target agent's model from the checkout being run:

1. If `.cursor/agents/<agent>.md` exists, use its `model:` value.
2. If it does not exist, Cursor resolves the agent through the location
   precedence described after "Cursor model field values" below; use the
   `model:` value of the file that resolves, and name that file in the run
   summary.
3. If no agent file resolves, or the resolved file has no `model:` field,
   report the gap in the run summary. Do not fill it from any table in this
   document.

A one-off override from "Option 1" below changes the model only when the run
actually dispatches it. Creating a duplicate agent file (for example
`developer-premium.md`) does not change which agent `/run-item` dispatches: the
run still dispatches the standard role (`developer`) and uses that role's pin.
The duplicate applies only when the human explicitly names it as the stage
agent to dispatch for that run, and the run summary records that substitution.
Switching the Composer model affects only agents whose resolved `model:` is
`inherit`.

### Cursor model defaults (template)

These are the values this template ships in `.cursor/agents/*.md`. Read the
local files for the values in force; see "Cursor model source of truth" above.

Set models in `.cursor/agents/*.md` so subagents do not inherit the parent Composer model during long orchestration or review-fix loops. The template default is `composer-2.5` for economy coordination agents and for code implementation and review, `auto` for lower-risk balanced agents, and `claude-opus-5-5-high` for authoring and reviewing specs and plans. `composer-2.5` is Composer 2.5 with Fast mode off, the cheapest Cursor model; Opus 5.5 is the premium choice and has low cache-read pricing for long definition sessions. If Cursor exposes these models under different IDs (check with `cursor-agent models`), update the pinned value but preserve the same split. See the Cursor model field value guide below for when `inherit` is acceptable.

The `composer-2.5` economy assignments below are intentional for high-volume orchestration loops where predictable cost and latency matter more than deep reasoning. The remaining `auto` assignments are for lower-risk balanced agents that primarily verify or run checklist-style workflows; Cursor may route those runs to different concrete models over time, so their cost and latency can vary by workspace settings. `developer` and `code-reviewer` also use `composer-2.5` because their sessions are long and dominated by cache reads; move a single run to a stronger pinned model (see "Overriding the Model for a Task") when a task needs it. Spec and plan authors and reviewers stay pinned to Opus 5.5 to keep definition quality predictable.

Cursor Task/subagent runs consume quota for the model selected by the subagent's
`model` field. Setting the Composer to a cheaper or more expensive model does
not automatically change a pinned subagent. Treat `auto`, pinned IDs,
and `inherit` as quota controls:

- `composer-2.5` is the predictable low-cost path for high-volume coordination.
  Avoid `-fast` variants in long loops: Composer 2.5 Fast costs about 6x more
  per token.
- `auto` lets Cursor choose the backing model, so quality, latency, and quota
  usage can change with workspace settings.
- A pinned model gives predictable capability and predictable quota class, but
  it can exhaust that model's quota sooner during long review-fix loops.
- `inherit` intentionally spends whatever model the Composer currently uses;
  use it only when that inheritance is the desired override.

| Agent | Tier | Cursor `model` (template default) |
| ----- | ---- | ----------------------------------- |
| `orchestrator` | `economy` | `composer-2.5` |
| `automated-reviewer-loop` | `economy` | `composer-2.5` |
| `item-orchestrator` | `balanced` | `auto` |
| `developer` | `balanced` | `composer-2.5` |
| `code-reviewer` | `balanced` | `composer-2.5` |
| `spec-reviewer` | `balanced` | `claude-opus-5-5-high` |
| `implementation-plan-reviewer` | `balanced` | `claude-opus-5-5-high` |
| `smoke-tester` | `balanced` | `auto` |
| `retrospective` | `balanced` | `auto` |
| `project-setup` | `balanced` | `auto` |
| `design-reviewer` | `balanced` | `auto` |
| `post-merge-qa` | `balanced` | `auto` |
| `product-manager` | `premium` | `claude-opus-5-5-high` |
| `tech-lead` | `premium` | `claude-opus-5-5-high` |

Update pinned IDs and tier mappings when your provider deprecates a model; keep the tier intent stable.

### Cursor dispatch profiles

Applies only in a Cursor environment; other runners are unchanged. Profile
selection is declared, not automatically detected, per
`integrations/cursor-dispatch-profiles.md` (the canonical, normative source).
For an environment or orchestration layer whose handoff behavior has not been
directly observed, the profile recorded below is an explicit assumption, not
an observed fact, and takes the more restrictive of the profiles under
consideration until confirmed by observation.

**Profile and evidence marker per environment x layer**:

| Environment | Layer | Profile | Evidence marker | Rationale |
| --- | --- | --- | --- | --- |
| Cursor Desktop | Portfolio | Native handoff (`cursor-native-handoff`) | confirmed by observation | The two-hop handoff holds on desktop, naming the portfolio orchestrator |
| Cursor Desktop | Epic | Native handoff (`cursor-native-handoff`) | confirmed by observation | Same, naming the epic runner |
| Cursor Desktop | Item | Native handoff (`cursor-native-handoff`) | confirmed by observation | Same, naming the work item runner |
| Cursor Remote Control | Portfolio | Parent orchestrated (`cursor-parent-orchestrated`) | explicit assumption | Onward-handoff failure is recorded only environment-wide ("frequently"); no portfolio-layer case is recorded, so onward capability cannot be confirmed at this layer and the conservative default applies. At this layer the current context absorbs the portfolio and item layers and runs items one at a time (Protocol 90 Step 4 Cursor-scoped paragraph) |
| Cursor Remote Control | Epic | Parent orchestrated (`cursor-parent-orchestrated`) | explicit assumption | No epic-layer case is recorded; onward capability is unconfirmed, so the conservative default applies |
| Cursor Remote Control | Item | Parent orchestrated (`cursor-parent-orchestrated`) | confirmed by observation | The recorded incident (one context doing orchestration and implementation at once) is an item-layer case |
| Cursor Cloud Agents | Portfolio | Inline fallback (`cursor-inline-fallback`) | explicit assumption | Nothing observed for this environment, so initial handoff cannot be confirmed and the matrix assigns inline fallback |
| Cursor Cloud Agents | Epic | Inline fallback (`cursor-inline-fallback`) | explicit assumption | Same |
| Cursor Cloud Agents | Item | Inline fallback (`cursor-inline-fallback`) | explicit assumption | Same |

Consequence for Cloud Agents: a mutating bounded run stops with
`dispatch_handoff_unavailable` recording that initial handoff is unconfirmed,
rather than absorbing a role. An operator who observes and records in run
output that initial handoff is available makes the **next** run declare
afresh against the confirmed facts (parent orchestrated if onward handoff is
unavailable or unconfirmed, native handoff if both are available); a run
never upgrades in place. The same applies to a Remote Control portfolio or
epic layer once an operator observes and records the onward fact for that
layer: the next run declares afresh.

**Model assignment per environment x layer** (evidence marker in the last
column; the tiers come from the Agent Assignments table above — Portfolio
Orchestrator `economy`/`composer-2.5`, Work Item Runner `balanced`/`auto`; the epic
layer has no dedicated agent file, so it takes the Work Item Runner tier
(`balanced`) as its floor; stage roles always keep their own configured
models under every profile):

| Environment | Portfolio layer model | Epic layer model | Item layer model | Evidence marker |
| --- | --- | --- | --- | --- |
| Cursor Desktop | Portfolio Orchestrator agent's own model: `economy` / `composer-2.5` | Epic-layer role's model: `balanced` / `auto` | Work Item Runner agent's own model: `balanced` / `auto` | explicit assumption (the framework documents that a Cursor subagent's frontmatter `model` applies on native handoff, but no model observation is recorded) |
| Cursor Remote Control | The floor is the highest tier among the layers the run absorbs: a `/run-work` scan absorbs nothing (observing), so the `economy` floor applies (`composer-2.5` where selectable); `/run-items` absorbs the portfolio **and** item layers, so the `balanced` floor applies (`auto` where selectable) | Absorbing current context must run at `balanced` or higher, `auto` where selectable | Absorbing current context must run at `balanced` or higher, `auto` where selectable | explicit assumption at every layer (the remote session's model is not switched by role frontmatter, and no model observation is recorded) |
| Cursor Cloud Agents | No role absorbed (inline fallback, read-only): the session's own model reports findings; no role floor applies | Same as Cloud portfolio | Same as Cloud portfolio | explicit assumption (profile and model). When an operator later confirms initial handoff, the next run uses the Remote Control or Desktop row the confirmed facts assign, including its model floor |

Under `cursor-parent-orchestrated`, the absorbing context never uses `inherit`
as a substitute for the floor: if the session model is below the absorbed
role's tier, the declaration records the shortfall and the operator switches
the session model before the first mutating action. Under
`cursor-inline-fallback` no orchestration role is absorbed, so no role floor
applies. Unobserved environments use the more restrictive applicable profile
until an operator confirms otherwise in run output.

See also:

- [`provider-contingency-runner-failover.md`](provider-contingency-runner-failover.md) — quota, timeout, and runner-switch recovery
- [`integrations/llm-router.md`](integrations/llm-router.md) — optional tier-based fallback chains (experimental)

---

## Tool Restrictions

Agents only get `Bash` when they need it to carry a stage through branch creation, commits, pushes, PR creation, or readiness loops. Agents only get `Agent` when they need to dispatch sub-agents to handle stage-specific work.

| Agent                          | Has Bash? | Has Agent? | Reason                                                                                                                                                                        |
| ------------------------------ | --------- | ---------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `orchestrator`                 | ✅        | ✅         | Portfolio Orchestrator: needs `git branch`, `git status`, helper scripts, and issue / PR inspection to build and supervise batches; dispatches `item-orchestrator` sub-agents |
| `item-orchestrator`            | ✅        | ✅         | Work Item Runner: needs helper scripts, git / PR inspection, and readiness loops to keep one item moving end to end; dispatches stage agents (developer, code-reviewer, etc.) |
| `automated-reviewer-loop`      | ✅        | ✅         | Runs pr-review-loop.sh, pr-ci-loop.sh, git; dispatches fixer agents (spec-reviewer, implementation-plan-reviewer, code-reviewer) when needs_fixes                             |
| `product-manager`              | ✅        | ❌         | Creates spec branches / PRs and may run readiness helpers                                                                                                                     |
| `spec-reviewer`                | ✅        | ❌         | May commit, push, and re-run fixes during spec review loops                                                                                                                   |
| `tech-lead`                    | ✅        | ❌         | May need to run commands to understand the codebase before planning                                                                                                           |
| `implementation-plan-reviewer` | ✅        | ❌         | May commit, push, and re-run fixes during plan review loops                                                                                                                   |
| `developer`                    | ✅        | ❌         | Runs build, lint, and test commands as part of implementation                                                                                                                 |
| `code-reviewer`                | ✅        | ❌         | May run lint or tests to verify applied fixes                                                                                                                                 |
| `project-setup`                | ✅        | ❌         | May need to initialize git, run project commands during setup                                                                                                                 |
| `smoke-tester`                 | ✅        | ❌         | Runs browser automation and test scripts; needs Bash for execution                                                                                                            |
| `retrospective`                | ✅        | ❌         | Needs `gh` CLI for PR metadata queries, `git` for history analysis, and `gh issue create` for backlog items; does not dispatch sub-agents                                     |

---

## Overriding the Model for a Task

If a specific task is unusually complex and you want a `premium` model for the `developer` agent — or you want to cut costs and use `economy` for a trivial spec — override the model temporarily.

**Option 1 — In-session override (runner-specific):**
Use your runner’s “one-off model override” mechanism.

Claude Code example (if applicable):

<!-- workflow-shell-contract: bash -->
```bash
bash -lc 'claude --agent developer --model claude-opus-5'
```

**Cursor:**
Cursor subagents use the `model` field in `.cursor/agents/<agent>.md`. To override for a single run:

- Switch your Composer's model before invoking the subagent (e.g., `/developer`); this takes effect only for an agent whose `model:` is `inherit`, or
- Create a duplicate agent file (e.g., `developer-premium.md`) with a different `model` value, and explicitly name it as the stage agent to dispatch for that run (see "Cursor model source of truth")

Use this decision path before overriding Cursor models:

1. If the task matches the normal workflow role, keep the checked-in subagent
   model so the tier policy and quota expectations remain stable.
2. If a run is failing because the selected model lacks reasoning capacity,
   temporarily move only that role to the next higher tier or a pinned
   high-reasoning model.
3. If quota or latency is the blocker and the task is mechanical, temporarily
   move only that role to `composer-2.5` or `auto`.
4. If you need the subagent to follow the current Composer model for one run,
   use `inherit` deliberately and record why; do not leave long-running
   orchestrators, item runners, reviewer loops, or fix-loop agents on `inherit`.
5. After the one-off run, restore the repository's tier intent unless the team
   is intentionally changing the default for future work.

**Option 2 — Permanent change:**
Edit the model configuration for the agent:

- **Claude Code**: Edit the `model` field in `.claude/agents/*.md`
- **Cursor**: Edit the `model` field in `.cursor/agents/*.md` (values: `auto`, `inherit`, or a specific model ID)

This affects all future invocations until changed back.

**Cursor model field values:**

- `composer-2.5`: Composer 2.5 with Fast mode off (template default for economy coordination agents and for code implementation and review). The old `fast` value no longer appears in Cursor's model catalog
- `auto`: Lets Cursor route to an appropriate model (template default for lower-risk balanced QA, setup, and retrospective agents)
- Pinned model ID: Uses that exact model (template default for spec and plan authoring and review agents, e.g. `claude-opus-5-5-high`)
- `inherit`: Uses the current Composer model — **discouraged** for orchestrators, item runners, fixer agents, and reviewer-loop agents because it leaks parent-session cost into long runs; reserve for intentional one-off overrides

**Precedence**: When multiple agent locations exist (`.cursor/agents/`, `.claude/agents/`, `.codex/agents/`), Cursor uses `.cursor/agents/` first, then `.claude/agents/`, then `.codex/agents/`.

### Recording the model in PR bodies

Implementation PRs record the runner and model that wrote them in a
`## Model Used` section (#2111). The assignments in this document are what an
entry calls Configured, but only when they pin an exact model ID: the
template's Claude aliases (`opus`, `sonnet`, `haiku`), Cursor `auto` and
`inherit`, and Codex tiers are not exact, so they are recorded as Unknown with
a reason. See [`model-used-section.md`](./model-used-section.md) for the
format and the per-runner rules.

---

## Expected Run Durations

The table below shows the typical and maximum expected wall-clock duration for the two agents most likely to be interrupted by an API stream timeout. Use these values to decide whether an agent run is still in progress or has likely timed out.

| Agent                     | Typical run | Consider timed out if no progress after |
| ------------------------- | ----------- | --------------------------------------- |
| `item-orchestrator`       | 5–15 min    | ~25 min                                 |
| `automated-reviewer-loop` | 2–10 min    | the sum of the configured reviewers' wait budgets, twice (see note) |

These estimates assume a single development item with a normal review-fix cycle. Runs that encounter multiple fixer cycles, slow CI, or rate-limited external reviewers can exceed the typical range — escalate to human only when the maximum threshold is crossed with no visible progress.

The `automated-reviewer-loop` threshold is no longer a single 20-minute wait. Each reviewer waits for its own budget (2400 s for Bugbot, 1800 s for Codex GitHub, 1200 s for the others, configurable under `review.wait_budgets`), the reviewers run one after another, and a No verdict yet result gets one automatic re-wait per revision. A loop is therefore still in progress until the sum of its reviewers' budgets has elapsed twice; for this repository's default reviewers (PR-Agent and `local-ai-reviewer`) that is about 80 minutes. See "Reviewer wait budgets and outcome classes" in [`protocols/93-automated-reviewer-loop-protocol.md`](protocols/93-automated-reviewer-loop-protocol.md#reviewer-wait-budgets-and-outcome-classes-1789).

---

## Resume a Timed-Out Agent Run

Long-running item-orchestrator agents can be interrupted mid-run (e.g., "API Error: Stream idle timeout" after ~20 minutes), leaving a PR in a partially-advanced state. This section explains how to detect and safely resume an interrupted run.

### Detection checklist

Inspect the PR with:

```bash
gh pr view <pr_number> --json isDraft,labels,comments,statusCheckRollup
```

| Signal                                                                                                               | Interpretation                                                                                                                                                                               |
| -------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| PR is non-draft                                                                                                      | The internal review gate (Step 7a) and `gh pr ready` completed                                                                                                                               |
| `ready-for-regression` present                                                                                       | Step 7b applied the label                                                                                                                                                                    |
| `ready-for-human-review` present **but** no reviewer loop summary comment                                            | **Incomplete** — the label was applied before Step 7 completed; the PR is not actually ready (**skip this check only when Step 7 was `skipped` because no review platforms are configured**) |
| No comment containing `"Automated Reviewer Loop Summary"`, `"Reviewer Loop Summary"`, or `"No blocking PR feedback"` | Step 7 (external automated reviewers) did not finish (**skip this check only when no review platforms are configured**)                                                                      |
| CI checks absent, or the latest run of a check in PENDING/FAILURE state                                               | Step 8 (CI loop) did not finish. The rollup keeps superseded runs, so a failure followed by a passing re-run is green; judge with `pr-ci-loop.sh`, not by scanning the raw rollup (#1559)      |
| `needs-fixes` label present                                                                                          | A prior run detected issues but the fix loop did not complete                                                                                                                                |

A PR that has readiness labels but **no reviewer loop summary comment** is the canonical sign of an interrupted run. The label alone is not a reliable completion signal.

### Resume command

```bash
# Determine the correct next step
./scripts/development-workflow/workflow-next-action.sh --pr <pr_number>

# Then re-invoke the item-orchestrator (or automated-reviewer-loop agent) for the PR
# Example (Claude Code):
#   /run-item --pr <pr_number>   (or deprecated /run-item-work)
```

The item-orchestrator uses the Step 8c independent verification gate to detect any missing labels or comments and automatically re-enters the correct resume point (Step 7a, Step 7, or Step 8).

For quota exhaustion, stream timeouts, and runner failover (Cursor ↔ Codex ↔ Claude Code), see [`provider-contingency-runner-failover.md`](provider-contingency-runner-failover.md).

### Cursor `/run-item` Handoff

Cursor users should start single-item work with `/run-item <target>`. After the
bounded prelude confirms scope, guardrails, policy, and checkpoints, Cursor may
route internally through `item-orchestrator` and the configured stage subagents
(`product-manager`, `tech-lead`, `developer`, `code-reviewer`, and related
roles). This keeps role-specific model assignments active without asking users
to invoke `item-orchestrator` directly. The internal handoff must preserve the
confirmed item/policy binding and must not duplicate the bounded prelude or
re-prompt for the same policy.

### Warning

**Do NOT manually apply `ready-for-human-review` to a PR that is missing the reviewer loop summary comment.** Doing so marks the PR as ready when the automated review step was never completed, defeating the purpose of the review loop. Always resume via the item-orchestrator and let it complete Step 7 and Step 8 before the label is applied.

---

## Updating Model IDs Over Time

Models change frequently across providers. When your provider releases new models (or deprecates old ones), update:

- The model IDs in your agent configuration (e.g. `.claude/agents/*.md` if you use Claude Code)
- Any docs where you’ve pinned concrete model IDs (prefer keeping docs tier-based)

Guideline: keep the **tier intent** stable (economy/balanced/premium) and swap in the closest current equivalents from your provider.
