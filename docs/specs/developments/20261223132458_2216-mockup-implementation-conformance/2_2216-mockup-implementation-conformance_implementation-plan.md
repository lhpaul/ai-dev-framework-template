# Mockup framework: compare the implementation with the declared mockup states — Implementation Plan

**Spec**: [1_2216-mockup-implementation-conformance_specs.md](1_2216-mockup-implementation-conformance_specs.md)
**Smoke test runbook**: [2216-mockup-implementation-conformance.smoke-test.md](../../../testing/workflow/2216-mockup-implementation-conformance.smoke-test.md)

`BR`, `AC`, `D` and "result row" labels are the spec's. `P` labels are this
plan's and `V` labels are its Verification Log.

---

## Summary

**Approach**: Add one helper in two parts. A Python part decides: it checks
the opt-in, resolves each route, builds one case per declaration and viewport,
and later applies the conformance result table. A browser part only reads: on
the two pages the actor already opened, it takes the pair of captures and
lists the values the implementation sets, those the mockup uses, and the
marked texts and controls. The stages of #2213 call the helper and translate
its results; the UX/design gate reads what the design review recorded. The
rules are written once, in the framework contract, and the stages link to
them.

**Estimated complexity**: L

**Rationale**: a new helper with a decision table and a browser reader, two
test suites with a fixture application, and rule changes on every surface in
P1.

**Dependencies**: #2206, #2207, #2209 and #2213, all released (V1). No open
item has to land first; P12 covers the shared surfaces. If one of the four is no
longer on `develop` when implementation starts, stop and report the blocked
dependency.

**Template-Fit Check (Protocol 02 Step 0)**: passed, as the spec says. The
helper reads pages in a browser, names no product stack, and does nothing
without the design block. The placement of D12 is confirmed: V3 shows that the
scripts folder is synced and the scaffold is not.

**Repository mode**: `mode` is absent, so `single_repo`; this repository owns
the plan. It is not opted in (V2), so this plan has no Design Mapping section.

---

## Plan decisions

Each decision is stated here once; other sections refer to it by label.

- **P1 — Files.**

  | Path | Change |
  | --- | --- |
  | `scripts/development-workflow/mockup-conformance.sh` | New: Bash entry point (P2) |
  | `scripts/development-workflow/mockup-conformance.py` | New: cases, results and report (P3, P4, P7, P8) |
  | `scripts/development-workflow/mockup-conformance-read.mjs` | New: browser reader (P5, P6) |
  | `scripts/development-workflow/README.md` | New entry for the helper |
  | `scripts/development-workflow/tests/test-mockup-conformance.sh` | New suite: cases, results and report, without a browser |
  | `scripts/development-workflow/tests/test-mockup-conformance-browser.sh` | New suite: the reader and the whole flow in headless Chrome |
  | `scripts/development-workflow/tests/fixtures/mockup-conformance/` | New: the fixture application and the test's browser driver |
  | `scripts/development-workflow/tests/test-design-review-declared-states-parity.sh`, `scripts/development-workflow/tests/test-design-review-gate-parity.sh` | New rules and rows (P11) |
  | `template/design-scaffold/design/mockups/example-app/index.html` | Marks on the example's key texts and controls (P6) |
  | `docs/workflow/development-workflow/mockup-framework.md` | New section `## Implementation conformance`: the mark, the request, the result table, the values compared and the precedence rule of P10; "Status and ownership", "Smoke and design review" and "UX/design gate" name it |
  | `docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md` | "Declared-state steps" says what each step must state (P9) |
  | `docs/workflow/development-workflow/templates/smoke-test-runbook-template.md` | The declared-state step gains the lines of P9 |
  | `docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md` | §3b runs the check and maps its results (P10) |
  | `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` | "Declared states" runs the check and orders the verdicts (P10); the runner passes `ITEM_RUNBOOK` and, for several applications, their named previews; the reviewer dispatch rules tell every reviewer of any accepted verdict, and pass recorded results to a read-only reviewer (P11) |
  | `REVIEW.md` | UX/design gate: how a recorded result is read (P11) |
  | `.claude/agents/design-reviewer.md`, `.cursor/agents/design-reviewer.md`, `.codex/skills/workflow-design-reviewer/SKILL.md` | The check, the verdict order and the comment (P10) |
  | `.claude/agents/smoke-tester.md`, `.cursor/agents/smoke-tester.md`, `.cursor/commands/smoke-tester.md` | The check and its step results (P10) |
  | `changelog.d/2216.added.mockup-implementation-conformance.md` | Release-note fragment |

  `.agents/skills/workflow-design-reviewer` is a symbolic link to the Codex
  copy and needs no edit. Not changed: the manifest contract, the viewer,
  `mockup-manifest-verify`, `design-reference-check`, Protocol 03,
  the developer and tech-lead surfaces (they point to Protocols 02 and 03 and
  add no rule of their own here), `sync-manifest.yaml`, `.github/` and
  `.ai-dev-workflow.yaml`.

- **P2 — Two parts, one direction.** Three steps, in this order:

  1. `mockup-conformance.sh prepare --request <file> --repo-root <dir> --out <dir>`
     writes one case file per declaration and viewport. A case that can
     already be decided carries its result.
  2. For every other case, the actor opens the pages, brings the
     implementation to the state and calls the reader, which writes one
     reading file. The actor records what only a person or agent can see (P4).
  3. `mockup-conformance.sh report --out <dir>` applies the result table and
     prints the results.

  Python holds every decision, because the opt-in check and the manifest
  reader are already there and can be tested without a browser. The reader
  decides nothing. `prepare` calls `workflow_design_opt_in` and
  `mockup-manifest-verify.sh resolve`, then reads the manifest and the token
  file with the functions of `mockup-manifest-verify.py` loaded by path (V4),
  so the repository keeps one manifest parser.

  Output is escaped `KEY=value` lines like the sibling helpers, plus the
  Markdown of P8. Exit 0: the check does not run, or every result is Conforms
  or Not applicable. Exit 1: at least one Finding, Skipped or Stopped. For
  `prepare`, exit 1 means only that the whole run is Stopped. Exit 2: a caller
  or environment error, with nothing on standard output; a stage reads it as
  result row 11, never as a pass.

