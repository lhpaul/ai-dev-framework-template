// mockup-conformance-read.mjs — the browser reader of the implementation
// conformance check (#2216).
//
// Contract: "Implementation conformance" in
// docs/workflow/development-workflow/mockup-framework.md
//
//   const { readCase } = await import('<folder>/mockup-conformance-read.mjs');
//   await readCase(casePath, { mockup, implementation });
//
// `casePath` is a case file that `mockup-conformance.sh prepare` wrote.
// `mockup` and `implementation` are developer-tools sessions of the two pages
// the actor already opened: objects with one method, send(method, params), such
// as Playwright's `await context.newCDPSession(page)`. `implementation` is null
// when no implementation page could be opened.
//
// The reader only reads: it takes the pair of captures and lists what each page
// shows, in the reading file the case names. It decides no result, and it adds
// no element, style or attribute to either page. Whatever it cannot read is
// recorded as a failure, which `report` never reads as Conforms. It imports no
// package.

import { readFile, rename, writeFile } from 'node:fs/promises';

const VERSION = 1;
const CASE_LIMIT_MS = 60000;
const SETTLE_LIMIT_MS = 5000;
const CHUNK = 250;
const WORLD = 'mockup-conformance';

const SIDES = ['top', 'right', 'bottom', 'left'];
const CORNERS = ['top-left', 'top-right', 'bottom-right', 'bottom-left'];
const INHERITED = ['color', 'font-family', 'font-size'];
// Every longhand the check compares, with the name a finding gives it.
const PROPERTIES = new Map([
  ['color', 'text color'],
  ['background-color', 'background'],
  ...SIDES.map((side) => [`border-${side}-color`, 'border color']),
  ['font-family', 'font family'],
  ['font-size', 'font size'],
  ...SIDES.map((side) => [`padding-${side}`, 'padding']),
  ...SIDES.map((side) => [`margin-${side}`, 'margin']),
  ['row-gap', 'gap'],
  ['column-gap', 'gap'],
  ...CORNERS.map((corner) => [`border-${corner}-radius`, 'corner radius']),
]);
const ORIGINS = new Set(['user-agent', 'regular', 'injected', 'inspector']);

// ── Functions that run in the page, in a world of their own ─────────────────

