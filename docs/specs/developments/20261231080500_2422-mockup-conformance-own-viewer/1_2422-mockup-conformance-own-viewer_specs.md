# Mockup conformance: find the product in a project's own viewer — Spec

**Depends on**: 2207-mockup-viewer-shell, 2216-mockup-implementation-conformance, 2408-manifest-kind-per-screen-state

---

## Overview

A repository that adopts the HTML Mockup Framework may keep its own mockup
viewer. The comparison of the implementation with the mockup (#2216) finds the
product only through the markup of the template's viewer. With any other viewer
it reports Stopped, even when the viewer publishes every test hook, and nothing
in the contract tells the owner of that viewer what is missing.

This item gives every viewer one documented way to say where its product is,
whether the product is shown in an iframe or drawn in the viewer's own page.
The comparison uses it. The template's viewer does not change, and its copies
already installed in other repositories give the same results as today.

The pilot (#2215) needs this item, because its repository keeps its own viewer.

Source: issue #2422, epic #1470, the framework contract in
`mockup-framework.md`, the merged specs of #2207, #2214, #2216 and #2408, and
Luis's decisions of 2026-12-31.

## Terms

- **Own viewer**: a mockup viewer that is not the template's.
- **Product mark**: the attribute `data-mockup-product`, which a viewer puts on
  the element that holds its product.
- **Marked element**: the element that carries the product mark.
- **Framed product**: a product shown in an iframe, with a window of its own.
- **In-page product**: a product drawn in the viewer's own page.
- **Product window**: the area compared with the implementation's window. For a
  framed product it is the iframe, as today. For an in-page product it is the
  browser window (BR7).

## Resolved Decisions

Decided by Luis on 2026-12-31:

- **D1: A viewer identifies its product with an attribute**,
  `data-mockup-product`, next to the existing test hooks. A selector declared in
  the manifest or in the configuration was rejected: it adds a second contract
  to maintain.
- **D2: Everything inside the marked element is product, and everything outside
  it is viewer.** There is no second attribute to exclude viewer controls placed
  inside, because it could also hide part of the product by mistake.
- **D3: Product content drawn outside the marked element is not compared.** The
  viewer must draw it inside. A mark (`data-mockup-key`) that is visible outside
  is reported as an observation. Several marked elements were rejected.
- **D4: An in-page product is opened in a browser window of exactly the declared
  viewport's size.** Its responsive rules follow the browser window, so a larger
  window would show it at the wrong size. A viewer that draws a device frame or
  a browser bar does not fit in that window and needs a framed product.
- **D5: The template's viewer does not publish the product mark.** The
  comparison looks for the mark first and for the template's markup when no
  visible element carries it.
- **D6: The existing hooks stay required.** An own viewer also publishes the
  attributes that say it is ready and which screen, state, viewport and chrome
  mode it shows.

Decided by Luis on 2026-12-31, after the first review of this spec:

- **D7: The page is opened first in today's window**, which is larger than the
  viewport. Only when the product turns out to be in-page is it opened again at
  the viewport's size. A viewer does not declare in advance which window it
  needs.
- **D8: An in-page product must reach both sides of the window.** A narrower one
  is Stopped and a wider one is accepted.
- **D9: A marked iframe is measured as the template's is**, border included. The
  contract asks for an iframe with no border, padding or scale.
- **D10: No marked element and no visible marked element are two different
  reasons** for Stopped.

## Use Cases

### Use Case 1: Prepare an own viewer for the comparison

**Actor**: The owner of the viewer, in a repository opted in to the framework.
**Preconditions**: The viewer opens each declared state from its address and
publishes the existing test hooks.

**Steps**:

1. The owner reads in the contract how a viewer identifies its product.
2. The owner puts the product mark on the iframe that shows the product, or on
   the element of the page that contains it. An iframe has no border, padding or
   scale; an element of the page has a visible box and reaches both sides of the
   window.
3. When the product is in the page, the owner moves inside that element any part
   of the product that is drawn outside it.
4. The owner runs the comparison on a declared state.

**Postconditions**: The comparison finds the product and reports a result for
the state.

**Considerations**:

- Dialogs, drawers and notices of the product are often drawn next to the main
  element of the page. For example, a viewer that fills the window with a
  responsive product may keep two dialogs outside its main element. Such a
  viewer must move both inside the marked element before their content can be
  compared.
- The background that belongs to the product goes on the marked element or
  inside it. A background set on the page around it is not read.
- A browser gives the page a margin and an iframe a border by default. The owner
  removes the margin around an in-page product and the border of a marked
  iframe.
- An element whose whole content is placed out of the normal flow, for example
  fixed to the window, may have no height of its own. It then does not count as
  visible, so the owner gives it a size.

### Use Case 2: Compare a state shown by an own viewer

**Actor**: The design reviewer or the smoke tester of a work item.
**Preconditions**: The work item declares a state that goes on through the
comparison (#2216, #2408), and its viewer follows the contract.

**Steps**:

1. The actor opens the state's address in a window larger than the viewport, as
   today. When the product is in-page, the actor opens the address again in a
   window of exactly the viewport's size.
2. The actor opens the implementation at the size of the product window, as
   today.
3. The comparison reads the product and the implementation, and captures both.
4. The report gives the state's result.

**Postconditions**: The state has the result that the table of #2216 gives, by
the same rules as with the template's viewer.

**Information shown**:

- The result, findings and observations, as today.
- An observation for each visible mark outside an in-page product.

**Considerations**:

- The actor does not decide by judgement whether a product is framed. The
  contract says how to know it from the page.

### Use Case 3: Learn why an own viewer is not compared

**Actor**: The design reviewer or the smoke tester, and then the owner of the
viewer.
**Preconditions**: The viewer shows the declared state, but its product cannot
be identified.

**Steps**:

1. The actor runs the comparison.
2. The report gives Stopped, with a reason that names what is wrong and points
   to the contract.
3. The owner corrects the viewer and the actor runs the comparison again.

**Postconditions**: No state is reported as conforming while its product was not
identified.

## Business Rules

- BR1 (product mark): The mark is an attribute with no value. Its presence is
  what counts; a value is ignored. It goes on one element of the viewer's main
  page, which needs a visible box of its own. One inside an iframe's page or
  inside a component's shadow content is not seen.
- BR2 (visible marks count): Only visible marked elements count, by the
  comparison's existing meaning of visible. A viewer may keep hidden marked
  elements, for example one for each screen, as long as one is visible.
- BR3 (identification): The product is identified by the table
  [Finding the product](#finding-the-product). It never falls back to a guess,
  such as the largest element or the only iframe.
- BR4 (what is product): For an in-page product, the marked element and
  everything inside it is product. Its values and marks are read as those of a
  framed product are today. A color or font that an element inside inherits from
  outside is that element's value, because the element shows it. What the
  elements outside show themselves, such as their background or spacing, is not
  read, and only marks inside the marked element are required.
- BR5 (viewer controls): The viewer keeps its own controls outside the marked
  element. With chrome off it paints none of them, as the contract already asks.
- BR6 (opening the mockup): With a declared viewport, the mockup is opened in
  today's window, larger than the viewport, and the product is looked for once
  the hooks are ready. When it is in-page, the address is opened again in a
  window of exactly the viewport's width and height. In every other case the
  page already open is read. With no declared viewport it is opened once, at
  full window. The product is looked for again when the page is read, and only
  that answer counts. The mockup is never opened a third time. When the second
  opening shows a framed product, for example because the viewer changes its
  markup with the window's width, it is read in that window with the checks of
  BR7: it is compared when its iframe fits whole in the window and measures
  exactly the viewport, and it is Stopped with today's reason otherwise. When
  the second opening shows no product, the result is the one of BR11.
- BR7 (product window): The product window of a framed product is its iframe,
  measured as today whether it is found by the mark or by the template's markup.
  With a declared viewport it must measure exactly the viewport. Today's checks
  of its size and of its place in the window are the only ones made. The
  contract asks for a marked iframe with no border, padding or scale, because
  they change that measure or the space left for the product; the comparison
  does not look for them by themselves. The product window of an in-page product
  is the browser window, and the implementation is opened at that size. The
  marked element's left and right edges reach or pass the edges of the visible
  area of the page, not counting a scrollbar. Its height may be smaller or
  larger than the window, because the page may scroll as the implementation
  does.
- BR8 (size not met): When an in-page product is read in a window that is not
  the declared viewport's size, the result is Stopped and the reason says so.
  When the window is right, or no viewport is declared, and the marked element
  does not reach both sides, the result is Stopped and the reason says that.
  Both are failed readings of the mockup, so they are Stopped also when the
  application is not running.
- BR9 (marks outside): When an in-page product is compared, each visible element
  with `data-mockup-key` outside the marked element is an observation that names
  it and says it was not compared. It is never a finding and does not change the
  result.
- BR10 (hooks): The mark replaces none of the existing hooks. A viewer whose
  size comes from the browser window still reports the viewport that its address
  names. When the hooks do not show the declared state, the result is the one
  #2216 gives today, decided before the product is looked for.
- BR11 (no product identified): The result is Stopped, by the row of the result
  table for a check that cannot complete, as today. The reason says which case
  it is: no element carries `data-mockup-product`; elements carry it but none is
  visible; or several visible elements carry it, and how many. Every one of
  these reasons names the attribute and the section of the contract that explains
  it.
- BR12 (template viewer): The files of the template's viewer do not change. For
  a mockup that uses it, in any published version, every result, finding,
  observation and capture stays the same, and its repository has nothing to do.
- BR13 (rest of the comparison): The result table, the values compared, the rule
  for marks and what each stage does with a result do not change, except that
  for an in-page product only the marks inside the marked element count (BR4,
  BR9). The applied kind of #2408 still decides first whether a state is
  compared. A state that is Not applicable needs no product mark.
- BR14 (one definition): The framework reference holds the only statement of
  these rules, next to the test hooks and the comparison. The smoke test and
  design review instructions point to it or agree with it, including the window
  in which each kind of product is opened.
- BR15 (earlier versions): A template version before this item does not know the
  mark, so an own viewer stays Stopped there. The reference says that a
  repository needs this version before it relies on the mark.

## Decision Tables

### Finding the product

Evaluated on the viewer's main page once the hooks say that the declared state
is shown. The first row that matches decides.

| # | Situation | Product | Next |
| --- | --- | --- | --- |
| 1 | More than one visible marked element, one inside another included | None | Stopped: the reason says how many there are |
| 2 | One visible marked element, an iframe | Framed: the page in that iframe | Continue as today |
| 3 | One visible marked element of any other type | In-page: that element | Continue with BR4 and BR7 |
| 4 | No visible marked element, and the template viewer's product iframe is there | Framed: the page in that iframe | Continue as today |
| 5 | Marked elements exist and none is visible | None | Stopped: the reason says that none is visible |
| 6 | Anything else | None | Stopped: the reason says that no element carries the mark |

The reasons of rows 1, 5 and 6 also name the mark and point to the contract
(BR11). In rows 2 and 4, an iframe whose page cannot be read is Stopped with
today's reason.

### Window by product

| # | Product | Viewport declared | Mockup window | Product window |
| --- | --- | --- | --- | --- |
| 1 | Framed | Yes | Larger than the viewport, as today | The iframe, at the viewport's size |
| 2 | Framed | No | Full window, as today | The iframe |
| 3 | In-page | Yes | Exactly the viewport, after a first opening in the window of row 1 | The browser window |
| 4 | In-page | No | Full window | The browser window |

The product found in the first opening decides whether there is a second one. If
the second opening shows another kind of product, BR6 applies and there is no
third.

### Consistency matrix

| Item | Content |
| --- | --- |
| Gate inputs | The marked elements and which are visible, the type of the marked element, the template's markup, the declared viewport and the size of the window |
| Allowed outcomes | Those of #2216. This item adds reasons for Stopped and one observation, and no result |
| Required next actions | Unchanged: fix the named cause and run again |
| Mirror surfaces | The framework reference (test hooks, comparison, sizes), the smoke test protocol, the smoke tester and design reviewer instructions for each tool, and the workflow scripts' README. The plan confirms which of them need a change under BR14 |
| Examples | The two tables above |

## Acceptance Criteria

- [ ] AC1: With an own viewer that marks its iframe, a declared state whose
  implementation matches reports Conforms, and one with a value that matches
  neither a token nor the mockup reports a Finding that names it.
- [ ] AC2: AC1 also holds for an own viewer that draws the product in its page
  and marks the element that contains it.
- [ ] AC3: With an in-page product, a value shown only by the viewer outside the
  marked element does not count as a value of the mockup: the same value in the
  implementation, outside the tokens, is a finding.
- [ ] AC4: With an in-page product, a missing text or control marked and visible
  inside the marked element is a finding. One marked and visible outside it is
  an observation that names it and says it was not compared, and the result is
  the same as without it.
- [ ] AC5: A dialog of the product drawn inside the marked element is compared:
  its marked texts and controls are required of the implementation.
- [ ] AC6: An in-page product whose styles change with the window's width is
  read, at a declared phone-size viewport, with its phone styles. Its capture
  has exactly the viewport's size.
- [ ] AC7: An in-page product taller than the window, and one shorter than it,
  are both compared.
- [ ] AC8: An in-page product read in a window that is not the declared
  viewport's size is Stopped, and the reason says so. In a window of the right
  size, a marked element left narrower by the page's default margin is Stopped,
  and the reason says so; one wider than the window is compared. Both Stopped
  results are the same when the application is not running.
- [ ] AC9: With no declared viewport, an in-page product is compared with the
  implementation at the size of the mockup's browser window.
- [ ] AC10: A viewer that shows the declared state but has no product mark and
  no template markup is Stopped, and so is one that has no template markup and
  whose only marked element is not visible. The two reasons differ, and both
  name `data-mockup-product` and the section of the contract.
- [ ] AC11: A viewer with two visible marked elements is Stopped and the reason
  says there are two and names `data-mockup-product` and the section of the
  contract. With one visible and one hidden, the visible one is used.
- [ ] AC12: An own viewer that has the product mark but whose hooks do not show
  the declared state, for example because `data-mockup-ready` is missing, is
  Stopped with today's reason.
- [ ] AC13: Every existing test of the comparison and of the viewer passes with
  its expectations unchanged, except those that #2408 changes. No file of the
  template's viewer or of the example mockup changes.
- [ ] AC14: Automated tests cover AC1 to AC12 and AC16 to AC18.
- [ ] AC15: The framework reference states the product mark, what is inside and
  outside it, the table that finds the product, how the mockup is opened for
  each kind of product, that dialogs go inside the marked element, that this
  element has a visible box and reaches both sides of the window, that a marked
  iframe has no border, padding or scale, that a device frame or a browser bar
  needs an iframe, which marks count for an in-page product, the hooks an own
  viewer also needs, and the note on earlier versions. The smoke test and design
  review instructions agree with it.
- [ ] AC16: With a declared viewport, and following the documented steps, an
  actor who does not know which kind of product a viewer has ends with an
  in-page product read in a window of the viewport's size, and a framed one read
  in today's window. A viewer whose product is in-page in the first window and
  framed in the second is not opened again: it is compared when its iframe fits
  whole in the second window and measures exactly the viewport, and is Stopped
  with today's reason otherwise.
- [ ] AC17: With an in-page product, a color that an element inside inherits from
  the page around the marked element counts as a value of the mockup.
- [ ] AC18: A marked iframe with no border, padding or scale, sized to the
  viewport, is compared. One that measures more than the viewport because of the
  browser's default border is Stopped with today's reason about the size of the
  product window.

## Brief Coverage

### Brief Objective List

| # | Objective (from #2422) |
| --- | --- |
| O1 | The contract defines a documented way for any viewer to identify its product window, and the comparison uses it |
| O2 | Decide how a viewer identifies the window |
| O3 | Decide how the product is separated from the viewer's controls when it is rendered in the page |
| O4 | A viewer that is not the template's and follows the contract is compared, with the product in an iframe or in the page |
| O5 | The template viewer, including installed copies, gives the same results as today |
| O6 | A viewer that does not identify its product window is Stopped, with a reason that names what is missing and points to the contract |
| O7 | Tests cover these cases |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, AC2, AC15, BR1, BR3 |
| O2 | AC1, AC2, AC16, D1, D5, BR1 |
| O3 | AC3, AC4, AC5, AC17, D2, D3, BR4, BR5 |
| O4 | AC1, AC2, AC6, AC7, AC8, AC9, AC18 |
| O5 | AC13, D5, BR12 |
| O6 | AC10, AC11, BR11 |
| O7 | AC14 |

### Deferral Notes

No objective of the brief is deferred. The issue refers to the adoption report,
which should also name a missing product mark. That warning belongs to #2406,
and this item only defines what it would look for.

## Out of Scope (MVP)

- The adoption report's warning about missing hooks or a missing product mark
  (#2406).
- Changing any viewer or mockup in a repository that uses the template,
  including those of the pilot (#2215).
- Any change to the template's viewer, or offering a viewer update.
- An in-page product inside a device frame or a browser bar (D4).
- Comparing product content drawn outside the marked element, or several
  products on one page (D3).
- Which states are compared, and the token rule by kind (#2408).
- Any new result, and any change to the values compared or to the rule for marks
  (#2216).
- Any change to the manifest, the design opt-in block, CI workflows or the
  repository's configuration.
