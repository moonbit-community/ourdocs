import { writeEditorCss } from './editor-css.mjs';
import { syntaxAssets } from './syntax-assets.mjs';
import { shellAssets } from './shell-assets.mjs';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { existsSync } from 'node:fs';
import { mkdir, mkdtemp, copyFile, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { chromium, request } from 'playwright';

const root = resolve(import.meta.dirname, '..');
const directory = await mkdtemp(join(root, '.preview/local-drafts-'));
const assets = join(directory, 'public');
await mkdir(assets);
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) await copyFile(join(root, 'frontend/public', file), join(assets, file));
await writeEditorCss(root, assets);
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);
const port = Number(process.env.OURDOCS_DRAFT_PORT || 4514);
const baseURL = 'http://127.0.0.1:' + port;
const env = { ...process.env, OURDOCS_DB: join(directory, 'data.sqlite'), OURDOCS_ASSETS: assets, OURDOCS_PORT: String(port) };
const dependencies = join(root, '.preview/editor-ci-deps');
if (process.platform === 'linux' && existsSync(join(dependencies, 'root'))) {
  const architecture = process.arch === 'arm64' ? 'aarch64-linux-gnu' : 'x86_64-linux-gnu';
  env.LD_LIBRARY_PATH = [join(dependencies, 'root/usr/lib', architecture), join(dependencies, 'root/lib', architecture), env.LD_LIBRARY_PATH].filter(Boolean).join(':');
  env.FONTCONFIG_FILE = join(dependencies, 'fonts.conf');
}
const seed = spawnSync(join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seed.status, 0, seed.stderr);
let server, serverLog = '';
async function start() {
  server = spawn(join(root, '_build/native/release/build/ourdocs/backend/server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  server.stdout.on('data', value => { serverLog += value; });
  server.stderr.on('data', value => { serverLog += value; });
  for (let attempt = 0; attempt < 100; attempt++) {
    if (server.exitCode !== null) throw new Error('Server exited: ' + serverLog);
    try { if ((await fetch(baseURL + '/api/health')).ok) return; } catch {}
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  throw new Error('Server startup timed out: ' + serverLog);
}
async function stop() {
  if (server && server.exitCode === null) { const ended = once(server, 'exit'); server.kill('SIGTERM'); await ended; }
}
const browser = await chromium.launch({ headless: true, env, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
await context.addInitScript(() => {
  const Native = window.WebSocket;
  window.__draftSockets = [];
  window.__draftHoldAcks = false; window.__draftAcks = [];
  window.WebSocket = class extends Native {
    constructor(...args) {
      super(...args); window.__draftSockets.push(this);
      this.addEventListener('message', event => {
        if (window.__draftHoldAcks && new Uint8Array(event.data)[3] === 3) {
          event.stopImmediatePropagation(); window.__draftAcks.push([this, event.data]);
        }
      });
    }
  };
});
if (process.env.OURDOCS_FORCE_FALLBACK === '1') await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
let page = await context.newPage();
const errors = [];
page.on('pageerror', error => errors.push(error.message));
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const api = await request.newContext({ baseURL, extraHTTPHeaders: { 'X-Ourdocs-Request': '1' } });
const unprotected = await request.newContext({ baseURL });
const titleInput = () => page.getByRole('textbox', { name: 'Document title', exact: true });
const titleButton = title => page.getByRole('button', { name: 'Edit title: ' + title, exact: true });
async function saved() { await page.locator('[data-save-status="saved"]').waitFor({ state: 'attached' }); }
async function login(target, username = 'alice') {
  await target.goto(baseURL + '/login');
  await target.getByLabel('Username or email', { exact: true }).fill(username);
  await target.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await target.getByRole('button', { name: 'Sign in', exact: true }).click();
  await target.locator('.workspace-content').waitFor();
}
async function openDocument(target = page) {
  await target.goto(baseURL + '/documents/welcome');
  await target.locator('.blocks-surface').waitFor();
}
async function insert(target, text) {
  // Title save/cancel restores heading focus after render. Let that queued
  // handoff finish before intentionally moving focus back into the editor.
  await target.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await target.locator('.blocks-surface').focus();
  await target.waitForFunction(() => {
    const element = document.querySelector('.blocks-surface');
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    return element && document.activeElement === element && manager?.active?.id === element.id;
  });
  await target.keyboard.press('ControlOrMeta+Home');
  await target.keyboard.insertText(text);
  await target.waitForFunction(text => document.querySelector('.blocks-surface')?.textContent.includes(text), text);
}
async function records(target, prefix = '') {
  return target.evaluate(prefix => new Promise((resolve, reject) => {
    const open = indexedDB.open('ourdocs-local-v1', 1);
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result, tx = db.transaction('records'), found = [];
      const cursor = tx.objectStore('records').openCursor();
      cursor.onsuccess = () => { const row = cursor.result; if (!row) return; if (row.key.startsWith(prefix)) found.push({key:row.key,value:row.value}); row.continue(); };
      tx.oncomplete = () => { db.close(); resolve(found); };
    };
  }), prefix);
}
async function bodyLocal(target = page) { await target.waitForFunction(() => document.querySelector('[data-body-local-status]')?.dataset.bodyLocalStatus === 'saved'); }
async function bodySynced(target = page) {
  await target.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
  await target.locator('[data-body-save-status="saved"]').waitFor({ state: 'attached' });
}
async function waitForBodyJournalCleanup() {
  const deadline = Date.now() + 8000;
  while ((await records(page, 'body:alice:welcome:')).length && Date.now() < deadline) {
    await page.waitForTimeout(50);
  }
}
async function reconnect() {
  await context.setOffline(false);
  await page.keyboard.press('ControlOrMeta+s');
  await bodySynced();
}
async function disconnect() {
  await context.setOffline(true);
  for (const target of context.pages()) {
    await target.evaluate(() => { for (const socket of window.__draftSockets || []) socket.close(); });
    if (await target.locator('.blocks-surface').count()) await target.locator('[data-connection-status="offline"]').waitFor({ state: 'attached' });
  }
}
let other;
try {
  await start();
  await login(page); await openDocument(); await bodySynced();
  await page.waitForFunction(async () =>
    (await navigator.serviceWorker.getRegistration())?.active?.state === 'activated');
  // Navigate after activation so the offline tests start on a controlled page.
  await page.reload();
  await page.waitForFunction(() => navigator.serviceWorker.controller?.state === 'activated');
  await bodySynced();
  check((await records(page, 'cache:alice:')).length >= 2, 'authorized metadata and body are cached per account');
  other = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
  const remote = await other.newPage();
  await login(remote, 'charlie'); await openDocument(remote); await bodySynced(remote);

  await disconnect();
  await page.evaluate(() => {
    const now = Date.now();
    window.__draftRealNow = Date.now;
    Date.now = () => now;
  });
  await insert(page, 'LOCAL OFFLINE 中文 🚀 ');
  await page.locator('[data-body-local-status="saving"]').waitFor({ state: 'attached' });
  check((await records(page, 'body:alice:welcome:')).length === 0, 'typing leaves the checkpoint queued until the pause');
  await page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { configurable: true, value: true });
    document.dispatchEvent(new Event('visibilitychange'));
    delete document.hidden;
  });
  await bodyLocal();
  const firstBodyCheckpoint = await records(page, 'body:alice:welcome:');
  check(firstBodyCheckpoint.length === 1, 'hiding the page checkpoints even before the pause elapses');
  const incrementalDraft = JSON.parse(firstBodyCheckpoint[0].value);
  check(incrementalDraft.version === 2 && incrementalDraft.updates.length > 0, 'the checkpoint persists transaction updates as a versioned journal');
  await page.evaluate(() => {
    Date.now = window.__draftRealNow;
    delete window.__draftRealNow;
  });
  await insert(page, 'SECOND OFFLINE CHECKPOINT ');
  await bodyLocal();
  const journal = await records(page, 'body:alice:welcome:');
  check(journal.length === 2 && journal.some(record => record.key === firstBodyCheckpoint[0].key && record.value === firstBodyCheckpoint[0].value), 'a later checkpoint appends and preserves the earlier recovery row');
  await page.getByRole('button', { name: /^Edit title:/ }).click();
  await titleInput().fill('Offline title draft');
  await page.locator('[data-title-local-status="saved"]').waitFor({ state: 'attached' });
  await titleInput().evaluate(input => {
    window.__titleWrites = [];
    window.__draftOriginalPut = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function(value, key) { if (String(key).startsWith('title:')) window.__titleWrites.push(JSON.parse(value).draft); return window.__draftOriginalPut.call(this, value, key); };
    input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, data: '' }));
    input.value = 'Offline title draft zhongwen';
    input.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertCompositionText', isComposing: true, data: 'zhongwen' }));
  });
  check((await records(page, 'title:alice:welcome:')).every(record => !JSON.parse(record.value).draft.includes('zhongwen')), 'title composition preedit is not written into durable recovery records');
  await titleInput().evaluate(input => {
    input.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, data: '' }));
    input.value = 'Offline title draft';
    input.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertFromComposition', isComposing: false, data: '' }));
  });
  await page.waitForTimeout(50);
  check(await page.evaluate(() => window.__titleWrites.every(value => !value.includes('zhongwen'))), 'compositionend preceding the final input never checkpoints pinyin');
  await page.evaluate(() => { IDBObjectStore.prototype.put = window.__draftOriginalPut; });
  check((await records(page, 'body:alice:welcome:')).length === 2, 'unsynced body keeps its durable writer journal');
  check((await records(page, 'title:alice:welcome:')).length === 1, 'title draft is stored separately from body changes');
  await page.screenshot({ path: join(directory, 'offline-desktop.png'), fullPage: true });
  await page.close({ runBeforeUnload: false });
  page = await context.newPage(); page.on('pageerror', error => errors.push(error.message));
  await openDocument();
  await page.waitForFunction(() => document.querySelector('.blocks-surface')?.textContent.includes('LOCAL OFFLINE 中文 🚀 '));
  check(await titleInput().inputValue() === 'Offline title draft', 'forced page close and offline reopen recover the title draft');
  check((await page.locator('.blocks-surface').textContent()).includes('SECOND OFFLINE CHECKPOINT LOCAL OFFLINE 中文 🚀 '), 'offline reopening replays both body checkpoints');
  check(await page.getByRole('alert').filter({ hasText: 'Offline' }).count() === 1, 'offline identity is disclosed instead of claiming online authorization');

  await insert(remote, 'REMOTE CONCURRENT '); await bodySynced(remote);
  await remote.getByRole('button', { name: /^Edit title:/ }).click();
  await remote.getByRole('textbox', { name: 'Document title', exact: true }).fill('Remote renamed title');
  await remote.getByRole('textbox', { name: 'Document title', exact: true }).blur();
  await remote.getByRole('button', { name: 'Edit title: Remote renamed title', exact: true }).waitFor();
  await remote.locator('[data-save-status="saved"]').waitFor({ state: 'attached' });
  await context.setOffline(false);
  await page.keyboard.press('ControlOrMeta+s');
  await page.waitForFunction(() => {
    const text = document.querySelector('.blocks-surface')?.textContent;
    return text.includes('LOCAL OFFLINE 中文 🚀 ') && text.includes('REMOTE CONCURRENT ');
  });
  await bodySynced();
  check((await page.locator('.blocks-surface').textContent()).includes('REMOTE CONCURRENT '), 'recovered CRDT merges concurrent server edits');
  await page.getByRole('alert').filter({ hasText: 'Someone changed the title' }).waitFor();
  if (!(await titleInput().count())) await page.locator('.document-title-button').click();
  check(await titleInput().inputValue() === 'Offline title draft', 'recovered title retains draft when its base revision conflicts');
  await page.getByRole('button', { name: 'Save my title', exact: true }).click();
  await titleButton('Offline title draft').waitFor();
  await page.waitForFunction(() => document.querySelector('[data-body-local-status]')?.dataset.bodyLocalStatus === 'ready');
  await waitForBodyJournalCleanup();
  check((await records(page, 'body:alice:welcome:')).length === 0, 'matching durable server acknowledgement clears recovered body records');
  check((await records(page, 'title:alice:welcome:')).length === 0, 'explicit title save clears only its recovered title record');
  await page.reload(); await bodySynced(); await titleButton('Offline title draft').waitFor();
  check((await page.locator('.blocks-surface').textContent()).includes('LOCAL OFFLINE'), 'merged edits survive a subsequent online reload');
  await titleButton('Offline title draft').click(); await titleInput().fill('Temporary reverted title');
  await page.locator('[data-title-local-status="saved"]').waitFor({ state: 'attached' });
  await titleInput().fill('Offline title draft');
  await page.waitForTimeout(50);
  check((await records(page, 'title:alice:welcome:')).length === 0, 'reverting an unsubmitted title to its acknowledged value clears that local candidate');
  await titleInput().press('Escape');

  await page.evaluate(() => { window.__draftHoldAcks = true; });
  await insert(page, 'ACK FIRST '); await bodyLocal();
  await page.waitForFunction(() => window.__draftAcks.length > 0);
  await insert(page, 'ACK SECOND '); await bodyLocal();
  await page.evaluate(() => { const [socket, data] = window.__draftAcks.shift(); socket.dispatchEvent(new MessageEvent('message', { data })); });
  await page.waitForFunction(() => window.__draftAcks.length > 0);
  check((await records(page, 'body:alice:welcome:')).length > 0, 'an acknowledgement for an older generation does not delete a later local draft');
  await page.evaluate(() => {
    window.__draftHoldAcks = false;
    for (const [socket, data] of window.__draftAcks.splice(0)) socket.dispatchEvent(new MessageEvent('message', { data }));
  });
  await bodySynced();
  check((await records(page, 'body:alice:welcome:')).length > 0, 'acknowledged edits remain in the journal until idle baseline refresh');
  await waitForBodyJournalCleanup();
  check((await records(page, 'body:alice:welcome:')).length === 0, 'the matching final acknowledgement clears the current writer record');

  // Server acknowledgement must not remove the outbox before its replacement
  // offline baseline commits. Simulate a quota error only for that baseline.
  await page.evaluate(() => {
    window.__baselinePut = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function(value, key) {
      if (String(key) === 'cache:alice:%2Fapi%2Fdocuments%2Fwelcome') throw new DOMException('baseline quota', 'QuotaExceededError');
      return window.__baselinePut.call(this, value, key);
    };
  });
  await insert(page, 'ACK BASELINE MUST SURVIVE '); await bodySynced();
  await page.locator('[data-body-local-status="error"]').waitFor({ state: 'attached' });
  check((await records(page, 'body:alice:welcome:')).length > 0, 'failed acknowledged-baseline write retains the recovery outbox');
  await disconnect(); await page.close({ runBeforeUnload: false });
  page = await context.newPage(); page.on('pageerror', error => errors.push(error.message));
  await openDocument();
  check((await page.locator('.blocks-surface').textContent()).includes('ACK BASELINE MUST SURVIVE '), 'offline reopen retains acknowledged edits even when baseline replacement failed');
  await reconnect();

  // A slow response fetched before another writer's Ack must not downgrade
  // the shared offline baseline after that writer's outbox has been cleared.
  let releaseOld, oldFetched;
  const heldOld = new Promise(resolve => { releaseOld = resolve; });
  const fetchedOld = new Promise(resolve => { oldFetched = resolve; });
  const late = await context.newPage();
  await late.routeWebSocket('**/sync*', socket => socket.close());
  await late.route('**/api/documents/welcome', async route => {
    const response = await route.fetch(); oldFetched(); await heldOld; await route.fulfill({ response });
  });
  await late.goto(baseURL + '/documents/welcome'); await fetchedOld;
  await insert(page, 'NEWER ACKNOWLEDGED BASELINE '); await bodySynced();
  await waitForBodyJournalCleanup();
  const newestBaseline = JSON.parse((await records(page, 'cache:alice:%2Fapi%2Fdocuments%2Fwelcome'))[0].value).content.revision;
  releaseOld(); await late.locator('.blocks-surface').waitFor();
  check(JSON.parse((await records(page, 'cache:alice:%2Fapi%2Fdocuments%2Fwelcome'))[0].value).content.revision >= newestBaseline, 'a delayed document GET cannot downgrade a newer acknowledged offline baseline');
  await late.close({ runBeforeUnload: false });

  const second = await context.newPage(); await openDocument(second); await bodySynced(second);
  await disconnect();
  await insert(page, 'FIRST TAB '); await bodyLocal();
  await insert(second, 'SECOND TAB '); await bodyLocal(second);
  check((await records(page, 'body:alice:welcome:')).length === 2, 'same-account tabs keep independent writer records');
  await page.getByRole('button', { name: /^Edit title:/ }).click(); await titleInput().fill('First tab title draft');
  await page.locator('[data-title-local-status="saved"]').waitFor({ state: 'attached' });
  await second.getByRole('button', { name: /^Edit title:/ }).click();
  await second.getByRole('textbox', { name: 'Document title', exact: true }).fill('Second tab title draft');
  await second.locator('[data-title-local-status="saved"]').waitFor({ state: 'attached' });
  await page.close({ runBeforeUnload: false }); await second.close({ runBeforeUnload: false });
  page = await context.newPage(); page.on('pageerror', error => errors.push(error.message));
  await openDocument();
  await page.waitForFunction(() => {
    const text = document.querySelector('.blocks-surface')?.textContent;
    return text.includes('FIRST TAB ') && text.includes('SECOND TAB ');
  });
  check(true, 'recovery merges every closed-tab body draft without last-writer overwrites');
  check(await page.getByRole('button', { name: 'Recover title: First tab title draft', exact: true }).count() === 1 &&
    await page.getByRole('button', { name: 'Recover title: Second tab title draft', exact: true }).count() === 1, 'conflicting title drafts from different tabs remain separate recovery choices');
  await page.getByRole('button', { name: 'Recover title: Second tab title draft', exact: true }).click();
  await page.waitForFunction(() => document.getElementById('document-title-input')?.value === 'Second tab title draft');
  check(await titleInput().inputValue() === 'Second tab title draft', 'a recovered title is an explicit user choice rather than a last-writer overwrite');
  await reconnect();
  if (await titleInput().count()) await titleInput().blur();
  await titleButton('Second tab title draft').waitFor();
  await saved();

  await disconnect(); await insert(page, 'ACCOUNT PRIVATE DRAFT '); await bodyLocal();
  check(!(await remote.locator('.blocks-surface').textContent()).includes('ACCOUNT PRIVATE DRAFT'), 'the account-isolation fixture contains an unsent local edit');
  await page.close({ runBeforeUnload: false }); await context.setOffline(false);
  // Changing the cookie behind an old tab must not upload its recovered edits
  // under another account, even when that account is also a space member.
  await context.request.post(baseURL + '/api/login', { headers: { 'X-Ourdocs-Request': '1' }, data: { username: 'charlie', password: 'Ourdocs123!' } });
  page = await context.newPage(); page.on('pageerror', error => errors.push(error.message));
  await openDocument(); await bodySynced();
  check(!(await page.locator('.blocks-surface').textContent()).includes('ACCOUNT PRIVATE DRAFT'), 'another account never reads the original account outbox');
  check((await records(page, 'body:alice:welcome:')).length >= 1, 'account switching retains the original account recovery records');
  const wrongOwner = await context.request.put(baseURL + '/api/documents/welcome/title', { headers: { 'X-Ourdocs-Request': '1', 'X-Ourdocs-User': 'alice' }, data: { title: 'Wrong owner', title_revision: 1 } });
  check(wrongOwner.status() === 401, 'server rejects a cached operation whose owner differs from the cookie identity');
  const wrongSocket = await page.evaluate(() => new Promise(resolve => {
    const socket = new WebSocket(new URL('/api/documents/welcome/sync?owner=alice', location.href).href.replace(/^http/, 'ws'));
    let opened = false; socket.onopen = () => { opened = true; socket.close(); };
    socket.onclose = () => resolve(opened);
  }));
  check(!wrongSocket, 'a cached WebSocket connection cannot upgrade under another account');
  await page.locator('#account-menu-trigger').click();await page.getByRole('menuitem',{name:'Sign out',exact:true}).click();
  await login(page, 'alice'); await openDocument();
  await page.waitForFunction(() => document.querySelector('.blocks-surface')?.textContent.includes('ACCOUNT PRIVATE DRAFT'));
  await bodySynced();
  check(true, 'original account can recover and sync its retained draft after signing back in');

  await page.evaluate(() => {
    window.__originalPut = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function(value, key) {
      if (String(key).startsWith('body:')) throw new DOMException('test quota', 'QuotaExceededError');
      return window.__originalPut.call(this, value, key);
    };
  });
  await disconnect(); await insert(page, 'QUOTA PRESERVED IN MEMORY ');
  await page.locator('[data-body-local-status="error"]').waitFor({ state: 'attached' });
  check((await page.locator('.blocks-surface').textContent()).includes('QUOTA PRESERVED IN MEMORY'), 'storage failure preserves the in-memory editor and shows a local-save error');
  await page.evaluate(() => { IDBObjectStore.prototype.put = window.__originalPut; });
  await bodyLocal();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.locator('#workspace-sidebar-navigation-trigger').waitFor();
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'local save and offline states fit the narrow viewport');
  await page.screenshot({ path: join(directory, 'offline-mobile.png'), fullPage: true });
  await reconnect();
  await page.evaluate(() => new Promise(resolve => {
    const request = indexedDB.open('ourdocs-local-v1', 1);
    request.onsuccess = () => {
      const db = request.result, tx = db.transaction('records', 'readwrite');
      tx.objectStore('records').put('invalid draft', 'body:alice:welcome:corrupt');
      tx.objectStore('records').put('invalid title draft', 'title:alice:welcome:corrupt');
      tx.oncomplete = () => { db.close(); resolve(); };
    };
  }));
  await page.reload(); await page.locator('.blocks-surface').waitFor();
  await page.locator('[data-body-local-status="error"]').waitFor({ state: 'attached' });
  check(await page.getByRole('button', { name: 'Recover title: First tab title draft', exact: true }).count() <= 1, 'identical title recovery candidates are shown once even when multiple writer records remain');
  check((await records(page, 'body:alice:welcome:corrupt')).length === 1, 'a malformed recovery record is retained rather than deleted after a server acknowledgement');
  check((await records(page, 'title:alice:welcome:corrupt')).length === 1, 'a malformed title record is retained without replacing valid candidates');
  check((await page.locator('.blocks-surface').textContent()).includes('ACCOUNT PRIVATE DRAFT'), 'a malformed local record does not replace the valid server document');
  const denied = await browser.newContext({ serviceWorkers: 'block' });
  await denied.addInitScript(() => {
    Object.defineProperty(window, 'indexedDB', { get() { throw new DOMException('disabled', 'SecurityError'); } });
    Storage.prototype.getItem = function() { throw new DOMException('disabled', 'SecurityError'); };
    Storage.prototype.setItem = function() { throw new DOMException('disabled', 'SecurityError'); };
  });
  const deniedPage = await denied.newPage();
  await login(deniedPage); await openDocument(deniedPage); await bodySynced(deniedPage);
  check(await deniedPage.locator('[data-body-local-status="error"]').count() === 1, 'storage-disabled browsers retain online editing and show recovery is unavailable');
  await denied.close();
  check(errors.length === 0, 'no browser exceptions: ' + errors.join(', '));
  console.log('Local drafts passed (' + assertions + ' assertions). Evidence: ' + directory);
} catch (error) {
  await page.screenshot({ path: join(directory, 'failure.png'), fullPage: true });
  console.error(await page.locator('body').innerText()); throw error;
} finally {
  await context.setOffline(false);
  for (const target of context.pages()) target.on('dialog', dialog => dialog.accept());
  await other?.close(); await context.close(); await browser.close(); await api.dispose(); await unprotected.dispose(); await stop();
  await writeFile(join(directory, 'server.log'), serverLog);
}
