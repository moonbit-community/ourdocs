import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { mkdir, mkdtemp, copyFile, readFile, writeFile, readdir, rename, unlink } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { chromium } from 'playwright';
import { syntaxAssets } from './syntax-assets.mjs';
import { shellAssets } from './shell-assets.mjs';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';

const root = resolve(import.meta.dirname, '..');
const phase = name => console.log(new Date().toISOString() + ' Shell update: ' + name);
phase('preparing fixture assets');
const output = await mkdtemp(join(root, '.preview/shell-update-')), assets = join(output, 'public');
await mkdir(assets); await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) await copyFile(join(root, 'frontend/public', file), join(assets, file));
await copyFile(join(root, 'editor/theme.css'), join(assets, 'editor.css'));
const app = await readFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), 'utf8');
async function publish(name) {
  await writeFile(join(assets, 'app.js'), app + '\n/* test release ' + name + ' */');
  return shellAssets(assets);
}
const a = await publish('A');
const port = process.env.OURDOCS_SHELL_PORT || '4542', base = 'http://127.0.0.1:' + port;
const compatibility = process.env.OURDOCS_FORCE_FALLBACK === '1';
const traceDirectory = join(root, '.preview/shell-update-' + (compatibility ? 'compatibility' : 'native'));
let traceSaved = false;
async function saveTrace() {
  if (traceSaved) return;
  traceSaved = true;
  await mkdir(traceDirectory, { recursive: true });
  for (const name of await readdir(traceDirectory)) {
    if (/^trace-part-[0-9]+$/.test(name)) await unlink(join(traceDirectory, name));
  }
  try { await context.tracing.stop({ path: join(output, 'trace.zip') }); }
  catch { return; }
  const bytes = await readFile(join(output, 'trace.zip'));
  assert.ok(bytes.length <= 8 * 1024 * 1024, 'trace exceeds the eight-part CI artifact budget');
  // Each part is uploaded independently. Reassemble with cat before opening.
  for (let offset = 0, part = 0; offset < bytes.length; offset += 1024 * 1024, part++) {
    await writeFile(join(traceDirectory, 'trace-part-' + String(part).padStart(3, '0')), bytes.subarray(offset, offset + 1024 * 1024));
  }
}
const env = { ...process.env, OURDOCS_DB: join(output, 'data.sqlite'), OURDOCS_ASSETS: assets, OURDOCS_PORT: port };
phase('seeding isolated database');
const seed = spawnSync(join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe'), [], { env, encoding: 'utf8', timeout: 30000 });
assert.equal(seed.status, 0, seed.error?.message || seed.stderr);
phase('starting server');
const server = spawn(join(root, '_build/native/release/build/ourdocs/backend/server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
let serverLog = ''; server.stdout.on('data', value => { serverLog += value; }); server.stderr.on('data', value => { serverLog += value; });
phase('launching browser');
const browser = await chromium.launch({ headless: true, timeout: 30000 });
phase('browser launched');
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
context.setDefaultTimeout(30000);
context.setDefaultNavigationTimeout(30000);
if (compatibility) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const errors = []; context.on('page', page => page.on('pageerror', error => errors.push(error.message)));
await context.addInitScript(() => {
  const Native = WebSocket;
  window.__holdShellAcks = false; window.__shellAcks = [];
  window.WebSocket = class extends Native {
    constructor(...args) {
      super(...args);
      this.addEventListener('message', event => {
        if (window.__holdShellAcks && new Uint8Array(event.data)[3] === 3) {
          event.stopImmediatePropagation(); window.__shellAcks.push([this, event.data]);
        }
      });
    }
  };
});
const page = await context.newPage();
await context.tracing.start({ screenshots: false, snapshots: true, sources: true });
const navigationLog = [];
let captureNavigation = false;
const record = (kind, url, detail = '') => {
  if (captureNavigation) {
    const line = new Date().toISOString() + ' ' + kind + ' ' + url + ' ' + detail;
    navigationLog.push(line); console.log(line);
  }
};
context.on('request', request => record('request', request.url()));
context.on('requestfinished', request => record('finished', request.url()));
context.on('requestfailed', request => record('failed', request.url(), request.failure()?.errorText));
page.on('response', response => record('response', response.url(), String(response.status())));
page.on('domcontentloaded', () => record('domcontentloaded', page.url()));
page.on('load', () => record('load', page.url()));

let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const build = tab => tab.locator('meta[name="ourdocs-build"]').getAttribute('content');
const surface = tab => tab.locator('.blocks-surface');
async function saved(tab) { await tab.locator('[data-save-status="saved"]').waitFor({ state: 'attached' }); }
async function update(tab) {
  await tab.evaluate(() => dispatchEvent(new Event('online')));
  await tab.locator('[data-shell-update]').waitFor({ timeout: 25000 });
  check(await tab.evaluate(() => {
    const worker = navigator.serviceWorker.controller;
    return worker?.state === 'activated' && new URL(worker.scriptURL).searchParams.get('release') === window[Symbol.for('ourdocs.shell-update')]?.ready;
  }), 'update readiness belongs to the activated worker controlling this page');
}
try {
  for (let i = 0; i < 100; i++) {
    try { if ((await fetch(base + '/api/health', { signal: AbortSignal.timeout(1000) })).ok) break; } catch {}
    if (server.exitCode !== null) throw new Error(serverLog);
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  const bundleUrl = base + '/shell/' + a.build + '/app.js';
  const compressed = await fetch(bundleUrl, { headers: { 'Accept-Encoding': 'gzip' } });
  const identity = await fetch(bundleUrl, { headers: { 'Accept-Encoding': 'gzip;q=0, *;q=0.5' } });
  check(compressed.status === 200 && identity.status === 200 &&
    compressed.headers.get('Content-Encoding') === 'gzip' && !identity.headers.has('Content-Encoding'),
  'the server negotiates gzip and honors an explicit rejection');
  check(compressed.headers.get('Vary') === 'Accept-Encoding' && identity.headers.get('Vary') === 'Accept-Encoding' &&
    Number(compressed.headers.get('Content-Length')) < Number(identity.headers.get('Content-Length')) &&
    await compressed.text() === await identity.text(), 'compressed and identity responses have the same source');
  phase('opening seeded document');
  await page.goto(base + '/documents/welcome');
  await page.getByLabel('Username or email', { exact: true }).fill('alice');
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await surface(page).waitFor(); await saved(page);
  phase('document saved');
  await page.waitForFunction(() => navigator.serviceWorker.controller && !window[Symbol.for('ourdocs.shell-update')]?.checking);
  const peer = await context.newPage(); await peer.goto(base + '/documents/welcome'); await surface(peer).waitFor(); await saved(peer);
  check(await build(page) === a.build && await build(peer) === a.build, 'both editors begin on release A');
  phase('checking initial update readiness');
  const b = await publish('B');
  await page.evaluate(build => {
    const serviceWorker = navigator.serviceWorker;
    const register = serviceWorker.register.bind(serviceWorker);
    const pending = new Promise(resolve => { window.releaseShellRegistration = resolve; });
    serviceWorker.register = async (url, options) => {
      if (new URL(url, location.href).searchParams.get('release') === build) await pending;
      return register(url, options);
    };
  }, b.build);
  const installing = update(page);
  const installingToast = page.locator('[data-toast-id="shell:update-installing"]');
  await installingToast.getByText('New version found. Updating in the background…', { exact: true }).waitFor();
  check(await page.locator('[data-shell-update]').count() === 0, 'only the toast is shown while background installation is pending');
  await page.evaluate(() => window.releaseShellRegistration());
  await installing;
  await installingToast.waitFor({ state: 'hidden' });
  check(await build(page) === a.build && await build(peer) === a.build, 'showing update readiness never reloads either editor');
  check(await page.getByText('The new version is ready and will be used the next time you refresh.', { exact: true }).isVisible(), 'the ready prompt explains ordinary refresh');
  check(await page.getByRole('button', { name: 'Force refresh', exact: true }).count() === 0, 'successful verification offers the normal save and refresh action');
  await page.screenshot({ path: join(output, 'desktop-ready.png'), fullPage: true });
  await surface(page).focus(); await page.keyboard.press('ControlOrMeta+End');
  if (compatibility) {
    await surface(page).evaluate(el => el.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' })));
  } else {
    const cdp = await context.newCDPSession(page);
    await cdp.send('Input.imeSetComposition', { text: 'zhong', selectionStart: 5, selectionEnd: 5 });
    await cdp.detach();
  }
  phase('checking composition guard');
  // Invoke without changing focus: native focus loss would commit composition.
  await page.getByRole('button', { name: 'Save and refresh', exact: true }).evaluate(button => button.click());
  await page.getByText('Finish typing, then try again.', { exact: true }).waitFor();
  check(await build(page) === a.build, 'an in-progress input composition prevents refreshing');
  if (compatibility) {
    await surface(page).evaluate(el => el.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '' })));
  } else {
    const cdp = await context.newCDPSession(page); await cdp.send('Input.insertText', { text: '中' }); await cdp.detach();
  }
  await saved(page);
  phase('checking acknowledgment guard');
  await page.evaluate(() => { window.__holdShellAcks = true; });
  await surface(page).focus(); await page.keyboard.press('ControlOrMeta+Home');
  await page.keyboard.insertText('Saved before update 中文😀 ');
  phase('waiting for a held acknowledgment');
  await page.waitForFunction(() => window.__shellAcks.length > 0);
  await page.getByRole('button', { name: 'Save and refresh', exact: true }).click();
  phase('checking refresh waits for acknowledgment');
  await page.waitForTimeout(1100);
  check(await build(page) === a.build, 'save-and-refresh waits for the current server acknowledgment');
  check(await page.getByRole('button', { name: 'Save and refresh', exact: true }).isDisabled(), 'the update action exposes its saving state');
  phase('releasing held acknowledgments');
  await page.evaluate(() => {
    window.__holdShellAcks = false;
    for (const [socket, data] of window.__shellAcks.splice(0)) socket.dispatchEvent(new MessageEvent('message', { data }));
  });
  phase('waiting for release B');
  await page.waitForFunction(expected => document.querySelector('meta[name="ourdocs-build"]')?.content === expected, b.build);
  await surface(page).waitFor(); await saved(page);
  check((await surface(page).textContent()).includes('Saved before update 中文😀 '), 'saved body edits survive the update reload');
  check(await build(peer) === a.build, 'the other open editor stays on release A');
  check((await peer.evaluate(async id => (await fetch('/shell/' + id + '/styles.css')).status, a.build)) === 200, 'the old editor can still retrieve its immutable assets');
  phase('checking invalid title guard');
  const c = await publish('C'); await update(page);
  await page.locator('.document-title-button').click();
  await page.getByLabel('Document title', { exact: true }).fill('');
  await page.getByRole('button', { name: 'Save and refresh', exact: true }).click();
  await page.getByText('Changes could not be saved. Check your connection or resolve the document error, then try again.', { exact: true }).waitFor({ timeout: 20000 });
  await page.locator('.document-title-button').click();
  check(await build(page) === b.build && await page.getByLabel('Document title', { exact: true }).inputValue() === '', 'invalid title blocks reload and preserves the draft');
  await page.getByLabel('Document title', { exact: true }).fill('Title saved before upgrade');
  await page.getByRole('button', { name: 'Save and refresh', exact: true }).click();
  await page.waitForFunction(expected => document.querySelector('meta[name="ourdocs-build"]')?.content === expected, c.build);
  await surface(page).waitFor(); await saved(page);
  check(await page.locator('.document-title-button').textContent() === 'Title saved before upgrade', 'retry saves the title and then refreshes into C');
  phase('checking conflicting title guard');
  const d = await publish('D'); await update(page);
  await page.locator('.document-title-button').click();
  await page.getByLabel('Document title', { exact: true }).fill('My conflicting title');
  const remoteDocument = (await (await context.request.get(base + '/api/documents/welcome')).json()).document;
  const renamed = await context.request.put(base + '/api/documents/welcome/title', {
    headers: { 'X-Ourdocs-Request': '1' },
    data: { title: 'Peer title retained', title_revision: remoteDocument.title_revision },
  });
  assert.equal(renamed.status(), 200);
  await page.getByRole('button', { name: 'Save and refresh', exact: true }).click();
  await page.getByText('Someone changed the title to “Peer title retained”. Keep that title or explicitly save yours.', { exact: true }).waitFor();
  await page.getByText('Changes could not be saved. Check your connection or resolve the document error, then try again.', { exact: true }).waitFor({ timeout: 20000 });
  await page.getByRole('button', { name: 'Save and refresh', exact: true }).click();
  await page.waitForTimeout(1000);
  check((await (await context.request.get(base + '/api/documents/welcome')).json()).document.title === 'Peer title retained' &&
    await build(page) === c.build, 'retrying an update never implicitly overwrites a peer title conflict');
  await page.getByRole('button', { name: 'Use latest title', exact: true }).click();
  await page.waitForFunction(expected => document.querySelector('meta[name="ourdocs-build"]')?.content === expected, d.build);
  await surface(page).waitFor(); await saved(page);
  check(await page.locator('.document-title-button').textContent() === 'Peer title retained', 'resolving the title conflict permits the pending update');
  phase('checking localized refresh');
  const e = await publish('E'); await update(page);
  await page.locator('#chrome-language-trigger').click();
  await page.getByRole('option', { name: '中文', exact: true }).click();
  await page.getByRole('button', { name: '保存并刷新', exact: true }).waitFor();
  check(await page.getByRole('button', { name: '保存并刷新', exact: true }).isVisible(), 'update controls use locale catalogs');
  await page.setViewportSize({ width: 390, height: 844 });
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'the update prompt fits narrow screens');
  await page.screenshot({ path: join(output, 'narrow-ready.png'), fullPage: true });
  captureNavigation = true;
  console.log('Final refresh state', await page.evaluate(() => ({
    controller: navigator.serviceWorker.controller?.scriptURL,
    update: window[Symbol.for('ourdocs.shell-update')],
    dirty: [...(window[Symbol.for('ourdocs.unsaved')] || new Map())],
  })));
  phase('reloading final release');
  await page.reload(); await surface(page).waitFor(); await saved(page);
  check(await build(page) === e.build, 'ordinary browser refresh loads E without closing the old peer');
  check(await build(peer) === a.build, 'all updates leave the untouched peer on A');
  captureNavigation = false;
  phase('checking recovery from a failed update');
  const f = await publish('F');
  const offlineHtml = join(assets, 'shell', f.build, 'index.html');
  await rename(offlineHtml, offlineHtml + '.held');
  await page.evaluate(async () => {
    localStorage.setItem('ourdocs-refresh-test', 'keep-local-data');
    await (await caches.open('unrelated-test-cache')).put('/keep', new Response('keep'));
    await new Promise((resolve, reject) => {
      const open = indexedDB.open('ourdocs-local-v1', 1);
      open.onerror = () => reject(open.error);
      open.onsuccess = () => {
        const db = open.result;
        const tx = db.transaction('records', 'readwrite');
        tx.objectStore('records').put('unsubmitted draft', 'body:refresh-test:unopened:record');
        tx.oncomplete = () => { db.close(); resolve(); };
        tx.onabort = () => { db.close(); reject(tx.error); };
      };
    });
  });
  await page.evaluate(() => dispatchEvent(new Event('online')));
  const force = page.getByRole('button', { name: '强制刷新', exact: true });
  await force.waitFor();
  check(await page.getByText('自动更新失败。', { exact: true }).isVisible() && await build(page) === e.build,
    'a failed background update shows Force refresh while leaving the current editor open');
  await rename(offlineHtml + '.held', offlineHtml);
  await page.evaluate(() => history.replaceState(history.state, '', location.pathname + '?keep=1'));
  await force.click();
  await page.waitForFunction(expected => document.querySelector('meta[name="ourdocs-build"]')?.content === expected, f.build);
  await surface(page).waitFor(); await saved(page);
  check(new URL(page.url()).search === '?keep=1', 'force refresh restores the same document and its public URL');
  const recovery = await page.evaluate(async old => {
    const draft = await new Promise((resolve, reject) => {
      const open = indexedDB.open('ourdocs-local-v1', 1);
      open.onerror = () => reject(open.error);
      open.onsuccess = () => {
        const db = open.result;
        const get = db.transaction('records').objectStore('records').get('body:refresh-test:unopened:record');
        get.onsuccess = () => { db.close(); resolve(get.result); };
        get.onerror = () => { db.close(); reject(get.error); };
      };
    });
    return {
      oldCache: (await caches.keys()).includes('ourdocs-shell-v3-' + old),
      privateValue: localStorage.getItem('ourdocs-refresh-test'),
      otherCache: await (await (await caches.open('unrelated-test-cache')).match('/keep'))?.text(),
      account: (await fetch('/api/me')).status,
      draft,
    };
  }, e.build);
  check(!recovery.oldCache && recovery.otherCache === 'keep', 'force refresh clears OurDocs static caches and preserves unrelated caches');
  check(recovery.privateValue === 'keep-local-data' && recovery.account === 200 && recovery.draft === 'unsubmitted draft',
    'force refresh preserves local preferences, drafts and login');
  check((await surface(page).textContent()).includes('Saved before update 中文😀 '), 'force refresh preserves saved document text');
  check(errors.length === 0, 'no uncaught page errors: ' + errors.join(', '));
  await writeFile(join(output, 'result.json'), JSON.stringify({ assertions, errors }, null, 2));
  console.log('Shell update UI acceptance passed (' + assertions + ' assertions' + (compatibility ? '; compatibility' : '') + '). Evidence: ' + output);
} catch (error) {
  console.error('Update UI failure', error.message, errors);
  await writeFile(join(output, 'navigation.log'), navigationLog.join('\n'));
  await saveTrace().catch(error => console.error('Trace artifact preparation failed:', error.message));
  console.error('Update UI diagnostic', await page.locator('body').innerText({ timeout: 3000 }).catch(() => ''), errors);
  await page.screenshot({ path: join(output, 'failure.png'), fullPage: true, timeout: 3000 }).catch(() => {});
  throw error;
} finally {
  await saveTrace().catch(error => console.error('Trace artifact preparation failed:', error.message));
  console.log('Shell update cleanup started');
  await writeFile(join(output, 'server.log'), serverLog);
  try { await closeBrowser(browser); }
  finally {
    await stopChildServer(server);
    await writeFile(join(output, 'server.log'), serverLog);
  }
  console.log('Shell update cleanup completed');
}
