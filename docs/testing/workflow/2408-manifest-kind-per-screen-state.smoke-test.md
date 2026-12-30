# Smoke Test Runbook: Mockup manifest — state the mockup kind per screen or state

**Feature**: `$kind` on a screen or state of a mockup manifest (#2408)
**Spec**: [1_2408-manifest-kind-per-screen-state_specs.md](../../specs/developments/20261230092301_2408-manifest-kind-per-screen-state/1_2408-manifest-kind-per-screen-state_specs.md)
**Plan**: [2_2408-manifest-kind-per-screen-state_implementation-plan.md](../../specs/developments/20261230092301_2408-manifest-kind-per-screen-state/2_2408-manifest-kind-per-screen-state_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch, with Bash,
  `git` and `python3` 3.9 or later.
- [ ] `T` exported as that checkout's absolute path
  (`export T="$(git rev-parse --show-toplevel)"`).
- [ ] A scratch folder from `mktemp -d`. Everything below is created there.
  Never opt this repository in, and never open a `.ai-dev-workflow.local.*`
  file.

This repository is not opted in to the framework and the item changes no
screen, so the runbook has no fidelity step and no declared-state step.

---

## Test Data

| Item | Value |
| --- | --- |
| `TOOL` | `$T/scripts/development-workflow/mockup-manifest-verify.sh` |
| `REPO` | A new Git repository in the scratch folder with the scaffold's `design/` tree, `docs/workflow/` and `scripts/development-workflow/` from `$T`, and a `.ai-dev-workflow.yaml` with a `design` block (home `product`, kind `reproduction`); committed |
| `M` | `$REPO/design/mockups/example-app/mockup-manifest.js`, with its file `$kind` changed to `reproduction` |
| Screen and states | `sign-in`, with `invalid` as the proposal and its initial state as the reproduced one |

**Reset**: steps 2 to 5 start with `git -C "$REPO" reset -q` and
`git -C "$REPO" restore --source=<base commit> -- design`, where the base commit
is the one made in Test Data. It leaves the page complete, the file kind
`reproduction` and no override.

Commit every change to `REPO` before running the comparison of step 4:
`prepare` refuses uncommitted ones.

---

## Smoke Test Steps

### Step 1: Mark a proposal

**Maps to**: AC1, AC2, AC11

1. Run `bash "$TOOL" manifest "$M" --repo-root "$REPO"`.
2. Add `"$kind": "design-intent"` to the state `invalid` and run it again.
3. Remove one token's property from the page's `:root` rule and run it again.
   Then run `resolve` for `sign-in` and its initial state.
4. Restore the property with another value and run `manifest` again. Then
   restore the page.
5. Run `inventory` on the manifest.

**Expected result**: Actions 1 and 2 report Conforms with
`MANIFEST_KIND=reproduction`. Actions 3 and 4 report Does not conform and name
the token, and `resolve` answers Cannot check. Action 5 lists
`APPLIED_KIND=design-intent` for `invalid` and `reproduction` for every other
state and for each screen with no states.

### Step 2: Which kind wins

**Maps to**: AC4, AC5, AC7

1. Reset. For each row of the spec's Applied kind examples, set the file kind,
   the override of `sign-in` and the override of its state `invalid`, and run
   `inventory`.
2. Put an override on a screen that has no states and run `inventory`.
3. Reset. Set the file to `design-intent` and every screen to `reproduction`,
   remove a token from the page and run `manifest`. Then set one state to
   `design-intent` and run it again.

**Expected result**: Each row lists the applied kind of the example for
`invalid`, and the screen with no states lists its override. Action 3 reports
Conforms, then Does not conform with the token named.

### Step 3: Invalid values

**Maps to**: AC8, AC9

1. Reset. Set the override of a screen, and then of a state, to
   `"Reproduction"`, `""`, `null` and `3`, and run `manifest` each time.
2. With an invalid override in place and a proposal elsewhere, remove a token
   from the page and run `manifest`.
3. Add `"kind": "html"` to a state that has a valid override and run `manifest`.

**Expected result**: Every run reports Does not conform. The problem names the
screen or state, what was found and both accepted values. Action 2 also names
the token. Action 3 reports the content type field on the state.

### Step 4: The comparison

**Maps to**: AC3, AC6

1. Reset, mark `invalid` as `design-intent` and commit. Write a request that
   declares `invalid`, with its instructions and visible sign, and the initial
   state of `sign-in`. Name one application that is not running,
   `playwright_cli` as the provider and `provider_available` true. Run
   `mockup-conformance.sh prepare`.
2. Declare `sign-in` as a whole screen. Run `prepare` with the initial state as
   a reproduction and `invalid` as the proposal, then with the kinds exchanged
   and committed.

**Expected result**: In action 1 the cases of `invalid` are Pending, and those
of the initial state are Not applicable with the reason "the declared state is a
reproduction". In action 2 the whole screen is Not applicable, then Pending.

### Step 5: The adoption comparison

**Maps to**: AC12

1. Reset and mark `invalid` as `design-intent`. Run
   `bash "$REPO/scripts/development-workflow/design-adoption.sh" compare --repo-root "$REPO" --root design --type monorepo_apps`.
2. Move `design/tokens.json` outside `design/`, put a symbolic link in its
   place and compare again.
3. Remove the override and compare again.

**Expected result**: Action 1 shows `MANIFEST_KINDS=Reproduction (1)`. Action 2
lists the token file as a problem of the manifest. Action 3 shows
`PENDING_COUNT=0`: the link is still a layout difference, but no longer a problem
of the manifest.

### Step 6: The reference and what did not change

**Maps to**: AC10, AC13, AC14, AC15

1. Read "Applied kind" in `mockup-framework.md` and the sections the plan's P7
   names.
2. Read the `inventory` row of `scripts/development-workflow/README.md`.
3. Run the suites the plan's Testing Strategy names.
4. Compare the branch with `develop` and list the changed files.

**Expected result**: The reference states everything AC14 lists and no longer
says that a kind always covers the whole file or mockup. The README lists the
new keys. Every suite passes, and mixed manifests are covered. No fixture,
shipped manifest, viewer file or example mockup changed.

---

## Edge Cases

- [ ] An override equal to the kind it would inherit conforms (AC4).
- [ ] A manifest with no override gives the same `manifest` output on this
  branch and on `develop` (AC10).

---

## Result

- [ ] Every step gave its expected result.
- [ ] Scratch folder removed.

**Tester**: ____ **Date**: ____ **Commit**: ____