- **P3 — The request.** A JSON file the actor writes from the declared set, the
  runbook and the run. `prepare` validates it strictly: an unknown key, a
  missing key, a wrong type or a declaration listed twice (same mockup, screen
  and state) is exit 2, so nothing is assumed. The actor lists a state the
  documents declare more than once as one entry.

  | Field | Content |
  | --- | --- |
  | `implementation_commit` | The implementation commit reviewed, given also when no application is running; every running application serves it |
  | `runbook` | The runbook's path in the artifact repository, or `null` when there is none |
  | `provider`, `provider_available` | The configured provider and whether it works in this run |
  | `applications` | One entry per application: name, and base address or `null` with the reason it is not running |
  | `declarations` | One entry per declaration: mockup, screen id, state id or `null`, and the runbook step's lines (P9): route, application, instructions, visible sign, test user named or not, parts left out, not a web application |

  Each part left out has a selector, a reason and `declared_change`, the
  actor's answer to "does the declaration say this part changes?". The field
  is required, so the question cannot be skipped. `prepare` takes the design
  commit from Git at `--repo-root`; a design root or runbook with uncommitted
  changes is exit 2 (BR3).

  The two repositories of BR5 meet only here: `--repo-root` is the artifact
  repository and the base addresses are the running applications. The check
  never looks for application source.

- **P4 — Who decides each result row.** `report` evaluates the spec's rows in
  order over the case, the reading and the actor's outcome.

  | Row | Decided from | Proof |
  | --- | --- | --- |
  | 1, 3 | `prepare`: not opted in, or an empty `declarations` list; it prints `CONFORMANCE_RUN=not_run` and writes no case | AC20 |
  | 2 | `prepare`: invalid block, or a declaration that does not resolve; the whole run is Stopped. The stage's own reference check stays before it | AC10 |
  | 4 | `prepare`: the manifest's `$kind`, the step's line, or a working provider other than `playwright_cli` | AC13 |
  | 5 | `prepare`: `provider` is `none` or empty, or `provider_available` is false | AC11 |
  | 6 | `prepare`: the rules below; `report`: a sign-in page when the step names no user, or `sign_not_shown` when the step has no instructions | AC8 |
  | 7 | The reader: the host page's attributes (Protocol 04 §3b, "Reached") | AC10 |
  | 8 | `applications` with no address, or outcome `missing_prerequisite` or a sign-in page without a session | AC11 |
  | 9 | Outcome `route_not_found` | AC10 |
  | 10 | Outcome `application_error`, `sign_not_shown` when the step has instructions, or a sign-in page with a session | AC12 |
  | 11 | A reading that is missing, incomplete or failed, sizes that differ, or an unknown outcome | AC14 |
  | 12, 13 | The comparison of P7 | AC2, AC3, AC6 |

  The actor's outcome for the implementation side is one of `reached`,
  `sign_in_page`, `missing_prerequisite`, `route_not_found`,
  `application_error` and `sign_not_shown`, with a one-line detail. The actor
  writes it to one JSON file per case, at the path the case file gives; the
  contract section lists its fields.
  `sign_in_page` also says whether the run had a session for the page, which
  separates rows 8 and 10. `sign_not_shown` means that the state is not shown
  although everything the step names was available. When the test data, the
  user or the simulated answer was not, the outcome is `missing_prerequisite`,
  also when the page opened, and its detail names what was missing. A step with
  no instructions whose route does not show the declared state needs them, so
  it is row 6. A sign-in or "not found" page that is itself the
  declared screen is `reached`. A case with no outcome is row 11, so a
  forgotten case can never be Conforms. A row 11 result still lists the
  findings already made. When the application is not running the mockup side is
  still opened, because row 7 comes before row 8. When the mockup reading is
  missing or failed, row 7 is undecided and the case is row 11, whatever outcome
  was recorded.

  Rules of row 6, in `prepare`:

  - The route is the step's, else the manifest's. It opens as written when it
    starts with one `/`, not two, and has no variable part (BR4). A segment of
    the path, or of a fragment used as a route (`#/`), is variable when it
    starts with `:` or `$` or contains `[`, `]`, `{`, `}`, `<`, `>` or `*`. A
    query value, in either place, is variable when it starts with `:` or is
    enclosed in `[]`, `{}` or `<>`; query names are not tested. A step's route
    that fails the test is Stopped; the manifest's is not tried instead. The
    address is the base address followed by the route, joined by one `/`.
  - With more than one entry in `applications`, the step names one of them.
  - A state that is not the screen's initial one in the manifest has
    instructions, and instructions always come with a visible sign.
  - No part left out has `declared_change: true`.

- **P5 — The browser reader.** `readCase(casePath, { mockup, implementation })`
  takes two objects with one method, `send(method, params)`, of the browser's
  developer-tools protocol. In Playwright that is
  `await context.newCDPSession(page)` (V7). `implementation` is `null` when no
  implementation page could be opened; the reader then reads only the mockup,
  which is enough for rows 7 and 8. The protocol is part of the configured
  provider's Chromium, so no browser tool is added (D7). It supports
  `playwright_cli` only; every other provider is result row 4.

  - **Product window.** This plan's name for the frame element that holds the
    mockup's product page, without the browser bar or the device frame. The
    contract's "product frame" includes them, so the new section uses this name.
  - **It changes nothing on either page.** It adds no element, style or
    attribute (V6).
  - **What the implementation sets (BR8).** `CSS.getMatchedStylesForNode`
    returns every declaration with its origin, also for linked style sheets of
    another origin and inside shadow roots (V6). A property counts as set by
    the product when a declaration that is not the browser's own applies to
    it: a rule, an inline style or a presentation attribute. The last one in
    the browser's order decides, `!important` first. A shorthand sets all its
    longhands; written with `var()`, the browser lists them with no value, so
    the reader takes the property as set and its value from the computed
    style. A logical property (`padding-inline`, `margin-block-start`,
    `border-inline-color`, `border-start-start-radius`) counts as the physical
    one it maps to in the element's writing mode and direction, because the
    browser lists it only under its logical name (V6); both compete in the
    same order. `inherit`, `initial`, `unset` and `revert` mean the product
    sets no value there, also when `all` applies them; `revert-layer` leaves
    the decision to the declarations of the layers below. `currentcolor` is
    judged where the text colour is set.
  - **The value.** Read from the element's computed style map, which keeps
    `auto` and percentages apart from lengths (V6), so margins, padding and
    gaps with either are left out (BR8). Zero, `none`, `normal` and full
    transparency are left out, and so is the colour of a border with no width.
  - **What the mockup uses.** For row 2 (P7) the reader lists the computed value
    of each BR7 property on every visible element of the product window, whoever
    sets it, with the same values left out as above.
  - **Meaning, not notation (BR9).** Colours, from the pages and the tokens,
    go through the browser's own colour parser to four sRGB numbers (V7).
    Token lengths are parsed by the browser's numeric parser and resolved at
    the implementation's viewport and root font size; `em` uses the element's
    font size. Nothing is attached to the page for either.
  - **Visible elements.** An element counts when the browser renders it with
    an area, it is not hidden or fully transparent, and it is not clipped to a
    pixel. An inherited property set on an element without a box of its own
    counts when a visible descendant uses it. Elements include `html` and
    `body`. Generated content (`::before`, `::after`) and placeholders are not
    elements and are not read; the contract says so.
  - **Frames.** A frame of the same origin is read as part of the page. Any
    other is another site's content (BR8) and is listed as left out.
  - **Parts left out.** Leaving out a part covers the elements its selector
    matches and everything inside them.
  - **Captures (BR2).** The implementation's window at the case's size, and
    the mockup's product window alone, cut from a host window large enough to
    show it whole (V6). The case file gives both window sizes and the actor
    sets them before calling the reader. With no declared viewport it gives
    none: the actor opens the mockup first, at full window, and opens the
    implementation at the size of its product window. Both images must have the
    same pixel size, otherwise row 11.
  - **Settling.** It waits for fonts and for finite transitions to end, at
    most 5 seconds, and stops the case at 60 seconds. Either limit is row 11.
  - **Privacy.** It never reads the value typed in a field. Quoted text is cut
    to 80 characters. Reported addresses drop user information and query.

