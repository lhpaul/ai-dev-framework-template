# Design Assets Convention

Canonical rules for capturing, storing, discovering, and lightly validating
graphical design references in the AI development workflow.

Protocols and command surfaces **link here** rather than redefining these rules.
This is intentionally lightweight: it is **not** a visual-regression platform
or pixel-diff harness. Post-merge QA (`/post-merge-qa`, protocol
[`08-post-merge-qa-protocol.md`](protocols/08-post-merge-qa-protocol.md)) may
**consume** these assets for optional light fidelity checks when they already
exist; that command does not own or redefine this convention.

Design references arrive in two forms. A **snapshot** is handed in from
outside the repository and is stored as a tracker attachment and later as a
copy in the development folder. A **living design source** is committed in the
repository, for example a mockup folder in the design tree of the
[HTML Mockup Framework](mockup-framework.md); it is cited by its place in the
repository and never copied. The framework itself (opt-in, manifest, spec
declarations, reference check and declared-state steps) is defined in
`mockup-framework.md` and is not restated here.

An item whose references are all snapshots follows exactly the capture, copy,
discovery and fidelity steps this convention has always described: every rule
below that names a living design source or a reference waiting for
classification simply does not apply to it.

---

## When this applies

Use these rules when a backlog item or later stage may have design references
such as HTML mockups, screenshots, photos, SVG comps, or PDF mockups.

Do **not** invent assets when none were supplied. Orthogonal sibling work items
are never asset sources for the current item.

---

## Recognition heuristics

Classify each candidate file by extension (case insensitive). This is
agent-facing guidance, not a parser/lint module.

### Likely design assets

Treat as design references (stage/attach without asking) when the extension is:

| Kind | Extensions |
| --- | --- |
| HTML mockups | `.html`, `.htm` |
| Images | `.png`, `.jpg`, `.jpeg`, `.gif`, `.webp`, `.svg` |
| PDF mockups | `.pdf` |

