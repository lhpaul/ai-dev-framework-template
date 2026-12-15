# Design assets and living mockups: cite the design tree, copy only snapshots — Spec

**Depends on**: 2206-mockup-manifest-contract

---

## Overview

The design-assets convention treats every design reference as a file handed
in from outside: it is attached to the work item at backlog creation and later
copied into the item's development folder. The HTML Mockup Framework treats
design as a living tree kept under version control in the repository, changed
by many work items over time. Nothing in the convention tells an agent the
difference, so an agent following it copies a living mockup into the
development folder and freezes a snapshot that silently drifts from the
source.

This item makes the two models coexist. The convention gains a third storage
mode, the living design source, which is named by its place in the repository
and cited, never copied. It says when a reference is a snapshot and when it is
a living source, how the work item records each, in which order agents look
for them, and that a mockup with a manifest is cited by screen and state ids
rather than file names. The spec stage's copy step copies snapshots only. The
lightweight fidelity posture is kept: this is still not visual regression.

Source: issue #2210 (part of epic #1470), which absorbs the closed #1668. Both
issue bodies are the authoritative brief; #2210 has no comments.

## Resolved Decisions

Taken from the brief and the framework contract. They are product constraints
here and are not reopened:

- **D1: A living design source is referenced, never copied** (#2210, #1668).
  Copying it freezes a snapshot while the source keeps moving; the reference
  and the source then disagree with nothing to signal it.
- **D2: Where a manifest exists, cite screen and state ids, not file names**
  (#2210, consistent with the framework's citation rule in
  `mockup-framework.md`: a file name or a screenshot is never a declaration).
- **D3: The lightweight fidelity posture stays** (#2210, #1282). Fidelity is
  a lightweight visual comparison, not visual regression, and the design
  reviewer is not the primary fidelity gate of this convention.
- **D4: Living references are not pinned to a version** (#1667, "Alternatives
  rejected"). Pinned references and a drift detector were rejected for
  design-led work; a living reference is always read as it is at the head the
  stage is working on.
- **D5: The framework contract is unchanged.** The opt-in, the manifest, the
  spec's design references and the declared-state smoke and design review
  rules (#2211, #2206, #2209, #2213) are used as they are. This item changes
  the design-assets convention and the surfaces that restate it.
- **D6: Relationship to #1667.** #1667 consumes this item (recorded in both
  issue bodies, coordinated on 2026-11-24): #1667 depends on #2210, and this
  item does not depend on #1667.

Derived by this spec from those sources, and open to override at spec review:

- **D7: The copy-step change stays in this item.** The brief asks to split the
  Protocol 01 copy-step edit into its own item if it is larger than a
  sentence. The change is a one-sentence qualification (copy snapshots only;
  record a living source by its place in the repository), so it is not split.
- **D8: Classification is by where the reference, as supplied, lives.** A
  reference committed in the repository that owns the item's spec and plan is
  a living source; a file handed in from outside is a snapshot. This applies
  whether or not the repository is opted in to the framework, because copying
  a living file is wrong either way. It does not opt a repository in: the
  framework's checks and the spec's design references section still apply
  only when the design opt-in block says so.
- **D9: A living source in another repository is not decided silently.** The
  framework cannot cite a design tree in another repository (#2209, D10), and
  copying it would freeze it. The agent asks the human once how to treat it
  and records the answer. Citing across repositories is deferred (see
  Deferral Notes).
- **D10: In an opted-in repository, the spec's declarations decide which
  living screens and states are in scope** (follows #2209, D7). When the
  work item body and the spec disagree about a living source, the spec's
  checked declarations win, and a declared state is compared through the
  declared-state steps rather than through a second, asset-based fidelity
  step.

## Use Cases

### Use Case 1: Record a living mockup when a backlog item is created

**Actor**: The operator creating a backlog item (through `/add-backlog-item`
or Protocol 00), and the agent running that command.
**Preconditions**: The operator points at a mockup that is committed in the
repository, for example a mockup folder under the design tree.

**Steps**:

1. The agent recognizes the file or folder as a design reference, as today.
2. The agent sees that it lives committed in the repository that owns the
   item's spec and plan, so it is a living design source.
3. The agent does not upload or attach it. In the work item's design assets
   section, it records the repository path of the mockup folder, and when the
   folder has a conforming manifest, the screen ids and state ids the item is
   about.
4. Any snapshots supplied in the same invocation (a screenshot, a photo, an
   exported comp) are attached or staged as today.

**Postconditions**: Exactly one backlog item exists. Its design assets
section names each living source by path (and ids where its manifest
conforms) and each snapshot by its attachment or staged path.

**Information shown**:

- Which references were recorded as living sources and which as snapshots.
- For each living source: the repository path, and the screen and state ids
  when its manifest conforms.

**Actions available**:

- Answer the single clarifying question when a reference cannot be
  classified (Use Case 4).

**Considerations**:

- A file in the repository's working copy that is not committed cannot be a
  living source yet; it is part of the clarifying question (Use Case 4).
- A mockup folder whose manifest does not conform is still a living source,
  recorded by its repository path (classification row 2).
- Upload failures for snapshots are handled as today and never block item
  creation.

### Use Case 2: Create the development folder without freezing a mockup

**Actor**: The spec author (the product manager agent or a human following
Protocol 01).
**Preconditions**: The work item's design assets section names at least one
snapshot, at least one living source, or both.

**Steps**:

1. The author creates the development folder.
2. For each snapshot, the author copies or downloads it into the development
   folder's assets folder and updates the location note, as today.
3. For each living source, the author copies nothing. The location note keeps
   pointing at the repository path (and ids).
4. In an opted-in repository, the author declares the affected screens and
   states in the spec's design references section, as #2209 requires.

**Postconditions**: The development folder's assets folder holds snapshots
only. Every living source is still referenced at its place in the repository.

**Considerations**:

- A work item with no design references gets no assets folder and no invented
  baseline, as today.

### Use Case 3: Find the design references before plan or smoke work

**Actor**: The plan author, the smoke tester, the implementer, or the
post-merge QA agent.
**Preconditions**: A work item exists and may have snapshots, living sources,
spec declarations, or none.

**Steps**:

1. The agent follows the discovery order (BR8).
2. For a snapshot, the agent uses the attachment or the copy in the assets
   folder.
3. For a living source, the agent opens it in the repository at the head it
   is working on: the branch under test for smoke, the merged base for
   post-merge QA.
4. The plan author writes the fidelity steps BR10 calls for: one naming each
   snapshot; for a state the spec declares in an opted-in repository, the
   declared-state step only; none for an undeclared screen of an opted-in
   repository's mockup; and one naming any other living source by path and
   ids.

**Postconditions**: Every fidelity step names a reference the agent actually
found, and no living reference is read from a stored copy.

**Considerations**:

- When two references for the same screen disagree (for example a snapshot
  and a living source), the agent asks the human once which is authoritative,
  as today, except where D10 already decides it.
- When nothing is found, the agent continues without a fidelity step and does
  not invent a baseline.

### Use Case 4: A reference that cannot be classified

**Actor**: The agent running backlog creation or the spec stage.
**Preconditions**: A supplied design reference is in the repository's working
copy but not committed, or lives in another repository.

**Steps**:

1. The agent asks the human one question covering every reference it cannot
   classify, in the same turn as the existing ambiguous-file question.
2. For an uncommitted file, the human says whether it will be committed as a
   living source or is a one-off snapshot.
3. For a source in another repository, the human says whether to treat it as
   a snapshot (copy it) or to record it as a pointer only.
4. The agent records the answer in the design assets section and proceeds.
   An uncommitted file the human says will be committed stays Waiting for
   classification until it is committed in that repository; the first stage
   that finds it committed records it as a living source (classification
   rows 1 and 2).

**Postconditions**: Each reference is recorded under one mode, or stays
Waiting for classification until its commit is found. Nothing is copied or
cited as living before the human answers and, for a file still to be
committed, before the commit exists.

**Considerations**:

- Asking does not create a second backlog item; exactly one item is created,
  as today.
- When no answer arrives, the item is still created and the reference stays
  marked as Waiting for classification. At the development-folder step it is
  not copied, and the spec author lists it under the spec's Open Questions.

## Business Rules

- **BR1: Three storage modes.** A design reference is stored in exactly one of
  these modes (see Statuses / Enum Values): Tracker attachment and Development
  folder copy, which hold snapshots, and Living design source, which is a
  place in the repository.
- **BR2: Snapshot versus living source.** A reference is a snapshot when it is
  handed in from outside the repository: a chat attachment, a tracker upload,
  a screenshot, a photo, an export from a design tool, or a local file outside
  every repository. A reference is a living design source when it is
  committed in the repository that owns the item's spec and plan, such as a
  mockup folder in the design tree. The classification table below decides
  every case, including uncommitted files and sources in another repository.
- **BR3: A living design source is referenced, never copied.** It is never
  uploaded as a tracker attachment and never copied into the development
  folder's assets folder. The reason is stated where the rule is: a copy
  freezes a snapshot while the source keeps changing, the two drift apart
  silently, and the workflow deliberately keeps no version pin or drift check
  (D4).
- **BR4: The migration rule applies to snapshots only.** When the development
  folder is created or first used, confirmed snapshots are copied or
  downloaded into its assets folder and the location note is updated, as
  today. Living sources are skipped by this rule.
- **BR5: Manifest ids over file names.** When a living source's mockup folder
  has a conforming manifest, the reference names the mockup folder and the
  screen id, and the state id when one state is meant, spelled as the
  manifest spells them. It does not name page or image file names. A page
  or image file name, or a path below the mockup folder, is used only when
  the folder has no conforming manifest.
- **BR6: The work item's design assets section can say both.** It lists
  snapshots (tracker attachments, staged local paths, the development folder
  copy) and living sources (repository path, and screen and state ids when
  its manifest conforms), with a note that living sources are cited, never
  copied.
- **BR7: Living references are read at the current head.** A stage reads a
  living source as it is at the head it works on; there is no stored copy and
  no version pin. A snapshot is the reference as it was handed in. When a
  living source the work item names no longer exists at that head, the agent
  never falls back to an older copy: it asks the human once, as for a
  conflict (BR9). For a screen or state declared in an opted-in repository,
  the #2209 reference check decides instead, unchanged.
- **BR8: Discovery order.** Before UI-facing plan, implementation, smoke or
  post-merge QA work, agents check, in this order:
  1. The work item's design assets section.
  2. In an opted-in repository, the spec's design references section (or, for
     a refactor, the plan's own declarations).
  3. Tracker attachments on the work item.
  4. Files and links referenced from the work item body.
  5. The living sources named by steps 1 and 2, read in the repository at the
     current head (BR7).
  6. The development folder's assets folder, which holds snapshots only.
  When nothing is found, the agent continues and invents no baseline. A
  reference still Waiting for classification is never used as a baseline.
- **BR9: Conflicts.** In an opted-in repository, the spec's declarations
  decide which living screens and states are in scope (D10). Any other
  disagreement between references for the same screen is settled by asking
  the human once which is authoritative, as today.
- **BR10: Fidelity steps by kind.** Checked in this order, the first match
  deciding:
  1. A snapshot gets the existing expected-versus-actual fidelity step naming
     the asset.
  2. In an opted-in repository, a screen or state the spec declares is
     compared by the declared-state steps (#2213) and gets no second
     asset-based step.
  3. In an opted-in repository, a screen or state in a mockup folder with a
     conforming manifest that the spec does not declare is out of the item's
     scope (D10) and gets no step; if the plan would change it, the #2209
     spec-amendment rule applies unchanged.
  4. Any other living source (a repository that is not opted in, or a living
     file with no conforming manifest) gets the same kind of step as a
     snapshot, naming the repository path, and the screen and state ids when
     its manifest conforms.
- **BR11: Lightweight posture.** Fidelity steps remain a lightweight
  human or agent visual comparison, not pixel diffs or visual regression. The
  design reviewer is not the primary fidelity gate of this convention. The
  declared-state design review rules (#2213) are not changed.
- **BR12: The framework's opt-in still governs the framework.** Recording a
  living source does not opt a repository in. The reference check, the spec's
  design references section and the declared-state steps apply only when the
  design opt-in block says the repository is opted in (#2211).
- **BR13: One statement, consistent restatements.** The design-assets
  convention is the single statement of these rules. Every other workflow
  surface that restates the storage modes, the copy step, the capture step or
  the discovery order either says the same thing or points to the convention
  without restating it. No surface tells an agent to copy a living design
  source. The exact list of surfaces is decided in the plan, within the scope
  limits under Out of Scope.
- **BR14: Unchanged for snapshot-only items.** A work item whose references
  are all snapshots follows exactly today's capture, copy, discovery and
  fidelity steps.

### Classification table

Applies to a reference already confirmed as a design reference by the
existing recognition heuristics; ambiguous files still get the existing
single clarifying question first. The input is where the reference, as
supplied, lives. "That repository" is the repository that owns the item's
spec and plan. Rows are evaluated in order and the first match decides, so a
link to a file committed in that repository is row 1 or 2, a link to a file
in another repository is row 4, and anything not matched by rows 1 to 5 is a
snapshot (row 6), which is today's behaviour.

| # | Where the reference lives | Mode | Recorded as | Copied into the assets folder |
| --- | --- | --- | --- | --- |
| 1 | Committed in that repository, in a mockup folder with a conforming manifest | Living design source | Mockup folder path, screen id, and state id when one state is meant (BR5) | Never (BR3) |
| 2 | Committed in that repository, anywhere else (no manifest, or one that does not conform) | Living design source | Repository path of the file or folder | Never (BR3) |
| 3 | In that repository's working copy, not committed | Waiting for classification | Local path, marked as waiting for the human's answer | Never while waiting; after a snapshot answer, row 6 applies; after a "will be committed" answer, rows 1 and 2 apply once the commit exists |
| 4 | Committed in another repository | Waiting for classification (D9) | Repository and path, marked as waiting for the human's answer | Only when the human says to treat it as a snapshot |
| 5 | An external link that is not a repository file (a hosted page or a design-tool link) | Linked reference, unchanged from today | The link | No, as today |
| 6 | Anything else handed in from outside: chat attachment, tracker upload, screenshot, photo, design-tool export, a local file outside every repository | Tracker attachment, then Development folder copy | Attachment name, or staged local path when upload failed | Yes, when the development folder exists (BR4) |

Outcomes: rows 1, 2, 5 and 6 end in a recorded reference. Rows 3 and 4 wait
for one human answer, asked together with any other open classification,
and then end in row 1, 2 or 6, or in a pointer only (row 5 treatment). An
answer that an uncommitted file will be committed keeps the reference waiting
until the file is committed in that repository; whichever stage first finds
the commit records it under row 1 or 2, and until then no stage cites it. A
reference still waiting never blocks backlog item creation and is never used
as a fidelity baseline. At the development-folder step it is not copied,
stays marked as waiting, and the spec author lists it under the spec's Open
Questions instead of guessing; if it is never committed, it stays there for
the human to settle at spec review. In
an opted-in repository, a mockup whose manifest does not conform is still
recorded by path under row 2, and the spec stage treats it under the #2209
rules unchanged: a declaration on it cannot be checked and stops the stage.
Design-tool node resolution under row 5 stays with #1389.

## Statuses / Enum Values

**Storage mode** of a design reference:

| Code value | Display label | Description |
| --- | --- | --- |
| `tracker_attachment` | Tracker attachment | A snapshot attached to the work item at backlog creation, before a development folder exists. |
| `dev_folder_copy` | Development folder copy | A snapshot copied or downloaded into the development folder's assets folder once that folder exists. |
| `living_source` | Living design source | A design source committed in the repository, cited by path (and by screen and state ids when its manifest conforms), never copied. |

Tracker attachment and Development folder copy hold **snapshots** (BR2). A
reference that classification rows 3 and 4 cannot place yet is shown as
**Waiting for classification** (`awaiting_classification`); it is in no
storage mode until the human answers.

**Valid transitions**:

- Tracker attachment → Development folder copy when the development folder
  is created or first used (BR4).
- Waiting for classification → Tracker attachment (or Development folder
  copy when the folder exists) or a linked reference, when the human
  answers.
- Waiting for classification → Living design source only for an uncommitted
  file the human says will be committed, and only once a stage finds it
  committed in that repository. Until then it stays Waiting for
  classification. A source in another repository never becomes a living
  source under this item (D9).
- No other transition leads into or out of Living design source: a living
  source is never copied, and a snapshot does not become a living source.

## Template-Fit Check and Consumer Sync Impact

**Template-Fit Check (Protocol 02 Step 0, pre-assessed here):** passes. The
rules are stack-agnostic workflow guidance. A consumer whose items only carry
snapshots sees no behaviour change (BR14).

| Surface | Sync treatment | Effect on a consumer |
| --- | --- | --- |
| `design-assets.md` and the protocol text that restates it | Always synced (workflow docs tree) | New mode and rules; snapshot-only items unchanged. |
| Spec-writer and backlog-capture agent and skill files that restate the copy or capture step | Always synced | Same wording as the convention. |

No change to scripts, CI workflows, the repository's workflow configuration,
reviewer configuration or checkpoint policy is needed.

## Dependencies and Related Items

- **Depends on**: #2206 (manifest contract and ids; closed) and #1994 (spec
  PRs may carry their assets folder; closed). The framework layout (#2211)
  and the spec and plan declarations (#2209) are merged and used unchanged.
- **Depends on this item**: #1667 (design-led work) consumes this item in
  place of the closed #1668 (D6).
- **Orthogonal**: #2212 (review gate), #2214 (adoption), #2216 (comparison
  tooling), #1389 (design-tool references). Shared terminology does not make
  them dependencies.

## Acceptance Criteria

### Convention

- [ ] AC1: `design-assets.md` defines the three storage modes by their display
  labels (Tracker attachment, Development folder copy, Living design source).
  The living mode is identified by a repository path, is stated as
  referenced, never copied, and the text says the migration rule does not
  apply to it and why (a frozen copy drifts silently; no version pin or drift
  check is kept).
- [ ] AC2: `design-assets.md` states when a reference is a snapshot and when
  it is a living source, and carries the classification table with its six
  rows, their order and their outcomes. A reader given each of the six
  example references (a committed mockup folder with a conforming manifest, a
  committed HTML file with no manifest, an uncommitted local mockup, a mockup
  committed in another repository, a hosted link, a chat screenshot) reaches
  rows 1 to 6 respectively. The convention says that a reference still
  waiting for the human's answer never blocks item creation, is never copied
  or used as a baseline, and is listed under the spec's Open Questions at the
  spec stage; and that an uncommitted file the human says will be committed
  stays waiting until a stage finds it committed, then becomes a living
  source.
- [ ] AC3: The `## Design assets` issue-body template can express a living
  source by repository path and, when its manifest conforms, by screen and
  state ids, with the note that it is cited and never copied; it still expresses
  tracker attachments, staged local paths and the development folder copy.
- [ ] AC4: `design-assets.md` states the manifest preference (BR5): with a
  conforming manifest, references use screen and state ids, never page or
  image file names (the mockup folder path is still named); a page or image
  file name, or a path below the mockup folder, is used only without one.
- [ ] AC5: The discovery order in `design-assets.md` lists the six steps of
  BR8, says living sources are read at the current head (BR7), says the
  assets folder holds snapshots only, and states the conflict rule (BR9). It
  also says that a living source missing at the current head is never
  replaced by an older copy and leads to one question to the human, except
  for a screen or state declared in an opted-in repository, which the #2209
  reference check decides (BR7).

### Copy and capture steps

- [ ] AC6: Protocol 01's development-folder step copies snapshots only and
  says a living source is recorded by its place in the repository and not
  copied; the change is a one-sentence qualification (D7). The Claude and
  Cursor product manager agents and the Codex spec-writer skill say the same.
- [ ] AC7: Walkthrough: for a work item whose design assets section names one
  tracker screenshot and one committed mockup folder with a conforming
  manifest,
  following Protocol 01 and the convention leaves the assets folder holding
  only the screenshot, and the location note still names the mockup folder
  and its screen and state ids.
- [ ] AC8: Protocol 00's capture step (and the backlog-item command and skill
  surfaces that restate it) records a living source by path and ids and does
  not upload or attach it; snapshots are attached or staged as today.

### Fidelity and posture

- [ ] AC9: The fidelity rules state the four ordered cases of BR10: a
  snapshot step names the asset; a state the spec declares in an opted-in
  repository is covered by the declared-state steps without a second
  asset-based step; an undeclared screen of an opted-in repository's mockup
  with a conforming manifest gets no step; any other living source gets a
  step naming its path, and its ids when its manifest conforms. The smoke
  runbook template's fidelity step can name either an asset or a living
  source.
- [ ] AC10: The convention still says fidelity checks are lightweight and not
  visual regression, and that the design reviewer is not the primary
  fidelity gate; the declared-state rules in Protocol 04 §3b and Protocol 91
  are unchanged.

### Consistency and scope

- [ ] AC11: A search of the workflow documents, agent, command and skill
  files (excluding development folders and the changelog) finds no
  instruction to copy a living design source, and every passage that restates
  the storage modes, the copy step, the capture step or the discovery order
  matches the convention or points to it (BR13).
- [ ] AC12: A work item with only snapshots follows exactly today's capture,
  copy, discovery and fidelity steps (BR14), and recording a living source
  never opts a repository in (BR12).
- [ ] AC13: The change touches no file under `scripts/development-workflow/`,
  neither `REVIEW.md` nor Protocol 91, and does not change the
  `mockup-framework.md` contract. The markdown lint commands in `AGENTS.md`
  pass, and the workflow test suites that passed before still pass.

## Brief Coverage

### Brief Objective List

| # | Objective (from #2210) |
| --- | --- |
| O1 | Add a third storage mode, living in-repo design source, identified by a repository path, referenced never copied; state that the assets migration rule does not apply, and why |
| O2 | State when a design reference is an attachment (snapshot from outside) and when it is a repo path |
| O3 | Align the `## Design assets` issue-body template so it can express a repo path |
| O4 | Align the discovery order with the mockup framework |
| O5 | Align the migration rule with the mockup framework |
| O6 | Where a manifest exists, prefer `screen_id` / `state_id` references over file names |
| O7 | Keep the lightweight-fidelity posture: not visual regression; design reviewer not the primary fidelity gate |
| O8 | Protocol 01's copy step distinguishes the modes; split it out if the edit is larger than a sentence |
| O9 | #1667 consumes this item instead of #1668 |
| O10 | Depends on #2206 and #1994 |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, BR1, BR3, D1 |
| O2 | AC2, BR2, classification table, D8, D9 |
| O3 | AC3, BR6 |
| O4 | AC5, BR7, BR8, BR9, D10 |
| O5 | AC1, AC6, AC7, BR4 |
| O6 | AC4, BR5, D2 |
| O7 | AC9, AC10, BR10, BR11, D3 |
| O8 | AC6, AC7, D7 |
| O9 | D6, Dependencies and Related Items |
| O10 | Depends on line, Dependencies and Related Items |

### Deferral Notes

- **Citing a living source in another repository** (classification row 4,
  D9): this item makes the agent ask the human instead of copying or citing
  it. Citing a design tree across repositories belongs with adoption (#2214)
  and #2209 D10. Human confirmation requested at spec review.
- **Retroactive clean-up of earlier copies**: development folders that
  already hold a copy of a living mockup are not changed; when an agent meets
  both, the conflict rule (BR9) applies. Deferred because no such folder is
  known in this repository. Human confirmation not requested.

## Out of Scope (MVP)

- Any change to `REVIEW.md` or the review gate (#2212), to Protocol 91, or to
  any file under `scripts/development-workflow/` (including the
  documentation-stage check that accepts a spec PR's assets folder, #1994).
- Any change to the `mockup-framework.md` contract: the opt-in, manifest,
  declarations, reference check, viewer, and declared-state smoke and design
  review rules (#2211, #2206, #2207, #2209, #2213).
- Design-led work and deriving items from mockup changes (#1667 and its
  sub-items).
- Citing a living source in another repository (Deferral Notes).
- Retroactive clean-up of existing development-folder copies (Deferral
  Notes).
- Version pinning or drift detection for living references (D4).
- Visual regression, pixel diffs or comparison tooling (#2216, #1442).
- Design-tool node resolution (#1389).
- Changing any consumer repository, design tree or manifest.