- **P6 — The mark.** The attribute is `data-mockup-key`, with no value; the
  name is free (V5).

  - On a button, link or form field it marks a **control**; on any other
    element it marks a **text**. The type comes from the element or its
    `role`: button (`button`, button-like `input`, `summary`), link (`a` with
    `href`), form field (`input`, `select`, `textarea` and the matching
    roles).
  - A text is present when the whole visible text of one element or of one
    text node equals it, after joining spaces and ignoring case. Equality and
    not containment, so "Continue" changed to "Continue now" is found (AC6).
  - A control is present when a visible control of the same type has the same
    name (BR11): a link named "Continue" does not stand in for a marked button.
    The name is the one the browser computes for assistive technology. It is
    compared like a text, because a style that shows capitals changes that name
    (V6).
  - A marked control with no name, or a marked element that shows no text, is
    an observation (BR11). A case whose mockup shows no mark reports "No key
    texts or controls marked" (BR12).
  - Marks are read in the mockup's product window, in the state and viewport of
    the case. Only marks on visible elements count (AC6). Texts and controls are searched in the whole implementation
    page, parts left out included (BR8).

  In the example mockup the marks go on the "Home" heading and its link, and
  on the "Sign in" heading, the email field and its label, the error message
  and the "Continue" button of the sign-in screen. The helper link that fills
  in example data is not marked.

- **P7 — Judging values.** `report` applies BR9's table to each property of
  BR7: text, background and border colour, font family, font size, padding,
  margin, gap and corner radius. Each side, corner or gap of the implementation
  is judged and reported by itself.

  Row 1 uses the string tokens of the token file; a token that is a list of
  lengths counts for each of them. `prepare` resolves a token written with
  `var()` from the token file alone, never from a value the mockup page
  computes: `var(--color-primary)` takes the value of the token whose property
  has that name in the contract, and so on until no reference is left. When a
  reference names no token, or one with no value, its written fallback is used.
  With no fallback, or in a cycle, the token has no value: it matches nothing
  and the report names it as an observation. A corner radius in percent
  is compared with the tokens in percent. Tokens that are none of a colour, a
  length, a percentage or a font family match nothing.

  Row 2 uses the values the mockup shows for that same property of BR7, on any
  side, corner or gap of any visible element of the product window in the same
  case, whether the mockup's styles set them, the element inherits them or the
  browser gives them (D10: "uses"). BR8's limit to values the product sets
  applies to the implementation only. A value the mockup uses only for
  `padding-right` also makes a `padding-left` an observation, but a value it
  uses only for padding does not excuse a margin. BR7 names padding, margin,
  gap and corner radius as one property each, and D10 says a value the mockup
  itself uses is never a finding. A right value in the wrong place is left to
  the by-eye comparison.

  Colours are equal within half of an 8-bit step and lengths within 0.01 px,
  which only absorbs rounding.

  A finding names the element, the property and the value. Equal findings on
  several elements are one line with the first five elements and a count; the
  result file keeps all of them. A part left out that matches nothing on the
  page is an observation (BR8); a selector the browser rejects is row 11.

- **P8 — The report.** `report` prints, per case, the declaration, viewport and
  size, both addresses opened, the step's and the manifest's route when they
  differ (BR4), the result with its label, reason, action, findings,
  observations, parts left out and both captures; a total per result;
  and `IMPLEMENTATION_COMMIT`, `DESIGN_COMMIT` and one
  `APPLICATION_<n>` per application. It also prints the finished Markdown
  between `REPORT_BEGIN` and `REPORT_END`, so every runner shows the same text.
  The design review comment carries one line for the whole run, after its
  header, with every application's address, or `not running` and the reason:

  ```markdown
  **Conformance**: implementation `<sha>`, design tree `<sha>`, application `<address>`
  ```

- **P9 — The runbook step.** After the address table, the template's
  declared-state step gets these lines, and Protocol 02 says when each is
  needed. The template's step 2 then refers to these lines instead of its own
  `[route]` and `[how to reach the state]` placeholders.

  | Line | Needed |
  | --- | --- |
  | `Route` | When the manifest's route does not open as written |
  | `Application` | When the item touches more than one |
  | `How to reach it` | Always for a state that is not the screen's initial one in the manifest, even when the route opens on it. For a whole screen or the initial state, only when opening the route is not enough (BR6) |
  | `Visible sign` | Whenever `How to reach it` is given |
  | `Leave out` | Optional: a CSS selector and the reason, never a part the declaration says changes |
  | `Not a web application` | When the implementation is not one |

  A test user or a secret is named, never given.

