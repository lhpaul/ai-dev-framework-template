// cases.mjs — the cases of test-mockup-conformance-browser.sh (#2216).
//
//   node cases.mjs <chrome> <scripts folder> <scaffold folder> <work folder> <bash>
//
// It serves the fixture application and copies of the scaffold's example
// mockup on 127.0.0.1, and runs `prepare`, the reader and `report` on them.
// Each variant is the fixture page with one change; cases share one browser.
import { execFileSync, spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { dirname, extname, join, normalize } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { launch } from './driver.mjs';

const [chrome, tools, scaffold, work, bash] = process.argv.slice(2);
const { readCase } = await import(pathToFileURL(join(tools, 'mockup-conformance-read.mjs')));
const app = readFileSync(join(dirname(fileURLToPath(import.meta.url)), 'app.html'), 'utf8');

let passed = 0;
const failed = [];
function check(name, actual, expected = true) {
  if (JSON.stringify(actual) === JSON.stringify(expected)) {
    passed += 1;
    console.log(`ok ${name}`);
  } else {
    failed.push(name);
    console.log(`FAIL ${name}: expected ${JSON.stringify(expected)}, found ${JSON.stringify(actual)}`);
  }
}

// ── The artifact repository ─────────────────────────────────────────────────

const repo = join(work, 'artifacts');
const mockups = join(repo, 'design/mockups');
cpSync(scaffold, repo, { recursive: true });
const edit = (file, ...changes) => {
  let text = readFileSync(file, 'utf8');
  for (const [from, to] of changes) {
    if (!text.includes(from)) throw new Error(`${file} has no ${from}`);
    text = text.replace(from, () => to);
  }
  writeFileSync(file, text);
};
// `own` declares no viewport, shows a list only the browser styles, and gives a
// token's property another value on the page than the token file does.
cpSync(join(mockups, 'example-app'), join(mockups, 'own'), { recursive: true });
edit(join(mockups, 'own/mockup-manifest.js'), [/"viewports": \[[^\]]*\],/.exec(
  readFileSync(join(mockups, 'own/mockup-manifest.js'), 'utf8'))[0], '']);
const tokens = [['"color": {', '"color": { "link": "#0000ff", "brand": "var(--color-link)",']];
edit(join(repo, 'design/tokens.json'), ...tokens);
for (const name of ['example-app', 'own']) {
  edit(join(mockups, name, 'index.html'), [':root {', ':root { --color-link: #0000ff; --color-brand: var(--color-link);']);
}
edit(join(mockups, 'own/index.html'),
  ['<h1 data-mockup-key>Sign in</h1>', '<h1 data-mockup-key>Sign in</h1><ul><li>Note</li></ul>'],
  ['</style>', 'html[lang] { --color-link: #ff0000; }</style>']);
writeFileSync(join(repo, '.ai-dev-workflow.yaml'), 'version: 1\ndesign:\n  home: knowledge\n  kind: design-intent\n');
writeFileSync(join(repo, 'run.smoke-test.md'), '# Runbook\n');
const git = (...args) => execFileSync('git', ['-C', repo, '-c', 'user.name=Test', '-c', 'user.email=test@example.test',
  '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', ...args], { stdio: ['ignore', 'pipe', 'inherit'] });
git('init', '-q');
git('add', '-A');
git('commit', '-qm', 'base');

// ── The server ──────────────────────────────────────────────────────────────