/* c8 ignore start: these run in the browser */
function pageHelpers() {
  const helpers = {};
  const canvas = new OffscreenCanvas(1, 1).getContext('2d');
  const colors = new Map();

  // A form's fields take over its properties by name (`<input name="id">`), so
  // an element is always asked through the browser's own prototypes.
  const own = (type, name) => {
    const { get, value } = Object.getOwnPropertyDescriptor(type.prototype, name);
    return get ? (element) => get.call(element) : (element, ...given) => value.apply(element, given);
  };
  const dom = {
    ...Object.fromEntries(['parentElement', 'getRootNode', 'childNodes'].map((name) => [name, own(Node, name)])),
    ...Object.fromEntries(['assignedSlot', 'getBoundingClientRect', 'checkVisibility', 'getAttribute', 'hasAttribute',
      'matches', 'querySelector', 'computedStyleMap', 'localName',
      'scrollLeft', 'scrollTop'].map((name) => [name, own(Element, name)])),
    editable: (element) => element instanceof HTMLElement && own(HTMLElement, 'isContentEditable')(element),
  };

  // Four sRGB numbers from the browser's own colour parser, or null.
  helpers.color = (text) => {
    if (colors.has(text)) return colors.get(text);
    let value = null;
    if (!/^\s*currentcolor\s*$/i.test(text)) {
      const wanted = `rgb(from ${text} r g b / alpha)`;
      canvas.fillStyle = '#010203';
      canvas.fillStyle = wanted;
      const first = canvas.fillStyle;
      canvas.fillStyle = '#040506';
      canvas.fillStyle = wanted;
      if (first === canvas.fillStyle) value = helpers.srgb(first);
    }
    colors.set(text, value);
    return value;
  };
  helpers.srgb = (text) => {
    let match = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(text);
    if (match) return [...match.slice(1).map((part) => parseInt(part, 16) / 255), 1];
    match = /^rgba?\(([^)]*)\)$/.exec(text);
    if (match) {
      const parts = match[1].split(/[\s,/]+/).filter(Boolean).map(Number);
      return [parts[0] / 255, parts[1] / 255, parts[2] / 255, parts.length > 3 ? parts[3] : 1];
    }
    match = /^color\(srgb ([^)]*)\)$/.exec(text);
    if (match) {
      const parts = match[1].split(/[\s/]+/).filter(Boolean).map((part) => (part === 'none' ? 0 : Number(part)));
      return [parts[0], parts[1], parts[2], parts.length > 3 ? parts[3] : 1];
    }
    throw new Error('the browser gave a colour in an unknown form');
  };

  helpers.parent = (element) => dom.assignedSlot(element) ?? dom.parentElement(element)
    ?? (dom.getRootNode(element) instanceof ShadowRoot ? dom.getRootNode(element).host : null);

  // Which edges a scrolling box starts from: no scrolling reaches past them.
  const starts = (style) => {
    const vertical = !style.writingMode.startsWith('horizontal');
    const rtl = style.direction === 'rtl';
    const flex = /flex$/.test(style.display) ? style.flexDirection : '';
    const against = flex.endsWith('-reverse');
    const inline = against && flex.startsWith('row');
    const block = against && flex.startsWith('column');
    const fromRight = vertical ? /-rl$/.test(style.writingMode) !== block : rtl !== inline;
    const fromBottom = vertical ? rtl !== inline : block;
    return { fromRight, fromBottom };
  };
  // Whether an element holds its positioned descendants, fixed ones included.
  const holdsFixed = (style) => ['transform', 'translate', 'rotate', 'scale', 'perspective', 'filter', 'backdropFilter']
    .some((name) => style[name] && style[name] !== 'none') || /paint|layout|strict|content/.test(style.contain);

  // A modal dialog or an open popover is drawn over the page: nothing around it cuts it off.
  const onTop = (element, style) => /^(fixed|absolute)$/.test(style.position)
    && dom.matches(element, ':modal, :popover-open, :fullscreen');

  // The part of a box that is shown, or that scrolling can bring into view.
  // `start` is the element the box belongs to; it cuts off its own text, not itself.
  helpers.shownPart = (rect, start, isText) => {
    const box = { left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom };
    let { width, height } = rect;
    const page = getComputedStyle(document.documentElement);
    const body = document.body && getComputedStyle(document.body);
    // The window takes its scrolling from the root element, or else from body.
    const own = page.overflowX !== 'visible' || page.overflowY !== 'visible' || !body;
    const windowStyle = own ? page : body;
    const clip = (axis, start, end) => {
      const [low, high] = axis === 'X' ? ['left', 'right'] : ['top', 'bottom'];
      box[low] = Math.max(box[low], start);
      box[high] = Math.min(box[high], end);
    };
    const reach = (axis, start, end, scrolled, fromEnd) => {
      const [low, high] = axis === 'X' ? ['left', 'right'] : ['top', 'bottom'];
      const reached = fromEnd ? box[low] + scrolled < end : box[high] + scrolled > start;
      if (axis === 'X') width = Math.min(width, box[high] - box[low]);
      else height = Math.min(height, box[high] - box[low]);
      [box[low], box[high]] = reached ? [start, end] : [0, 0];
    };
    let position = 'static';
    for (let node = start; node; node = helpers.parent(node)) {
      const style = getComputedStyle(node);
      if (node === start && !isText) {
        position = style.position;
        if (onTop(node, style)) break;
        continue;
      }
      if (style.display === 'contents') continue;
      const fixes = holdsFixed(style);
      if ((position === 'absolute' && style.position === 'static' && !fixes) || (position === 'fixed' && !fixes)) continue;
      position = style.position;
      const isWindow = node === document.documentElement || (node === document.body && !own);
      if (!isWindow && style.display !== 'inline' && (style.overflowX !== 'visible' || style.overflowY !== 'visible')) {
        const outer = dom.getBoundingClientRect(node);
        const area = {
          left: outer.left + parseFloat(style.borderLeftWidth), right: outer.right - parseFloat(style.borderRightWidth),
          top: outer.top + parseFloat(style.borderTopWidth), bottom: outer.bottom - parseFloat(style.borderBottomWidth),
        };
        const { fromRight, fromBottom } = starts(style);
        if (/^(auto|scroll)$/.test(style.overflowX)) reach('X', area.left, area.right, dom.scrollLeft(node), fromRight);
        else if (style.overflowX !== 'visible') clip('X', area.left, area.right);
        if (/^(auto|scroll)$/.test(style.overflowY)) reach('Y', area.top, area.bottom, dom.scrollTop(node), fromBottom);
        else if (style.overflowY !== 'visible') clip('Y', area.top, area.bottom);
      }
      if (onTop(node, style)) break;
    }
    if (position === 'fixed') {
      clip('X', 0, innerWidth);
      clip('Y', 0, innerHeight);
    } else {
      const { fromRight, fromBottom } = starts({
        writingMode: (body ?? page).writingMode, direction: (body ?? page).direction, display: '', flexDirection: '',
      });
      // A page that does not scroll shows only the window. That includes a page
      // locked behind a modal: a known limit, see mockup-framework.md.
      if (/^(hidden|clip)$/.test(windowStyle.overflowX)) clip('X', 0, innerWidth);
      if (/^(hidden|clip)$/.test(windowStyle.overflowY)) clip('Y', 0, innerHeight);
      if (fromRight ? box.left + scrollX >= document.documentElement.clientWidth : box.right + scrollX <= 0) box.right = box.left;
      if (fromBottom ? box.top + scrollY >= document.documentElement.clientHeight : box.bottom + scrollY <= 0) box.bottom = box.top;
    }
    return { width: Math.min(width, box.right - box.left), height: Math.min(height, box.bottom - box.top) };
  };

  helpers.clippedAway = (element) => {
    for (let node = element; node; node = helpers.parent(node)) {
      const style = getComputedStyle(node);
      const rect = /^rect\((.*)\)$/.exec(style.clip);
      if (rect) {
        const [top, right, bottom, left] = rect[1].split(/[\s,]+/).map(parseFloat);
        if (right - left <= 1 && bottom - top <= 1) return true;
      }
      const inset = /^inset\(([\d.]+)%\)$/.exec(style.clipPath);
      if (inset && Number(inset[1]) >= 50) return true;
      if (onTop(node, style)) return false;
    }
    return false;
  };

  const rendered = (element) => dom.checkVisibility(element, {
    checkOpacity: true, checkVisibilityCSS: true, opacityProperty: true, visibilityProperty: true,
  });
  helpers.visible = (element) => {
    if (!rendered(element)) return false;
    const box = helpers.shownPart(dom.getBoundingClientRect(element), element, false);
    if (!(box.width > 0 && box.height > 0) || (box.width <= 1 && box.height <= 1)) return false;
    return !helpers.clippedAway(element);
  };

  const roles = {
    button: 'button', link: 'link', textbox: 'field', searchbox: 'field', combobox: 'field', listbox: 'field',
    checkbox: 'field', radio: 'field', switch: 'field', slider: 'field', spinbutton: 'field',
  };
  helpers.control = (element) => {
    const given = (dom.getAttribute(element, 'role') ?? '').trim().toLowerCase().split(/\s+/)[0];
    if (given) return Object.hasOwn(roles, given) ? roles[given] : null;
    const tag = dom.localName(element);
    if (tag === 'button' || tag === 'summary') return 'button';
    if (tag === 'a') return dom.hasAttribute(element, 'href') ? 'link' : null;
    if (tag === 'select' || tag === 'textarea') return 'field';
    if (tag !== 'input') return null;
    return ['button', 'submit', 'reset', 'image'].includes(element.type) ? 'button' : 'field';
  };

  // Text that a person may have typed is never read.
  const typed = 'input, textarea, select, [contenteditable]:not([contenteditable="false"])';
  // Whether an element hides the text directly inside it and stays visible itself.
  const hidesContent = (element, style) => {
    if (dom.localName(element) === 'details') {
      const shown = getComputedStyle(element, '::details-content').contentVisibility;
      if (shown === 'hidden' || (!dom.hasAttribute(element, 'open') && shown !== 'visible')) return true;
    }
    return style.contentVisibility === 'hidden' && !/^(inline|contents)$/.test(style.display);
  };
  const transparent = (style) => {
    if (helpers.color(style.webkitTextFillColor)?.[3] !== 0) return false;
    return style.textShadow === 'none' && !(parseFloat(style.webkitTextStrokeWidth) > 0);
  };
  // Whether a person can see a text node: at least about half a line of it, in
  // an element that shows its content.
  helpers.textShown = (node, known) => {
    if (known.has(node)) return known.get(node);
    const shown = () => {
      const range = document.createRange();
      range.selectNodeContents(node);
      const lines = [...range.getClientRects()].filter(({ width, height }) => width > 0 && height > 0);
      if (lines.length === 0) return false;
      const holder = node.assignedSlot ?? node.parentElement ?? node.getRootNode().host;
      const own = getComputedStyle(holder);
      if (own.visibility !== 'visible') return false;
      // `display: contents` has no box of its own, so the next one up decides.
      let box = holder;
      let style = own;
      while (style.display === 'contents' && helpers.parent(box)) {
        if (hidesContent(box, style)) return false;
        box = helpers.parent(box);
        style = getComputedStyle(box);
      }
      if (hidesContent(box, style) || !dom.checkVisibility(box, { checkOpacity: true, opacityProperty: true })) return false;
      if (helpers.clippedAway(box)) return false;
      if (transparent(own)) {
        // A background may be drawn through the letters instead.
        let through = box;
        while (through && !getComputedStyle(through).backgroundClip.includes('text')) through = helpers.parent(through);
        if (!through) return false;
      }
      return lines.some((line) => {
        const part = helpers.shownPart(line, box, true);
        const enough = Math.min(line.width, line.height) / 2;
        return part.width >= enough && part.height >= enough;
      });
    };
    const answer = shown();
    known.set(node, answer);
    return answer;
  };
  // The text a person can see: `innerText` also gives text that is transparent,
  // clipped away or placed off the page. `known` keeps what was already built.
  helpers.shownText = (element, known) => {
    if (known.has(element)) return known.get(element);
    const style = getComputedStyle(element);
    let text = '';
    if (dom.localName(element) === 'br') text = ' ';
    else if (style.display !== 'none') {
      for (const node of dom.childNodes(element)) {
        if (node.nodeType === Node.ELEMENT_NODE) text += helpers.shownText(node, known);
        else if (node.nodeType === Node.TEXT_NODE) {
          if (!node.data.trim()) text += ' ';
          else if (helpers.textShown(node, known)) text += node.data;
        }
      }
      if (!/^(inline|contents|ruby)/.test(style.display)) text = ` ${text} `;
    }
    known.set(element, text);
    return text;
  };
  helpers.text = (element, known) => {
    if (dom.editable(element) || dom.matches(element, typed) || dom.querySelector(element, typed)) return null;
    return helpers.shownText(element, known).replace(/\s+/g, ' ').trim();
  };
  helpers.textNodes = (element, known) => {
    if (dom.editable(element) || dom.matches(element, typed)
      || ['script', 'style', 'noscript', 'template', 'title'].includes(dom.localName(element))) return [];
    const found = [];
    for (const node of dom.childNodes(element)) {
      if (node.nodeType === Node.TEXT_NODE && node.data.trim() && helpers.textShown(node, known)) found.push(node.data);
    }
    return found;
  };

  // One computed value, or null when it is no value or the layout's own.
  helpers.number = (value) => {
    if (value instanceof CSSUnitValue && value.unit === 'px') return value.value === 0 ? null : { px: value.value };
    return null;
  };
  helpers.values = (element) => {
    const style = getComputedStyle(element);
    const typedStyle = dom.computedStyleMap(element);
    const out = {};
    const setColor = (name) => {
      const text = style.getPropertyValue(name);
      const rgba = helpers.color(text);
      if (!rgba) throw new Error(`the browser gave no colour for ${name}`);
      if (rgba[3] > 0) out[name] = { kind: 'color', rgba, text };
    };
    setColor('color');
    setColor('background-color');
    for (const side of ['top', 'right', 'bottom', 'left']) {
      if (parseFloat(style.getPropertyValue(`border-${side}-width`)) > 0) setColor(`border-${side}-color`);
      for (const box of ['padding', 'margin']) {
        const part = helpers.number(typedStyle.get(`${box}-${side}`));
        if (part) out[`${box}-${side}`] = { kind: 'length', parts: [part], text: `${part.px}px` };
      }
    }
    for (const name of ['row-gap', 'column-gap']) {
      const part = helpers.number(typedStyle.get(name));
      if (part) out[name] = { kind: 'length', parts: [part], text: `${part.px}px` };
    }
    const size = parseFloat(style.fontSize);
    if (!Number.isFinite(size)) throw new Error('the browser gave no font size');
    if (size > 0) out['font-size'] = { kind: 'length', parts: [{ px: size }], text: `${size}px` };
    out['font-family'] = { kind: 'family', text: style.fontFamily };
    for (const corner of ['top-left', 'top-right', 'bottom-right', 'bottom-left']) {
      const text = style.getPropertyValue(`border-${corner}-radius`);
      const parts = text.split(/\s+(?![^(]*\))/).map((part) => {
        const match = /^(-?[\d.]+(?:e[+-]?\d+)?)(px|%)$/i.exec(part);
        if (!match) return { other: part };
        return match[2] === '%' ? { percent: Number(match[1]) } : { px: Number(match[1]) };
      });
      if (parts.some((part) => part.other !== undefined || (part.px ?? part.percent) !== 0)) {
        out[`border-${corner}-radius`] = { kind: 'length', parts, text };
      }
    }
    return out;
  };

  helpers.describe = (element, known) => {
    const style = getComputedStyle(element);
    if (style.display === 'none') return { rendered: false };
    const visible = helpers.visible(element);
    const holder = helpers.parent(element);
    return {
      rendered: true,
      visible,
      writing: style.writingMode,
      // The browser draws its own radio button round whatever radius is set.
      ownRound: dom.localName(element) === 'input' && element.type === 'radio' && style.appearance !== 'none',
      direction: style.direction,
      em: parseFloat(style.fontSize),
      parentEm: holder ? parseFloat(getComputedStyle(holder).fontSize) : 16,
      values: helpers.values(element),
      marked: dom.hasAttribute(element, 'data-mockup-key'),
      control: helpers.control(element),
      text: visible ? helpers.text(element, known) : null,
      pieces: helpers.textNodes(element, known),
      tag: dom.localName(element),
      id: dom.getAttribute(element, 'id') ?? '',
      first: (dom.getAttribute(element, 'class') ?? '').trim().split(/\s+/)[0],
    };
  };
  helpers.describeAll = (...elements) => {
    const known = new Map();
    return elements.map((element) => helpers.describe(element, known));
  };
  helpers.matching = (selector, ...elements) => elements.map((element) => dom.matches(element, selector));

  helpers.settled = () => {
    if (document.fonts.status !== 'loaded') return 'fonts are still loading';
    const moving = document.getAnimations().some((animation) => {
      if (animation.playState !== 'running' || animation.timeline !== document.timeline) return false;
      return Number.isFinite(Number(animation.effect?.getComputedTiming().endTime));
    });
    return moving ? 'a transition or animation is still running' : '';
  };

  // Tokens, as the browser reads them at this window and root font size.
  const absolute = { px: 1, cm: 96 / 2.54, mm: 96 / 25.4, q: 96 / 101.6, in: 96, pt: 96 / 72, pc: 16 };
  const evaluate = (value, em) => {
    if (value instanceof CSSUnitValue) {
      const unit = value.unit.toLowerCase();
      if (unit === 'number') return value.value;
      if (Object.hasOwn(absolute, unit)) return value.value * absolute[unit];
      if (unit === 'rem') return value.value * parseFloat(getComputedStyle(document.documentElement).fontSize);
      if (unit === 'em') return value.value * em;
      const view = /^[sld]?(vw|vh|vmin|vmax)$/.exec(unit);
      if (!view) return NaN;
      const sizes = {
        vw: innerWidth, vh: innerHeight, vmin: Math.min(innerWidth, innerHeight), vmax: Math.max(innerWidth, innerHeight),
      };
      return (value.value * sizes[view[1]]) / 100;
    }
    if (value instanceof CSSMathClamp) {
      return Math.max(evaluate(value.lower, em), Math.min(evaluate(value.value, em), evaluate(value.upper, em)));
    }
    if (value instanceof CSSMathNegate) return -evaluate(value.value, em);
    if (value instanceof CSSMathInvert) return 1 / evaluate(value.value, em);
    const parts = 'values' in value ? [...value.values].map((part) => evaluate(part, em)) : [NaN];
    if (value instanceof CSSMathSum) return parts.reduce((sum, part) => sum + part, 0);
    if (value instanceof CSSMathProduct) return parts.reduce((product, part) => product * part, 1);
    if (value instanceof CSSMathMin) return Math.min(...parts);
    if (value instanceof CSSMathMax) return Math.max(...parts);
    return NaN;
  };
  const splitList = (text) => {
    const parts = [];
    let depth = 0;
    let current = '';
    for (const char of text.trim()) {
      if (/\s/.test(char) && depth === 0) {
        if (current) parts.push(current);
        current = '';
      } else {
        if (char === '(') depth += 1;
        if (char === ')') depth -= 1;
        current += char;
      }
    }
    if (current) parts.push(current);
    return parts;
  };
  helpers.token = (text, sizes) => {
    const rgba = helpers.color(text);
    if (rgba) return { kind: 'color', rgba };
    const items = [];
    for (const part of splitList(text)) {
      let value;
      try {
        value = CSSNumericValue.parse(part);
      } catch {
        return { kind: 'other' };
      }
      if (value instanceof CSSUnitValue && value.unit === 'percent') {
        items.push({ percent: value.value });
        continue;
      }
      if (value instanceof CSSUnitValue && value.unit === 'number' && value.value === 0) {
        items.push({ px: 0 });
        continue;
      }
      const type = value.type();
      if (type.length !== 1 || type.percent || type.percentHint) return { kind: 'other' };
      const plain = evaluate(value, 16);
      if (!Number.isFinite(plain)) return { kind: 'other' };
      if (plain === evaluate(value, 160)) items.push({ px: plain });
      else items.push({ em: Object.fromEntries(sizes.map((size) => [String(size), evaluate(value, size)])) });
    }
    return items.length > 0 ? { kind: 'length', items } : { kind: 'other' };
  };
  helpers.tokens = (texts, sizes) => texts.map((text) => (text === null ? { kind: 'other' } : helpers.token(text, sizes)));
  return helpers;
}