- **P10 — The two stages.**

  *Which text decides.* A case is **covered** when the check runs and its
  result is not Not applicable. In a covered case the spec's conformance result
  table and its two consumer tables prevail over any earlier sentence, wherever
  it is written. In every other case the earlier sentences keep their meaning.
  The contract states this rule, and Protocol 04 §3b and Protocol 91's "Declared
  states" repeat it in one line. The implementation also edits each sentence
  listed in "Current sentences that change", so no surface contradicts it.

  *Reaching the state (BR6).* The actor opens the route of P4 and follows the
  runbook step, and nothing else. The Design Mapping's implementation paths say
  which code builds the screen; they are not another way to reach it.

  *A state not reached in the implementation.* The conformance result gives the
  cause, and the by-eye result is `Not compared: <cause>`. It is Differs only
  under result row 10. Missing test data or a missing session is therefore
  Skipped and an incomplete step is Stopped; neither is Needs Revision.

  *Design review.* Step 4a opens the pages as today and calls the reader
  instead of its own capture; for a Not applicable case it captures and
  compares as #2213 says. With no provider (Steps 1 and 2) the review still runs
  `prepare` and `report`, and the skip notice carries their Skipped result for
  each declaration. Protocol 91's decision table keeps its eight
  rows and gains, in the same order: row 5, any Stopped is Blocked; row 6, any
  Skipped is Skipped when nothing in row 7 applies; row 7, any Finding is
  Needs Revision; row 8 needs every result to be Conforms or Not applicable.
  The "Declared states" table gains a `Conformance` column, followed by the
  report's findings, observations and
  parts left out. The session of result row 8 is the one #2345 introduced
  (V8). `ITEM_RUNBOOK` is the runbook the plan links, or `none`; with no step
  for a declaration, the request carries empty lines and row 6 decides.

  When the runbook names several applications (BR5), Step 3 resolves one base
  address for each: the preview the runner states for it by name, else a local
  server started from that application's folder at the pull request's head. One
  with neither has a `null` address and its reason. With one application,
  `PREVIEW_URL` and Step 3 work as today.

  The review runs the helper from a base branch, as Step 3a does with a sign-in
  script, because the reader shares a process with the signed-in session. It
  exports the whole `scripts/development-workflow/` folder to its private
  directory, because the helper calls its sibling scripts (V13). The branch is
  the pull request's base when that repository holds the workflow scripts, and
  the hub's artifact base branch for a product pull request in `workflow_hub`
  mode, where the product repository has no copy (V3). Documents, manifest and
  tokens are still read at the commit of #2213 BR2. When that branch has no
  helper yet, the result is row 11, unless result row 5 already applies.

  *Smoke test.* §3b runs the check after the implementation is in the declared
  state and before the by-eye comparison. Its table maps the results as the
  spec's consumer table does. The step's details carry the result, its reason,
  the findings and both captures. For result row 8 the step's result cell holds a
  dash and names what is missing; the run ticks no verdict and is reported as
  stopped at its prerequisites, unless another step is FAIL or BLOCKED. The
  smoke tester installs the browser packages in a private directory as the
  design reviewer's Step 2 does.

  *Size with no declared viewport.* A covered case opens the implementation at
  the size of the mockup's product window (P5), because the bar of a `browser`
  frame is not part of it.

  *No comparison script.* Where a surface says so today, the sentence becomes:
  no pixel threshold or image difference is used, and the conformance check
  never decides how the screen looks.

- **P11 — The UX/design gate.** `REVIEW.md` gains one rule in "Gate rules",
  one phrase in code review rows 5 and 7, the edits of S32 and S33, and two
  severity rows (a recorded Finding is blocking; a recorded Stopped is
  Blocked). The reviewer reads the
  latest `## Design Review Summary` comment that has a `Conformance` line
  naming the reviewed commit and the commit the gate reads the design tree at,
  and whose verdict is not Skipped. No such comment, or a verdict a human
  accepted, adds nothing: the rule states that this is an exception to "a
  check that cannot run makes the gate Blocked". Plan review does not use it.
  A session that received an acceptance tells every reviewer it dispatches,
  native or read-only, which verdict was accepted, because no comment or marker
  records it. A session that dispatches a read-only reviewer also passes that
  comment, or says there is none.

- **P12 — Surfaces shared with open items.** #2345 merged after the spec was
  written (V8), so its rules are the base here and P10 builds on them. #2330,
  #2331 and #2332 are open with no pull request (V8). P11 adds a rule beside
  the ones they change and takes the commit and repository from the gate's own
  reading rules, so it follows whatever they decide. Whichever merges second
  takes `develop` in and rechecks the gate section and its parity suite.

---

## Decision-gate matrix

The spec's conformance result table and its two consumer tables are the
matrix; this plan changes none of their outcomes or actions.