const variants = new Map();
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml' };
const server = createServer((request, response) => {
  const url = new URL(request.url, 'http://x');
  const send = (status, type, body) => {
    response.writeHead(status, { 'content-type': `${type}; charset=utf-8`, 'cache-control': 'no-store' });
    response.end(body);
  };
  const variant = /^\/app\/([\w-]+)\/(.*)$/.exec(url.pathname);
  if (variant && variants.has(variant[1])) {
    const { style = '', body = '', change = (text) => text } = variants.get(variant[1]);
    if (variant[2] === 'sign-in') {
      send(200, 'text/html', change(app.replace('/*STYLE*/', () => style).replace('<!--BODY-->', () => body)));
    } else if (variant[2] === 'broken') send(500, 'text/html', '<h1>Internal error</h1>');
    else send(404, 'text/html', '<h1>Page not found</h1>');
    return;
  }
  if (url.pathname === '/inner') {
    send(200, 'text/html', '<body style="margin:0"><p style="margin:0;padding:23px">Inner</p>');
    return;
  }
  if (url.pathname === '/other.css') {
    response.setHeader('access-control-allow-origin', 'null');
    send(200, 'text/css', '.linked { padding-top: 29px; }');
    return;
  }
  const file = join(repo, normalize(url.pathname));
  if (file.startsWith(join(repo, 'design')) && existsSync(file) && types[extname(file)]) {
    send(200, types[extname(file)], readFileSync(file));
  } else send(404, 'text/plain', 'none');
});
await new Promise((resolve) => { server.listen(0, '127.0.0.1', resolve); });
const { port } = server.address();
const origin = `http://127.0.0.1:${port}`;
const elsewhere = `http://localhost:${port}`;

// ── Running the check ───────────────────────────────────────────────────────

const step = (changes = {}) => ({
  mockup: 'mockups/example-app', screen: 'sign-in', state: 'invalid', route: null, application: null,
  instructions: 'Send the empty form', visible_sign: 'Enter a valid email address.', test_user_named: false,
  leave_out: [], not_web_application: false, ...changes,
});
let runs = 0;
function helper(...args) {
  const done = spawnSync(bash, [join(tools, 'mockup-conformance.sh'), ...args], { encoding: 'utf8' });
  if (done.status === 2) throw new Error(done.stderr);
  return done;
}
function prepare(declarations, applications) {
  runs += 1;
  const out = join(work, `run-${runs}`);
  const file = join(work, `request-${runs}.json`);
  writeFileSync(file, JSON.stringify({
    implementation_commit: 'b'.repeat(40), runbook: 'run.smoke-test.md', provider: 'playwright_cli',
    provider_available: true, applications, declarations,
  }));
  helper('prepare', '--request', file, '--repo-root', repo, '--out', out);
  return { out, cases: JSON.parse(readFileSync(join(out, 'run.json'), 'utf8')).cases };
}
const casePath = (out, name) => join(out, 'cases', `${name}.json`);
const readJson = (file) => JSON.parse(readFileSync(file, 'utf8'));
const report = (out) => ({ text: helper('report', '--out', out).stdout, results: readJson(join(out, 'results.json')) });
const reached = (spec, outcome = { outcome: 'reached', detail: '' }) => writeFileSync(spec.outcome_file, JSON.stringify(outcome));

const browser = await launch(chrome, join(work, 'profile'));
async function openMockup(spec, size = spec.mockup_window) {
  const page = await browser.open(`${origin}/${spec.mockup_address}`, size);
  await page.waitFor(`document.body?.dataset.mockupReady === '1'`, 'the mockup');
  return page;
}
async function openInvalid(address, size) {
  const page = await browser.open(address, size);
  await page.evaluate(`document.querySelector('form').requestSubmit()`);
  await page.waitFor(`!document.querySelector('.error').hidden`, 'the visible sign');
  return page;
}

// One prepared case serves every variant: only the application differs.
const shared = prepare([step({ leave_out: [{ selector: '.chat', reason: 'third party', declared_change: false }] })],
  [{ name: 'web', address: `${origin}/app/base`, reason: null }]);
const mobile = shared.cases[1];
const mockupPage = await openMockup(readJson(casePath(shared.out, mobile)));

async function variant(name, content, { selector = '.chat', before = async () => {}, mockup = mockupPage } = {}) {
  variants.set(name, content);
  const out = join(work, `variant-${name}`);
  cpSync(shared.out, out, { recursive: true });
  const move = (value) => JSON.parse(JSON.stringify(value).split(shared.out).join(out).split('/app/base/').join(`/app/${name}/`));
  const run = readJson(join(out, 'run.json'));
  writeFileSync(join(out, 'run.json'), JSON.stringify({ ...run, cases: [mobile] }));
  const spec = move(readJson(casePath(out, mobile)));
  spec.leave_out[0].selector = selector;
  spec.declaration.leave_out[0].selector = selector;
  writeFileSync(casePath(out, mobile), JSON.stringify(spec));
  const page = await openInvalid(spec.implementation_address, spec.implementation_window);
  await before(page, spec);
  reached(spec);
  const reading = await readCase(casePath(out, mobile), { mockup, implementation: page });
  const { results: [result], text } = report(out);
  return { ...result, reading, page, spec, text };
}
async function expectCase(name, content, row, findings, options = {}) {
  const found = await variant(name, content, options);
  check(name, [found.row, found.findings], [row, findings]);
  if (options.observes) {
    check(`${name}: observations`, options.observes.filter((text) => !found.observations.includes(text)), []);
  }
  if (!options.keep) await found.page.close();
  return found;
}
const miss = (label, value) => `${label}, ${value} matches no token`;