A file recognized here is then classified as a snapshot or a living design
source (see [Classification](#classification)) before it is attached, staged
or recorded.

### Clearly non-design

Do **not** stage as design references (unless the human explicitly says they
are):

- Logs / dumps: `.log`, `.csv`
- Common source: `.ts`, `.tsx`, `.js`, `.jsx`, `.py`, `.go`, `.rs`, `.java`,
  `.rb`, `.sh`
- Lock/config dumps unless explicitly marked as design references

### Ambiguous

Ask **one** brief clarifying question covering the whole ambiguous set, then
still create **exactly one** backlog item. Examples: `.md`, `.txt`, `.docx`,
`.zip`, or mixed batches where intent is unclear.

---

## Snapshots and living design sources

A reference is a **snapshot** when it is handed in from outside the
repository: a chat attachment, a tracker upload, a screenshot, a photo, an
export from a design tool, or a local file outside every repository. A
reference is a **living design source** when it is committed in the
repository that owns the item's spec and plan, such as a mockup folder in the
design tree.

Classification is by where the reference, as supplied, lives. It applies
whether or not the repository is opted in to the HTML Mockup Framework,
because copying a living file is wrong either way. Recording a living design
source never opts a repository in: the framework's reference check, the spec's
design references section and the declared-state steps apply only when the
repository's `design` block says it is opted in
([Opting in](mockup-framework.md#opting-in)).

### Classification

Applies to a reference already confirmed as a design reference by the
[recognition heuristics](#recognition-heuristics); ambiguous files still get
the existing single clarifying question first. The input is where the
reference, as supplied, lives. "That repository" is the repository that owns
the item's spec and plan. Rows are evaluated in order and the first match
decides, so a link to a file committed in that repository is row 1 or 2, a
link to a file in another repository is row 4, and anything not matched by
rows 1 to 5 is a snapshot (row 6), which is the behaviour for every reference
before living design sources existed.

| # | Where the reference lives | Mode | Recorded as | Copied into the assets folder |
| --- | --- | --- | --- | --- |
| 1 | Committed in that repository, in a mockup folder with a conforming manifest | Living design source | Mockup folder path, screen id, and state id when one state is meant | Never |
| 2 | Committed in that repository, anywhere else (no manifest, or one that does not conform) | Living design source | Repository path of the file or folder | Never |
| 3 | In that repository's working copy, not committed | Waiting for classification | Local path, marked as waiting for the human's answer | Never while waiting; after a snapshot answer, row 6 applies; after a "will be committed" answer, rows 1 and 2 apply once the commit exists |
| 4 | Committed in another repository | Waiting for classification | Repository and path, marked as waiting for the human's answer | Only when the human says to treat it as a snapshot |
| 5 | An external link that is not a repository file (a hosted page or a design-tool link) | Linked reference, unchanged | The link | No, as before |
| 6 | Anything else handed in from outside: chat attachment, tracker upload, screenshot, photo, design-tool export, a local file outside every repository | Tracker attachment, then Development folder copy | Attachment name, or staged local path when upload failed | Yes, when the development folder exists |

**Conforming manifest.** Whether a mockup folder's manifest conforms is
answered by the framework's existing check, which works whether or not the
repository is opted in
([Checklist and verify script](mockup-framework.md#checklist-and-verify-script)):

```text
bash scripts/development-workflow/mockup-manifest-verify.sh manifest <manifest-path>
```

Conforms (`MANIFEST_RESULT=conforms`) places the reference under row 1; Does
not conform, or no manifest, places it under row 2.

**Outcomes.** Rows 1, 2, 5 and 6 end in a recorded reference. Rows 3 and 4
wait for one human answer, asked in the same turn as the existing
ambiguous-file question and covering every reference that cannot be
classified, and then end in row 1, 2 or 6, or in a pointer only (row 5
treatment). For an uncommitted file (row 3) the human says whether it will be
committed as a living design source or is a one-off snapshot. For a source in
another repository (row 4) the human says whether to treat it as a snapshot
(copy it) or to record it as a pointer only; it never becomes a living design
source under this convention.

An answer that an uncommitted file will be committed keeps the reference
waiting until the file is committed in that repository; whichever stage first
finds the commit records it under row 1 or 2, and until then no stage cites
it. A reference still waiting never blocks backlog item creation, is never
copied and is never used as a fidelity baseline. At the development-folder
step it is not copied, stays marked as waiting, and the spec author lists it
under the spec's Open Questions instead of guessing; if it is never committed,
it stays there for the human to settle at spec review.

In an opted-in repository, a mockup whose manifest does not conform is still
recorded by path under row 2, and the spec stage treats it under the
framework's rules unchanged: a declaration on it cannot be checked and stops
the stage ([Reference check](mockup-framework.md#reference-check)).

Citing a design tree in another repository is not supported yet, and
design-tool node resolution under row 5 stays with #1389.

---

## Storage layout

A stored design reference is in exactly one of these modes:

| Code value | Display label | What it holds |
| --- | --- | --- |
| `tracker_attachment` | Tracker attachment | A snapshot attached to the work item at backlog creation (GitHub Issues / Linear / provider-native), before a development folder exists. |
| `dev_folder_copy` | Development folder copy | A snapshot copied or downloaded into `<dev-folder>/assets/` once the development folder under `docs/specs/developments/<timestamp>_<slug>/` exists. |
| `living_source` | Living design source | A design source committed in the repository, identified by its repository path (and by screen and state ids when its manifest conforms); referenced, never copied. |

Tracker attachment and Development folder copy hold **snapshots**. A reference
that classification rows 3 and 4 cannot place yet is shown as **Waiting for
classification** (`awaiting_classification`); it is in no storage mode until
the human answers. A linked reference (classification row 5) is recorded as a
link only, as before, and is not stored in any mode.

Always: the work item body carries a `## Design assets` section that lists
every location and states that plan and smoke stages use them as fidelity
references (see [Issue-body template](#issue-body-template)).

Exact folder name: **`assets/`** (not `design-assets/`). It holds confirmed
snapshots only; incidental attachments stay tracker-only and are not copied
into `assets/`, and a living design source is never copied into it.

Valid transitions:

- Tracker attachment → Development folder copy when the development folder is
  created or first used ([Migration rule](#migration-rule)).
- Waiting for classification → Tracker attachment (or Development folder copy
  when the folder exists) or a linked reference, when the human answers.
- Waiting for classification → Living design source only for an uncommitted
  file the human says will be committed, and only once a stage finds it
  committed in that repository. Until then it stays Waiting for
  classification. A source in another repository never becomes a living design
  source under this convention.
- No other transition leads into or out of Living design source: a living
  design source is never copied, and a snapshot does not become a living
  design source.

### Migration rule

When a development folder is created or first used and confirmed snapshots
exist, copy or download them into `<dev-folder>/assets/` and update the
issue-body location note. Do not invent assets when none exist.

The migration rule applies to snapshots only. A living design source is
skipped: it is never uploaded as a tracker attachment and never copied into
`assets/`. A copy freezes a snapshot while the source keeps changing, the two
drift apart silently, and the workflow deliberately keeps no version pin or
drift check for living references. A reference still waiting for
classification is not copied either; it goes under the spec's Open Questions
(see [Classification](#classification)).

### Citing a living design source

When a living design source's mockup folder has a conforming manifest, the
reference names the mockup folder path and the screen id, and the state id
when one state is meant, spelled as the manifest spells them. It does not name
page or image file names. A page or image file name, or a path below the
mockup folder, is used only when the folder has no conforming manifest.
`mockup-manifest-verify.sh inventory <manifest-path>` lists the ids a mockup
offers.

Which head a living design source is read at is stated under
[Discovery order (agents)](#discovery-order-agents).

---

## Issue-body template

Include (or append) this section on the work item:

```markdown
## Design assets

- **References**: <filenames or short labels>
- **Locations**:
  - Tracker attachments: <yes/no; names if known>
  - Local / staged paths: <path notes if upload failed or pending>
  - Development folder (snapshots only): `<dev-folder>/assets/` <when present>
  - Living design sources (cited, never copied): <repository path; screen and
    state ids when the manifest conforms>
  - Waiting for classification: <path, and the pending question>
- **Usage**: Plan and smoke stages should treat these as expected visual
  references for UI-facing work. Living design sources are read in the
  repository at the current head, never from a stored copy. Do not invent a
  baseline if this section is absent or empty.
```

Omit a `Locations` line that does not apply.

---

## Capture at `/add-backlog-item`

See protocol
[`00-add-backlog-item-protocol.md`](protocols/00-add-backlog-item-protocol.md).
Summary:

1. Detect candidate files from the invocation (chat attachments, local paths,
   repository paths).
2. Classify each file (likely / ambiguous / non-design), then classify each
   confirmed reference with the [classification table](#classification).
3. Ask at most one brief clarifying question, covering the ambiguous set and
   any reference the table leaves waiting for classification (rows 3 and 4).
4. Create exactly one backlog item (normal destination / Type / Priority / Size).
5. Attach or upload confirmed snapshots via provider-native means when
   available; on failure, record local paths in the body and ask the human to
   attach manually — do **not** fail item creation solely because upload
   failed. Record each living design source by its repository path (and
   screen and state ids when its manifest conforms) without uploading it.
6. Ensure the `## Design assets` body section is present.

### GitHub attach recipe (agent-driven)

This recipe applies to snapshots only; a living design source is recorded in
the body section and never attached.

`add-backlog-item.sh` creates the issue and project fields; reliable binary
attachment to GitHub Issues is not exposed as a stable `gh` subcommand, so
agents attach after create:

1. Prefer the GitHub UI or MCP attachment upload for the issue when available.
2. Otherwise post an issue comment that lists each confirmed asset filename and
   any durable URL the human/MCP produced, and keep the `## Design assets`
   body section accurate (paths + “human attach requested” when needed).
3. Never block creation on attach failure.

Example comment body:

```markdown
## Design assets (staged)

- `mockup.png` — please attach to this issue (local path noted in issue body).
```

For Linear and other providers, use the provider-native attachment API/MCP from
the matching integration guide.

---

## Discovery order (agents)

Before UI-facing plan, implementation, smoke or post-merge QA work, check in
order:

1. Issue / work-item body `## Design assets` section (canonical pointers)
2. In an opted-in repository, the spec's design references section (for a
   refactor, the plan's own declarations)
3. Tracker attachments on the work item
4. Files and links referenced from the issue / work-item body
5. The living design sources named by steps 1 and 2, read in the repository
   at the current head
6. `<dev-folder>/assets/` when the development folder exists (snapshots only)

If none found: continue normally; do **not** invent a baseline. A reference
still waiting for classification is never used as a baseline.

**Current head.** A stage reads a living design source as it is at the head it
works on; there is no stored copy and no version pin. That head is the spec or
plan branch for the spec and plan stages, the implementation branch for
implementation, the branch under test for smoke, and the merged base
(`develop` or `develop-<slug>`) for post-merge QA. A snapshot is the reference
as it was handed in.

**Missing living source.** When a living design source the work item names no
longer exists at that head, never fall back to an older copy: ask the human
once, as for a conflict. For a screen or state declared in an opted-in
repository, the framework's
[reference check](mockup-framework.md#reference-check) decides instead,
unchanged.

**Conflicts.** In an opted-in repository, the spec's declarations decide which
living screens and states are in scope. Any other disagreement between
references for the same screen (for example a snapshot and a living design
source, or an older copy of a living mockup already in `assets/`) is settled
by asking the human once which reference is authoritative.

---

## Lightweight fidelity checks

- **Plan writers** (protocol `02`): when discovery finds design references,
  write fidelity steps in the smoke runbook by kind. Checked in this order,
  the first match deciding:
  1. A snapshot gets an expected-vs-actual fidelity step naming the asset.
  2. In an opted-in repository, a screen or state the spec declares is
     compared by the declared-state steps and gets no second asset-based
     step.
  3. In an opted-in repository, a screen or state in a mockup folder with a
     conforming manifest that the spec does not declare (including an
     undeclared state of a declared screen) is out of the item's scope and
     gets no step; if the plan would change it, the framework's
     spec-amendment rule applies unchanged.
  4. Any other living design source (a repository that is not opted in, or a
     living file with no conforming manifest) gets the same kind of step as a
     snapshot, naming the repository path, and the screen and state ids when
     its manifest conforms.

  If discovery finds none, omit fidelity steps.
- **Smoke execution** (protocol `04`): when a runbook includes fidelity steps,
  perform a lightweight human/agent visual comparison (not pixel diff) against
  the reference the step names: the asset, or the living design source opened
  in the repository at the branch under test. Record PASS/FAIL with
  expected-vs-actual detail on failure, naming that reference.
- **design-reviewer** is **not** the primary mockup-fidelity gate for this
  convention. Optional design review remains separate from AC-driven smoke
  fidelity steps.
- The declared-state rules of
  [Protocol 04 §3b](protocols/04-smoke-test-protocol.md#3b-declared-state-steps-opted-in-repositories)
  and Protocol 91's
  [Declared states](protocols/91-orchestrate-work-protocol.md#declared-states-opted-in-repositories)
  subsection are unchanged by this convention.

---

## Non-goals

- `/merged-qa` / #1283 implementation
- Automated visual-regression platform (pixel diffs, baseline vaults, CI
  screenshot suites)
- Promoting design-reviewer to the primary fidelity gate
- Treating sibling issues as asset sources
- Version pinning or drift detection for living design sources
- Citing a living design source in another repository, which is not supported
  yet
- Retroactive clean-up of development folders that already hold a copy of a
  living mockup; when an agent meets both, the conflict rule under
  [Discovery order (agents)](#discovery-order-agents) applies
