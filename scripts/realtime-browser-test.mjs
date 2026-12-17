import { writeEditorCss } from './editor-css.mjs';
import { changeAccountLanguage } from './browser-account-preferences.mjs';
import { syntaxAssets } from './syntax-assets.mjs';
import { shellAssets } from './shell-assets.mjs';
import { chooseBlockType } from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, mkdtemp, copyFile, writeFile } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { chromium, firefox, webkit, request } from 'playwright';

// An isolated on-disk database and owned server allow a real restart assertion.
const root = resolve(import.meta.dirname, '..');
const directory = await mkdtemp(join(root, '.preview/realtime-'));
const assets = join(directory, 'public');
await mkdir(assets);
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) await copyFile(join(root, 'frontend/public', file), join(assets, file));
await writeEditorCss(root, assets);
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);
const port = Number(process.env.OURDOCS_REALTIME_PORT || 4503);
const baseURL = `http://127.0.0.1:${port}`;
const env = { ...process.env, OURDOCS_DB: join(directory, 'data.sqlite'), OURDOCS_ASSETS: assets, OURDOCS_PORT: String(port) };
const seed = spawnSync(join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seed.status, 0, seed.stderr);
// Reproduce a version-1 database without losing the preexisting users/paragraphs.
const legacy = spawnSync('sqlite3', [env.OURDOCS_DB, 'DROP TABLE document_states; DELETE FROM database_migrations; PRAGMA user_version = 1;'], { encoding: 'utf8' });
assert.equal(legacy.status, 0, legacy.stderr);
const serverExecutable = join(root, '_build/native/release/build/ourdocs/backend/server/server.exe');
const migration = spawnSync(serverExecutable, ['migrate-database'], { env, encoding: 'utf8' });
assert.equal(migration.status, 0, migration.stderr);
let server;
let serverLog = '';
const start = async () => {
  server = spawn(serverExecutable, [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  server.stdout.on('data', value => { serverLog += value; });
  server.stderr.on('data', value => { serverLog += value; });
  for (let attempt = 0; attempt < 100; attempt++) {
    if (server.exitCode !== null) throw new Error(`Server exited: ${serverLog}`);
    try { if ((await fetch(`${baseURL}/api/health`)).ok) return; } catch {}
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  throw new Error(`Server did not start: ${serverLog}`);
};
const stop = async () => { if (server && server.exitCode === null) { const exited = once(server, 'exit'); server.kill('SIGTERM'); await exited; } };
const engine = process.env.OURDOCS_BROWSER || 'chromium';
const browser = await ({ chromium, firefox, webkit }[engine]).launch({ headless: true, ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}), ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}) });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const headers = { 'X-Ourdocs-Request': '1' };
const api = await request.newContext({ baseURL, extraHTTPHeaders: headers });
const contexts = [];
const errors = [];
const surface = page => page.locator('.blocks-surface');
const status = page => page.locator('[data-save-status]');
async function saved(page) {
  await page.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
  await page.locator('[data-save-status="saved"]').waitFor({ state: 'attached' });
}
async function hasText(page, text) { await page.waitForFunction(text => document.querySelector('.blocks-surface')?.textContent.includes(text), text); }
async function insert(page, text) {
  await surface(page).click();
  await page.keyboard.press('ControlOrMeta+Home');
  await page.keyboard.insertText(text);
  await hasText(page, text);
}
async function open(username = 'alice') {
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
  contexts.push(context);
  if (process.env.OURDOCS_FORCE_FALLBACK === '1') await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
  await context.addInitScript(() => {
    const Native = window.WebSocket;
    window.__sockets = [];
    window.__wire = [];
    window.__heldFrames = [];
    window.__holdFrames = false;
    window.__holdUpdates = false;
    window.WebSocket = class extends Native {
      constructor(...args) {
        super(...args);
        window.__sockets.push(this);
        this.addEventListener('close', event => window.__wire.push({ close: event.code, reason: event.reason }));
        this.addEventListener('message', event => {
          const bytes = new Uint8Array(event.data);
          if (bytes[3] === 8) window.__lastPresence = event.data;
          window.__wire.push({ direction: 'in', kind: bytes[3], size: bytes.length });
          if (window.__holdFrames) { event.stopImmediatePropagation(); window.__heldFrames.push([this, event.data]); }
        });
      }
      send(data) {
        const bytes = new Uint8Array(data);
        window.__wire.push({ direction: 'out', kind: bytes[3], size: bytes.length });
        if (window.__holdUpdates && bytes[3] === 2) { window.__heldUpdate = data; return; }
        super.send(data);
      }
    };
  });
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  await page.goto(`${baseURL}/documents/welcome`);
  await page.getByLabel('Username or email', { exact: true }).fill(username);
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await surface(page).waitFor();
  await page.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
  await saved(page);
  return page;
}

async function floodPresenceDuringComposition(page) {
  const retained = await page.evaluate(() => {
    const socket = window.__sockets.find(socket => socket.readyState === WebSocket.OPEN);
    if (!socket || !window.__lastPresence) return false;
    const pong = new Uint8Array(20); pong.set([79, 68, 1, 6]);
    // Server snapshots replace each other; this deterministic burst models a
    // busy room without imposing a wall-clock IME delay on the test.
    for (let i = 0; i < 100; i++) {
      socket.dispatchEvent(new MessageEvent('message', { data: window.__lastPresence }));
      socket.dispatchEvent(new MessageEvent('message', { data: pong.buffer }));
    }
    return socket.onmessage !== null && socket.readyState === WebSocket.OPEN;
  });
  check(retained, 'presence/heartbeat bursts during IME do not exhaust the causal-content inbox or disconnect');
}