| Element | Where |
| --- | --- |
| Inputs | P3 (request), P5 (reading), P4 (actor's outcome) |
| Allowed outcomes | The spec's five results; no verdict is added |
| Order and next actions | The spec's rows, with P4 saying who decides each; they prevail over earlier sentences (P10) |
| Mirror surfaces | The contract holds the result table; Protocol 04, Protocol 91 and `REVIEW.md` hold their own consumer rows; the six agent, command and skill files hold short forms checked by the parity suite |
| Examples | One finding line, in the contract and in Code Samples |

**Matrix coherence**: overlapping rows, resolved by first match in one
function; missing states, none, since row 13 takes the rest and an absent
reading is row 11; precedence, P4 keeps the spec's order even when evidence for
a later row arrives first; malformed input, exit 2 for the request and row 11
for a reading; stale evidence, both commits are in the report and P11 compares
them; terminal outcomes, every result but Conforms and Not applicable carries
an action.

---

## Verification Log

Commands ran on 2026-12-24 at `08bcb34d` (`origin/develop`) in the item
worktree. V6 and V7 ran in a disposable folder outside the repository, with
Chrome 159 and Playwright 1.66.1, on a copy of the scaffold and a small page.

| # | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Dependencies and spec are on the base | `get_tracker_status_for_issue` for 2206, 2207, 2209 and 2213; `gh pr view 2361 --json state,baseRefName` | All four Released; spec PR merged to `develop` |
| V2 | This repository is not opted in | `workflow_design_opt_in "$PWD"` | `DESIGN_OPT_IN=not_opted_in` |
| V3 | What is synced | `grep -n -A3 'path: scripts/development-workflow/$' sync-manifest.yaml`; `grep -n 'template/design-scaffold' sync-manifest.yaml` | The scripts folder ships with glob `**/*` and `mode_scope: hub_only`; scaffold files appear only as coverage exemptions |
| V4 | One manifest parser to reuse | Reproduction block, V4; read `cmd_inventory` and `cmd_resolve` | The four functions exist; neither subcommand prints a screen's `route` or the tokens |
| V5 | Free names, and no existing reader | Reproduction block, V5 | No match for either in the tracked tree |
| V6 | The browser answers what P5 and P6 need | Developer-tools commands named in P5, over a pipe to headless Chrome | Rules carry `user-agent` or `regular`; a cross-origin style sheet and a closed shadow root are read; `auto`, `10%` and `calc(1% + 8px)` stay distinct from pixels; a frame of another site has no document and a same-origin one has; the product window is found under `file://` and HTTP and its cut is exactly 1440 × 900; a button styled in capitals is named `CONTINUE`; `padding-inline: 13px` is listed as `padding-inline`, `padding-inline-start` and `padding-inline-end`, never as `padding-left`, which computes to 13 px, and `all: initial` lists only `all`; 1,000 style reads took 0.2 s |
| V7 | It works through Playwright, and colours compare | `context.newCDPSession(page)` on the scaffold's `sign-in` / `invalid`; `rgb(from <colour> r g b / alpha)` set on a canvas that is not in the page | Same answers; hex, `rgb()`, `oklch()` and `display-p3` give comparable numbers and `16px` is rejected. Waiting for `data-mockup-ready` must ask for an attached element: `<body>` has no height, so a wait for a visible one times out |
| V8 | Items named by the spec | `gh issue view` for 2330, 2331, 2332 and 2345; `gh pr list --state open` | #2345 closed, its fragment is in `changelog.d/`; the other three open; no open pull request |
| V9 | Consumers of the two decision tables | Reproduction block, V9 | 16 files, listed in "Consumers of the changed rules" |
| V10 | Readers of the example mockup | `git grep -ln 'example-app' -- scripts docs/workflow` | The viewer suite and its fixtures, the adoption helper, its suites and fixture library, the setup protocol and the contract. Of the elements P6 marks, only the error message is read: the viewer harness finds it by its class and checks its `display`, which an added attribute does not change |
| V11 | Consumers of the UX/design gate | `git grep -ln 'UX/Design Gate (opted-in repositories)' --` with V9's places | Listed in "Consumers of the changed rules" |
| V12 | Readers of the design review comment | `git grep -ln 'Design Review Summary' --` with V9's places | The three design review surfaces write it; only Protocol 91's runner reads it today |
| V13 | What the exported helper needs | `git archive origin/develop scripts/development-workflow`, extracted outside the repository; then `workflow_design_opt_in` and `mockup-manifest-verify.sh resolve` from the copy, and the opt-in again with `workflow-lib.sh` alone | The whole folder answers as in the checkout; the library alone answers `DESIGN_OPT_IN=invalid` because the configuration reader is missing |
| V14 | Current sentences that a covered case changes (run 2026-12-26; `origin/develop` has not changed these files since `08bcb34d`) | Reproduction block, V14, then a full reading of the sections it points to: Protocol 04 §3 and §3b, Protocol 91's design review gate, the design review and smoke tester surfaces, the contract's "Smoke and design review" and "UX/design gate", and `REVIEW.md`'s gate | The 35 rows of "Current sentences that change". The search leads to the sections; a few rows come only from the reading |

Reproduction block, run from the repository root with Bash. It reads the
recorded revision, so this plan's own text does not match:

```bash
R=08bcb34d

# V4
git grep -nE '^def (read_manifest|verify|read_tokens|token_list)' "$R" -- \
  scripts/development-workflow/mockup-manifest-verify.py

# V5: both print nothing
git grep -nE 'data-mockup-key|mockup-conformance' "$R" -- . ':!docs/specs'
git grep -lE 'getMatchedStylesForNode|newCDPSession|remote-debugging' "$R" -- . ':!docs/specs'

# V9
git grep -lE 'Declared states \(opted-in repositories\)|3b-declared-state-steps|Declared-state steps \(opted-in repositories\)' \
  "$R" -- .claude .cursor .codex .agents docs/workflow docs/best-practices \
  docs/testing/README.md scripts REVIEW.md AGENTS.md

# V14
git grep -niE 'implementation paths and the runbook|brought to the declared|declared +state: `|bring it to the +declared|how to reach|(design|declaration|preview) (is|was) unreachable|unreachable (design|declaration)|(could not|cannot) be opened|not compared|compared nothing|no page was reviewed|without a session|login page|redirects to a login|behind a login|preview available|confirmed preview|full window, or for|by eye|comparison (script|tooling)|what differs|(declaration|declarations) (differs|matches)|PASS or FAIL|record PASS|otherwise PASSED|cannot be started|fix the mockup or manifest|only when the PR introduces|one the PR introduces|page\.screenshot|same open page|is used only in|BR11: Blocked' \
  "$R" -- docs/workflow/development-workflow/protocols/02-generate-*.md \
  docs/workflow/development-workflow/protocols/04-*.md \
  docs/workflow/development-workflow/protocols/91-*.md \
  docs/workflow/development-workflow/mockup-framework.md \
  docs/workflow/development-workflow/templates/smoke-test-runbook-template.md \
  .claude/agents/design-reviewer.md .claude/agents/smoke-tester.md \
  .cursor/agents/design-reviewer.md .cursor/agents/smoke-tester.md \
  .cursor/commands/smoke-tester.md .codex/skills/workflow-design-reviewer REVIEW.md
```

### Consumers of the changed rules

The units changed are Protocol 91's design review decision table, Protocol
04's smoke step table and the code review table of `REVIEW.md`'s UX/design
gate. The enumeration of V9, V11 and V12, with the outcome at each:

| Consumer | Path to the outcome | After the change |
| --- | --- | --- |
| `design-reviewer.md` (Claude Code, Cursor) | Step 0 opt-in, Step 4a, Step 6 | Not opted in: unchanged. With declarations: P10's order |
| `workflow-design-reviewer/SKILL.md` | Opt-in, then the shared procedure | Same as above; still does nothing without the block |
| Protocol 91, runner | Routing rows G1 to G7, then the verdict table and the readiness hold | Rows and hold unchanged; the verdict it parses has the same four values |
| Smoke tester surfaces | Opt-in, §3b, run verdict | Not opted in: unchanged. With declarations: P10's results |
| Protocol 02, `tech-lead.md` (both), `generate-implementation-plan.md`, `workflow-plan-writer/SKILL.md` | They write the runbook step | Protocol 02 asks for P9's lines; the others point to it and are unchanged |
| `design-assets.md` | Links to both tables for declared states | Unchanged; the links still resolve |
| `mockup-framework.md` | Links to both tables | Names the new section |
| `test-design-review-declared-states-parity.sh` | Reads the surfaces | Gains the new rules; in a consumer repository its comparison of the two copies also covers the new text |
| `code-reviewer.md` (Claude Code, Cursor), `review-code.md`, `workflow-code-reviewer/SKILL.md`, `03-review-implementation-protocol.md` | They apply the gate by pointing to `REVIEW.md`: opt-in, then the code review table | Files unchanged. Not opted in: unchanged. Opted in: rows 5 and 7 also read the recorded result (P11) |
| Protocol 91, reviewer dispatch | A read-only reviewer gets its evidence from the parent; with a hosted reviewer the session applies the gate itself | The parent also passes the comment to a read-only reviewer, and tells every reviewer of an acceptance (P11); the hosted paragraph is unchanged, and that session reads the comment itself |
| `implementation-plan-reviewer.md` (both), `review-implementation-plan.md`, `workflow-plan-reviewer/SKILL.md`, `02-review-implementation-plan-protocol.md` | The plan review table | Unchanged: plan review does not use the results |
| `test-design-review-gate-parity.sh` | Asserts the gate's table rows word for word | Rows 5 and 7 are updated and the new rule and severity rows added |

Inputs that change branch: a missing route or an incomplete step, today
Needs Revision or FAIL through "cannot be brought to the declared state", goes
to the Blocked and BLOCKED rows; a state not reached for lack of a session or
data goes to the Skipped row and, in a smoke run, to its prerequisites. At code
review, a change that today passes through row 7 with a recorded Finding or
Stopped for the same commits becomes Findings or Blocked.

### Current sentences that change

P10's rule applied to each current sentence found in V14. "Agents" are the two
design reviewer files, whose bodies are identical. A sentence that is not
listed already agrees with the spec.

| # | Where | What it says today | In a covered case |
| --- | --- | --- | --- |
| S1 | Protocol 04 §3b, introduction | It is the single statement of how a state is compared | It adds that the contract states how the conformance result is decided |
| S2 | Protocol 04 §3b item 5; agents, Step 4a item 2 | With no declared viewport, the same full window, or the device frame for `phone` | The size of the mockup's product window |
| S3 | Protocol 04 §3b item 5; agents, Step 4a item 2 | The state is reached with the Design Mapping's implementation paths and the runbook step | Only with the runbook step, from the route of P4 |
| S4 | Protocol 04 §3b item 6; agents, Step 4a item 3; Codex skill, "No pixel or comparison tooling" | No comparison script or tooling | P10's sentence |
| S5 | Protocol 04 §3b item 6; agents, Step 4a item 3 | Small differences are observations | Except a value outside the tokens and the mockup, or a missing marked text or control: a Finding |
| S6 | Protocol 04 §3b table, row 3 | The mockup state is not reached: BLOCKED | Also every other Stopped result: BLOCKED. With no browser provider the result is Skipped, and a person who can open both pages decides by eye |
| S7 | Protocol 04 §3b table, row 4 | Cannot be brought to the declared state: FAIL | FAIL only under result row 10; also FAIL for result row 12 |
| S8 | Protocol 04 §3b table, row 5 | Shows what the declaration says: PASS | PASS also needs a result of Conforms, or Skipped under result row 5 |
| S9 | Protocol 04 §3b, run verdict | FAILED, otherwise BLOCKED, otherwise PASSED | With a step under result row 8 and none failed or blocked, no verdict: stopped at its prerequisites |
| S10 | Protocol 04 §3b, "cannot be started" | The smoke test stops at its prerequisites | Only that step stops, for anything result row 8 names; the other steps still run. An incomplete step is BLOCKED even then |
| S11 | Protocol 04 §3 and §3b report fields | PASS, FAIL or BLOCKED, and three possible actions | A dash too, for result row 8; the action is the result table's |
| S12 | Protocol 91, "Opening a declared state" | Protocol 04's rules are followed unchanged and the comparison is by eye | The conformance check runs before the by-eye comparison |
| S13 | Protocol 91 row 5 and the paragraph after the table; agents, Step 6 "Blocked" | An unreachable design is Blocked; the action is to make it reachable | Any Stopped is Blocked; the action is the result table's |
| S14 | Protocol 91 row 6; agents, Step 6 "Skipped"; Codex skill, verdict rule | Skipped for no provider, no confirmed preview or a login without a session | Skipped for any Skipped result, missing test data included. A sign-in page follows P4. A check that did not run stays a reason |
| S15 | Protocol 91 row 7; agents, Step 6 "Needs Revision"; Codex skill, verdict rule | Differs, or cannot be brought to the declared state, with the login exception; the action is to fix the implementation | Any Finding, or a difference seen by eye. Not reaching the state counts only under result row 10; the login exception gives way to P4. The action may also be to fix the design through its own path |
| S16 | Protocol 91 row 8; agents, Step 6 "Approved" | Every declaration matches | Every result must also be Conforms or Not applicable |
| S17 | Protocol 91, Path B's `Skipped` row and the rule that a later Skipped clears nothing | No page was reviewed; it compared nothing | A declaration was not compared, although others may have been. The rule itself stays |
| S18 | Protocol 91, "Preview URL resolution"; agents, Step 3 | One base address; without a confirmed preview the pages are not reviewed | One address per application (P10); without one, its declarations follow P4's rows |
| S19 | Protocol 91, "Preview URL resolution"; agents, Step 3a item 2 | Pages behind a login are not reviewed | Stopped when the step names no user, Skipped when it does |
| S20 | Agents, introduction | Blocked is for a design that cannot be read or opened | Blocked is for every Stopped result |
| S21 | Agents, Steps 1 and 2 and "Skip Notice Format" | The notice names every declaration not compared; it is used when no page was opened, for example with no preview | It carries the Skipped result of each. It is used only with no browser provider; any other Skipped review opened the mockup and uses the full comment |
| S22 | Agents, Step 4a items 1 and 2; Codex skill, capture rule | The agent captures each side with `page.screenshot` | The reader captures both sides from the same open pages |
| S23 | Agents, Step 4a item 2 | With no preview, or on a login redirect, not compared | P4's rows give the result |
| S24 | Agents, Step 4a item 3 | Could not be brought to the declared state: Differs | `Not compared: <cause>`; Differs only under result row 10 |
| S25 | Agents, Step 5, what counts as a reviewed page | A login page or an error page is not reviewed | The page still counts as not reviewed for the console and accessibility checks; its conformance result comes from P4's rows |
| S26 | Agents, Steps 5.5 and 6 | A finding blocks only when the pull request introduces it | That limit is for console and accessibility findings; a conformance Finding counts whoever introduced it |
| S27 | Agents, "Declared States Section" | An implementation page not brought to the state is Differs; with no preview or provider it is listed under Skipped | The screenshot stays when the page opened; the result is S24's and the `Conformance` cell gives the cause |
| S28 | Agents, Blocked comment | Four possible actions | The result table's action |
| S29 | Codex skill, comparison rule | Open in the declared state; a difference is Needs Revision | Reached only by the runbook step; then the check, then by eye |
| S30 | Smoke tester surfaces, short form | Open at the same size, compare by eye, record PASS, FAIL or BLOCKED | Reach the state only by the runbook step, run the check, then compare; a dash for result row 8 |
| S31 | Contract, "Smoke and design review" | A design that cannot be opened is reported Blocked | Blocked covers every Stopped result: also a route that does not resolve or does not exist, an incomplete runbook step and a check that could not complete |
| S32 | Contract, "UX/design gate"; `REVIEW.md` BR11 | Blocked when a design cannot be read | Also for a recorded Stopped (P11) |
| S33 | `REVIEW.md`, end of "Gate rules" | Comparing the running interface by eye stays with the design review | So does the check; the gate only reads its recorded result (P11) |
| S34 | Protocol 02 item 1; runbook template, step 2 | How to reach the screen and state, in free text | P9's lines |
| S35 | Runbook template, step 3 | Compare by eye and record PASS, FAIL or BLOCKED | Run the check first; the results are Protocol 04's |

---

## Factual claim evidence

**Rule 6 — scoped obligations**:

- "The base-branch copy of the helper" (P10) governs design review runs only,
  and is discharged before the reader is loaded. A smoke run uses the helper of
  the checkout that holds the workflow scripts, the hub in `workflow_hub` mode.
- "The mockup side is still opened" (P4) governs cases that `prepare` left
  undecided and whose application has no address, and is discharged by the
  actor before `report`.
- "Rechecks the gate section" (P12) governs the later of two pull requests that
  change `REVIEW.md`'s UX/design gate, and is discharged before its review
  gate.

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved base | `develop` | The run's prelude output | 2026-12-24, `08bcb34d` | This item; no open pull request (V8) | `Verified` |
| Provider the check supports | `playwright_cli` | `browser_automation.provider` in `.ai-dev-workflow.yaml` and Step 2 of the design reviewer | 2026-12-24, `08bcb34d` | This item | `Verified` |

---

## Layer-by-Layer Changes

### Workflow scripts

- [ ] `mockup-conformance.sh` and `mockup-conformance.py` (P2 to P4, P7, P8;
  AC1 to AC14, AC20). Bash 3.2; Python 3.9 or later, standard library, run as
  `python3 -I -B`.
- [ ] `mockup-conformance-read.mjs` (P5, P6; AC1 to AC7, AC22). Node with no
  package import.
- [ ] `scripts/development-workflow/README.md`: subcommands, request fields,
  keys, exit codes and suites.

### Scaffold

- [ ] Marks in the example mockup (P6; AC19).

### Workflow documentation

- [ ] `mockup-framework.md` (P1; AC19).
- [ ] Protocol 02 and the runbook template (P9; AC18).
- [ ] Protocol 04 and the three smoke tester surfaces (P10; AC16, AC21).
- [ ] Protocol 91 and the three design review surfaces (P10; AC15, AC21).
- [ ] `REVIEW.md` and Protocol 91's reviewer dispatch rules (P11; AC17).

Shell snippets added to these documents declare the `bash` contract when they
start Bash and `bash-zsh` otherwise, and pass
`workflow-shell-snippet-lint.py --base-ref origin/develop`.

---

## Testing Strategy

**Test types**: one suite without a browser, one in headless Chrome, two
parity suites, existing suites as regression, documentation lint and the smoke
runbook.

- **`test-mockup-conformance.sh`** builds disposable repositories and feeds
  written readings to `report`. It runs in every repository.
- **`test-mockup-conformance-browser.sh`** serves the fixture application and
  the scaffold's example on `127.0.0.1` and drives Chrome over its
  developer-tools pipe with a small driver in the fixture folder, so it
  installs nothing and still runs the real reader and both subcommands. It
  finds Chrome and reports Not applicable, Failed or Skipped by the same rules
  as `test-mockup-viewer.sh`; a missing Node is treated like a missing Chrome.
  Each variant is a copy of the fixture page with one change. Cases share one
  browser, and the suite targets one minute.
- Both declare `# covers:` lines for the three helper files and what they read.
  They name the scaffold by folder, because the sync coverage check reports a
  scaffold file named by full path unless it is exempted.

| Criteria | Where proved |
| --- | --- |
| AC1 to AC7 | Browser suite, with one case for a `browser` frame and no declared viewport (captures of the same size, never row 11); runbook steps 2 and 3 |
| AC8 | Suite without a browser; runbook step 4 |
| AC9 | Browser suite: two repositories and two applications; runbook step 5 |
| AC10, AC12 | Browser suite for a wrong mockup target, a missing route, an error page and an absent sign; the other suite for unknown ids; runbook step 4 |
| AC11, AC13, AC14 | Suite without a browser; browser suite for a failed reading; runbook step 4 |
| AC15, AC16, AC21 | Declared-states parity suite, with one rule for "reached only by the runbook step" and one for "`Not compared` unless result row 10"; runbook steps 6 and 7 |
| AC17 | Gate parity suite; runbook step 8 |
| AC18 | Runbook step 1; the parity suite checks the lines of P9 in both documents |
| AC19 | Browser suite runs `mockup-manifest-verify.sh manifest` on the example; `test-mockup-viewer.sh`; runbook step 1 |
| AC20 | Suite without a browser: no block, no Node, no browser; runbook step 9 |
| AC22 | Implementation Order step 9; runbook step 9 |

**Coverage intent**: one case per result row and per ordering that matters
(evidence for two rows at once), the three readings of a sign-in page, a page
that opens without the test data its step names (Skipped), a route that does
not show an initial state whose step has no instructions (Stopped), one
variant per BR7 property, one per BR8 exclusion, one per BR9 row, a value the
mockup uses only on another side of the same property (observation) and one it
uses only for another property (finding), a value the mockup shows only as a
browser default (observation), and present, changed, moved and hidden marks,
with a control of another type under the same name. Each is a separate
branch with its own result, and cases may be merged when one page exercises
several. Gate B self-check: the suites protect a check whose silent
failure would approve a wrong screen, so their size is proportionate; the
parity rules extend existing suites and add no matcher.

**Planted proofs**: for each new check the implementation pull request shows,
with the input file and line, that it fails with the violation present and
passes once it is removed. That covers every BR7 property, a removed control, a
changed text, each new parity rule and each new gate row.

### Parser-risk addendum

The helper reads small structured texts. Each input is a unit case in
`test-mockup-conformance.sh`, except colours, lengths, declaration origins,
logical properties and keywords, which the browser answers and the browser suite covers.

| Input | Cases |
| --- | --- |
| Route | `/`; `/sign-in`; `/#/login` and `/a?filter[x]=1` (open as written); `/a?x=:id`; `/a?x={id}`; `/#/u/:id`; `//host/x`; `sign-in`; empty; `/u/:id`; `/u/[id]`; `/u/{id}/edit`; `/u/$id`; `/a:b` (opens); two variable segments |
| Base address | With and without a final `/`; with a path; with a query or a fragment (exit 2) |
| Font family | `"Segoe UI", sans-serif`; `'segoe ui'`; `Segoe UI`; a quoted name with a comma; an empty list |
| Token | `#ffffff`; `#FFF`; `1rem`; `clamp(1rem, 2vw, 3rem)`; `8px 16px`; `50%`; `0`; `0 1px 2px #000` (matches nothing); a `$description` key (not a token) |
| Token with `var()` | A reference to a blue token while the mockup page shows red for that property (blue conforms, red does not by row 1); a reference to another reference; a reference inside a list of lengths; an unknown name with and without a fallback; two tokens that name each other |
| Colour | Hex, `rgb()`, `hsl()` and `oklch()` for one colour, the last two with enough decimals to stay within P7's tolerance; the same colour with another alpha; `transparent`; `currentcolor` |
| Declaration origin | A shorthand written with `var()`; `!important` in an earlier rule; a presentation attribute; `revert-layer` over a lower layer, each with a value outside the tokens |
| Logical property | `padding-inline`, `margin-block-start`, `border-inline-color` and `border-start-start-radius` with a value outside the tokens (each a finding); the same in a right-to-left element; a physical and a logical declaration of one side |
| Keyword | `all: initial` followed by a padding outside the tokens (one finding, for the padding); `color: inherit`; `font-size: unset` |
| Text | Repeated spaces, a line break and a no-break space; other letter case; "Continue" against "Continue now"; a text split by an inline element; two equal texts, one hidden |
| Request | Unknown key; missing key; `null` where text is needed; a declaration listed twice; not JSON; not UTF-8 |
| Selector left out | Valid; matching nothing (observation); invalid (row 11); matching a marked control (still required) |

No suppression directive exists; a part left out is a runbook line, not a
directive in the page.

### Concurrent-event-source addendum

Not applicable: the reader sends one command at a time and awaits each answer,
keeps no state between cases and registers no page listener.

---

## Seed Data

| Entity | Values / Scenario | File |
| --- | --- | --- |
| Fixture application | A sign-in page that follows the example's tokens, reaches `invalid` when an empty form is sent, and shows the error message as its visible sign | `scripts/development-workflow/tests/fixtures/mockup-conformance/` |

---

## Documentation Updates

- [ ] The documents in P1 are the deliverable.
- [ ] `AGENTS.md`, `README.md`, `docs/project/` and `docs/best-practices/`:
  none. No command, convention or project fact changes.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| Existing screens give many findings on the first run | High | Med | Accepted by the spec; the runbook leaves out parts the item does not change, and findings are grouped (P7) |
| A wrong value is judged as not set by the product and is missed | Low | High | Origin comes from the browser, not from a guess; one browser case per exclusion of BR8 and one planted proof per property |
| A browser release changes the developer-tools answers | Low | Med | An unknown origin, method or missing field is result row 11, never Conforms; the nightly run uses the current Chrome |
| A pull request alters the check that judges it | Low | Med | Base-branch copy in the design review (P10) |
| A report shows private text | Low | Med | P5's privacy rules; the reviewer reads the text before posting, as today |
| Colours outside sRGB | Low | Low | The numbers are not clipped, so they stay distinct (V7) |

**Reversal**: reverting the implementation pull request restores #2213's by-eye
comparison. The mark left in a mockup has no effect on the viewer or the
manifest verification.

---

## Code Samples

Illustrative — adapt during implementation. A design review script in the
private directory:

```js
// Illustrative
const { readCase } = await import(`${tools}/mockup-conformance-read.mjs`);
const mockup = await context.newCDPSession(mockupPage);
const implementation = await context.newCDPSession(implementationPage);
await readCase(casePath, { mockup, implementation });
```

Illustrative report lines (P8):

```markdown
**sign-in invalid, mobile (393 × 852)**: Finding
- button "Continue", background #3366ff matches no token
- text "Sign in" is marked in the mockup and not visible
- Left out: `.chat-widget` (third-party component)
```

---

## Implementation Order

1. Create `feature/2216-mockup-implementation-conformance` from the updated
   `develop`. Confirm that the four dependencies are on it (Summary). Recheck
   P12: if an item it names has merged, read its change to the shared surfaces
   first.
2. Write the framework contract section, so the helper and the surfaces have
   one text to follow.
3. Mark the example mockup (P6). Run `test-mockup-viewer.sh` and
   `mockup-manifest-verify.sh manifest` on it and confirm both still pass.
4. Write `prepare` and `report` with `test-mockup-conformance.sh`.
5. Write the fixture application, its driver and the reader, then
   `test-mockup-conformance-browser.sh`.
6. Update Protocol 02 and the runbook template, then Protocol 04 and Protocol
   91, then the six agent, command and skill files. Keep the Claude Code and
   Cursor bodies identical below the frontmatter. Edit every sentence of
   "Current sentences that change", then run V14's search with `R=HEAD` and
   confirm that no remaining match contradicts P10's rule.
7. Update `REVIEW.md` and Protocol 91's reviewer dispatch rules (P11).
8. Extend both parity suites and record the planted proofs.
9. Run both new suites, the suites `select-test-suites.sh` selects for the
   changed files, both adoption suites and
   `test-check-sync-manifest-coverage.sh`. Confirm that they pass, that a
   change to `mockup-conformance-read.mjs` alone selects both new suites, and
   that nothing P1 lists as not changed is in the diff.
10. Add the scripts README entry and
    `changelog.d/2216.added.mockup-implementation-conformance.md`:

    ```markdown
    - **Compare the implementation with the declared mockup states** (#2216): in a repository opted in to the HTML Mockup Framework, the design review and the smoke test now run a conformance check on each declared screen, state and viewport of a web application. It captures the mockup and the implementation as a pair, checks colours, fonts, spacing and corner radii against the design tokens, and checks that the texts and controls marked in the mockup are present. Results feed the existing verdicts and the UX/design gate; there is no pixel comparison and no new gate. Repositories without the `design` block see no change.
    ```

11. Run markdownlint, the heuristic lint, the shell-snippet lint and ShellCheck
    on the changed files; confirm no finding.
12. Run the smoke runbook and record each result in the pull request.
