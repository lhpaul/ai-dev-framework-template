---
name: run-work
description: "Read-only portfolio scan. No-target scan proposes batches with no dispatch. Two or more targets redirect to $run-items; a list containing a Linear identifier is ambiguous. Single targets redirect to $run-item or $run-epic. No mutation in any mode."
---

# Run Work

This is the Codex command-style alias for Claude Code `/run-work`.

`/run-work` is **portfolio scan and batch proposal only** — a fully read-only
command. It performs no mutation in any routing mode.

| Routing mode | Action |
| ------------ | ------ |
| `no_target_scan` | Protocol 90 scan + propose (no dispatch); operator uses `$run-items` to execute |
| `redirect_items` | Stop; tell the user to run `$run-items` with the resolved targets (never emitted for a list containing a Linear identifier) |
| `redirect_item` | Stop; tell the user to run `$run-item` with the resolved target |
| `redirect_epic` | Stop; tell the user to run `$run-epic --epic <n>` (a single Linear identifier is not checked for being epic-like and gets `redirect_item`) |
| `ambiguous` | Stop; report `stopReason`. A list containing a Linear identifier lands here; each one runs with `$run-item` |

1. Read `AGENTS.md` for repository-wide rules.
2. Run `./scripts/development-workflow/run-work-router.sh [<target>...] [--json]`.
3. Stop with **no mutation** when any routing mode other than `no_target_scan` is
   returned, or when stdout includes `REDIRECT_COMMAND=` (key=value output).
   With `--json`, also check `redirectCommand` in the routing record.
4. For `no_target_scan`, follow Protocol 90 Steps 1–3 (scan + propose) only.
   Do **not** dispatch items — present the proposal and emit the recommended
   `/run-items` command for the operator to execute.
   When proposing multiple implementation items, include Protocol 90's
   planless overlap disposition from `workflow-batch-overlap.sh`: concrete
   pairs and unconfirmed suspected pairs are serialized by default, and the
   proposal shows pair IDs, typed evidence, evidence hashes, and held-item
   reasons.
5. In `no_target_scan` output, keep Protocol 90 report categories distinct:
   `INFORMATIONAL - not actionable in this proposal`,
   `ACTIONABLE RESUME - can advance now`,
   `PROPOSED BATCH - your decision`, and
   `HELD - not included in proposed batch`. Approval applies only to
   `PROPOSED BATCH - your decision` items; informational records are excluded
   unless the operator explicitly names them in a separate bounded command.
6. In `workflow_hub`, preserve selected product repository context in
   implementation handoffs so later mutation-oriented commands can route the
   artifact owner, local path or remote identity, and PR/reviewer/cleanup work
   without re-resolving or guessing.
7. For single-item advancement use `$run-item`; for epic bounded runs use `$run-epic`;
   for multi-item execution use `$run-items`.
8. When presenting executable follow-ups, include the resolved base branch when
   known so later mutation-oriented commands can pass it to
   `run-nested-artifact-guard.sh --approved-base`. Do not infer a base during
   the read-only scan.

Routing specification: `docs/workflow/development-workflow/protocols/96-run-work-routing-protocol.md`

---

## Cursor dispatch profile

In a Cursor environment only, declare the dispatch profile in force before any
mutating action, or before a `/run-work` scan reports — `cursor-native-handoff`,
`cursor-parent-orchestrated`, or
`cursor-inline-fallback` — naming the Portfolio Orchestrator (portfolio layer) as the
accountable orchestration role, with a posture valid for the current checkpoint. Other runners are unaffected by
this requirement.

Evaluation order, unconfirmed-handoff outcomes, accountability postures, the
named stop conditions and their human unblocking actions, and the
invalid-declaration boundaries are defined once, normatively, in
`docs/workflow/development-workflow/integrations/cursor-dispatch-profiles.md`.
Follow that document; this surface deliberately does not restate it.


## Canonical GitHub Projects scan evidence

In no-target scan mode, use `bash scripts/development-workflow/workflow-portfolio-scan.sh --json`
and render the complete invocation report under Protocol 90 Step 1a. Do not
follow it with live board/tracker/PR reads or a historical-folder sweep.
Snapshot-aware batch/next-action classification is scoped to this repository,
project and invocation and never falls back to live reads. Other providers keep
their existing Protocol 90 paths; bounded commands always resolve fresh evidence.
Report Full scan, Partial scan (budget-limited), or Scan deferred (budget too low),
the named reason, GraphQL spend/remaining/reset and warnings, skipped work and
all four distinct portfolio categories. Propose only fully read eligible records;
partial coverage excludes new Backlog starts. The reserve and ordered decisions
are canonical in Protocol 90, including its adjacent manual archival guidance.