async function converged(a, b) {
  await a.waitForFunction(() => document.querySelector('[data-save-status]')?.dataset.saveStatus === 'saved');
  await b.waitForFunction(() => document.querySelector('[data-save-status]')?.dataset.saveStatus === 'saved');
  for (let i = 0; i < 100; i++) {
    if (await surface(a).textContent() === await surface(b).textContent()) return;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  assert.equal(await surface(a).textContent(), await surface(b).textContent(), 'replicas must converge');
}
async function hasBlockOrder(page, expected) {
  await page.waitForFunction(expected => {
    const current = [...document.querySelectorAll('.blocks-surface [data-block-id]')].map(node => node.dataset.blockId);
    return JSON.stringify(current) === JSON.stringify(expected);
  }, expected);
}
function packet(kind, { sequence = 0, revision = 0, vector = [], update = [], updatedAt = "" } = {}) {
  const time = [...Buffer.from(updatedAt)];
  const bytes = new Uint8Array(20 + vector.length + time.length + update.length);
  bytes.set([79, 68, 1, kind]);
  const view = new DataView(bytes.buffer);
  [sequence, revision, vector.length, time.length].forEach((value, i) => view.setUint32(4 + i * 4, value));
  bytes.set(vector, 20); bytes.set(time, 20 + vector.length); bytes.set(update, 20 + vector.length + time.length);
  return [...bytes];
}
async function rawSocket(page, path, bytes, text = false) {
  return page.evaluate(({ path, bytes, text }) => new Promise(resolve => {
    const socket = new WebSocket(new URL(path, location.href).href.replace(/^http/, 'ws'));
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => socket.send(text ? 'bad-text' : new Uint8Array(bytes));
    socket.onclose = event => resolve({ code: event.code, reason: event.reason });
    socket.onerror = () => {};
  }), { path, bytes, text });
}

try {
  await start();
  const roster = page => page.locator('[data-presence-count]');
  const presencePanel = page => page.locator('.presence-panel');
  const openInfo = async page => {
    await page.locator('#reader-actions-trigger').click();
    await page.getByRole('button', { name: 'Document information', exact: true }).click();
    const info = page.getByRole('dialog', { name: 'Document information' });
    await info.waitFor();
    return info;
  };
  const a = await open();
  check(await roster(a).count() === 0, 'the avatar stack is hidden when only the current account is present');
  const initialInfo = await openInfo(a);
  check(await initialInfo.getByText('Alice Lin (you)', { exact: true }).isVisible(), 'the author is available from document actions');
  await initialInfo.getByRole('button', { name: 'Close', exact: true }).click();
  await a.waitForFunction(() => document.activeElement?.id === 'reader-actions-trigger');
  const b = await open('charlie');
  check(true, 'two authenticated users join the same durable document');
  await a.locator('[data-presence-count="2"]').waitFor();
  await b.locator('[data-presence-count="2"]').waitFor();
  check(await roster(a).locator('.presence-avatar').allTextContents().then(names => names.join('') === 'C'),
    'the stack shows the other viewer before they contribute');
  await roster(a).locator('.presence-avatar').hover();
  await a.getByRole('tooltip', { name: 'Charlie Zhou', exact: true }).waitFor();
  await roster(a).click(); await presencePanel(a).waitFor();
  check(await presencePanel(a).locator('[data-presence-user="charlie"]').isVisible(), 'activating the stack reveals authenticated viewers');
  check(await presencePanel(a).getByText('Alice Lin (you)', { exact: true }).isVisible(), 'the full roster identifies the current account');
  await a.keyboard.press('Escape'); await presencePanel(a).waitFor({ state: 'hidden' });
  await roster(a).focus();await a.keyboard.press('Space');await presencePanel(a).waitFor();
  await a.keyboard.press('Escape');await presencePanel(a).waitFor({state:'hidden'});
  check(await roster(a).evaluate(el=>el===document.activeElement),'keyboard opens and dismisses the people panel without losing focus');

  const crowdedContext = await browser.newContext({
    storageState: await a.context().storageState(),
    serviceWorkers: 'block',
    viewport: { width: 1440, height: 1000 },
  });
  try {
    const crowded = await crowdedContext.newPage();
    const names = ['Blake', 'Casey', 'Devon', 'Emery', 'Frankie'];
    await crowded.routeWebSocket(url => url.pathname === '/api/documents/design-principles/sync', socket => {
      const server = socket.connectToServer();
      server.onMessage(message => {
        const bytes = Buffer.from(message);
        if (bytes[3] !== 8) { socket.send(message); return; }
        const roster = JSON.parse(bytes.subarray(20).toString());
        roster.members.push(...names.map((name, index) => ({
          peer_id: 1000 + index, user_id: name.toLowerCase(), name,
          color: index, cursor: { anchor: '', focus: '' },
        })));
        socket.send(Buffer.from(packet(8, { update: Buffer.from(JSON.stringify(roster)) })));
      });
    });
    await crowded.goto(baseURL + '/documents/design-principles');
    const stack = roster(crowded).locator('.presence-stack');
    await stack.getByText('+2', { exact: true }).waitFor();
    check((await stack.locator('.presence-avatar').allTextContents()).join('') === 'BCD', 'the stack shows three online peers followed by a +2 badge');
    check(await stack.evaluate(element => {
      const badges = [...element.children];
      return badges.slice(0, -1).every((front, index) => {
        const a = front.getBoundingClientRect();
        const b = badges[index + 1].getBoundingClientRect();
        return a.left < b.left && a.right > b.left &&
          document.elementFromPoint((a.right + b.left) / 2, a.top + a.height / 2) === front;
      });
    }), 'each earlier avatar paints on top of its neighbor and the badge');
    await roster(crowded).click();
    await presencePanel(crowded).getByText('Frankie', { exact: true }).waitFor();
    check(await presencePanel(crowded).locator('[data-presence-user]').count() === 6, 'the panel lists everyone including overflow peers and the current account');
    await crowded.screenshot({ path: join(directory, 'presence-desktop.png'), animations: 'disabled' });
    await crowded.keyboard.press('Escape');
    await crowded.setViewportSize({ width: 390, height: 844 });
    await crowded.locator('.topbar-document-tools [data-presence-count]').click();
    await presencePanel(crowded).waitFor();
    check(await crowded.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'the capped stack fits a narrow document header');
    await crowded.screenshot({ path: join(directory, 'presence-mobile.png'), animations: 'disabled' });
  } finally {
    await crowdedContext.close();
  }

  const presenceRevision = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content.revision;
  await surface(a).click(); await a.keyboard.press('ControlOrMeta+Home'); await a.keyboard.press('Shift+ArrowRight');
  await b.waitForFunction(() => [...CSS.highlights.keys()].some(name => name.startsWith('ourdocs-peer-') && CSS.highlights.get(name).size > 0));
  await b.locator('[data-peer-id]').waitFor();
  check(await b.locator('.blocks-peer-label').textContent() === 'Alice Lin', 'remote selection uses Custom Highlights and a server-authenticated name');
  await a.keyboard.press('Shift+ArrowRight');
  await b.waitForFunction(() => document.querySelector('[data-peer-id]')?.dataset.peerFocus === '2');
  await new Promise(resolve => setTimeout(resolve, 300));
  check((await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content.revision === presenceRevision, 'moving remote selections never increments durable revision');
  check(await status(a).getAttribute('data-save-status') === 'saved', 'presence never marks a document dirty');

  const firstBlock = surface(b).locator('[data-block-id]').first();
  const end = (await firstBlock.textContent()).length;
  await firstBlock.evaluate(block => { block.style.textAlign = 'right'; });
  await surface(a).evaluate((editor, offset) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(editor.id);
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: offset, focus: offset }));
  }, end);
  const peer = b.locator(`[data-peer-focus="${end}"]`);
  await peer.waitFor();
  await b.waitForFunction(() => {
    const label = document.querySelector('.blocks-peer-label');
    const layer = label.closest('.blocks-peer-layer');
    const pane = layer.closest('[data-editor-scrollport]');
    const bounds = label.getBoundingClientRect();
    return bounds.right > layer.getBoundingClientRect().right + 10 &&
      bounds.right <= pane.getBoundingClientRect().left + pane.clientWidth &&
      getComputedStyle(layer).overflow === 'visible';
  });
  check(true, 'remote labels at the end of a line can extend into the reading margin');

  await b.setViewportSize({ width: 375, height: 667 });
  await b.waitForFunction(() => {
    const label = document.querySelector('.blocks-peer-label');
    const caret = label?.parentElement.getBoundingClientRect();
    const bounds = label?.getBoundingClientRect();
    const pane = label?.closest('[data-editor-scrollport]');
    return bounds && caret && bounds.left < caret.left - 10 &&
      bounds.right <= caret.right + 1 && bounds.left >= pane.getBoundingClientRect().left &&
      pane.scrollWidth === pane.clientWidth;
  });
  check(true, 'the label opens to the left of the caret at the outer reading edge');

  const pane = b.locator('[data-editor-scrollport]');
  await pane.evaluate(element => {
    element.querySelector('.reading-area').style.paddingBottom = '400px';
    const caret = element.querySelector('.blocks-peer-caret').getBoundingClientRect();
    element.scrollTop += caret.top - element.getBoundingClientRect().top - 4;
  });
  await b.waitForFunction(() => {
    const label = document.querySelector('.blocks-peer-label');
    return label && label.getBoundingClientRect().top >= label.parentElement.getBoundingClientRect().bottom - 1;
  });
  check(true, 'the label moves below the caret near the top of the reading pane');

  await pane.evaluate(element => { element.scrollTop += 45; });
  await peer.waitFor({ state: 'detached' });
  check(true, 'scrolling past the caret also hides its name label');
  await pane.evaluate(element => {
    element.scrollTop = 0;
    element.querySelector('.reading-area').style.removeProperty('padding-bottom');
  });
  await firstBlock.evaluate(block => { block.style.removeProperty('text-align'); });
  await b.setViewportSize({ width: 1440, height: 1000 });

  // Two connections from one user remain separate peers but one visible person.
  const extra = await a.context().newPage();
  await extra.goto(`${baseURL}/documents/welcome`); await saved(extra);
  await roster(b).click();await presencePanel(b).waitFor();
  await b.locator('[data-presence-user="alice"][data-presence-windows="2"]').waitFor();
  check(await roster(b).getAttribute('data-presence-count') === '2', 'multiple tabs count as one online member');
  await extra.close();
  await b.locator('[data-presence-user="alice"][data-presence-windows="1"]').waitFor();
  check(true, 'leaving a tab removes only that peer connection');

  // A second authenticated connection cannot nominate its identity or remain
  // online forever without the application heartbeat.
  await a.evaluate(({ hello, spoof }) => new Promise((resolve, reject) => {
    const socket = new WebSocket(new URL('/api/documents/welcome/sync', location.href).href.replace(/^http/, 'ws'));
    socket.binaryType = 'arraybuffer';
    window.__idlePeer = { socket, roster: null, closed: false };
    socket.onopen = () => socket.send(new Uint8Array(hello));
    socket.onerror = reject;
    socket.onclose = () => { window.__idlePeer.closed = true; };
    socket.onmessage = event => {
      const bytes = new Uint8Array(event.data);
      if (bytes[3] === 8) {
        window.__idlePeer.roster = JSON.parse(new TextDecoder().decode(bytes.slice(20)));
        socket.send(new Uint8Array(spoof));
        resolve();
      }
    };
  }), { hello: packet(0, { vector: [0], updatedAt: 'awareness-v1' }),
    spoof: packet(7, { update: [...Buffer.from(JSON.stringify({ anchor: '', focus: '', user_id: 'bob', name: 'Spoofed person' }))] }) });
  await b.locator('[data-presence-user="alice"][data-presence-windows="2"]').waitFor();
  await b.keyboard.press('Escape');await presencePanel(b).waitFor({state:'hidden'});
  check(await a.evaluate(() => window.__idlePeer.roster.members.every(person => person.user_id !== 'bob' && person.name !== 'Spoofed person')), 'server authenticates identities instead of trusting presence fields');
  // Stop responding to future rosters: this connection deliberately sends no ping.
  await a.evaluate(() => { window.__idlePeer.socket.onmessage = () => {}; });

  // Presence changes from a stale joining replica must wait for initial Sync.
  let httpSaves = 0;
  a.on('request', req => { if (req.method() === 'PUT') httpSaves++; });
  const wireBefore = await a.evaluate(() => window.__wire.length);
  await insert(a, 'Realtime  中文 🚀 ');
  await hasText(b, 'Realtime  中文 🚀 ');
  await converged(a, b);
  check(true, 'text reaches the other user without reload or explicit save');
  const wire = await a.evaluate(n => window.__wire.slice(n), wireBefore);
  const full = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content;
  check(wire.some(value => value.direction === 'out' && value.kind === 2 && value.size < Buffer.from(full.state, 'base64').length), 'normal edits send binary incremental updates smaller than the full document');
  check(httpSaves === 0, 'live editing has one WebSocket persistence path, not competing HTTP autosaves');

  // Deliver a real peer update, then type while the document paint is pending.
  await surface(b).focus();
  await b.keyboard.press('ControlOrMeta+Home');
  await b.keyboard.press('ArrowRight');
  await b.keyboard.press('ArrowRight');
  await b.evaluate(() => { window.__holdFrames = true; });
  await insert(a, 'Peer ');
  await b.waitForFunction(() => window.__heldFrames.some(([, data]) => new Uint8Array(data)[3] === 4));
  await b.evaluate(async () => {
    const requestFrame = window.requestAnimationFrame.bind(window);
    const cancelFrame = window.cancelAnimationFrame.bind(window);
    const pending = new Map();
    let token = 0;
    window.requestAnimationFrame = callback => { pending.set(--token, callback); return token; };
    window.cancelAnimationFrame = id => id < 0 ? pending.delete(id) : cancelFrame(id);
    window.__resumeFrames = () => {
      delete window.__resumeFrames;
      window.requestAnimationFrame = requestFrame;
      window.cancelAnimationFrame = cancelFrame;
      pending.forEach(callback => requestFrame(callback));
    };
    // Let already queued renders finish while keeping subsequent renders held.
    await new Promise(resolve => requestFrame(() => requestFrame(resolve)));
    window.__holdFrames = false;
    for (const [socket, data] of window.__heldFrames.splice(0)) socket.dispatchEvent(new MessageEvent('message', { data }));
  });
  try {
    check(!(await surface(b).textContent()).includes('Peer '), 'peer text is not yet painted when the next keystroke arrives');
    await b.keyboard.insertText('!');
  } finally {
    await b.evaluate(() => window.__resumeFrames());
  }
  await converged(a, b);
  check((await surface(b).textContent()).includes('Peer Re!altime'), 'typing uses the rebased caret before the peer edit is painted');

  // A socket is not ready for incremental broadcasts until its initial sync.
  await a.evaluate(() => new Promise((resolve, reject) => {
    const socket = new WebSocket(new URL('/api/documents/welcome/sync', location.href).href.replace(/^http/, 'ws'));
    socket.binaryType = 'arraybuffer';
    window.__joining = { socket, kinds: [] };
    socket.onmessage = event => window.__joining.kinds.push(new Uint8Array(event.data)[3]);
    socket.onopen = resolve;
    socket.onerror = reject;
  }));
  await insert(a, 'Before handshake ');
  await saved(a);
  await new Promise(resolve => setTimeout(resolve, 150));
  check(await a.evaluate(() => window.__joining.kinds.length) === 0, 'new peer receives no broadcasts before its initial state-vector handshake');
  await a.evaluate(bytes => window.__joining.socket.send(new Uint8Array(bytes)), packet(0, { vector: [0] }));
  await a.waitForFunction(() => window.__joining.kinds.length > 0);
  check(await a.evaluate(() => window.__joining.kinds[0]) === 1, 'initial sync precedes every broadcast for a joining peer');
  await a.evaluate(() => new Promise(resolve => {
    window.__joining.socket.onclose = resolve;
    window.__joining.socket.close();
  }));

  // A held acknowledgment proves UI confirmation is not based on broadcast alone.
  await a.evaluate(() => { window.__holdFrames = true; });
  await insert(a, 'Awaiting ack ');
  await hasText(b, 'Awaiting ack ');
  check(await status(a).getAttribute('data-save-status') !== 'saved', 'sender remains unsaved until the durable acknowledgment is delivered');
  await insert(a, 'Typed during ack ');
  await a.evaluate(() => {
    window.__holdFrames = false;
    for (const [socket, data] of window.__heldFrames.splice(0)) socket.dispatchEvent(new MessageEvent('message', { data }));
  });
  await hasText(b, 'Typed during ack ');
  await converged(a, b);
  check(true, 'edits made during an in-flight save receive a subsequent durable acknowledgment');

  // Disconnect one side, edit both independently, then reconnect automatically.
  await a.context().setOffline(true);
  await a.evaluate(() => window.__sockets.filter(s => s.readyState < 2).forEach(s => s.close()));
  await insert(a, 'Offline local ');
  await insert(b, 'Remote online ');
  await saved(b);
  check(!(await surface(b).textContent()).includes('Offline local '), 'disconnected local edits are not spuriously broadcast');
  const dismissed = a.waitForEvent('dialog').then(dialog => dialog.dismiss());
  await Promise.all([
    dismissed,
    a.locator('.breadcrumbs .breadcrumb-root a').click(),
  ]);
  check(new URL(a.url()).pathname === '/documents/welcome', 'leaving the editor with offline edits requires confirmation');
  await roster(b).waitFor({ state: 'detached' });
  await roster(a).waitFor({ state: 'detached' });
  check(true, 'disconnect removes stale online members');
  await a.context().setOffline(false);
  await a.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
  await hasText(a, 'Remote online ');
  await hasText(b, 'Offline local ');
  await converged(a, b);
  await a.locator('[data-presence-count="2"]').waitFor();
  check(true, 'state-vector handshake merges disconnected edits and restores online members');

  // Undo ownership is local even after remote updates and reconnect.
  await surface(a).click(); await a.keyboard.press('ControlOrMeta+z');
  await a.waitForFunction(() => !document.querySelector('.blocks-surface').textContent.includes('Offline local '));
  await converged(a, b);
  check((await surface(a).textContent()).includes('Remote online '), 'local undo preserves the other user edit');
  check(!(await surface(b).textContent()).includes('Offline local '), 'deletion-only update propagates and persists');

  // Real-time formatting and structural edits are shared through the same stream.
  await surface(a).click(); await a.keyboard.press('ControlOrMeta+Home'); await a.keyboard.press('ControlOrMeta+Shift+ArrowRight');
  await a.getByRole('button', { name: 'Bold', exact: true }).click();
  await chooseBlockType(a, 'heading2');
  await chooseBlockType(a, 'quote');
  await b.locator('.blocks-surface blockquote h2 strong').waitFor();
  await converged(a, b);
  check(true, 'inline formatting, heading and quote structure propagate live');

  // Remote writes wait while local IME owns its buffer; preedit is never sent.
  await surface(a).click(); await a.keyboard.press('ControlOrMeta+Home');
  if (engine === 'chromium' && process.env.OURDOCS_FORCE_FALLBACK !== '1') {
    const cdp = await a.context().newCDPSession(a);
    await cdp.send('Input.imeSetComposition', { text: 'zhongwen', selectionStart: 8, selectionEnd: 8 });
    await insert(b, 'During IME '); await saved(b);
    await new Promise(resolve => setTimeout(resolve, 400));
    check(!(await surface(a).textContent()).includes('During IME '), 'remote update is deferred during native composition');
    check(!(await surface(b).textContent()).includes('zhongwen'), 'native preedit is not broadcast');
    check(await a.evaluate(() => ![...CSS.highlights.keys()].some(name => name.startsWith('ourdocs-peer-'))), 'remote Custom Highlights are suspended during native IME');
    await floodPresenceDuringComposition(a);
    await cdp.send('Input.insertText', { text: '协同中文' });
    await cdp.detach();
  } else {
    await surface(a).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      window.__imeBase = { value: input.value, start: input.selectionStart, end: input.selectionEnd };
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
      for (const preedit of ['zh', 'zhongwen'.repeat(8)]) {
        const base = window.__imeBase;
        input.value = base.value.slice(0, base.start) + preedit + base.value.slice(base.end);
        input.setSelectionRange(base.start + preedit.length, base.start + preedit.length);
        input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: preedit }));
      }
    });
    await insert(b, 'During IME '); await saved(b);
    await new Promise(resolve => setTimeout(resolve, 400));
    check(!(await surface(a).textContent()).includes('During IME '), 'remote update is deferred during compatibility composition');
    check(!(await surface(b).textContent()).includes('zhongwen'), 'compatibility preedit is not broadcast');
    check(await a.evaluate(() => ![...CSS.highlights.keys()].some(name => name.startsWith('ourdocs-peer-'))), 'remote Custom Highlights are suspended during compatibility IME');
    await floodPresenceDuringComposition(a);
    await surface(a).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea'), base = window.__imeBase;
      input.value = base.value.slice(0, base.start) + '协同中文' + base.value.slice(base.end);
      input.setSelectionRange(base.start + 4, base.start + 4);
      input.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '协同中文' }));
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertFromComposition', data: '协同中文' }));
    });
  }
  await hasText(a, 'During IME '); await hasText(b, '协同中文'); await converged(a, b);
  check(!(await surface(a).textContent()).includes('zhongwen'), 'only committed Chinese and queued remote changes survive composition');
  await roster(a).getByText('C', { exact: true }).waitFor();
  check(await roster(a).locator('.presence-avatar').allTextContents().then(names => names.join('') === 'C'), 'editing does not change the online stack');
  const info = await openInfo(a);
  await info.locator('[data-document-credit-user="charlie"]').waitFor();
  check(await info.getByRole('heading', { name: 'Contributors', exact: true }).isVisible(), 'document information updates contributor credits without a reload');
  const contributionData = await (await a.request.get(`${baseURL}/api/documents/welcome`)).json();
  check(contributionData.contributors.people.map(person => person.id).join() === 'charlie', 'document reads return durable contributor attribution in order');
  await a.keyboard.press('Escape'); await info.waitFor({ state: 'hidden' });

  // Old HTTP clients share durable authority and notify active live clients.
  const prior = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content;
  const response = await a.request.put(`${baseURL}/api/documents/welcome/state`, { headers, data: prior });
  check(response.status() === 200, 'HTTP snapshots remain supported through the same commit path');
  const stale = await a.request.put(`${baseURL}/api/documents/welcome/state`, { headers, data: { ...prior, revision: 1 } });
  check(stale.status() === 409, 'legacy snapshot saves retain revision conflict protection');

  await a.waitForFunction(() => window.__idlePeer.closed, undefined, { timeout: 40000 });
  await b.locator('[data-presence-user="alice"][data-presence-windows="1"]').waitFor({state:'attached'});
  check(true, 'a silent peer expires without relying on graceful socket cleanup');
  await surface(b).click(); await b.keyboard.press('ControlOrMeta+Home'); await b.keyboard.press('Shift+ArrowRight');
  await a.waitForFunction(() => [...CSS.highlights.keys()].some(name => name.startsWith('ourdocs-peer-') && CSS.highlights.get(name).size > 0));
  await a.screenshot({ path: join(directory, 'awareness-desktop.png'), fullPage: true, animations: 'disabled' });
  await a.setViewportSize({ width: 390, height: 844 });
  await a.locator('.topbar-document-tools [data-presence-count="2"]').waitFor();
  check(await a.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'online members and remote cursors fit the narrow layout');
  await a.screenshot({ path: join(directory, 'awareness-mobile.png'), fullPage: false, animations: 'disabled' });
  await a.setViewportSize({ width: 1440, height: 1000 });
  // Hold an old client open across the first move. It must never receive an
  // update whose logical ordering it cannot project.
  const beforeSort = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content;
  await a.evaluate(hello => new Promise(resolve => {
    const socket = new WebSocket(new URL('/api/documents/welcome/sync', location.href).href.replace(/^http/, 'ws'));
    window.__legacyOrderPeer = { closed: false, broadcasts: 0 };
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => socket.send(new Uint8Array(hello));
    socket.onmessage = event => {
      const kind = new Uint8Array(event.data)[3];
      if (kind === 1) resolve();
      if (kind === 4) window.__legacyOrderPeer.broadcasts++;
    };
    socket.onclose = () => { window.__legacyOrderPeer.closed = true; };
  }), packet(0, { vector: [0], updatedAt: 'awareness-v1' }));
  const order = await surface(a).locator('[data-block-id]').evaluateAll(elements => elements.map(e => e.dataset.blockId));
  const source = order.at(-1), expectedOrder = [...order];
  [expectedOrder[order.length - 2], expectedOrder[order.length - 1]] = [source, order.at(-2)];
  await surface(a).locator('[data-block-id]').last().hover();
  await a.locator('[data-drag-handle]').focus(); await a.keyboard.press('Alt+Shift+ArrowUp');
  await a.waitForFunction(id => [...document.querySelectorAll('.blocks-surface [data-block-id]')].at(-2)?.dataset.blockId === id, source);
  await saved(a); await converged(a, b);
  const orderOf = page => surface(page).locator('[data-block-id]').evaluateAll(elements => elements.map(e => e.dataset.blockId));
  check(JSON.stringify(await orderOf(b)) === JSON.stringify(expectedOrder), 'block sorting broadcasts stable IDs in the same order');
  await a.waitForFunction(() => window.__legacyOrderPeer.closed);
  check(await a.evaluate(() => window.__legacyOrderPeer.broadcasts) === 0, 'an old connected peer is removed before receiving sorted content');
  const ordered = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content;
  check(ordered.schema_version === 2, 'the first move upgrades the durable editor schema');
  check((await rawSocket(a, '/api/documents/welcome/sync', packet(0, { vector: [0], updatedAt: 'awareness-v1' }))).code === 1002, 'old handshakes must reload before opening a sorted document');
  check((await a.request.put(`${baseURL}/api/documents/welcome/state`, { headers, data: { ...beforeSort, revision: ordered.revision } })).status() === 400, 'old snapshot clients cannot write a sorted document');
  const dbVersion = spawnSync('sqlite3', [env.OURDOCS_DB, 'PRAGMA user_version;'], { encoding: 'utf8' });
  check(dbVersion.status === 0 && dbVersion.stdout.trim() === '3', 'the first sorted save activates the version-three database transaction');
  const beforeRestart = await surface(a).textContent();
  await stop();
  await insert(a, 'Server down ');
  await start();
  await a.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
  await b.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
  await hasText(b, 'Server down '); await converged(a, b);
  check((await surface(a).textContent()).includes(beforeRestart.slice(-30)), 'server restart and reconnect preserve durable history plus unacknowledged local edits');
  await a.reload(); await hasText(a, 'Server down '); await saved(a);
  check(true, 'fresh page restores the same durable merged document');
  check(JSON.stringify(await orderOf(a)) === JSON.stringify(expectedOrder), 'block order survives server restart and page reload');

  // Order-aware older tabs must not receive list metadata they cannot render.
  const beforeList = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content;
  await a.evaluate(hello => new Promise(resolve => {
    const socket = new WebSocket(new URL('/api/documents/welcome/sync', location.href).href.replace(/^http/, 'ws'));
    window.__legacyListPeer = { closed: false, broadcasts: 0 };
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => socket.send(new Uint8Array(hello));
    socket.onmessage = event => {
      const kind = new Uint8Array(event.data)[3];
      if (kind === 1) resolve();
      if (kind === 4) window.__legacyListPeer.broadcasts++;
    };
    socket.onclose = () => { window.__legacyListPeer.closed = true; };
  }), packet(0, { vector: [0], updatedAt: 'awareness-v1;block-order-v1' }));
  // The first leaf is inside a quote by this point. Use two sibling paragraphs
  // in the document body so the second list item can indent under the first.
  const [parentItem, childItem] = expectedOrder.slice(1, 3);
  const selectListItem = id => surface(a).evaluate((element, id) => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const at = entry.state.leaves.find(leaf => leaf.id === id).start + 1;
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: at, focus: at }));
  }, id);
  const listItem = (page, id, depth) => surface(page).locator(
    `[data-block-id=${JSON.stringify(id)}][data-list-depth="${depth}"]`,
  );
  await selectListItem(parentItem);
  await chooseBlockType(a, 'bulleted-list');
  await listItem(a, parentItem, 0).waitFor();
  await saved(a); await converged(a, b);
  await listItem(b, parentItem, 0).waitFor();
  await a.waitForFunction(() => window.__legacyListPeer.closed);
  check(await a.evaluate(() => window.__legacyListPeer.broadcasts) === 0, 'order-only peers close before receiving list content');
  const listed = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content;
  check(listed.schema_version === 3, 'the first list save upgrades the durable editor schema');
  check((await rawSocket(a, '/api/documents/welcome/sync', packet(0, { vector: [0], updatedAt: 'awareness-v1;block-order-v1' }))).code === 1002, 'order-only handshakes cannot open a list document');
  check((await a.request.put(`${baseURL}/api/documents/welcome/state`, { headers, data: { ...beforeList, revision: listed.revision } })).status() === 400, 'order-only snapshot clients cannot overwrite list documents');
  const listVersion = spawnSync('sqlite3', [env.OURDOCS_DB, 'PRAGMA user_version;'], { encoding: 'utf8' });
  check(listVersion.status === 0 && listVersion.stdout.trim() === '4', 'the first list save atomically activates database version four');
  await stop(); await start();
  await a.reload(); await saved(a); await listItem(a, parentItem, 0).waitFor();
  check(await listItem(a, parentItem, 0).evaluate(element => element.parentElement.matches('ul > li')), 'list kind and original block identity survive a server restart and fresh page');

  // Flat-list readers must leave before a nested document is broadcast.
  await a.evaluate(hello => new Promise(resolve => {
    const socket = new WebSocket(new URL('/api/documents/welcome/sync', location.href).href.replace(/^http/, 'ws'));
    window.__flatListPeer = { closed: false, broadcasts: 0 };
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => socket.send(new Uint8Array(hello));
    socket.onmessage = event => {
      const kind = new Uint8Array(event.data)[3];
      if (kind === 1) resolve();
      if (kind === 4) window.__flatListPeer.broadcasts++;
    };
    socket.onclose = () => { window.__flatListPeer.closed = true; };
  }), packet(0, { vector: [0], updatedAt: 'awareness-v1;block-order-v1;list-v1' }));
  await selectListItem(childItem);
  await chooseBlockType(a, 'bulleted-list'); await saved(a);
  await listItem(a, childItem, 0).waitFor();
  await a.waitForFunction(() => window.__flatListPeer.broadcasts > 0);
  await a.evaluate(() => { window.__flatListPeer.broadcasts = 0; });
  await selectListItem(childItem);
  await a.keyboard.press('Tab');
  await listItem(a, childItem, 1).waitFor(); await saved(a); await converged(a, b);
  await listItem(b, childItem, 1).waitFor();
  await a.waitForFunction(() => window.__flatListPeer.closed);
  check(await a.evaluate(() => window.__flatListPeer.broadcasts) === 0, 'flat-list peers close before receiving nested content');
  const nested = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content;
  check(nested.schema_version === 4, 'nesting activates editor schema four');
  check((await rawSocket(a, '/api/documents/welcome/sync', packet(0, { vector: [0], updatedAt: 'awareness-v1;block-order-v1;list-v1' }))).code === 1002, 'flat-list handshakes cannot open a nested document');
  check((await a.request.put(`${baseURL}/api/documents/welcome/state`, { headers, data: { ...listed, revision: nested.revision } })).status() === 400, 'flat-list snapshots cannot overwrite nested content');
  const nestedVersion = spawnSync('sqlite3', [env.OURDOCS_DB, 'PRAGMA user_version;'], { encoding: 'utf8' });
  check(nestedVersion.status === 0 && nestedVersion.stdout.trim() === '5', 'nesting atomically activates database version five');
  await stop(); await start(); await a.reload(); await saved(a);
  await listItem(a, childItem, 1).waitFor();
  check(await listItem(a, childItem, 1).evaluate(element => element.parentElement.matches('ul > li > ul > li')), 'nested depth and original identity survive restart and reload');

  // Rich clipboard import uses the same transaction and durable schema as
  // ordinary commands, including when existing blocks have been reordered.
  const clipboardBefore = await orderOf(a);
  await surface(a).focus(); await a.keyboard.press('ControlOrMeta+a');
  await surface(a).evaluate(element => {
    const data = new DataTransfer();
    data.setData('text/html', '<h2>Clipboard <strong>plan</strong></h2><ol><li>Parent<ul><li><em>讨论 👩🏽‍💻</em></li></ul></li><li><a href="https://example.org">Next</a></li></ol><blockquote><p><code>retained  spaces</code></p></blockquote><p><br></p>');
    data.setData('text/plain', 'fallback');
    const event = new Event('paste', { bubbles: true, cancelable: true });
    Object.defineProperty(event, 'clipboardData', { value: data });
    element.dispatchEvent(event);
  });
  await surface(a).locator('h2 strong').waitFor(); await saved(a); await converged(a, b);
  check(await surface(b).locator('ol > li > ul > li em').textContent() === '讨论 👩🏽‍💻', 'rich clipboard paste delivers list nesting and marks to a live peer');
  check(await surface(b).locator('blockquote code').textContent() === 'retained  spaces', 'rich clipboard paste synchronizes quote membership and code whitespace');
  const clipboardBlocks = await surface(a).locator('[data-block-id]').evaluateAll(nodes => nodes.map(node => [node.dataset.blockId, node.textContent, node.dataset.listDepth ?? null]));
  await surface(a).focus(); await a.keyboard.press('ControlOrMeta+z');
  // A previously saved DOM can satisfy saved()/converged() before this key's
  // Rabbita render. Observe the actual structural change before checking ACKs.
  await hasBlockOrder(a, clipboardBefore); await saved(a); await converged(a, b);
  check(JSON.stringify(await orderOf(a)) === JSON.stringify(clipboardBefore), 'one undo restores all block identities from before rich paste');
  await a.keyboard.press('ControlOrMeta+Shift+z');
  await hasBlockOrder(a, clipboardBlocks.map(block => block[0])); await saved(a); await converged(a, b);
  check(await surface(a).locator('h2 strong').textContent() === 'plan', 'one redo restores the complete rich paste');
  await stop(); await start(); await a.reload(); await saved(a);
  await surface(a).locator('h2 strong').waitFor();
  const clipboardReloaded = await surface(a).locator('[data-block-id]').evaluateAll(nodes => nodes.map(node => [node.dataset.blockId, node.textContent, node.dataset.listDepth ?? null]));
  check(JSON.stringify(clipboardReloaded) === JSON.stringify(clipboardBlocks), 'rich clipboard block identities text empty blocks and nesting survive restart and reload');
  check(await surface(a).locator('blockquote code').textContent() === 'retained  spaces' && await surface(a).locator('a[href="https://example.org"]').count() === 1, 'persisted rich clipboard quote marks and links survive reload');

  // Model a cached new page talking to a pre-sorting server: Sync arrives
  // without a capability confirmation, so no client update may be sent.
  const legacyServerContext = await browser.newContext({ storageState: await a.context().storageState() });
  contexts.push(legacyServerContext);
  await legacyServerContext.addInitScript(() => {
    const Native = WebSocket;
    window.__unconfirmedUpdates = 0;
    window.WebSocket = class extends Native {
      constructor(...args) {
        super(...args);
        this.addEventListener('message', event => {
          if (new Uint8Array(event.data)[3] === 0) event.stopImmediatePropagation();
        });
      }
      send(data) {
        if (new Uint8Array(data)[3] === 2) window.__unconfirmedUpdates++;
        super.send(data);
      }
    };
  });
  const unconfirmedPage = await legacyServerContext.newPage();
  await unconfirmedPage.goto(`${baseURL}/documents/welcome`);
  await unconfirmedPage.locator('[data-save-status="error"]').waitFor({ state: 'attached' });
  check(await unconfirmedPage.evaluate(() => window.__unconfirmedUpdates) === 0, 'new clients require server order confirmation before writing');
  await legacyServerContext.close();

  // Protocol rejection happens without modifying stored state.
  const unchanged = (await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content.revision;
  const rejectedPresence = await a.evaluate(({ hello, bad }) => new Promise(resolve => {
    const socket = new WebSocket(new URL('/api/documents/welcome/sync', location.href).href.replace(/^http/, 'ws'));
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => socket.send(new Uint8Array(hello));
    socket.onmessage = event => { if (new Uint8Array(event.data)[3] === 1) socket.send(new Uint8Array(bad)); };
    socket.onclose = event => resolve(event.code);
  }), { hello: packet(0, { vector: [0], updatedAt: 'awareness-v1;block-order-v1;list-v2' }),
    bad: packet(7, { update: [...Buffer.from(JSON.stringify({ anchor: '!!!!', focus: '!!!!' }))] }) });
  check(rejectedPresence === 1007, 'malformed relative cursor anchors close only the offending peer');
  check((await rawSocket(a, '/api/documents/welcome/sync', [], true)).code === 1003, 'text frames rejected');
  check((await rawSocket(a, '/api/documents/welcome/sync', [79, 68, 9])).code === 1002, 'incompatible protocol rejected');
  check((await rawSocket(a, '/api/documents/welcome/sync', packet(0, { vector: [255] }))).code === 1007, 'malformed state vector rejected');
  check((await rawSocket(a, '/api/documents/architecture/sync', packet(0, { vector: [0] }))).code === 1006, 'unauthorized document handshake rejected');
  const anonymous = await browser.newContext();
  const anonPage = await anonymous.newPage(); await anonPage.goto(baseURL);
  check((await rawSocket(anonPage, '/api/documents/welcome/sync', packet(0, { vector: [0] }))).code === 1006, 'anonymous handshake rejected');
  await anonymous.close();
  check((await (await a.request.get(`${baseURL}/api/documents/welcome`)).json()).content.revision === unchanged, 'rejected protocol traffic cannot mutate durable state');

  // A revoked session cannot keep reading room broadcasts.
  const broadcastsBeforeLogout = await b.evaluate(() => window.__wire.filter(event => event.direction === 'in' && event.kind === 4).length);
  assert.ok((await b.request.post(`${baseURL}/api/logout`, { headers })).ok());
  await insert(a, 'After revoke '); await saved(a);
  await b.waitForFunction(() => window.__wire.some(event => event.close === 1008 && event.reason === 'access'));
  await surface(b).waitFor({ state: 'detached' });
  await roster(a).waitFor({ state: 'detached' });
  check(await b.locator('[data-presence-user]').count() === 0, 'revocation clears the roster and removes the unauthorized peer');
  check(await b.evaluate(() => window.__wire.filter(event => event.direction === 'in' && event.kind === 4).length) === broadcastsBeforeLogout,
    'session revocation stops broadcasts before disclosing new content');
  check(!await b.evaluate(() => window.__sockets.some(socket => socket.readyState === WebSocket.OPEN)),
    'the revoked session no longer has a live document connection');
  check((await b.request.put(`${baseURL}/api/documents/welcome/state`, { headers, data: nested })).status() === 401,
    'the revoked session cannot write a document snapshot');

  await changeAccountLanguage(a, 'zh');
  await a.getByRole('textbox', { name: '文档正文', exact: true }).waitFor();
  await a.goto(`${baseURL}/documents/design-principles`);
  await surface(a).waitFor(); await saved(a);
  await a.screenshot({ path: join(directory, 'desktop.png'), fullPage: true, animations: 'disabled' });
  await a.setViewportSize({ width: 390, height: 844 });
  await a.locator('.topbar-document-tools').waitFor();
  check(await a.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'narrow live editor has no horizontal overflow');
  await a.screenshot({ path: join(directory, 'mobile.png'), fullPage: true, animations: 'disabled' });
  check(await a.evaluate(() => window.__sockets.filter(s => s.readyState === WebSocket.OPEN).length) === 1, 'route disposal closes the previous document socket');
  check(await a.evaluate(() => [...CSS.highlights.keys()].filter(name => name.startsWith('ourdocs-peer-')).length) === 0, 'navigation retires remote selection Highlight registrations');
  // Unsupported browsers still own a session subscription and must be able
  // to dispose it even though register() never attached the input/peer layers.
  const unsupported = await browser.newContext({ storageState: await a.context().storageState() });
  contexts.push(unsupported);
  await unsupported.addInitScript(() => Object.defineProperty(CSS, 'highlights', { value: undefined, configurable: true }));
  const unsupportedPage = await unsupported.newPage();
  const unsupportedErrors = [];
  unsupportedPage.on('pageerror', error => unsupportedErrors.push(error.message));
  await unsupportedPage.goto(`${baseURL}/documents/welcome`);
  await unsupportedPage.locator('.blocks-unsupported').waitFor();
  await unsupportedPage.locator('.breadcrumbs .breadcrumb-root a').click();
  await unsupportedPage.getByRole('link', { name: 'Design principles: let the content lead', exact: true }).click();
  await unsupportedPage.getByRole('heading', { name: 'Design principles: let the content lead', exact: true }).waitFor();
  await unsupportedPage.locator('.blocks-unsupported').waitFor();
  check(await unsupportedPage.evaluate(() => document[Symbol.for('ourdocs.blocks.input.v1')].entries.size) === 1 && unsupportedErrors.length === 0,
    `unsupported-browser navigation disposes its old binding without a Highlight registry: ${unsupportedErrors.join(', ')}`);
  check(errors.length === 0, `no browser exceptions: ${errors.join(', ')}`);
  console.log(`Realtime collaboration acceptance passed (${assertions} assertions; ${engine}). Evidence: ${directory}`);
} catch (error) {
  for (const context of contexts) for (const page of context.pages()) {
    console.log(await page.evaluate(() => ({ text: document.querySelector('.document-savebar')?.textContent, wire: window.__wire?.slice(-20), online: navigator.onLine })));
  }
  throw error;
} finally {
  for (const context of contexts) {
    for (const page of context.pages()) page.on('dialog', dialog => dialog.accept());
    await context.close();
  }
  await api.dispose(); await browser.close(); await stop();
  await writeFile(join(directory, 'server.log'), serverLog);
}
