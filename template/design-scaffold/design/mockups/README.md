# Mockups

<!-- TEMPLATE-OWNED-START -->
## Framework

This folder holds the HTML mockups of the design tree.

- **Monorepo apps** and **Knowledge repo**: one folder per app,
  `<app>/` (the scaffold ships `example-app/`, a working example to rename).
- **Single app**: put the mockups directly in this folder and remove the
  per-app folders. A page here links `shared/viewer.js` and
  `shared/viewer.css`, without the `../`.
- Use one of these layouts per repository; do not mix them.
- `shared/` holds the framework's viewer and shell, `viewer.js` and
  `viewer.css`. Every app links them; keep them unchanged.
- `example-app/` holds a page (`index.html`), its manifest
  (`mockup-manifest.js`) and an exported image (`exports/`). Replace its
  screens with the product's own and keep all product content inside `.screen`
  elements.
- Structure (folder names, headings, identifiers) is in English; mockup
  content is in the product's language.

Open a mockup in either of two ways, with no build step and no install:

- Double-click the app's `index.html` (a `file://` address).
- Serve this folder and open the app's folder:

  ```bash
  python3 -m http.server 8765 --bind 127.0.0.1
  ```

  Then open
  `http://127.0.0.1:8765/example-app/#screen=sign-in&state=invalid`.

Share the whole mockups folder (`shared/`, the app folders and their assets)
together: a page does not work without the files it links.

Keep this Framework section unchanged; write the screen inventory in the
Project section below. The contract is
`docs/workflow/development-workflow/mockup-framework.md` in the AI Development
Framework template.
<!-- TEMPLATE-OWNED-END -->

## Project

Replace this guidance with the product's own inventory:

- Screen inventory: each app and its screens, one line per screen.
