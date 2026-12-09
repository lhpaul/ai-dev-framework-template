# HTML Mockup Framework

The HTML Mockup Framework is a convention for version-controlled, interactive
HTML mockups with no build step. This page is the framework's contract inside
the template: where the design tree lives, how a repository lays it out, where
tokens come from, how the design READMEs are split, which source wins a
disagreement, how a project opts in, and what a mockup manifest contains.

## Status and ownership

This page is the canonical contract for the layout, repository types, tokens,
README sections, source-of-truth hierarchy and the `design` opt-in block
(#2211), for the mockup manifest and its verify script (#2206), and for the
viewer and shell (#2207). The vault standard `HTML Mockup Framework.md` keeps
the rationale and history behind these rules and points here; when the two
differ, this page wins. Later changes to the contract are made here first.

The framework is opt-in. A repository that does not declare the `design` block
is not affected by anything on this page.

## Design tree

Paths are relative to the repository root and use the default design root
`design/`. A configured `design.root` relocates the whole tree; every path
below the root stays the same.

```text
design/                  # design root (default design/)
├── README.md            # design README: Framework section, then Project section
├── tokens.json          # token file
└── mockups/
    ├── README.md        # mockups README: Framework section, then Project section
    ├── shared/          # shared viewer assets
    └── <app>/           # one folder per app (Monorepo apps, Knowledge repo)
```

| Path (default root `design/`) | Purpose |
| --- | --- |
| `design/README.md` | Design README |
| `design/tokens.json` | Token file |
| `design/mockups/README.md` | Mockups README |
| `design/mockups/shared/` | Shared folder for viewer assets |
| `design/mockups/<app>/` | Per-app folder, one per app |

A Single app repository puts its mockups directly in `design/mockups/` instead
of a per-app folder (see Repository types).

## Repository types

Choose one layout per repository; do not mix them.

| Repository type | Mockup location | Shared viewer folder | Token file | Link from a mockup to the token file |
| --- | --- | --- | --- | --- |
| Monorepo apps | `design/mockups/<app>/`, one folder per app | `design/mockups/shared/` | `design/tokens.json` | `../../tokens.json` |
| Single app | `design/mockups/` | `design/mockups/shared/` | `design/tokens.json` | `../tokens.json` |
| Knowledge repo | `design/mockups/<app>/`, same as Monorepo apps | `design/mockups/shared/` | `design/tokens.json` | `../../tokens.json` |

Every layout has the design README `design/README.md`, the token file
`design/tokens.json` and the mockups README `design/mockups/README.md`. The
Knowledge repo layout has the same shape as Monorepo apps; it differs only in
where the tree lives (see Home below). Paths assume the default design root
`design/`.

## Mockup kinds and tokens

### Home

| Code value | Display label | Meaning |
| --- | --- | --- |
| `knowledge` | Knowledge repository | The design tree lives in a knowledge or specs repository; specs own UX and mockups change in the same PR as the spec. |
| `product` | Product repository | The design tree lives next to the app code; engineers are the daily consumers. |

### Kind

| Code value | Display label | Meaning |
| --- | --- | --- |
| `design-intent` | Design intent | Hand-authored from the spec before the code exists; the token file is the source; the mockup wins a disagreement. |
| `reproduction` | Reproduction | Generated from the running app; the app's stylesheet is the source; the app wins a disagreement. |

### Token rule by kind

- **Design intent**: the token file `design/tokens.json` is the source. Its
  values are mirrored in the mockup's root style block in the same commit.
- **Reproduction**: the source is the running app's stylesheet, harvested from
  it. The token file is not mirrored.

### Kind precedence

The kind configured in the `design` block is the project's declared default
and the kind new mockups start as. A mockup's own declared kind governs that
mockup, so one repository can hold a Design intent mockup and a Reproduction
side by side. A difference between the configured kind and a mockup's own kind
is not an error at this level.

## Source-of-truth hierarchy

For Design intent, in order of precedence:

1. Product specifications.
2. The token file and the design-system screens.
3. Product mockup screens.
4. The design tool, when one is used.
5. Production code, which converges toward the sources above.

For a Reproduction the hierarchy is inverted: production code is the source and
the mockup converges toward it. When a Reproduction and the app disagree, the
mockup is wrong.

## README sections

The design README (`design/README.md`) and the mockups README
(`design/mockups/README.md`) each have two sections:

- **Framework** — template contract text. It sits between the
  `<!-- TEMPLATE-OWNED-START -->` and `<!-- TEMPLATE-OWNED-END -->` markers,
  the same HTML-comment markers template sync uses for template-owned text.
- **Project** — the product's own inventory (product name, repository type,
  home and kind, app list, screen inventory). It sits after the end marker.

The markers keep the two apart, so a later refresh of the Framework section can
leave the Project section untouched.

Structure text (headings, section names, folder names) is in English; mockup
content is in the product's language.

## Choosing the home and kind

A team that starts a design tree answers two questions first: where the tree
lives (its home) and what kind of mockups it holds by default. Both are
expensive to change later, so each option is shown with its consequences.
Anyone who asks these questions, in a new project or in an existing
repository, asks them in this wording and shows the options by their display
labels; the code values from the Home and Kind tables above appear only in the
written `design` block.

### Home question

> Where will the design tree live? Choose one. The same mockup tree is never
> kept in both places.
>
> - **Knowledge repository**: the tree lives in a knowledge or specs
>   repository. Specs own the user experience, and mockups change in the same
>   pull request as the spec they belong to.
> - **Product repository**: the tree lives next to the app code. Engineers are
>   its daily consumers, and mockups change alongside the code.

### Kind question

> What kind of mockups will this project start with? The kind is the default
> for new mockups; a mockup can declare its own kind later.
>
> - **Design intent**: authored by hand from the spec, before the code exists.
>   Its tokens come from the token file `tokens.json`. When the mockup and the
>   app disagree, the mockup wins and the code converges toward it. It lives
>   until the screen is built; then it is regenerated as a Reproduction.
> - **Reproduction**: generated from the running app. Its tokens come from the
>   app's stylesheet. When the mockup and the app disagree, the app wins and
>   the mockup is wrong. It lives as long as the screen exists. The template
>   provides no reproduction tooling; capturing and comparing the app is left
>   to the team.

The token rule, source-of-truth hierarchy and kind precedence behind these
consequences are in Mockup kinds and tokens and Source-of-truth hierarchy
above.

## Opting in

### The `design` block

A repository opts in with the top-level `design` key in its versioned
`.ai-dev-workflow.yaml`:

```yaml
design:
  root: design/        # optional; defaults to design/ when omitted
  home: knowledge
  kind: design-intent
```

| Field | Required | Accepted values |
| --- | --- | --- |
| `root` | No; defaults to `design/` | A non-empty string path relative to the repository root that stays inside the repository. A number, boolean, list or mapping, an absolute path, or a path that leaves the repository is invalid. |
| `home` | Yes | `knowledge` (Knowledge repository) or `product` (Product repository) |
| `kind` | Yes | `design-intent` (Design intent) or `reproduction` (Reproduction) |

Key names and values are matched exactly, including case, so `Home` or
`Knowledge` are not accepted. Fields the check does not define are ignored and
do not change the outcome, so later items can extend the block.

### Rules

- The block is the only opt-in record. Prose in project documentation, the
  presence of a design folder, or a copied scaffold never opts a project in,
  and workflow stages gate on the block, never on prose.
- When the configuration file or the block is absent, the project is not opted
  in and every workflow behaviour is unchanged.
- The opt-in is a repository decision, so it is read only from the versioned
  `.ai-dev-workflow.yaml`. Machine-local configuration
  (`.ai-dev-workflow.local.yaml`) can neither opt a project in nor out, nor
  change its design root (default `design/`), home or kind.
- The check reads configuration only. It does not create, change or inspect
  design files, and it reads the configuration again every time it is asked.

### Opt-in resolution table

Rows 1 to 4 are evaluated in order, and the first match decides the outcome.
If none of them match, rows 5 to 7 are all evaluated: when one or more match,
the outcome is Invalid configuration listing the problem of every matching row;
when none match, row 8 applies.

| # | Situation | Outcome |
| --- | --- | --- |
| 1 | The versioned workflow configuration file does not exist | Not opted in |
| 2 | The configuration file exists but cannot be read or parsed | Invalid configuration (configuration unreadable) |
| 3 | The configuration has no top-level `design` key at all | Not opted in |
| 4 | The `design` key is present but its value is empty, null, or not a set of fields | Invalid configuration (block has no usable fields) |
| 5 | `design.home` is missing or not one of the accepted values | Invalid configuration (names home) |
| 6 | `design.kind` is missing or not one of the accepted values | Invalid configuration (names kind) |
| 7 | `design.root` is present and is not a string (number, boolean, list or mapping), or is empty, null, absolute, or outside the repository | Invalid configuration (names design root) |
| 8 | None of rows 1 to 7 apply | Opted in, with design root (`design.root`, default `design/` when absent), home and kind |

### Outcomes

| Display label | Code value | Meaning |
| --- | --- | --- |
| Not opted in | `not_opted_in` | No configuration file or no design block; behaviour unchanged. |
| Opted in | `opted_in` | Valid design block; design-aware stages may apply. |
| Invalid configuration | `invalid` | Block present but unusable, or configuration unreadable; every problem is named. |

### Reading the outcome from a stage

Stages call `workflow_design_opt_in` from
`scripts/development-workflow/workflow-lib.sh`. It takes an optional
repository root (default: the checkout the library belongs to) and prints one
`KEY=value` line per field:

<!-- workflow-shell-contract: bash -->
```bash
bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'
```

| Line | Not opted in | Opted in | Invalid configuration |
| --- | --- | --- | --- |
| `DESIGN_OPT_IN=` | `not_opted_in` | `opted_in` | `invalid` |
| `DESIGN_OPT_IN_LABEL=` | `Not opted in` | `Opted in` | `Invalid configuration` |
| `DESIGN_ROOT=` | — | configured string, or `design/` | — |
| `DESIGN_ROOT_SOURCE=` | — | `configured` or `default` | — |
| `DESIGN_HOME=` / `DESIGN_HOME_LABEL=` | — | code value / display label | — |
| `DESIGN_KIND=` / `DESIGN_KIND_LABEL=` | — | code value / display label | — |
| `DESIGN_PROBLEM_COUNT=` | — | — | number of problem lines |
| `DESIGN_PROBLEM=` (repeated) | — | — | `<field>: <detail>` |

- Every outcome exits 0. Exit 2 with no output means a caller error: the
  repository root argument is empty or not a directory, or the library could
  not resolve its own checkout.
- `<field>` is `configuration`, `design`, `design.home`, `design.kind` or
  `design.root`; field problems are listed in that order. Each detail names the
  value found, or says it is absent, and the accepted values. A configuration
  problem never echoes file content.
- Values are printed on one line with backslash, CR, LF, tab and other control
  characters escaped (`\\`, `\r`, `\n`, `\t`, `\xNN`, `\uNNNN`). Inside a
  problem detail a found string longer than 80 characters is cut to 80
  characters plus `…`, and a list or mapping is described by its type only.
- If `python3` or the configuration reader cannot run, the check fails closed:
  Not opted in when no file exists, otherwise Invalid configuration with a
  `configuration` problem saying the check could not run and the file may be
  valid.

## Starting from the scaffold

The template ships a starter design tree as an opt-in scaffold at
`template/design-scaffold/design/`, available on GitHub at
<https://github.com/lhpaul/ai-dev-framework-template/tree/develop/template/design-scaffold/design>.
Template sync never copies the scaffold into a project and never creates,
changes or deletes a project's own design tree.

For a new project, the optional design step of project setup performs the
steps below after asking the home and kind questions (see
[Step 8.5 of the setup protocol](../setup/protocol.md#step-85-design-mockups-optional)).

To start a design tree by hand:

1. Copy the scaffold into the project at the design root (default `design/`).
2. Keep the layout that matches the project's repository type: per-app folders
   (Monorepo apps, Knowledge repo) or a single mockups folder (Single app).
   Remove the other.
3. Fill in the Project sections of the design README and the mockups README,
   leaving the Framework sections untouched.
4. Replace the example tokens in `tokens.json` with the product's own.
5. Add the `design` block to `.ai-dev-workflow.yaml` with the home and kind,
   and the design root if it is not the default `design/`.

The scaffold includes the viewer, the shell and a working example mockup
(`mockups/example-app/`) to rename; see Viewer and shell.

Copying the scaffold does not by itself opt the project in; only step 5 does.

## Manifest

Every mockup folder has a manifest, `mockup-manifest.js`, that names each
screen and its local states (#2206). Specs, reviews and tooling cite designs
by these ids. The verify script
`scripts/development-workflow/mockup-manifest-verify.sh` checks the manifest,
so a reviewer does not check ids or token mirroring by hand.

### File form

A manifest is data, never code. The file contains exactly one assignment of a
plain JSON object to the global name `window.__MOCKUP_MANIFEST__`. Comments
(`//` and `/* … */`) may come before and after it, and a closing semicolon is
allowed:

```js
// Mockups for the sign-in flow.
window.__MOCKUP_MANIFEST__ = {
  "$kind": "design-intent",
  "$status": "complete",
  "default_screen": "login-email",
  "frame": "phone",
  "navigation": [
    { "label": "Authentication", "items": [{ "screen_id": "login-email" }] }
  ],
  "screens": [
    {
      "screen_id": "login-email",
      "kind": "html",
      "states": [
        { "state_id": "empty", "initial": true },
        { "state_id": "invalid", "label": "Validation error" }
      ]
    }
  ]
};
```

The file is not readable as data when it holds any other code (a function
wrapper, a second statement, a different global name), when the assigned value
is not valid JSON (a JavaScript object literal with unquoted keys, single
quotes or trailing commas, comments inside the value, `NaN`, a duplicate key),
or when the file is not UTF-8. The assigned value must be a JSON object. The
verify script reads the file as data and never runs, imports or evaluates it,
so it needs no JavaScript runtime.

### Top-level fields

| Field | Required | Accepted values |
| --- | --- | --- |
| `$kind` | Yes | `design-intent` (Design intent) or `reproduction` (Reproduction): the mockup kind of the whole file. |
| `$status` | Yes | `complete` (Complete: every screen is listed) or `skeleton` (Skeleton: a partial inventory). It records completeness and changes no check. |
| `default_screen` | Yes | A `screen_id` that exists in `screens`. |
| `frame` | Yes | `phone` (Phone), `desktop` (Desktop) or `browser` (Browser, which can show a `url`). |
| `viewports` | No | A non-empty list of review presets, each with `id`, `label`, `width` and `height`. |
| `navigation` | Yes | The flow-drawer navigation tree: a list of groups. It may be empty. |
| `screens` | Yes | A non-empty list of the real screens. |

### Screen fields

| Field | Required | Accepted values |
| --- | --- | --- |
| `screen_id` | Yes | An English kebab-case slug, unique across the manifest's screens. |
| `kind` | Yes | `html` (HTML) or `image` (Image, an exported image): the screen's content type, not the mockup kind. |
| `export` | When `kind` is `image` | The path of the exported image. |
| `route` | No | The app router path. |
| `nav_screen` | No | The `screen_id` the flow drawer highlights; it must exist in `screens`. |
| `dom_id` | No | The screen's page element id, needed only when it differs from `s-<screen_id>`. |
| `title` | No | A readable metadata title. |
| `url` | No | The address shown in a `browser` frame. |
| `design_ref` | No | The design-tool frame name. It is never used as the `screen_id`. |
| `state_label` | No | A title for the screen's state group. |
| `states` | No | The screen's local states. When present it is a non-empty list. |

### State fields

| Field | Required | Accepted values |
| --- | --- | --- |
| `state_id` | Yes | A slug, unique within its screen. The same id may appear under other screens. |
| `initial` | No | `true` or `false`. Exactly one state of the screen sets it to `true`. |
| `label` | No | A readable state-selector label. |
| `title` | No | A metadata title that temporarily replaces the screen title. |

**Value types.** Every entry of `screens`, `states` and `viewports` is an
object. Every text field (`export`, `route`, `nav_screen`, `dom_id`, `title`,
`url`, `design_ref`, `state_label`, and the `label` of a state, a navigation
group, a navigation entry or a viewport) is a non-empty string when present.

### Rules

- **A state is not a screen.** A visual variant (an empty form, a validation
  error, an open modal) is a state of the screen that owns it, never another
  screen; `navigation` and `screens` name real destinations only. A state
  never declares a screen-level field: `screen_id`, `kind`, `export`, `route`,
  `nav_screen`, `dom_id`, `url`, `design_ref`, `state_label` or `states`. Only
  `title` is shared, because a state has its own `title`.
- **Slugs.** A `screen_id`, a `state_id` and a viewport `id` are lowercase
  ASCII letters and digits in hyphen-separated groups, starting with a letter,
  for example `login-email`, `resend-ready` or `step-2`. A design-tool frame
  name is never a valid `screen_id`.
- **Navigation.** `navigation` is a list of groups. A group is an object with
  a required `label` and a required `items` list of entries. An entry is an
  object with a required `screen_id`, an optional `label` and an optional
  `items` list of nested entries, to any depth. Any `items` list may be empty.
  Every `screen_id` cited at any depth exists in `screens`; a screen need not
  appear in the navigation. A navigation label may name a router path or a
  product section.
- **Viewports.** When present, `viewports` is a non-empty list. Viewport ids
  are unique slugs, every viewport has a `label`, and `width` and `height` are
  positive whole numbers. A viewport is a review setting, never a state.
- **Unknown fields.** Fields this contract does not define, such as notes or
  timestamps, are ignored and do not change the outcome. The one exception is
  the screen-level fields a state must not declare.
- **Language.** Structure text (ids, labels, navigation entries, state group
  titles) is English, and a `label` is left out when it would only restate
  its id. Content is in the product's language. The verify script checks only
  the slug form of ids; whether a label is English is not machine-checkable.

### Links

A screen and state are linked as `#screen=<screen_id>&state=<state_id>`. A
link without `state` opens the screen's initial state, or the screen itself
when it has no states. The viewer may add review settings such as the
viewport; they never change which screen or state is named.

### Token mirroring

A Design intent manifest mirrors every token of the token file in its page's
`:root` style rules. A Reproduction is not checked, because it harvests the
running app's stylesheet.

- **Where the files are.** The page is `index.html` in the manifest's folder.
  The token file is `tokens.json` in the folder that contains the `mockups`
  folder holding the manifest: `design/tokens.json` for every repository type,
  or `<design root>/tokens.json` under a configured design root.
- **Names and values.** A token is a value at any depth of the token file that
  is not an object. Keys starting with `$` are metadata, and nothing under
  them is a token. The property name is `--` followed by the token's path
  joined by hyphens, so `color.primary` becomes `--color-primary`. The value
  must equal the token's value, ignoring only surrounding whitespace. A CSS
  comment counts as one space, as in a browser, so a comment around a value is
  ignored and a comment inside it (`#ff/**/ffff`) is a mismatch. A token
  whose value is not a string is a problem. Extra properties are allowed.
- **What is read.** Plain `:root` rules (a style rule whose selector list has
  `:root` as one of its selectors) in the page's own `<style>` blocks and in
  stylesheets the page links with a relative path inside the repository,
  including declarations nested in at-rules such as media queries, and the
  root element's `style` attribute. Every declaration of a token's property
  there must carry the token's value, and a declaration marked `!important` is
  a problem.
- **Stated limitation.** The check is static: it reads declarations and does
  not model the cascade or render the page. Other selectors that can match the
  root element (such as `html`, `:root.dark` or an attribute selector),
  stylesheets brought in by `@import` or from outside the repository, and
  scripts that change properties at run time are not read, so a token declared
  only there is reported missing.
- **Problems.** For a Design intent manifest, a missing or unreadable page, a
  linked in-repository stylesheet that is missing or unreadable, a missing or
  unreadable token file, a token file that is not a JSON object, and a
  manifest that is not inside a `mockups` folder are each a problem.

### Checklist and verify script

The checklist below is what `mockup-manifest-verify.sh` performs:

1. Navigation ids exist in `screens`.
2. States are local to their screen and unique within it.
3. Every screen with states has exactly one initial state.
4. No state carries a screen-level field.
5. For Design intent, every token is mirrored in `:root`.

Beyond the checklist, the script checks every field rule on this page: the
file form, required fields, accepted values, value types, slugs and
viewports. It reports every problem in one run, once the file is readable as
data, and changes no file.

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/mockup-manifest-verify.sh manifest design/mockups/<app>/mockup-manifest.js
```

| Subcommand | Arguments | Answers |
| --- | --- | --- |
| `manifest` | `<manifest-path> [--repo-root <dir>]` | Whether one manifest conforms. Works whether or not the project is opted in. |
| `tree` | `[--repo-root <dir>]` | Whether every manifest under the design root's `mockups` folder conforms, except the shared viewer folder `mockups/shared/`. Runs only when the project is opted in. |
| `inventory` | `<manifest-path> [--repo-root <dir>]` | The screen and state ids a spec may cite, the initial state of each screen, and each link. |
| `resolve` | `<manifest-path> --screen <id> [--state <id>] [--repo-root <dir>]` | Whether one citation resolves. |

Output is `KEY=value` lines. Each problem is one
`PROBLEM=<rule> <place>: <detail>` line naming the rule, the place (screen,
state, viewport or navigation entry), the value found or its absence, and
what was expected.
Exit 0 is a non-failing outcome, 1 a failing one, and 2 a caller or
environment error. The scripts README lists every key.

| Code value | Display label | Failing | Meaning |
| --- | --- | --- | --- |
| `conforms` | Conforms | No | The manifest, or every manifest in the tree, passes every check. |
| `does_not_conform` | Does not conform | Yes | At least one problem; every problem is named. |
| `not_opted_in` | Not opted in | No | Tree check only: the project is not opted in; nothing was checked. |
| `invalid_configuration` | Invalid configuration | Yes | Tree check only: the `design` block is unusable; nothing was checked. |
| `no_mockups_found` | No mockups found | No | Tree check only: opted in, with no manifest yet. |

A tree check also fails when a folder under `mockups` cannot be read, or is a
symlink, because the search would be incomplete; each such folder is named.

| Code value | Display label | Meaning |
| --- | --- | --- |
| `resolves` | Resolves | The screen, or the screen and state pair, exists. |
| `does_not_resolve` | Does not resolve | Unknown screen, or a state the named screen does not have. |
| `cannot_check` | Cannot check | The manifest does not conform, so no inventory or citation answer is given. |

A caller treats Does not resolve and Cannot check as a broken citation. A
manifest that does not conform never yields an inventory.

Worked examples, valid and invalid, are the
[verify script's fixtures](../../../scripts/development-workflow/tests/fixtures/mockup-manifest-verify/).

## Viewer and shell

A mockup page built on the shell shows the product full-bleed, with a pages
drawer on the left and an inspector drawer on the right, both rendered from the
manifest (#2207). The viewer is `mockups/shared/viewer.js` and its styles are
`mockups/shared/viewer.css`. The scaffold's `mockups/example-app/` is a working
example.

### Opening a mockup

A mockup opens in two ways, with no build step, no install and no network:

- **`file://`**: double-click the app's `index.html`.
- **HTTP**: serve the mockups folder and open the app's folder.

<!-- workflow-shell-contract: bash-zsh -->
```bash
cd design/mockups && python3 -m http.server 8765 --bind 127.0.0.1
```

Then open `http://127.0.0.1:8765/<app>/#screen=<screen_id>&state=<state_id>`.

The manifest is loaded as a classic script, so no data request is needed under
`file://`. Share the whole mockups folder (the shared viewer folder, the app
folders and their assets) together.

### The viewer and the page

The viewer renders the pages drawer, the state list, the inspector rows, the
viewport switch and the chrome-off mode from the manifest. The page owns its
product: its screens, their styles and any product behaviour. The viewer never
edits product content and does not check the manifest; the verify script does.

A page provides:

- one element with class `screen` per HTML screen, with the id `s-<screen_id>`
  or the manifest's `dom_id`;
- one empty `<div id="mockup-viewer"></div>`;
- at the end of `<body>`, the viewer script, the manifest script and a boot
  script:

```html
<div id="mockup-viewer"></div>
<script src="../shared/viewer.js"></script>
<script src="./mockup-manifest.js"></script>
<script>
  MockupViewer.loadManifest()
    .then((manifest) => MockupViewer.init(manifest, { appName: 'Example app' }))
    .catch(() => MockupViewer.init(null, { appName: 'Example app' }));
</script>
```

One page plays two roles, decided once at load from the window name. Opened
directly, it is the **host**: it reads the address, hides its own screen
elements, paints the reviewer shell and shows the product in a frame. Loaded in
that frame, it is the **product**: it shows one screen element, hides the rest
with the `hidden` attribute and sets `data-state="<state_id>"` on the one shown,
so a page styles its states with selectors such as `[data-state="invalid"]`.
The product has its own window at the size shown, so its media queries behave as
in a window of that size.

### Interface

The viewer defines one global, `MockupViewer`:

| Operation | Signature | Purpose |
| --- | --- | --- |
| `loadManifest` | `(url?)`, returns a promise of the manifest | Load the manifest: the one the manifest script defined, else an embedded `<script type="application/json" id="mockup-manifest">` block, else `url` by `fetch`. Rejects when none is found. |
| `init` | `(manifest, options)`, returns the viewer | Initialise the page in its role: build the shell, or show the product. `options`: `appName` (the pages drawer heading), `navHandlers`, `onShow`. A `null` manifest shows the no-manifest message. |
| `buildNav` | `(manifest, navRoot, onNavigate, navHandlers)` | Build the pages navigation into `navRoot`. A click runs `navHandlers[screen_id]` when there is one, else `onNavigate(screen_id)`. |
| `buildDomMap` | `(manifest)`, returns `{ screen_id: dom_id }` | Map each screen to its page element. |
| `getTargetFromUrl` | `(manifest, domMap, hash?)`, returns `{ screenId, stateId, viewportId, chromeOff, canonicalHash, corrected }` | Read what an address opens. It changes nothing; without `hash` it reads the page's. |
| `updatePanels` | `(manifest, screenId, stateId)` | Update the drawers' highlighted entry and state list for a screen and state. |
| `updateMeta` | `(manifest, screenId, stateId, options?)` | Update the inspector's metadata rows (`options.root` replaces `#meta-panel`). |

`init` returns an object with `show(screenId, stateId)`. In the product it moves
the product to a screen and state; in the host it does nothing.

Two optional page hooks run in the product:

- `onShow(screenId, stateId)` runs after the viewer switches the screen or
  state, for product side effects. It does not run again for the target already
  shown.
- `navHandlers[screen_id]()` runs instead of the default switch when a reviewer
  selects that screen in the pages drawer, and for no other navigation. It moves
  the product with `viewer.show`. A handler that shows something later, after it
  returns, counts as a navigation the product started.

### Rules for product code

- Put all product content inside `.screen` elements, and scope product styles
  to them so they do not restyle the shell.
- Address your own window: the product runs in a frame.
- Move only through `viewer.show` or links whose `href` starts with
  `#screen=`. Never assign `location` or `location.hash`: a fragment navigation
  inside the frame adds a browser history entry of its own.
- Do not redirect from `onShow` while the page loads: that is a navigation the
  product started, so it adds a history entry that Back returns through.

### Address

The page's hash is the whole review state:
`#screen=<screen_id>&state=<state_id>&viewport=<viewport_id>&chrome=off`.

- `screen` is a screen id, `state` a state id of that screen, `viewport` a
  declared viewport id; only `chrome=off` has a meaning.
- Every key is optional. A key with an empty value counts as not given, the
  first occurrence of a repeated key counts, and other keys are ignored.
- A hash with no `=` is the legacy form `#<screen_id>`. A screen id is never
  read as carrying a state.
- After every resolution the address is replaced with the canonical form of
  what is shown: the keys in the order above, `state` only when the screen has
  states, `viewport` only when the size shown is a viewport, and `chrome=off`
  only in chrome-off mode. Replacing it adds no history entry.

The screen is decided first, then the state, the viewport and the chrome mode.
The default screen is the manifest's `default_screen`, or its first screen when
that names none. Rows 1 to 5 decide the screen and exactly one matches; rows 6
to 8 then decide the state and exactly one matches.

| # | Address | Screen opened | State opened |
| --- | --- | --- | --- |
| 1 | No screen given, and no legacy form | Default screen | Rows 6 to 8, as if no state were given |
| 2 | A screen given that exists | That screen | Rows 6 to 8 |
| 3 | A screen given that does not exist | Default screen | Rows 6 to 8, as if no state were given |
| 4 | Legacy form naming a screen that exists | That screen | Rows 6 to 8, as if no state were given |
| 5 | Legacy form naming no screen | Default screen | Rows 6 to 8, as if no state were given |
| 6 | The opened screen has no states | | None, and any state given is dropped |
| 7 | A state given that exists in the opened screen | | That state |
| 8 | No state given, or one the screen does not have | | The initial state, or the first state when none is marked initial |

### Shell

- The product canvas fills the window. The two drawers and the scrim are
  overlays fixed to the window; opening or closing one never resizes, moves or
  reflows the product. The product is never placed inside a drawer. The shell's
  controls use a neutral style of their own and sit above the product.
- Both drawers start closed, and opening one closes the other. A scrim covers
  the product while either drawer is open. A drawer closes when a screen or state
  is selected in it, by its close button, by the scrim and by `Escape`. The edge
  controls stay reachable at every viewport and in narrow windows; a drawer is at
  most `min(320px, 92vw)` wide.
- Accessibility: the edge controls are buttons named `Open pages` and
  `Open inspector` that say whether their drawer is open. The drawers are
  labelled `Pages` and `Inspector` and are hidden from assistive technology
  while closed. Opening a drawer focuses its close button; closing it returns
  focus to the edge control that opened it. Every control is a button.
- Drawer headers: the pages drawer has a level-two heading with the mockup's
  name (`appName`) and, under it, the link format `#screen=…&state=…` verbatim.
  The inspector has the level-two heading `Inspector` and no subtitle. Each
  header has a close button.
- The shell's structure text is English. Each shell message says what is
  missing in one sentence, so the canvas is never blank.

### Pages drawer and state list

- The pages drawer shows each navigation group under its label with its entries
  in manifest order, nested entries indented under their parent. An entry with
  no label shows its screen id.
- The highlighted screen is the current screen's `nav_screen` when it names a
  screen, otherwise the current screen. Every entry citing it is highlighted,
  and the entries above each are marked as its parents. When no entry cites it,
  nothing is highlighted.
- For a screen with states, the inspector lists every state in manifest order
  under the screen's `state_label`, else its `title`, else its id, with the
  current state marked. A state with no label shows its state id. A screen with
  no states shows a message that it has no local states.
- The browser tab's title is the state's `title`, else the screen's `title`,
  else the screen id.

### Inspector rows

Rows appear in this order, labelled with these names. The value elements have
the ids `meta-<row>`.

| Row | Value | When |
| --- | --- | --- |
| `screen` | The screen id | Always |
| `state` | The state id, or `—` when the screen has no states | Always |
| `route` | The screen's `route`, or `—` | Always |
| `url` | The screen's `url`, or `—` | `browser` frame only |
| `kind` | The screen's content type, `html` when absent | Always |
| `persona` | The current state's `persona` value | Reproduction only, and only when present |
| `forced` | The current state's `forced` value | Reproduction only, and only when present |
| `updated` | The manifest's top-level `synced_at` as written, or `—` | Always |

`persona`, `forced` and `synced_at` are not fields of the manifest contract
above: the verify script ignores them, and the viewer shows them when they exist.
A generated manifest omits `synced_at`.

### Frames and viewports

The manifest's `frame` decides how the product is framed. `desktop` and
`browser` render it full-bleed, and `browser` adds a browser bar that shows the
current screen's URL. `phone` centres a device frame in the canvas. The browser
bar and the device frame are part of the product frame, not the shell.

A mockup that declares more than one viewport shows a persistent viewport
switch, outside the drawers and above the product, listing each viewport by its
label and marking the active one. The viewport is part of the address, so a size
can be linked. It is a review setting, never a state, and every declared
viewport is available for every state. Row 8 is checked first; otherwise exactly
one of rows 1 to 7 matches.

| # | Manifest and address | Size shown | Switch |
| --- | --- | --- | --- |
| 1 | No viewports declared | Full window (any viewport given is dropped) | None |
| 2 | One viewport declared, Design intent | Full window, or that viewport when the address names it | None |
| 3 | One viewport declared, Reproduction | That viewport | None |
| 4 | Several declared, Design intent, none given | Full window | Shown, none active |
| 5 | Several declared, Design intent, a declared one given | That viewport | Shown, that one active |
| 6 | Several declared, Reproduction, none given | The first declared viewport | Shown, that one active |
| 7 | Several declared, Reproduction, a declared one given | That viewport | Shown, that one active |
| 8 | Viewports declared, and the address names an undeclared one | As if none were given (rows 2, 3, 4 or 6), and the value is dropped | As in that row |

**Full window** means the product fills the canvas, except a `phone` frame,
which shows its device frame at the first declared viewport's size, or at
393 × 852 when none is declared. **That viewport** means the product is rendered
at exactly that width and height, centred and never scaled; when it is larger
than the window, the canvas scrolls. The canvas is a keyboard focus stop, a
region named `<appName> canvas` that comes before the product in tab order, so
the arrow keys scroll it.

### Navigation and history

Every selection in the shell (a screen, a state, a viewport) updates the address
and adds one history entry, even when it names what is already shown. Selecting
a screen opens its initial state. A navigation the product starts adds one entry
unless it names the target already shown. Editing the address by hand, and going
back or forward, update the canvas and the drawers by the same tables and add no
entry of the viewer's own.

### Chrome-off mode and captures

With `chrome=off` the page paints no edge control, viewport switch, drawer or
scrim, and `Escape` opens nothing. The browser bar and device frame stay, and
the size shown is the same as with the shell. Every navigation keeps
`chrome=off` in the address. Any other value is dropped and the shell is shown.

Screenshots and comparisons use `chrome=off`: closing the drawers is not enough,
because the edge controls stay painted over the product. A capture tool opens
the full address, then waits for `data-mockup-ready` (see Test hooks).

### Images and messages

- An image screen (`kind` `image`) needs no page element: the product shows the
  image at its `export` path, read from the app folder, with the screen's title,
  or its id, as the text alternative.
- With no manifest, or a manifest that lists no screens, the canvas shows a
  message saying so.
- When the page has no element for a screen, the product shows a message naming
  the screen id.

### Test hooks

These `<body>` attributes are read-only signals for tests and capture tools:

| Attribute | Set on | Meaning |
| --- | --- | --- |
| `data-mockup-ready="1"` | Host and product | The product has shown a target (the host sets it after the first product report it applies). |
| `data-mockup-error` | Host: `no-manifest`, `frame-timeout`. Product: `no-manifest`, `on-show`. | Something failed: no manifest, no answer from the product frame within 10 seconds, or `onShow` threw. |
| `data-mockup-screen`, `data-mockup-state`, `data-mockup-hash` | Host and product | The target shown and its hash. |
| `data-mockup-viewport`, `data-mockup-chrome` | Host | The viewport shown (empty for Full window) and `on` or `off`. |

### Message protocol

Informative. Host and product talk over `postMessage` (`mockup-viewer/1`),
exchanging ids only. Under `file://` every origin is `null`, so each side
accepts a message only from the other window.

| Direction | `type` | Fields | Effect |
| --- | --- | --- | --- |
| Host to product | `mockup-viewer:show` | `seq`, `screen`, `state`, `handler` | The product shows the target, or runs the page's handler. |
| Product to host | `mockup-viewer:shown` | `seq` (when answering), `screen`, `state` | The host updates the address, drawers and title. A reply to an older `seq` is ignored. |
| Product to host | `mockup-viewer:key` | `key` (`Escape`) | The host closes the open drawer. |

A selection or address edit made before the product's first report is kept: the
host does not apply that report, and sends the target it holds again.

### Automated test coverage

`scripts/development-workflow/tests/test-mockup-viewer.sh` opens the example in
headless Chrome. It reports Not applicable in a repository without the scaffold,
fails when Chrome is missing in CI, and reports a visible skip when Chrome is
missing elsewhere. The suite runs on a pull request only when the workflow test
harness starts, so a pull request changing only scaffold files is covered by the
nightly full run.

## Forthcoming

These parts of the framework are delivered by later items and are not part of
this contract yet:

- Adoption in an existing repository — #2214.
