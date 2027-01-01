// A very small driver for a headless Chrome, over the DevTools protocol, with no package to
// install: Node's own WebSocket and child_process. Enough to open a page, run script in it, wait
// for something to be true, take a picture, and collect what the page complained about.

import { spawn } from 'node:child_process';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

const CANDIDATES = ['google-chrome', 'google-chrome-stable', 'chromium', 'chromium-browser'];

/** Starts Chrome and opens one tab. `binary` defaults to $CHROME or the first one found on PATH. */
export async function launch({ binary = process.env.CHROME } = {}) {
  const profile = await mkdtemp(path.join(os.tmpdir(), 'ampdent-chrome-'));
  const args = [
    '--headless=new', '--no-sandbox', '--disable-gpu', '--no-first-run', '--no-proxy-server',
    '--remote-debugging-port=0', `--user-data-dir=${profile}`, 'about:blank',
  ];
  let child;
  let endpoint;
  for (const name of binary ? [binary] : CANDIDATES) {
    try {
      child = spawn(name, args, { stdio: ['ignore', 'ignore', 'pipe'] });
      endpoint = await new Promise((resolve, reject) => {
        let seen = '';
        child.once('error', reject);
        child.once('exit', () => reject(new Error(`${name} exited`)));
        child.stderr.on('data', (chunk) => {
          seen += chunk;
          const found = seen.match(/DevTools listening on (ws:\/\/\S+)/);
          if (found) resolve(found[1]);
        });
      });
      break;
    } catch {
      child = undefined;
    }
  }
  if (!endpoint) {
    await rm(profile, { recursive: true, force: true });
    throw new Error('No Chrome found. Install Chrome or set CHROME to its path.');
  }

  const socket = new WebSocket(endpoint);
  await new Promise((resolve, reject) => {
    socket.addEventListener('open', resolve, { once: true });
    socket.addEventListener('error', reject, { once: true });
  });
  let nextId = 1;
  const waiting = new Map();
  const listeners = new Set();
  socket.addEventListener('message', (event) => {
    const message = JSON.parse(event.data);
    if (message.id && waiting.has(message.id)) {
      const { resolve, reject } = waiting.get(message.id);
      waiting.delete(message.id);
      if (message.error) reject(new Error(`${message.error.message}`));
      else resolve(message.result);
    } else if (message.method) {
      for (const listener of listeners) listener(message);
    }
  });
  const send = (method, params = {}, sessionId) =>
    new Promise((resolve, reject) => {
      const id = nextId++;
      waiting.set(id, { resolve, reject });
      socket.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
    });

  const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
  const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  const tab = (method, params) => send(method, params, sessionId);
  await tab('Page.enable');
  await tab('Runtime.enable');
  await tab('Log.enable');
  await tab('Emulation.setFocusEmulationEnabled', { enabled: true });

  /** What pages complained about: script errors, failed checks of the security policy, exceptions. */
  const complaints = [];
  listeners.add((message) => {
    if (message.sessionId !== sessionId) return;
    if (message.method === 'Log.entryAdded' && message.params.entry.level === 'error') {
      complaints.push(`${message.params.entry.text} ${message.params.entry.url ?? ''}`.trim());
    }
    if (message.method === 'Runtime.exceptionThrown') {
      complaints.push(message.params.exceptionDetails.exception?.description ?? message.params.exceptionDetails.text);
    }
    if (message.method === 'Runtime.consoleAPICalled' && message.params.type === 'error') {
      complaints.push(message.params.args.map((a) => a.value ?? a.description ?? '').join(' '));
    }
  });

  const page = {
    complaints,
    async size(width, height) {
      await tab('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 600 });
    },
    async goto(url) {
      const loaded = new Promise((resolve) => {
        const listener = (message) => {
          if (message.sessionId === sessionId && message.method === 'Page.loadEventFired') {
            listeners.delete(listener);
            resolve();
          }
        };
        listeners.add(listener);
      });
      await tab('Page.navigate', { url });
      await loaded;
    },
    /** Runs an expression in the page and returns its value (awaits a promise). */
    async run(expression) {
      const { result, exceptionDetails } = await tab('Runtime.evaluate', {
        expression, awaitPromise: true, returnByValue: true,
      });
      if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
      return result.value;
    },
    /** Waits until an expression is truthy in the page. */
    async until(expression, what = expression, timeoutMs = 5000) {
      const end = Date.now() + timeoutMs;
      for (;;) {
        if (await page.run(`Boolean(${expression})`)) return;
        if (Date.now() > end) throw new Error(`Timed out waiting for: ${what}`);
        await new Promise((resolve) => setTimeout(resolve, 25));
      }
    },
    async allowClipboard(origin) {
      await send('Browser.grantPermissions', { origin, permissions: ['clipboardReadWrite', 'clipboardSanitizedWrite'] });
    },
    /** Saves a PNG of the whole page, or of the window when `whole` is false. */
    async picture(file, { whole = true } = {}) {
      const params = { format: 'png' };
      if (whole) {
        const { cssContentSize } = await tab('Page.getLayoutMetrics');
        params.captureBeyondViewport = true;
        params.clip = { x: 0, y: 0, width: cssContentSize.width, height: cssContentSize.height, scale: 1 };
      }
      const { data } = await tab('Page.captureScreenshot', params);
      await writeFile(file, Buffer.from(data, 'base64'));
    },
    async close() {
      socket.close();
      child.kill('SIGKILL');
      await new Promise((resolve) => child.once('exit', resolve));
      await rm(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
    },
  };
  return page;
}
