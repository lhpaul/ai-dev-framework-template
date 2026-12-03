/**
 * Mockup viewer and shell (HTML Mockup Framework). Owned by the framework.
 *
 * Contract: "Viewer and shell" in
 * docs/workflow/development-workflow/mockup-framework.md (AI Development
 * Framework template).
 *
 * One mockup page plays two roles. Opened directly it is the host: it reads the
 * address, paints the reviewer shell (unless chrome=off) and shows the product
 * in a frame sized by the manifest. Loaded inside that frame it is the product:
 * it shows the screens and nothing else. The two talk over postMessage, which
 * works under file://. Classic script, no dependencies, ES2019.
 *
 * Load order in each page, at the end of <body>:
 *   <div id="mockup-viewer"></div>
 *   <script src="../shared/viewer.js"></script>
 *   <script src="./mockup-manifest.js"></script>
 *   <script> MockupViewer.loadManifest().then(...) </script>
 */
(function (global) {
  'use strict';

  const PRODUCT_NAME = 'mockup-viewer-product';
  const SHOW = 'mockup-viewer:show';
  const SHOWN = 'mockup-viewer:shown';
  const KEY = 'mockup-viewer:key';
  const FIRST_LOAD_TIMEOUT_MS = 10000;
  const PHONE_SIZE = { width: 393, height: 852 };
  const DASH = '—';
  const LINK_FORMAT = '#screen=…&state=…';
  const MESSAGES = {
    noManifest: 'No mockup manifest with screens was found, so there is nothing to show.',
    noStates: 'This screen has no local states.',
    timeout: 'The product frame did not respond, so the screen cannot be shown.',
    noElement: (id) => `The page has no element for screen “${id}”.`,
    noExport: (id) => `Screen “${id}” has no exported image.`,
  };

  // Parent entry of each navigation button, for the parent marking.
  const navParents = new WeakMap();

  /* ── Manifest reading (the viewer does not validate; the verify script does) */

  function isObject(value) {
    return value !== null && typeof value === 'object';
  }

  function listOf(value) {
    return Array.isArray(value) ? value : [];
  }

  function hasValue(value) {
    return value !== undefined && value !== null && value !== '';
  }

  function asText(value) {
    return typeof value === 'string' ? value : JSON.stringify(value);
  }

  function screensOf(manifest) {
    return listOf(manifest && manifest.screens).filter(
      (screen) => isObject(screen) && typeof screen.screen_id === 'string',
    );
  }

  function findScreen(manifest, screenId) {
    return screensOf(manifest).find((screen) => screen.screen_id === screenId) || null;
  }

  function defaultScreenOf(manifest) {
    return findScreen(manifest, manifest && manifest.default_screen) || screensOf(manifest)[0] || null;
  }

  function statesOf(screen) {
    return listOf(screen && screen.states).filter(isObject);
  }

  function findState(screen, stateId) {
    return statesOf(screen).find((state) => state.state_id === stateId) || null;
  }

  /** The requested state when the screen has it, else the initial or first one. */
  function resolveStateId(screen, requested) {
    const states = statesOf(screen);
    if (states.length === 0) return null;
    if (findState(screen, requested)) return requested;
    return (states.find((state) => state.initial) || states[0]).state_id;
  }

  function viewportsOf(manifest) {
    return listOf(manifest && manifest.viewports).filter(
      (viewport) => isObject(viewport) && typeof viewport.id === 'string',
    );
  }

  function frameOf(manifest) {
    const frame = manifest && manifest.frame;
    return frame === 'phone' || frame === 'browser' ? frame : 'desktop';
  }

  function isReproduction(manifest) {
    return Boolean(manifest) && manifest.$kind === 'reproduction';
  }

  /* ── Address ──────────────────────────────────────────────────────────── */

  function decodeLegacy(raw) {
    try {
      return decodeURIComponent(raw);
    } catch (error) {
      return raw;
    }
  }

  /** A hash with no "=" is the legacy form #<screen_id>. */
  function parseHash(hash) {
    const raw = String(hash || '').replace(/^#/, '');
    if (raw && !raw.includes('=')) {
      return { legacy: decodeLegacy(raw), get: () => null };
    }
    const query = new URLSearchParams(raw);
    // The first occurrence counts; an empty value counts as not given.
    return { legacy: null, get: (key) => query.get(key) || null };
  }

  function buildHash(screenId, stateId, viewportId, chromeOff) {
    const parts = [];
    if (screenId) parts.push(`screen=${encodeURIComponent(screenId)}`);
    if (stateId) parts.push(`state=${encodeURIComponent(stateId)}`);
    if (viewportId) parts.push(`viewport=${encodeURIComponent(viewportId)}`);
    if (chromeOff) parts.push('chrome=off');
    return `#${parts.join('&')}`;
  }

  function resolveViewportId(manifest, requested) {
    const viewports = viewportsOf(manifest);
    if (viewports.length === 0) return null;
    const named = viewports.some((viewport) => viewport.id === requested) ? requested : null;
    if (named) return named;
    return isReproduction(manifest) ? viewports[0].id : null;
  }

  /**
   * Resolve an address to what opens. Pure: it reads only its arguments (and
   * location.hash when no hash is given).
   */
  function getTargetFromUrl(manifest, domMap, hash) {
    const source = hash === undefined ? (global.location ? global.location.hash : '') : String(hash || '');
    const query = parseHash(source);
    const requested = query.legacy === null ? query.get('screen') : query.legacy;
    const named = findScreen(manifest, requested);
    const screen = named || defaultScreenOf(manifest);
    const screenId = screen ? screen.screen_id : null;
    // A state counts only together with a given screen that exists.
    const stateId = resolveStateId(screen, named && query.legacy === null ? query.get('state') : null);
    const viewportId = resolveViewportId(manifest, query.get('viewport'));
    const chromeOff = query.get('chrome') === 'off';
    const canonicalHash = buildHash(screenId, stateId, viewportId, chromeOff);
    const given = source ? `#${source.replace(/^#/, '')}` : '';
    return { screenId, stateId, viewportId, chromeOff, canonicalHash, corrected: given !== canonicalHash };
  }

  /* ── Public manifest operations ───────────────────────────────────────── */

  /**
   * Resolve the manifest without requiring HTTP:
   * 1. window.__MOCKUP_MANIFEST__ (set by mockup-manifest.js)
   * 2. an embedded <script type="application/json" id="mockup-manifest"> block
   * 3. optional fetch(url)
   */
  async function loadManifest(url) {
    if (global.__MOCKUP_MANIFEST__) return global.__MOCKUP_MANIFEST__;
    const embedded = global.document && global.document.getElementById('mockup-manifest');
    if (embedded) return JSON.parse(embedded.textContent);
    if (url && typeof global.fetch === 'function') {
      const response = await global.fetch(url);
      if (!response.ok) throw new Error(`MockupViewer.loadManifest: ${url} → ${response.status}`);
      return response.json();
    }
    throw new Error(
      'MockupViewer.loadManifest: no manifest found (expected window.__MOCKUP_MANIFEST__ from mockup-manifest.js)',
    );
  }

  function buildDomMap(manifest) {
    const map = {};
    for (const screen of screensOf(manifest)) {
      map[screen.screen_id] = hasValue(screen.dom_id) ? screen.dom_id : `s-${screen.screen_id}`;
    }
    return map;
  }

  /* ── Shell contents ───────────────────────────────────────────────────── */

  function element(doc, tag, attributes, text) {
    const node = doc.createElement(tag);
    for (const [name, value] of Object.entries(attributes || {})) node.setAttribute(name, value);
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function button(doc, className, attributes, text) {
    return element(doc, 'button', { type: 'button', class: `mv-button ${className}`, ...attributes }, text);
  }

  /** The page's own handler for a screen id, never an inherited property. */
  function handlerFor(handlers, screenId) {
    const own = Boolean(handlers) && Object.prototype.hasOwnProperty.call(handlers, screenId);
    return own && typeof handlers[screenId] === 'function' ? handlers[screenId] : null;
  }

  function buildNav(manifest, navRoot, onNavigate, navHandlers) {
    if (!navRoot) return;
    const doc = navRoot.ownerDocument;
    navRoot.replaceChildren();

    const addEntries = (group, items, depth, parent) => {
      for (const item of listOf(items).filter(isObject)) {
        if (!item.screen_id) {
          addEntries(group, item.items, depth, parent);
          continue;
        }
        const entry = button(
          doc,
          `mv-item nav-btn depth-${Math.min(depth, 5)}`,
          { 'data-screen': item.screen_id, 'data-nav-screen': item.screen_id },
          item.label || item.screen_id,
        );
        if (parent) {
          entry.setAttribute('data-nav-parent', parent.getAttribute('data-nav-screen'));
          navParents.set(entry, parent);
        }
        entry.addEventListener('click', () => {
          const handler = handlerFor(navHandlers, item.screen_id);
          if (handler) handler();
          else onNavigate(item.screen_id);
        });
        group.appendChild(entry);
        addEntries(group, item.items, depth + 1, entry);
      }
    };

    for (const section of listOf(manifest && manifest.navigation).filter(isObject)) {
      const group = element(doc, 'div', { class: 'mv-group' });
      group.appendChild(element(doc, 'div', { class: 'mv-group-title' }, section.label || ''));
      addEntries(group, section.items, 0, null);
      navRoot.appendChild(group);
    }
  }

  function highlightNav(doc, manifest, screenId) {
    const screen = findScreen(manifest, screenId);
    const anchor = screen && findScreen(manifest, screen.nav_screen) ? screen.nav_screen : screenId;
    const entries = Array.from(doc.querySelectorAll('.mv-item.nav-btn'));
    for (const entry of entries) {
      entry.classList.remove('active', 'parent-active');
      entry.removeAttribute('aria-current');
    }
    for (const entry of entries) {
      if (entry.getAttribute('data-nav-screen') !== anchor) continue;
      entry.classList.add('active');
      entry.setAttribute('aria-current', 'page');
      for (let parent = navParents.get(entry); parent; parent = navParents.get(parent)) {
        parent.classList.add('parent-active');
      }
    }
  }

  function renderStates(doc, manifest, screenId, stateId) {
    const list = doc.getElementById('state-list');
    if (!list) return;
    const title = doc.getElementById('state-group-title');
    const empty = doc.getElementById('state-empty');
    const screen = findScreen(manifest, screenId);
    const states = statesOf(screen);
    const current = resolveStateId(screen, stateId);

    list.replaceChildren();
    if (title) {
      title.textContent = states.length ? screen.state_label || screen.title || screen.screen_id : '';
      title.hidden = states.length === 0;
    }
    if (empty) empty.hidden = states.length > 0;
    for (const state of states) {
      const entry = button(
        doc,
        'mv-item state-btn',
        { 'data-screen': screenId, 'data-state': state.state_id },
        state.label || state.state_id,
      );
      if (state.state_id === current) {
        entry.classList.add('active');
        entry.setAttribute('aria-current', 'true');
      }
      list.appendChild(entry);
    }
  }

  function updatePanels(manifest, screenId, stateId) {
    highlightNav(global.document, manifest, screenId);
    renderStates(global.document, manifest, screenId, stateId);
  }

  function metaRows(manifest, screen, stateId) {
    const current = resolveStateId(screen, stateId);
    const state = findState(screen, current) || {};
    const rows = [
      ['screen', screen.screen_id],
      ['state', current || DASH],
      ['route', screen.route || DASH],
    ];
    if (frameOf(manifest) === 'browser') rows.push(['url', screen.url || DASH]);
    rows.push(['kind', screen.kind || 'html']);
    if (isReproduction(manifest)) {
      if (hasValue(state.persona)) rows.push(['persona', asText(state.persona)]);
      if (hasValue(state.forced)) rows.push(['forced', asText(state.forced)]);
    }
    rows.push(['updated', hasValue(manifest.synced_at) ? asText(manifest.synced_at) : DASH]);
    return rows;
  }

  function updateMeta(manifest, screenId, stateId, options) {
    const root = (options && options.root) || global.document.getElementById('meta-panel');
    const screen = findScreen(manifest, screenId);
    if (!root || !screen) return;
    const doc = root.ownerDocument;
    root.replaceChildren(
      ...metaRows(manifest, screen, stateId).map(([name, value]) => {
        const row = element(doc, 'div', { class: 'mv-row' });
        row.appendChild(element(doc, 'dt', {}, name));
        row.appendChild(element(doc, 'dd', { id: `meta-${name}` }, value));
        return row;
      }),
    );
  }

  function titleFor(manifest, screenId, stateId) {
    const screen = findScreen(manifest, screenId);
    const state = findState(screen, stateId);
    return (state && state.title) || (screen && screen.title) || screenId;
  }

  /* ── Shared page helpers ──────────────────────────────────────────────── */

  function viewerRoot(doc) {
    let root = doc.getElementById('mockup-viewer');
    if (!root) {
      root = element(doc, 'div', { id: 'mockup-viewer' });
      doc.body.appendChild(root);
    }
    return root;
  }

  function screenElements(doc, domMap) {
    const found = new Set(doc.querySelectorAll('.screen'));
    for (const id of Object.values(domMap)) {
      const node = doc.getElementById(id);
      if (node) found.add(node);
    }
    return Array.from(found);
  }

  function hideScreens(doc, domMap) {
    for (const node of screenElements(doc, domMap)) node.hidden = true;
  }

  function messageElement(doc, text) {
    return element(doc, 'p', { class: 'mv-message', role: 'status', 'data-mv-generated': '' }, text);
  }

  /* ── Product role: show the screens, report each shown target ─────────── */

  function initProduct(manifest, options) {
    const doc = global.document;
    const domMap = buildDomMap(manifest);
    const root = viewerRoot(doc);
    root.hidden = true;

    if (screensOf(manifest).length === 0) {
      hideScreens(doc, domMap);
      doc.body.appendChild(messageElement(doc, MESSAGES.noManifest));
      doc.body.setAttribute('data-mockup-error', 'no-manifest');
      return { manifest, domMap, role: 'product', show: () => {} };
    }

    const navHandlers = options.navHandlers || {};
    let current = null;
    let request = null; // the host request being handled: { seq, answered }

    function paint(target) {
      for (const node of doc.querySelectorAll('[data-mv-generated]')) node.remove();
      hideScreens(doc, domMap);
      const screen = findScreen(manifest, target.screenId);
      let node = null;
      if (screen.kind === 'image') {
        if (screen.export) {
          node = element(doc, 'div', { class: 'screen mv-image-screen', 'data-mv-generated': '' });
          node.appendChild(element(doc, 'img', { src: screen.export, alt: screen.title || screen.screen_id }));
          doc.body.insertBefore(node, doc.body.firstChild);
        } else {
          doc.body.insertBefore(messageElement(doc, MESSAGES.noExport(screen.screen_id)), doc.body.firstChild);
        }
      } else {
        node = doc.getElementById(domMap[screen.screen_id]);
        if (node) {
          node.hidden = false;
        } else {
          doc.body.insertBefore(messageElement(doc, MESSAGES.noElement(screen.screen_id)), doc.body.firstChild);
        }
      }
      if (node) {
        if (target.stateId) node.setAttribute('data-state', target.stateId);
        else node.removeAttribute('data-state');
      }
      doc.title = titleFor(manifest, target.screenId, target.stateId);
    }

    function report() {
      const message = { type: SHOWN, screen: current.screenId, state: current.stateId };
      if (request) {
        message.seq = request.seq;
        request.answered = true;
      }
      global.parent.postMessage(message, '*');
    }

    /** Show a target once. A target already shown changes nothing. */
    function present(target) {
      if (current && current.screenId === target.screenId && current.stateId === target.stateId) return;
      current = { screenId: target.screenId, stateId: target.stateId };
      paint(current);
      const hash = buildHash(current.screenId, current.stateId, null, true);
      // replaceState only: a fragment navigation would add a history entry.
      global.history.replaceState(null, '', hash);
      doc.body.setAttribute('data-mockup-screen', current.screenId);
      doc.body.setAttribute('data-mockup-state', current.stateId || '');
      doc.body.setAttribute('data-mockup-hash', hash);
      // Report before onShow, so a redirect inside onShow is reported after it.
      report();
      if (typeof options.onShow === 'function') {
        try {
          options.onShow(current.screenId, current.stateId);
        } catch (error) {
          doc.body.setAttribute('data-mockup-error', 'on-show');
          console.error('MockupViewer onShow failed', error);
        }
      }
    }

    function resolve(screenId, stateId) {
      return getTargetFromUrl(manifest, domMap, buildHash(screenId, stateId, null, false));
    }

    const viewer = {
      manifest,
      domMap,
      role: 'product',
      show: (screenId, stateId) => present(resolve(screenId, stateId)),
    };

    function handleShow(data) {
      const previous = request;
      request = { seq: data.seq, answered: false };
      try {
        const handler = data.handler === true ? handlerFor(navHandlers, data.screen) : null;
        if (handler) {
          try {
            handler();
          } catch (error) {
            console.error('MockupViewer navHandlers entry failed', error);
          }
        } else {
          present(resolve(data.screen, data.state));
        }
        // Always answer, naming what is shown.
        if (!request.answered) report();
      } finally {
        request = previous;
      }
    }

    global.addEventListener('message', (event) => {
      if (event.source !== global.parent) return;
      const data = event.data;
      if (!isObject(data) || data.type !== SHOW) return;
      if (typeof data.seq !== 'number' || typeof data.screen !== 'string') return;
      handleShow(data);
    });

    doc.addEventListener('click', (event) => {
      if (event.defaultPrevented || event.button !== 0) return;
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      const link = event.target.closest && event.target.closest('a[href^="#screen="]');
      if (!link) return;
      event.preventDefault();
      const target = getTargetFromUrl(manifest, domMap, link.getAttribute('href'));
      viewer.show(target.screenId, target.stateId);
    });

    doc.addEventListener('keydown', (event) => {
      if (event.key === 'Escape') global.parent.postMessage({ type: KEY, key: 'Escape' }, '*');
    });

    present(getTargetFromUrl(manifest, domMap, global.location.hash));
    doc.body.setAttribute('data-mockup-ready', '1');
    return viewer;
  }

  /* ── Host role: address, shell and product frame ──────────────────────── */

  function initHost(manifest, options) {
    const doc = global.document;
    const body = doc.body;
    const domMap = buildDomMap(manifest);
    const root = viewerRoot(doc);
    // Product code that calls show in the host role does nothing: the frame
    // holds the only live copy of the product.
    const viewer = { manifest, domMap, role: 'host', show: () => {} };
    hideScreens(doc, domMap);

    const appName = options.appName || 'Mockup';
    // A focus stop with a name, so the keyboard can scroll a product that is
    // larger than the window.
    const canvas = element(doc, 'div', {
      class: 'mv-canvas', role: 'region', 'aria-label': `${appName} canvas`, tabindex: '0',
    });
    root.replaceChildren(canvas);

    if (screensOf(manifest).length === 0) {
      canvas.appendChild(messageElement(doc, MESSAGES.noManifest));
      body.setAttribute('data-mockup-error', 'no-manifest');
      return viewer;
    }

    const viewports = viewportsOf(manifest);
    const frameKind = frameOf(manifest);
    // Writers: target by applyTarget only, seq by post, openDrawer by the
    // drawer functions and render, ready by markReady, heard by onShown, early
    // by select and followAddress.
    const state = { target: null, seq: 0, openDrawer: null, ready: false, heard: false, early: null };
    let shell = null;
    let timeoutMessage = null;

    const stage = element(doc, 'div', { class: 'mv-stage' });
    let urlText = null;
    if (frameKind === 'browser') {
      const bar = element(doc, 'div', { class: 'mv-browser-bar' });
      urlText = element(doc, 'span', { class: 'mv-browser-url' });
      bar.appendChild(urlText);
      stage.appendChild(bar);
    }
    const frameBox = element(doc, 'div', { class: frameKind === 'phone' ? 'mv-frame mv-device' : 'mv-frame' });
    const frame = element(doc, 'iframe', { class: 'mv-product', name: PRODUCT_NAME, title: `${appName} product` });
    stage.appendChild(frameBox);

    /* Drawers */

    function setDrawer(side, open) {
      const parts = shell.drawers[side];
      parts.drawer.classList.toggle('mv-open', open);
      parts.drawer.setAttribute('aria-hidden', String(!open));
      if (open) parts.drawer.removeAttribute('inert');
      else parts.drawer.setAttribute('inert', '');
      parts.edge.setAttribute('aria-expanded', String(open));
    }

    function openDrawer(side) {
      const other = state.openDrawer;
      state.openDrawer = side;
      setDrawer(side, true);
      shell.scrim.hidden = false;
      shell.drawers[side].close.focus();
      if (other && other !== side) setDrawer(other, false);
    }

    function closeDrawer() {
      if (!shell || !state.openDrawer) return;
      const side = state.openDrawer;
      state.openDrawer = null;
      // Move focus out before the drawer is hidden from assistive technology.
      shell.drawers[side].edge.focus();
      setDrawer(side, false);
      shell.scrim.hidden = true;
    }

    function buildDrawer(side, ids, label, header) {
      const edge = button(doc, `mv-edge mv-edge--${side}`, {
        id: ids.edge,
        'aria-label': ids.openLabel,
        'aria-controls': ids.drawer,
        'aria-expanded': 'false',
      });
      edge.appendChild(element(doc, 'span', { 'aria-hidden': 'true' }, ids.icon));
      const drawer = element(doc, 'aside', {
        id: ids.drawer,
        class: `mv-drawer mv-drawer--${side}`,
        'aria-label': label,
        'aria-hidden': 'true',
        inert: '',
      });
      const head = element(doc, 'div', { class: 'mv-drawer-header' });
      head.appendChild(header);
      const close = button(doc, 'mv-close', { id: ids.close, 'aria-label': ids.closeLabel });
      close.appendChild(element(doc, 'span', { 'aria-hidden': 'true' }, '✕'));
      head.appendChild(close);
      const content = element(doc, 'div', { class: 'mv-drawer-body' });
      drawer.append(head, content);
      edge.addEventListener('click', () => (state.openDrawer === side ? closeDrawer() : openDrawer(side)));
      close.addEventListener('click', closeDrawer);
      return { edge, drawer, close, content };
    }

    function buildShell() {
      const node = element(doc, 'div', { class: 'mv-shell' });
      const scrim = element(doc, 'div', { id: 'drawer-scrim', class: 'mv-scrim' });
      scrim.hidden = true;
      scrim.addEventListener('click', closeDrawer);

      const pagesHeader = element(doc, 'div');
      pagesHeader.appendChild(element(doc, 'h2', {}, appName));
      pagesHeader.appendChild(element(doc, 'p', { class: 'mv-link-format' }, LINK_FORMAT));
      const pages = buildDrawer('left', {
        edge: 'open-nav-drawer', drawer: 'nav-drawer', close: 'close-nav-drawer',
        openLabel: 'Open pages', closeLabel: 'Close pages', icon: '☰',
      }, 'Pages', pagesHeader);

      const inspectorHeader = element(doc, 'div');
      inspectorHeader.appendChild(element(doc, 'h2', {}, 'Inspector'));
      const inspector = buildDrawer('right', {
        edge: 'open-meta-drawer', drawer: 'meta-drawer', close: 'close-meta-drawer',
        openLabel: 'Open inspector', closeLabel: 'Close inspector', icon: 'ⓘ',
      }, 'Inspector', inspectorHeader);

      const nav = element(doc, 'nav', { id: 'mockup-nav' });
      pages.content.appendChild(nav);
      buildNav(manifest, nav, (screenId) => select(screenId, null, state.target.viewportId, true));

      const statePanel = element(doc, 'section', { id: 'state-panel' });
      const stateList = element(doc, 'div', { id: 'state-list' });
      statePanel.append(
        element(doc, 'div', { id: 'state-group-title', class: 'mv-group-title' }),
        element(doc, 'p', { id: 'state-empty', class: 'mv-empty' }, MESSAGES.noStates),
        stateList,
      );
      stateList.addEventListener('click', (event) => {
        const entry = event.target.closest('button[data-state]');
        if (!entry) return;
        closeDrawer();
        select(entry.getAttribute('data-screen'), entry.getAttribute('data-state'), state.target.viewportId, false);
      });
      inspector.content.append(statePanel, element(doc, 'dl', { id: 'meta-panel', class: 'mv-meta' }));

      node.append(pages.edge, inspector.edge);

      let switcher = null;
      if (viewports.length > 1) {
        switcher = element(doc, 'div', {
          id: 'mockup-viewports', class: 'mv-viewports', role: 'group', 'aria-label': 'Viewport',
        });
        for (const viewport of viewports) {
          const entry = button(doc, 'mv-viewport', { 'data-viewport': viewport.id }, viewport.label || viewport.id);
          entry.addEventListener('click', () => {
            select(state.target.screenId, state.target.stateId, viewport.id, false);
          });
          switcher.appendChild(entry);
        }
        node.appendChild(switcher);
      }

      node.append(scrim, pages.drawer, inspector.drawer);
      root.appendChild(node);
      return { node, scrim, switcher, drawers: { left: pages, right: inspector } };
    }

    /* Applying a target */

    function sameTarget(a, b) {
      return a.canonicalHash === b.canonicalHash;
    }

    function sizeFrame(target) {
      const shown = viewports.find((viewport) => viewport.id === target.viewportId);
      const size = frameKind === 'phone' ? shown || viewports[0] || PHONE_SIZE : shown;
      stage.classList.toggle('mv-stage--full', !size);
      frame.style.width = size ? `${size.width}px` : '';
      frame.style.height = size ? `${size.height}px` : '';
    }

    function render(target) {
      if (target.chromeOff) {
        if (shell) {
          state.openDrawer = null;
          shell.node.remove();
          shell = null;
        }
      } else if (!shell) {
        shell = buildShell();
      }
      sizeFrame(target);
      body.setAttribute('data-mockup-screen', target.screenId);
      body.setAttribute('data-mockup-state', target.stateId || '');
      body.setAttribute('data-mockup-viewport', target.viewportId || '');
      body.setAttribute('data-mockup-chrome', target.chromeOff ? 'off' : 'on');
      body.setAttribute('data-mockup-hash', target.canonicalHash);
      doc.title = titleFor(manifest, target.screenId, target.stateId);
      if (urlText) urlText.textContent = findScreen(manifest, target.screenId).url || DASH;
      if (!shell) return;
      updatePanels(manifest, target.screenId, target.stateId);
      updateMeta(manifest, target.screenId, target.stateId);
      if (shell.switcher) {
        for (const entry of shell.switcher.querySelectorAll('button')) {
          const active = entry.getAttribute('data-viewport') === target.viewportId;
          entry.classList.toggle('active', active);
          entry.setAttribute('aria-pressed', String(active));
        }
      }
    }

    /** The only writer of the current target and of the address. */
    function applyTarget(target, historyMode) {
      const previous = state.target;
      state.target = target;
      if (historyMode === 'push') {
        global.history.pushState(null, '', target.canonicalHash);
      } else if (global.location.hash !== target.canonicalHash) {
        global.history.replaceState(null, '', target.canonicalHash);
      }
      if (!previous || !sameTarget(previous, target)) render(target);
    }

    function makeTarget(screenId, stateId, viewportId, chromeOff) {
      return getTargetFromUrl(manifest, domMap, buildHash(screenId, stateId, viewportId, chromeOff));
    }

    /** Ask the product for the current target. Every request gets a new seq. */
    function post(handler) {
      state.seq += 1;
      if (!frame.contentWindow) return;
      frame.contentWindow.postMessage({
        type: SHOW,
        seq: state.seq,
        screen: state.target.screenId,
        state: state.target.stateId,
        handler,
      }, '*');
    }

    /** Send a reviewer's request, remembering one the product may not have heard. */
    function ask(handler) {
      if (!state.heard) state.early = { handler };
      post(handler);
    }

    /** A selection in the shell: one history entry, even for the target shown. */
    function select(screenId, stateId, viewportId, fromPages) {
      if (fromPages) closeDrawer();
      applyTarget(makeTarget(screenId, stateId, viewportId, state.target.chromeOff), 'push');
      ask(fromPages);
    }

    /* A hand-edited address, back or forward: correct it, push nothing. */
    function followAddress() {
      applyTarget(getTargetFromUrl(manifest, domMap, global.location.hash), 'replace');
      ask(false);
    }

    function markReady() {
      if (timeoutMessage) {
        timeoutMessage.remove();
        timeoutMessage = null;
        stage.hidden = false;
        body.removeAttribute('data-mockup-error');
      }
      if (state.ready) return;
      state.ready = true;
      global.clearTimeout(timer);
      body.setAttribute('data-mockup-ready', '1');
    }

    function onShown(data) {
      if (typeof data.screen !== 'string' || !findScreen(manifest, data.screen)) return;
      const answered = data.seq !== undefined;
      // A reply to an older request is stale: the latest reply is still to come.
      if (answered && data.seq !== state.seq) return;
      const first = !state.heard;
      state.heard = true;
      // The first report names the target the product was loaded with. If the
      // reviewer has asked for another since, the product may have missed it:
      // keep the target held and ask again, now that the product listens.
      if (first && !answered && state.early) {
        post(state.early.handler);
        return;
      }
      const { viewportId, chromeOff, screenId, stateId } = state.target;
      const target = makeTarget(data.screen, data.state, viewportId, chromeOff);
      const moved = target.screenId !== screenId || target.stateId !== stateId;
      // Only a navigation the product started adds an entry; its first report,
      // which brings the host in step after loading, does not.
      applyTarget(target, !answered && state.ready && moved ? 'push' : 'replace');
      markReady();
    }

    global.addEventListener('message', (event) => {
      // Under file:// every origin is null, so the source is the guard.
      if (event.source !== frame.contentWindow) return;
      const data = event.data;
      if (!isObject(data) || typeof data.type !== 'string') return;
      if (data.type === KEY && data.key === 'Escape') closeDrawer();
      if (data.type === SHOWN) onShown(data);
    });
    global.addEventListener('hashchange', followAddress);
    global.addEventListener('popstate', followAddress);
    doc.addEventListener('keydown', (event) => {
      if (event.key !== 'Escape' || !state.openDrawer) return;
      event.preventDefault();
      closeDrawer();
    });

    canvas.appendChild(stage);
    const initial = getTargetFromUrl(manifest, domMap, global.location.hash);
    // The page address without its hash, so a folder URL over HTTP works too.
    const page = global.location.href.split('#')[0];
    // The src never changes again: every later change is a show message.
    frame.setAttribute('src', page + buildHash(initial.screenId, initial.stateId, initial.viewportId, true));
    applyTarget(initial, 'replace');
    // Not after asking again: that request stands, and this one would undo what
    // a navigation handler shows for it.
    frame.addEventListener('load', () => {
      if (!(state.heard && state.early)) post(false);
    }, { once: true });
    const timer = global.setTimeout(() => {
      body.setAttribute('data-mockup-error', 'frame-timeout');
      stage.hidden = true;
      timeoutMessage = messageElement(doc, MESSAGES.timeout);
      canvas.appendChild(timeoutMessage);
    }, FIRST_LOAD_TIMEOUT_MS);
    frameBox.appendChild(frame);
    return viewer;
  }

  /**
   * Initialise the page. The role is decided by the window name, never by the
   * address. options: appName, navHandlers, onShow.
   */
  function init(manifest, options) {
    const role = global.name === PRODUCT_NAME ? initProduct : initHost;
    return role(manifest, options || {});
  }

  global.MockupViewer = {
    loadManifest,
    init,
    buildNav,
    buildDomMap,
    getTargetFromUrl,
    updatePanels,
    updateMeta,
  };
})(window);