function hostState() {
  const body = document.body;
  const read = (name) => (body ? body.getAttribute(`data-mockup-${name}`) : null);
  const frame = document.querySelector('#mockup-viewer iframe.mv-product');
  const rect = frame?.getBoundingClientRect();
  return {
    attributes: {
      ready: read('ready'), error: read('error'), screen: read('screen'), state: read('state'),
      viewport: read('viewport'), chrome: read('chrome'),
    },
    window: { width: innerWidth, height: innerHeight },
    product: rect ? { x: rect.x, y: rect.y, width: rect.width, height: rect.height } : null,
  };
}
/* c8 ignore stop */

// ── One page ────────────────────────────────────────────────────────────────

const oneLine = (text) => String(text).replace(/\s+/g, ' ').trim().slice(0, 200);

// User information and query are dropped; a fragment is kept only as a route.
function cleanAddress(text) {
  try {
    const url = new URL(text);
    const start = url.protocol === 'file:' ? 'file://' : `${url.protocol}//${url.host}`;
    const route = url.hash.startsWith('#/') ? url.hash.split('?')[0] : '';
    return start === '//' ? url.protocol : `${start}${url.pathname}${route}`;
  } catch {
    return '';
  }
}

class Page {
  constructor(session, deadline) {
    this.session = session;
    this.deadline = deadline;
    this.worlds = new Map();
  }

