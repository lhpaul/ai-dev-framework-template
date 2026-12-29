// driver.mjs — a small developer-tools driver for
// test-mockup-conformance-browser.sh (#2216). It starts headless Chrome and
// talks to it over a pipe, so the suite installs nothing. A page exposes the
// same send(method, params) the reader takes from Playwright's CDP session.
import { spawn } from 'node:child_process';

const COMMAND_TIMEOUT_MS = 70000;

export async function launch(chromePath, profile) {
  const flags = ['--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check',
    '--disable-extensions', '--hide-scrollbars', `--user-data-dir=${profile}`, '--remote-debugging-pipe'];
  if (typeof process.geteuid === 'function' && process.geteuid() === 0) flags.push('--no-sandbox');
  const child = spawn(chromePath, [...flags, 'about:blank'], { stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe'] });
  const pending = new Map();
  let nextId = 1;
  let closed = null;
  let buffered = '';

  const failAll = (error) => {
    closed = error;
    for (const { reject, timer } of pending.values()) {
      clearTimeout(timer);
      reject(error);
    }
    pending.clear();
  };
  child.on('error', (error) => failAll(error));
  child.on('exit', () => failAll(new Error('Chrome ended')));
  child.stdio[3].on('error', () => {});
  child.stdio[4].setEncoding('utf8');
  child.stdio[4].on('data', (chunk) => {
    buffered += chunk;
    for (let end = buffered.indexOf('\0'); end >= 0; end = buffered.indexOf('\0')) {
      const message = JSON.parse(buffered.slice(0, end));
      buffered = buffered.slice(end + 1);
      const waiter = pending.get(message.id);
      if (!waiter) continue;
      pending.delete(message.id);
      clearTimeout(waiter.timer);
      if (message.error) waiter.reject(new Error(`${waiter.method}: ${message.error.message}`));
      else waiter.resolve(message.result);
    }
  });

  const command = (sessionId, method, params = {}) => new Promise((resolve, reject) => {
    if (closed) {
      reject(closed);
      return;
    }
    const id = nextId;
    nextId += 1;
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error(`${method}: no answer`));
    }, COMMAND_TIMEOUT_MS);
    pending.set(id, { resolve, reject, timer, method });
    child.stdio[3].write(`${JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) })}\0`);
  });

  return {
    async open(url, size) {
      const { targetId } = await command(null, 'Target.createTarget', { url: 'about:blank' });
      const { sessionId } = await command(null, 'Target.attachToTarget', { targetId, flatten: true });
      const page = {
        send: (method, params) => command(sessionId, method, params),
        async evaluate(expression) {
          const { result, exceptionDetails } = await page.send('Runtime.evaluate',
            { expression, awaitPromise: true, returnByValue: true, userGesture: true });
          if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
          return result.value;
        },
        async waitFor(expression, label = expression, limit = 15000) {
          const end = Date.now() + limit;
          for (;;) {
            let value = false;
            try {
              value = await page.evaluate(expression);
            } catch { /* the page is still navigating */ }
            if (value) return value;
            if (Date.now() > end) throw new Error(`timed out waiting for ${label}`);
            await new Promise((resolve) => { setTimeout(resolve, 25); });
          }
        },
        resize: ({ width, height }) => page.send('Emulation.setDeviceMetricsOverride',
          { width, height, deviceScaleFactor: 1, mobile: false }),
        close: () => command(null, 'Target.closeTarget', { targetId }),
      };
      await page.resize(size);
      await page.send('Page.enable');
      await page.send('Page.navigate', { url });
      await page.waitFor(`location.href !== 'about:blank' && document.readyState === 'complete'`, `${url} to load`);
      return page;
    },
    async close() {
      const ended = new Promise((resolve) => { child.once('exit', resolve); });
      if (closed) return;
      command(null, 'Browser.close').catch(() => {});
      const timer = setTimeout(() => child.kill('SIGKILL'), 5000);
      await ended;
      clearTimeout(timer);
    },
  };
}