try {
  check('the example manifest conforms', spawnSync(bash, [join(tools, 'mockup-manifest-verify.sh'), 'manifest',
    join(scaffold, 'design/mockups/example-app/mockup-manifest.js')]).status, 0);

  // ── Captures, and nothing changed on either page (AC1) ────────────────────
  const snapshot = `document.documentElement.outerHTML + document.styleSheets.length + document.adoptedStyleSheets.length`;
  const before = {};
  const base = await expectCase('base', {}, 13, [], {
    keep: true,
    before: async (page) => {
      before.page = await page.evaluate(snapshot);
      before.mockup = await mockupPage.evaluate(snapshot);
    },
  });
  check('the reader changes neither page', [await base.page.evaluate(snapshot) === before.page,
    await mockupPage.evaluate(snapshot) === before.mockup], [true, true]);
  check('the captures are a pair', [base.reading.mockup.capture, base.reading.implementation.capture]
    .map(({ width, height }) => [width, height]), [[393, 852], [393, 852]]);
  check('the marks of the state', base.reading.mockup.marks.map(({ type, text }) => `${type} ${text}`),
    ['text Sign in', 'text Email', 'field Email', 'text Enter a valid email address.', 'button Continue']);
  await base.page.close();

  // ── Every property of BR7, each side by itself (AC2) ──────────────────────
  await expectCase('properties', {
    style: `.a { color: #123456 } .b { background: #234567 } .c { border-left: 1px solid #345678 }
      .d { font-family: Georgia, serif } .e { font-size: 17px } .f { padding-right: 11px } .g { margin-top: 13px }
      .h { display: grid; row-gap: 5px } .i { border-top-left-radius: 7px }`,
    body: '<div class="a">A</div><div class="b">B</div><div class="c">C</div><div class="d">D</div><div class="e">E</div>'
      + '<div class="f">F</div><div class="g">G</div><div class="h">H</div><div class="i">I</div>',
  }, 12, [
    miss('div.a "A"', 'text color #123456'), miss('div.b "B"', 'background #234567'),
    miss('div.c "C"', 'border color (left) #345678'), miss('div.d "D"', 'font family Georgia, serif'),
    miss('div.e "E"', 'font size 17px'), miss('div.f "F"', 'padding (right) 11px'),
    miss('div.g "G"', 'margin (top) 13px'), miss('div.h "H"', 'gap (row) 5px'),
    miss('div.i "I"', 'corner radius (top left) 7px'),
  ]);

  // ── What BR8 leaves out (AC4) ─────────────────────────────────────────────
  const excluded = await expectCase('exclusions', {
    style: `.zero { padding: 0; background: transparent; border-radius: 0 } .auto { width: 50%; margin: 0 auto; padding-left: 10% }
      .noborder { border-color: #987654 } .gone, .gone * { color: #987654; padding: 3px } .chat { padding: 3px } .chat b { color: #987654 }
      .clip { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); color: #987654 }
      .mark::before { content: "x"; color: #987654 } iframe { border: 0; width: 100px; height: 60px }`,
    body: `<ul><li>Default</li></ul><h4>Default</h4><div class="zero auto">Auto</div><div class="noborder">None</div>
      <div class="gone" style="display:none"><b>1</b></div><div class="gone" style="visibility:hidden">2</div>
      <div class="gone" style="opacity:0"><b>3</b></div><div class="gone" style="height:0;padding:0;overflow:hidden"><b>4</b></div>
      <span class="clip">5</span><div class="mark">M</div><div class="chat">Chat <b>now</b></div>
      <iframe src="${elsewhere}/inner"></iframe>`,
  }, 13, []);
  check('content of another site is listed', excluded.left_out, ['.chat (third party)', `content of another site: ${elsewhere}/inner`]);
  // The browser forces its own radius on a radio button, not on one the page draws.
  const radio = (style) => ({ style: `input { border-radius: 4px } ${style}`, body: '<input type="radio" class="r" aria-label="Pick">' });
  await expectCase('own-radio', radio(''), 13, []);
  await expectCase('drawn-radio', radio('.r { appearance: none; border-radius: 7px }'), 12,
    ['top left', 'top right', 'bottom right', 'bottom left'].map((corner) => miss('field "Pick"', `corner radius (${corner}) 7px`)));
  await expectCase('inherited', {
    style: '.box { color: #123456 } .box p { margin: 0 }', body: '<div class="box"><p>One</p><p>Two</p></div>',
  }, 12, [miss('div.box', 'text color #123456')]);
  await expectCase('contents', {
    style: '.box { display: contents; color: #123456 } .unused { display: contents; font-size: 19px } .unused b { font-size: 16px }',
    body: '<div class="box"><span>One</span></div><div class="unused"><b>Two</b></div>',
  }, 12, [miss('div.box', 'text color #123456')]);
  await expectCase('page', { style: 'html { background: #abcdef } body { background: none }' }, 12,
    [miss('html', 'background #abcdef')]);

  // ── Who sets a value ──────────────────────────────────────────────────────
  await expectCase('origins', {
    style: `:root { --gone: 9px } .short { padding: var(--gone) 8px 8px } .first { margin-left: 10px !important } .first { margin-left: 8px }
      @layer low, high; @layer low { .layer { padding-left: 11px } } @layer high { .layer { padding-left: revert-layer } }`,
    body: `<div class="short">S</div><div class="first">F</div><div class="layer">L</div>
      <table bgcolor="#123456"><tr><td style="padding:0">T</td></tr></table><div class="linked">X</div>
      <link rel="stylesheet" href="${elsewhere}/other.css">`,
  }, 12, [
    miss('div.short "S"', 'padding (top) 9px'), miss('div.first "F"', 'margin (left) 10px'),
    miss('div.layer "L"', 'padding (left) 11px'), miss('table', 'background #123456'),
    miss('div.linked "X"', 'padding (top) 29px'),
  ]);
  await expectCase('logical', {
    style: `.i { padding-inline: 9px 8px } .m { margin-block-start: 11px } .c { border: 1px solid; border-inline-end-color: #123456 }
      .r { border-start-start-radius: 7px } .both { padding-inline-start: 13px; padding-left: 8px }
      .late { padding-left: 13px; padding-inline-start: 8px }`,
    body: `<div class="i">1</div><div class="m">2</div><div class="c">3</div><div class="r">4</div><div class="both">5</div><div class="late">6</div>
      <section dir="rtl"><div class="i">7</div><div class="c">8</div><div class="r">9</div></section>`,
  }, 12, [
    miss('div.i "1"', 'padding (left) 9px'), miss('div.m "2"', 'margin (top) 11px'),
    miss('div.c "3"', 'border color (right) #123456'), miss('div.r "4"', 'corner radius (top left) 7px'),
    miss('div.i "7"', 'padding (right) 9px'), miss('div.c "8"', 'border color (left) #123456'),
    miss('div.r "9"', 'corner radius (top right) 7px'),
  ]);
  await expectCase('keywords', {
    style: `.all { padding: 3px; all: initial; padding-left: 9px } .inherit { color: #123456; color: inherit } .unset { font-size: 19px; font-size: unset }
      .revert { margin-top: 5px; margin-top: revert } .current { border: 1px solid currentcolor }`,
    body: '<div class="all">1</div><div class="inherit">2</div><div class="unset">3</div><div class="revert">4</div><div class="current">5</div>',
  }, 12, [miss('div.all "1"', 'padding (left) 9px')]);

  // ── Meaning, not notation (AC5) ───────────────────────────────────────────
  await expectCase('notation', {
    style: `.a { color: #2A5BD7 } .b { color: rgb(42 91 215) } .c { color: hsl(223.0058 68.3794% 50.3922%) } .d { color: oklch(0.515568 0.197975 264.1786) }
      .e { font-size: 1.5em } .f { padding: 0.25rem } .g { font-family: "SYSTEM-UI" } .h { color: rgb(42 91 215 / 50%) }`,
    body: 'abcdefgh'.split('').map((letter) => `<div class="${letter}">${letter}</div>`).join(''),
  }, 12, [miss('div.h "h"', 'text color rgba(42, 91, 215, 0.5)')]);

  // ── Values the mockup uses (AC3) ──────────────────────────────────────────
  await expectCase('mockup-values', {
    style: '.a { padding-top: 72px } .b { margin-top: 72px }', body: '<div class="a">A</div><div class="b">B</div>',
  }, 12, [miss('div.b "B"', 'margin (top) 72px')], {
    observes: ['div.a "A", padding (top) 72px matches no token; the mockup uses it'],
  });

  // ── Marked texts and controls (AC6) ───────────────────────────────────────
  const lost = (type, name) => (type === 'text' ? `text "${name}" is marked in the mockup and not visible`
    : `${type} "${name}" is marked in the mockup and no visible ${type} has that name`);
  const swap = (from, to) => ({ change: (text) => text.replace(from, to) });
  await expectCase('no-button', swap('<button>Continue</button>', '<a href="#">Continue</a>'), 12, [lost('button', 'Continue')]);
  await expectCase('changed-button', swap('>Continue<', '>Continue now<'), 12, [lost('button', 'Continue')]);
  await expectCase('hidden-button', { style: 'button { visibility: hidden }' }, 12, [lost('button', 'Continue')]);
  await expectCase('changed-text', swap('<h1>Sign in</h1>', '<h1>Sign in here</h1>'), 12, [lost('text', 'Sign in')]);
  await expectCase('no-label', swap('<label for="email">Email</label>', ''), 12, [lost('text', 'Email'), lost('field', 'Email')]);
  await expectCase('same-text', {
    style: 'button { text-transform: uppercase }',
    ...swap('<h1>Sign in</h1>', '<h1 style="display:none">Sign in</h1><h1>SIGN&nbsp;\n <b>in</b></h1>'),
  }, 13, []);
  // Text nobody can see does not count, whatever visible element holds it.
  const hides = {
    transparent: 'opacity: 0', clipped: 'position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0, 0, 0, 0)',
    'off-page': 'position: absolute; left: -9999px', flat: 'display: block; height: 0; overflow: hidden',
  };
  for (const [name, hide] of Object.entries(hides)) {
    await expectCase(`text-${name}`, swap('<h1>Sign in</h1>', `<h1 style="width: 60px; height: 40px"><span style="${hide}">Sign in</span></h1>`),
      12, [lost('text', 'Sign in')]);
  }
  await expectCase('text-indent', swap('<h1>Sign in</h1>', '<h1 style="text-indent: -9999px">Sign in</h1>'), 12, [lost('text', 'Sign in')]);
  await expectCase('text-with-hidden-part', swap('<h1>Sign in</h1>', `<h1>Sign<br><i>in</i><span style="${hides.clipped}"> to the shop</span></h1>`), 13, []);
  const title = (html, more = {}) => ({ ...swap('<h1>Sign in</h1>', html), ...more });
  const below = '<h1 style="position:absolute;top:3000px">Sign in</h1>';
  // A popover stands in for the modal: a real one also makes the page inert.
  const notice = '<div id="notice" popover="manual">Notice</div><script>document.querySelector("#notice").showPopover();</script>';
  const unseen = {
    'closed-details': title('<details><summary>More</summary>Sign in</details>'),
    'closed-details-element': title('<details><summary>More</summary><p>Sign in</p></details>'),
    'until-found': title('<div hidden="until-found" style="width:90px;height:40px">Sign in</div>'),
    'content-hidden': title('<div style="content-visibility:hidden;width:90px;height:40px">Sign in</div>'),
    'content-hidden-contents': title('<div style="content-visibility:hidden;width:90px;height:40px"><span style="display:contents">Sign in</span></div>'),
    'indented-out': title('<h1 style="text-indent:100%;white-space:nowrap;overflow:hidden">Sign in</h1>'),
    'pushed-out': title('<div style="height:20px;overflow:hidden"><br>Sign in</div>'),
    'cut-by-border-box': title('<div style="height:0;border:8px solid;overflow:hidden">Sign in</div>'),
    'right-to-left': title('<h1 style="position:absolute;right:-9999px">Sign in</h1>', { style: 'html { direction: rtl }' }),
    'right-to-left-body': title('<h1 style="position:absolute;right:-9999px">Sign in</h1>', { style: 'body { direction: rtl }' }),
    'closed-drawer': title('<div style="position:fixed;top:0;left:100%;width:200px">Sign in</div>'),
    'before-scroller': title('<div style="overflow:auto;position:relative;height:60px"><p style="position:absolute;top:-500px">Sign in</p></div>'),
    'cut-around-scroller': title('<div style="height:0;overflow:hidden"><div style="overflow:auto;height:60px">Sign in</div></div>'),
    'no-colour': title('<h1 style="color:transparent">Sign in</h1>'),
    'below-fixed-page': title(below, { style: 'html { overflow: hidden }' }),
    'below-clipped-page': title(below, { style: 'html { overflow-y: clip }' }),
    'below-fixed-body': title(below, { style: 'body { overflow: hidden }' }),
    // Known limit: the page behind a modal that locks scrolling is judged as locked.
    'below-locked-by-modal': title(below + notice, { style: 'body:has(:popover-open) { overflow: hidden }' }),
  };
  for (const [name, page] of Object.entries(unseen)) await expectCase(`unseen-${name}`, page, 12, [lost('text', 'Sign in')]);
  const scrolled = (style, more = '') => title(`<div id="pane" style="height:60px;overflow:auto;${style}"><h1>Sign in</h1><div style="height:900px;flex:none"></div>${more}</div>
    <script>document.querySelector('#pane').scrollTop = 300;</script>`);
  const seen = {
    'open-details': title('<details open><summary>More</summary>Sign in</details>'),
    'scrolled-up': scrolled(''),
    'scrolled-app': title('<main id="pane" style="overflow:auto;height:80px"><h1>Sign in</h1><div style="height:3000px"></div></main><script>document.querySelector("#pane").scrollTop = 1500;</script>',
      { style: 'html, body { height: 100%; overflow: hidden }' }),
    'scrolled-body': title('<h1>Sign in</h1><div style="height:3000px"></div><script>document.body.scrollTop = 1500;</script>',
      { style: 'html { height: 100%; overflow: hidden } body { height: 100%; overflow: auto }' }),
    'below-page': title(below),
    'below-page-cut-sideways': title(below, { style: 'html { overflow-x: hidden }' }),
    'behind-modal': title(below + notice),
    'in-fixed-page': title('<h1>Sign in</h1>', { style: 'html { overflow: hidden }' }),
    'below-in-scroller': title('<div style="height:60px;overflow:auto"><div style="height:900px"></div><h1>Sign in</h1></div>'),
    'newest-first': title('<div style="height:60px;overflow:auto;display:flex;flex-direction:column-reverse"><div style="height:900px;flex:none"></div><h1>Sign in</h1></div>'),
    'right-to-left': title('<h1 style="position:absolute;left:-300px;width:200px">Sign in</h1>', { style: 'html { direction: rtl }' }),
    'escapes-cut': title('<div style="height:0;overflow:hidden"><h1 style="position:absolute">Sign in</h1></div>'),
    'popover': title('<div style="height:0;overflow:hidden;transform:translate(0)"><div popover>Sign in</div></div><script>document.querySelector("[popover]").showPopover();</script>'),
    'flat-holder': title('<div style="height:0">Sign in</div>'),
    'shortened': title('<h1 style="width:50px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">Sign in</h1>'),
    'gradient': title('<h1 style="color:transparent;background:linear-gradient(#1b1f24,#1b1f24);background-clip:text">Sign in</h1>'),
    'slotted': title('<div id="host">Sign in</div><script>document.querySelector("#host").attachShadow({ mode: "open" }).innerHTML = "<p><slot></slot></p>";</script>'),
  };
  for (const [name, page] of Object.entries(seen)) await expectCase(`seen-${name}`, page, 13, []);
  await expectCase('scrolled-button', swap('<button>Continue</button>', `<div id="pane" style="height:60px;overflow:auto"><button>Continue</button><div style="height:900px"></div></div>
    <script>document.querySelector('#pane').scrollTop = 300;</script>`), 13, []);
  await expectCase('button-below-page', swap('<button>Continue</button>', '<div style="height:3000px"></div><button>Continue</button>'),
    13, []);
  await expectCase('button-below-fixed-page', {
    style: 'html { overflow: hidden }', ...swap('<button>Continue</button>', '<div style="height:3000px"></div><button>Continue</button>'),
  }, 12, [lost('button', 'Continue')]);
  // Fields named like a property of their form do not confuse the reader.
  await expectCase('named-fields', {
    style: '.f { padding-left: 11px }',
    body: `<form class="f" id="own">${['id', 'matches', 'parentElement', 'childNodes', 'localName', 'getAttribute', 'checkVisibility']
      .map((name) => `<input type="hidden" name="${name}">`).join('')}F</form>`,
  }, 12, [miss('form#own "F"', 'padding (left) 11px')]);
  await expectCase('moved', {
    ...swap('<h1>Sign in</h1>', ''), body: '<div class="chat"><h1>Sign in</h1></div>',
  }, 13, []);

  // ── Frames and shadow roots ───────────────────────────────────────────────
  const nested = await expectCase('nested', {
    style: 'iframe { border: 0 }',
    body: `<iframe src="/inner"></iframe><div id="host"></div><script>
      document.querySelector('#host').attachShadow({ mode: 'closed' }).innerHTML = '<p style="margin:0;padding-left:21px">Deep</p>';
      </script>`,
  }, 12, ['top', 'right', 'bottom', 'left'].map((side) => miss('p "Inner"', `padding (${side}) 23px`))
    .concat(miss('p "Deep"', 'padding (left) 21px')));
  check('a frame of the same origin is not left out', nested.left_out, ['.chat (third party)']);

  // ── Privacy ───────────────────────────────────────────────────────────────
  const typed = await expectCase('typed', { body: '<textarea></textarea><div contenteditable></div>' }, 13, [], {
    before: (page) => page.evaluate(`document.querySelector('#email').value = 'typed-secret';
      document.querySelector('textarea').value = 'typed-secret';
      document.querySelector('[contenteditable]').textContent = 'typed-secret'; true`),
  });
  check('a typed value is never read', JSON.stringify(typed.reading).includes('typed-secret'), false);

  // ── Settling and failures (AC14) ──────────────────────────────────────────
  const move = 'from { padding-left: 11px } to { padding-left: 8px }';
  await expectCase('settles', {
    style: `@keyframes in { ${move} } @keyframes on { to { opacity: .9 } } .a { padding-left: 8px; animation: in 1.5s } .b { animation: on 1s infinite }`,
    body: '<div class="a">A</div><div class="b">B</div>',
  }, 13, []);
  const slow = await expectCase('never-settles', {
    style: `@keyframes in { ${move} } .a { animation: in 90s }`, body: '<div class="a">A</div>',
  }, 11, []);
  check('the limit is named', slow.reason.includes('did not settle within 5 seconds'));
  await expectCase('refused-selector', {}, 11, [], { selector: 'div[' });
  await expectCase('no-match', {}, 13, [], { observes: ['the part left out .chat matches nothing on the page'] });
  await expectCase('other-size', {}, 11, [], { before: (page) => page.resize({ width: 400, height: 852 }) });
  await expectCase('closed-page', {}, 11, [], { before: (page) => page.close(), keep: true });
  await expectCase('new-answer', {}, 11, [], {
    before: async (page) => {
      const { send } = page;
      page.send = async (method, params) => {
        const answer = await send(method, params);
        if (method === 'CSS.getMatchedStylesForNode') answer.matchedCSSRules.forEach(({ rule }) => { rule.origin = 'new'; });
        return answer;
      };
    },
  });

  // ── The mockup is not in the declared state (AC10) ────────────────────────
  const wrong = readJson(casePath(shared.out, mobile));
  const other = await openMockup({ ...wrong, mockup_address: wrong.mockup_address.replace('state=invalid', 'state=nope') });
  await expectCase('wrong-mockup', {}, 7, [], { mockup: other });
  await other.close();

  // ── No declared viewport, a browser default and a token by reference ──────
  variants.set('own', {
    style: '.a { padding-left: 40px } .b { margin-left: 40px } .c { color: #0000ff } .d { color: #ff0000 }',
    body: '<div class="a">A</div><div class="b">B</div><div class="c">C</div><div class="d">D</div>',
  });
  const own = prepare([step({ mockup: 'mockups/own' })], [{ name: 'web', address: `${origin}/app/own`, reason: null }]);
  const ownCase = readJson(casePath(own.out, own.cases[0]));
  const ownMockup = await openMockup(ownCase, { width: 1100, height: 800 });
  const size = await ownMockup.evaluate(`(({ width, height }) => ({ width, height }))(document.querySelector('iframe.mv-product').getBoundingClientRect())`);
  check('the browser bar is not part of the product window', size, { width: 1100, height: 764 });
  const ownPage = await openInvalid(ownCase.implementation_address, size);
  reached(ownCase);
  await readCase(casePath(own.out, own.cases[0]), { mockup: ownMockup, implementation: ownPage });
  const [ownResult] = report(own.out).results;
  check('no declared viewport', [ownResult.row, ownResult.findings],
    [12, [miss('div.b "B"', 'margin (left) 40px'), miss('div.d "D"', 'text color #ff0000')]]);
  check('a browser default of the mockup is used', ownResult.observations.includes(
    'div.a "A", padding (left) 40px matches no token; the mockup uses it'));

  // ── Two applications, a missing route and an error page (AC9, AC10, AC12) ─
  variants.set('web', {});
  variants.set('admin', { style: 'button { background: #3366ff }' });
  const pair = prepare([
    step({ application: 'admin' }),
    step({ state: 'filled', application: 'web', route: '/missing' }),
    step({ screen: 'home', state: null, application: 'web', route: '/broken', instructions: null, visible_sign: null }),
    step({ screen: 'account', state: null, application: 'gone', instructions: null, visible_sign: null }),
  ], [{ name: 'web', address: `${origin}/app/web`, reason: null }, { name: 'admin', address: `${origin}/app/admin/`, reason: null },
    { name: 'gone', address: null, reason: 'no preview' }]);
  for (const name of pair.cases.filter((id) => id.endsWith('mobile'))) {
    const spec = readJson(casePath(pair.out, name));
    const mockup = await openMockup(spec);
    let implementation = null;
    if (spec.implementation_address) {
      const open = name.includes('invalid') ? openInvalid : browser.open;
      implementation = await open(spec.implementation_address, spec.implementation_window);
      const heading = await implementation.evaluate(`document.querySelector('h1').textContent`);
      const outcomes = { 'Page not found': 'route_not_found', 'Internal error': 'application_error' };
      reached(spec, outcomes[heading] ? { outcome: outcomes[heading], detail: heading } : undefined);
    }
    await readCase(casePath(pair.out, name), { mockup, implementation });
    await Promise.all([mockup, implementation].filter(Boolean).map((page) => page.close()));
  }
  const both = report(pair.out);
  check('two applications: one result each', both.results.filter(({ case_id: id }) => id.endsWith('mobile')).map(({ row }) => row), [12, 9, 10, 8]);
  check('two applications: the finding is the named one’s', both.results[1].findings, [miss('button "Continue"', 'background #3366ff')]);
  check('two applications: every address is reported',
    both.text.includes(`application \`${origin}/app/web\`, application \`${origin}/app/admin/\`, application not running (no preview)`));
  check('a case nobody opened is never Conforms', both.results[0].row, 11);
} catch (error) {
  failed.push('run');
  console.log(`FAIL run: ${error.stack}`);
} finally {
  await browser.close();
  server.close();
  server.closeAllConnections();
}
console.log(`PASS: ${passed}`);
console.log(`FAIL: ${failed.length}`);
process.exitCode = failed.length > 0 ? 1 : 0;