  async send(method, params = {}) {
    const left = this.deadline - Date.now();
    const late = new Error(`the reading did not finish within ${CASE_LIMIT_MS / 1000} seconds`);
    if (left <= 0) throw late;
    let timer;
    const limit = new Promise((resolve, reject) => { timer = setTimeout(() => reject(late), left); });
    const answer = this.session.send(method, params);
    answer.catch(() => {});
    try {
      return await Promise.race([answer, limit]);
    } finally {
      clearTimeout(timer);
    }
  }

  async call(contextId, functionDeclaration, args = [], objectId = undefined) {
    const { result, exceptionDetails } = await this.send('Runtime.callFunctionOn', {
      functionDeclaration, arguments: args, returnByValue: true,
      ...(objectId ? { objectId } : { executionContextId: contextId }),
    });
    if (exceptionDetails) {
      throw new Error(oneLine(exceptionDetails.exception?.description?.split('\n')[0] ?? exceptionDetails.text));
    }
    return result.value;
  }

  // The isolated world of a frame, with the helpers in it.
  async world(frameId) {
    if (!this.worlds.has(frameId)) {
      const { executionContextId } = await this.send('Page.createIsolatedWorld', { frameId, worldName: WORLD });
      const { result, exceptionDetails } = await this.send('Runtime.callFunctionOn', {
        functionDeclaration: String(pageHelpers), executionContextId,
      });
      if (exceptionDetails || !result.objectId) throw new Error('the page refused the reader');
      this.worlds.set(frameId, { contextId: executionContextId, helpers: result.objectId });
    }
    return this.worlds.get(frameId);
  }

  async helper(frameId, name, args = []) {
    const { helpers } = await this.world(frameId);
    return this.call(null, `function (...args) { return this[${JSON.stringify(name)}](...args); }`, args, helpers);
  }

  async start() {
    await this.send('DOM.enable');
    await this.send('CSS.enable');
    const { frameTree } = await this.send('Page.getFrameTree');
    this.frames = new Map();
    const visit = (tree) => {
      this.frames.set(tree.frame.id, tree.frame);
      for (const child of tree.childFrames ?? []) visit(child);
    };
    visit(frameTree);
    this.top = frameTree.frame.id;
    const { root } = await this.send('DOM.getDocument', { depth: -1, pierce: true });
    return root;
  }

  async stop() {
    for (const domain of ['CSS', 'DOM']) {
      try {
        await this.send(`${domain}.disable`);
      } catch { /* the page may be gone; the reading already says so */ }
    }
  }

  // Every element below a document, in order, with its parent's index. Frames of
  // the same origin are part of the page; the others are listed, not read.
  collect(documentNode, frameId) {
    const elements = [];
    const foreign = [];
    const origin = this.frames.get(frameId)?.securityOrigin;
    if (!origin) throw new Error('the page has no origin');
    const visit = (node, frame, parent) => {
      let index = parent;
      if (node.nodeType === 1) {
        index = elements.length;
        elements.push({ nodeId: node.nodeId, backendNodeId: node.backendNodeId, frame, parent });
        if (node.frameId && (node.localName === 'iframe' || node.localName === 'frame' || node.contentDocument)) {
          const inner = this.frames.get(node.frameId);
          if (node.contentDocument && inner?.securityOrigin === origin) {
            visit(node.contentDocument, node.frameId, index);
          } else {
            const source = inner?.url ?? node.attributes?.[(node.attributes.indexOf('src') + 1) || -1] ?? '';
            foreign.push({ index, address: cleanAddress(source) });
          }
        }
      }
      for (const shadow of node.shadowRoots ?? []) {
        if (shadow.shadowRootType !== 'user-agent') visit(shadow, frame, index);
      }
      for (const child of node.children ?? []) visit(child, frame, index);
    };
    visit(documentNode, frameId, -1);
    return { elements, foreign };
  }

  async settle(frameIds) {
    const end = Date.now() + SETTLE_LIMIT_MS;
    for (;;) {
      let waiting = '';
      for (const frameId of frameIds) waiting ||= await this.helper(frameId, 'settled');
      if (!waiting) return;
      if (Date.now() >= end) throw new Error(`the page did not settle within ${SETTLE_LIMIT_MS / 1000} seconds: ${waiting}`);
      await new Promise((resolve) => { setTimeout(resolve, 50); });
    }
  }

  // Resolve elements in their frame's world and describe them there.
  async describe(elements) {
    for (const frameId of new Set(elements.map((element) => element.frame))) {
      const own = elements.filter((element) => element.frame === frameId);
      const { contextId } = await this.world(frameId);
      for (let start = 0; start < own.length; start += CHUNK) {
        const chunk = own.slice(start, start + CHUNK);
        for (const element of chunk) {
          const { object } = await this.send('DOM.resolveNode',
            { backendNodeId: element.backendNodeId, executionContextId: contextId });
          element.objectId = object.objectId;
        }
        const found = await this.helper(frameId, 'describeAll', chunk.map(({ objectId }) => ({ objectId })));
        chunk.forEach((element, at) => Object.assign(element, found[at]));
      }
    }
    // A frame that is not shown shows nothing inside it.
    for (const element of elements) {
      const holder = elements[element.parent];
      if (holder && holder.frame !== element.frame && !holder.visible) element.hiddenFrame = true;
      if (holder?.hiddenFrame) element.hiddenFrame = true;
      if (element.hiddenFrame) Object.assign(element, { visible: false, pieces: [], text: null });
    }
  }

  async accessibleName(element) {
    const { nodes } = await this.send('Accessibility.getPartialAXTree',
      { backendNodeId: element.backendNodeId, fetchRelatives: false });
    const node = nodes?.[0];
    if (!node) throw new Error('the browser gave no accessibility node');
    const name = node.ignored ? '' : node.name?.value;
    return typeof name === 'string' ? name : '';
  }

  async capture(file, clip) {
    const { data } = await this.send('Page.captureScreenshot',
      { format: 'png', captureBeyondViewport: false, ...(clip ? { clip: { ...clip, scale: 1 } } : {}) });
    const image = Buffer.from(data, 'base64');
    if (image.length < 24 || image.toString('latin1', 1, 4) !== 'PNG') throw new Error('the capture is not an image');
    await writeFile(file, image);
    return { width: image.readUInt32BE(16), height: image.readUInt32BE(20) };
  }
}

// ── What the implementation sets ────────────────────────────────────────────

// The physical property a logical one maps to in this element.
function physicalName(name, writing, direction) {
  const start = direction === 'rtl' ? 1 : 0;
  let block = ['top', 'bottom'];
  let inline = ['left', 'right'];
  if (writing === 'vertical-rl' || writing === 'sideways-rl') [block, inline] = [['right', 'left'], ['top', 'bottom']];
  if (writing === 'vertical-lr') [block, inline] = [['left', 'right'], ['top', 'bottom']];
  if (writing === 'sideways-lr') [block, inline] = [['left', 'right'], ['bottom', 'top']];
  const side = (axis, end) => (axis === 'block' ? block[end] : inline[end ^ start]);
  let match = /^(padding|margin)-(block|inline)-(start|end)$/.exec(name);
  if (match) return `${match[1]}-${side(match[2], match[3] === 'end' ? 1 : 0)}`;
  match = /^border-(block|inline)-(start|end)-color$/.exec(name);
  if (match) return `border-${side(match[1], match[2] === 'end' ? 1 : 0)}-color`;
  match = /^border-(start|end)-(start|end)-radius$/.exec(name);
  if (match) {
    const pair = [side('block', match[1] === 'end' ? 1 : 0), side('inline', match[2] === 'end' ? 1 : 0)];
    const vertical = pair.find((part) => part === 'top' || part === 'bottom');
    const horizontal = pair.find((part) => part === 'left' || part === 'right');
    return `border-${vertical}-${horizontal}-radius`;
  }
  return name;
}

// Declarations in the browser's order, lowest first, by physical property. The
// entries without a source range are the rule's effective longhands.
function declarations(matched, element) {
  const found = new Map([...PROPERTIES.keys()].map((name) => [name, []]));
  const layerOf = (rule) => (rule.layers ?? []).map((layer) => layer.text).join('.');
  const add = (style, source) => {
    const every = style?.cssProperties;
    if (!Array.isArray(every)) throw new Error('the browser listed no declarations');
    const all = every.findLast((entry) => entry.name === 'all' && entry.range);
    for (const entry of every) {
      if (entry.range || entry.disabled || entry.parsedOk === false) continue;
      const important = Boolean(entry.important ?? false);
      const value = String(entry.value ?? '').replace(/\s*!\s*important\s*$/i, '').trim().toLowerCase();
      if (entry.name === 'all') {
        const keyword = value || String(all?.value ?? '').replace(/\s*!\s*important\s*$/i, '').trim().toLowerCase();
        for (const list of found.values()) {
          list.push({ ...source, important: important || Boolean(all?.important), value: keyword });
        }
        continue;
      }
      found.get(physicalName(entry.name, element.writing, element.direction))?.push({ ...source, important, value });
    }
  };
  if (!Array.isArray(matched.matchedCSSRules)) throw new Error('the browser listed no rules');
  const rules = matched.matchedCSSRules.map(({ rule }) => rule);
  for (const rule of rules) {
    if (!ORIGINS.has(rule.origin)) throw new Error(`the browser gave an unknown origin: ${oneLine(rule.origin)}`);
  }
  for (const rule of rules.filter(({ origin }) => origin === 'user-agent')) add(rule.style, { origin: 'browser' });
  // A presentation attribute comes before every rule of the page.
  if (matched.attributesStyle) add(matched.attributesStyle, { origin: 'product', layer: '(attribute)' });
  for (const rule of rules.filter(({ origin }) => origin !== 'user-agent')) {
    add(rule.style, { origin: 'product', layer: layerOf(rule) });
  }
  if (matched.inlineStyle) add(matched.inlineStyle, { origin: 'product', layer: '', inline: true });
  return found;
}

// Who sets a property: 'product', 'inherits' or 'browser' (its own value).
function setter(list) {
  let left = [...list];
  while (left.length > 0) {
    const important = left.filter((entry) => entry.important && entry.origin === 'product');
    let winner = left.at(-1);
    if (important.length > 0) {
      // Among important declarations the first layer wins, and the element's
      // own style wins over all of them.
      const inline = important.filter((entry) => entry.inline);
      const { layer } = important[0];
      winner = (inline.length > 0 ? inline : important.filter((entry) => entry.layer === layer)).at(-1);
    }
    const { value, origin } = winner;
    if (value === 'revert-layer' && origin === 'product') {
      left = left.filter((entry) => entry.origin !== 'product' || entry.layer !== winner.layer
        || Boolean(entry.inline) !== Boolean(winner.inline));
      continue;
    }
    if (value === 'revert' && origin === 'product') {
      left = left.filter((entry) => entry.origin !== 'product');
      continue;
    }
    if (value === 'inherit' || value === 'unset') return { by: 'inherits' };
    if (value === 'initial' || origin === 'browser') return { by: 'browser' };
    return { by: 'product', value };
  }
  return { by: 'inherits' };
}

async function readSetValues(page, elements) {
  // Only an element that is shown, or holds one that is, can matter.
  const needed = new Set();
  elements.forEach((element, at) => {
    if (!element.visible && !(element.pieces?.length > 0)) return;
    for (let index = at; index >= 0 && !needed.has(index); index = elements[index].parent) needed.add(index);
  });
  for (const index of needed) {
    const element = elements[index];
    if (!element.rendered) continue;
    const matched = await page.send('CSS.getMatchedStylesForNode', { nodeId: element.nodeId });
    element.set = new Map([...declarations(matched, element)].map(([name, list]) => {
      const who = setter(list);
      // `color: currentcolor` is the inherited colour.
      return [name, name === 'color' && who.value === 'currentcolor' ? { by: 'inherits' } : who];
    }));
  }
  // An inherited property set where nothing is painted counts where it is used.
  const used = new Set();
  for (const index of needed) {
    const element = elements[index];
    if (!element.rendered || !(element.pieces.length > 0)) continue;
    for (const name of INHERITED) {
      let at = index;
      while (at >= 0 && elements[at].set?.get(name).by === 'inherits'
        && elements[elements[at].parent]?.frame === elements[at].frame) at = elements[at].parent;
      if (elements[at]?.set?.get(name).by === 'product') used.add(`${at} ${name}`);
    }
  }
  const list = [];
  for (const index of [...needed].sort((a, b) => a - b)) {
    const element = elements[index];
    if (!element.rendered) continue;
    for (const [name, property] of PROPERTIES) {
      const { by, value: declared } = element.set.get(name);
      if (by !== 'product' || declared === 'currentcolor') continue;
      if (!element.visible && !used.has(`${index} ${name}`)) continue;
      if (element.ownRound && property === 'corner radius') continue;
      const value = element.values[name];
      if (!value) continue;
      list.push({
        element: index, label: element.label, property, name, ...value,
        em: name === 'font-size' ? element.parentEm : element.em,
      });
    }
  }
  return list;
}

// ── The two sides ───────────────────────────────────────────────────────────

// Label an element so that a developer can find it.
async function label(page, elements) {
  const nouns = { button: 'button', link: 'link', field: 'field' };
  for (const element of elements) {
    if (!element.rendered) continue;
    if (element.control && element.visible) element.accessibleName = await page.accessibleName(element);
    const own = oneLine(element.accessibleName || (element.pieces ?? []).join(' ')).slice(0, 80);
    const place = element.control ? nouns[element.control]
      : `${element.tag}${element.id ? `#${element.id}` : (element.first && `.${element.first}`)}`;
    element.label = own ? `${place} "${own}"` : place;
  }
}

async function readMockup(session, spec, deadline) {
  const page = new Page(session, deadline);
  const side = { status: 'failed', error: '', attributes: null, window: null, product: null, capture: null, values: [], marks: [] };
  try {
    const root = await page.start();
    const { contextId } = await page.world(page.top);
    const host = await page.call(contextId, String(hostState));
    side.attributes = host.attributes;
    side.window = host.window;
    if (!host.product) throw new Error('the page shows no product window');
    side.product = { width: host.product.width, height: host.product.height };
    const inside = host.product.x >= 0 && host.product.y >= 0
      && host.product.x + host.product.width <= host.window.width
      && host.product.y + host.product.height <= host.window.height;
    if (!inside) throw new Error('the browser window is too small to show the whole product window');
    const frame = findProductFrame(root);
    if (!frame?.contentDocument || !frame.frameId) throw new Error('the product window has no page');
    const { elements } = page.collect(frame.contentDocument, frame.frameId);
    await page.settle(new Set([page.top, ...elements.map((element) => element.frame)]));
    await page.describe(elements);
    const values = new Map();
    for (const element of elements.filter(({ visible }) => visible)) {
      for (const [name, value] of Object.entries(element.values)) {
        const property = PROPERTIES.get(name);
        values.set(`${property} ${value.text}`, { property, ...value });
      }
    }
    side.values = [...values.values()];
    for (const element of elements.filter(({ visible, marked }) => visible && marked)) {
      const place = `${element.tag}${element.id && `#${element.id}`}`;
      side.marks.push(element.control
        ? { type: element.control, text: await page.accessibleName(element), place }
        : { type: 'text', text: element.text ?? element.pieces.join(' '), place });
    }
    side.capture = { file: spec.mockup_capture, ...await page.capture(spec.mockup_capture, host.product) };
    side.status = 'read';
  } catch (error) {
    side.error = oneLine(error?.message ?? error) || 'unknown failure';
  } finally {
    await page.stop();
  }
  return side;
}

function findProductFrame(root) {
  const stack = [root];
  while (stack.length > 0) {
    const node = stack.pop();
    if (node.localName === 'iframe') {
      const at = (node.attributes ?? []).indexOf('class');
      if (at >= 0 && node.attributes[at + 1].split(/\s+/).includes('mv-product')) return node;
    }
    stack.push(...(node.children ?? []));
  }
  return null;
}

async function readImplementation(session, spec, marks, deadline) {
  const page = new Page(session, deadline);
  const side = {
    status: 'failed', error: '', address: '', window: null, capture: null, values: [], texts: [], controls: [],
    left_out: [], frames: [], tokens: [], compared: false,
  };
  try {
    const root = await page.start();
    side.address = cleanAddress(root.documentURL ?? '');
    const { elements, foreign } = page.collect(root, page.top);
    await page.settle(new Set(elements.map((element) => element.frame)));
    const { contextId } = await page.world(page.top);
    side.window = await page.call(contextId, 'function () { return { width: innerWidth, height: innerHeight }; }');
    await page.describe(elements);
    await label(page, elements);

    // Texts and controls come from the whole page. Only texts that could equal
    // a marked one are listed.
    const longest = Math.max(0, ...marks.filter(({ type }) => type === 'text').map(({ text }) => text.length));
    const texts = new Set();
    for (const element of elements) {
      for (const text of [element.visible ? element.text : null, ...(element.pieces ?? [])]) {
        if (typeof text !== 'string' || longest === 0) continue;
        const joined = text.replace(/\s+/g, ' ').trim();
        if (joined && joined.length <= longest * 2) texts.add(joined);
      }
      if (element.visible && element.control) side.controls.push({ type: element.control, name: element.accessibleName });
    }
    side.texts = [...texts];

    // The parts left out cover what their selector matches and all inside it.
    const out = new Set();
    for (const { selector } of spec.leave_out) {
      const part = { selector, matched: 0, error: '' };
      side.left_out.push(part);
      try {
        for (const frameId of new Set(elements.map((element) => element.frame))) {
          const own = elements.map((element, index) => ({ element, index })).filter(({ element }) => element.frame === frameId);
          for (let start = 0; start < own.length; start += CHUNK) {
            const chunk = own.slice(start, start + CHUNK);
            const matches = await page.helper(frameId, 'matching',
              [{ value: selector }, ...chunk.map(({ element }) => ({ objectId: element.objectId }))]);
            chunk.forEach(({ index }, at) => {
              if (!matches[at]) return;
              part.matched += 1;
              out.add(index);
            });
          }
        }
      } catch (error) {
        if (!/not a valid selector/i.test(error?.message ?? '')) throw error;
        part.error = 'the browser does not accept this selector';
      }
    }
    elements.forEach((element, index) => { if (out.has(element.parent)) out.add(index); });

    side.values = (await readSetValues(page, elements)).filter((value) => !out.has(value.element));
    side.frames = foreign.filter(({ index }) => elements[index].visible).map(({ address }) => address);
    const sizes = [...new Set(side.values.map(({ em }) => em))];
    side.tokens = await page.helper(page.top, 'tokens', [{ value: spec.tokens.map(({ value }) => value) }, { value: sizes }]);
    side.compared = true;
    side.capture = { file: spec.implementation_capture, ...await page.capture(spec.implementation_capture, null) };
    side.status = 'read';
  } catch (error) {
    side.error = oneLine(error?.message ?? error) || 'unknown failure';
  } finally {
    await page.stop();
  }
  return side;
}

export async function readCase(casePath, { mockup, implementation }) {
  const spec = JSON.parse(await readFile(casePath, 'utf8'));
  if (spec.version !== VERSION || !spec.reading_file) throw new Error('not a case file of this version');
  const deadline = Date.now() + CASE_LIMIT_MS;
  const reading = { version: VERSION, case_id: spec.case_id, mockup: await readMockup(mockup, spec, deadline), implementation: null };
  if (implementation) {
    reading.implementation = await readImplementation(implementation, spec, reading.mockup.marks, deadline);
  }
  // Written in one step, so a reading that was cut short is a missing one.
  await writeFile(`${spec.reading_file}.part`, JSON.stringify(reading, null, 1));
  await rename(`${spec.reading_file}.part`, spec.reading_file);
  return reading;
}
