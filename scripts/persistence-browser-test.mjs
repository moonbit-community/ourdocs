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
const directory = await mkdtemp(join(root, '.preview/persistence-'));
const assets = join(directory, 'public');
await mkdir(assets);
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) await copyFile(join(root, 'frontend/public', file), join(assets, file));
await copyFile(join(root, 'editor/theme.css'), join(assets, 'editor.css'));
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);
const port = Number(process.env.OURDOCS_PERSISTENCE_PORT || 4502);
const baseURL = `http://127.0.0.1:${port}`;
const env = { ...process.env, OURDOCS_DB: join(directory, 'data.sqlite'), OURDOCS_ASSETS: assets, OURDOCS_PORT: String(port) };
const seed = spawnSync(join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seed.status, 0, seed.stderr);
const fixtureSchema = spawnSync('sqlite3', [env.OURDOCS_DB, 'PRAGMA user_version;'], {encoding:'utf8'});
assert.equal(fixtureSchema.status, 0, fixtureSchema.stderr);
const fixtureVersion = Number(fixtureSchema.stdout.trim());
assert.ok(Number.isInteger(fixtureVersion) && fixtureVersion >= 2);
// Reproduce a version-1 database without losing the preexisting users/paragraphs.
const legacy = spawnSync('sqlite3', [env.OURDOCS_DB, "CREATE TABLE persistence_fixture_states AS SELECT * FROM document_states WHERE document_id <> 'welcome'; DROP TABLE document_states; PRAGMA user_version = 1;"], { encoding: 'utf8' });
assert.equal(legacy.status, 0, legacy.stderr);
let server;
let serverLog = '';
const start = async () => {
  server = spawn(join(root, '_build/native/release/build/ourdocs/backend/server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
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
    window.__holdAcks = false;
    window.__heldAcks = [];
    window.__failSync = false;
    window.__sockets = [];
    window.__socketCloses = [];
    window.WebSocket = class extends Native {
      constructor(...args) {
        super(...args);
        window.__sockets.push(this);
        this.addEventListener('close', event => window.__socketCloses.push({code:event.code,reason:event.reason}));
        this.addEventListener('open', () => {
          // Drive the provider's existing policy-error path without invalidating
          // the session used by the independent logout regression below.
          if (window.__failSync) this.dispatchEvent(new CloseEvent('close', { code: 1008, reason: 'access' }));
        });
        this.addEventListener('message', event => {
          if (window.__holdAcks && new Uint8Array(event.data)[3] === 3) {
            event.stopImmediatePropagation();
            window.__heldAcks.push([this, event.data]);
          }
        });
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

try {
  await start();
  // Migration coverage starts with one legacy document; preserve unrelated
  // canonical rich fixtures, whose flattened projection is not a new document.
  const restoreFixtures = spawnSync('sqlite3', [env.OURDOCS_DB, 'BEGIN; INSERT INTO document_states SELECT * FROM persistence_fixture_states; DROP TABLE persistence_fixture_states; PRAGMA user_version = ' + fixtureVersion + '; COMMIT;'], { encoding: 'utf8' });
  assert.equal(restoreFixtures.status, 0, restoreFixtures.stderr);
  check((await api.get('/api/documents/welcome')).status() === 401, 'anonymous load rejected');
  check((await api.put('/api/documents/welcome/state', { data: {} })).status() === 401, 'anonymous save rejected');
  await api.post('/api/login', { data: { username: 'alice', password: 'Ourdocs123!' } });
  const initial = (await (await api.get('/api/documents/welcome')).json()).content;
  check(initial.schema_version === 1 && initial.revision === 1 && initial.state.length > 0, 'GET bootstraps canonical state');
  check((await (await api.get('/api/documents/welcome')).json()).content.state === initial.state, 'repeated GET preserves identical CRDT identity');
  for (const invalid of [{ ...initial, schema_version: 999 }, { ...initial, state: '!bad' }, { ...initial, state: 'AAAA' }, { ...initial, revision: 0 }]) {
    check((await api.put('/api/documents/welcome/state', { data: invalid })).status() === 400, 'malformed/unsupported state rejected');
  }
  const noHeader = await request.newContext({ baseURL, storageState: await api.storageState() });
  check((await noHeader.put('/api/documents/welcome/state', { data: initial })).status() === 403, 'save requires same-origin request header');
  await noHeader.dispose();
  check((await api.put('/api/documents/architecture/state', { data: initial })).status() === 404, 'non-member cannot write');
  check((await api.put('/api/documents/welcome/state', { data: { ...initial, state: 'A'.repeat(2800001) } })).status() === 413, 'oversized stream rejected');
  check((await (await api.get('/api/documents/welcome')).json()).content.revision === 1, 'invalid requests leave durable revision untouched');

  const a = await open();
  check(await a.locator('[data-block-id]').count() === 6, 'legacy paragraphs preserved');
  // Selection changes must repaint in the integrated editor even though the
  // persistence observer deliberately ignores selection-only transactions.
  async function clickWithinSelection(reverse, multiline, contextMenu = false) {
    const endpoints = await surface(a).evaluate((element, multiline) => {
      const blocks = [...element.querySelectorAll('[data-block-id]')];
      const point = (block, offset) => {
        const node = block.firstChild;
        const range = document.createRange(); range.setStart(node, offset); range.collapse(true);
        const rect = range.getBoundingClientRect();
        return { x: rect.x + 1, y: rect.y + rect.height / 2 };
      };
      return [point(blocks[0], 1), point(multiline ? blocks[1] : blocks[0], 16)];
    }, multiline);
    const from = endpoints[reverse ? 1 : 0], to = endpoints[reverse ? 0 : 1];
    await a.mouse.move(from.x, from.y); await a.mouse.down();
    await a.mouse.move(to.x, to.y, { steps: 8 }); await a.mouse.up();
    await a.waitForFunction(() => CSS.highlights.has('ourdocs-blocks-selection'));
    await a.locator('[data-floating-panel="selection"]').waitFor({ state: 'visible' });
    await a.evaluate(() => { window.__retiredHighlight = CSS.highlights.get('ourdocs-blocks-selection'); });
    // Choose a real text hit after the floating toolbar has been placed. A
    // coordinate captured before selection can become covered by that toolbar.
    const collapse = await surface(a).evaluate(element => {
      const state = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
      const block = element.querySelector('[data-block-id]');
      const node = block.firstChild;
      const start = Math.min(state.anchor, state.focus);
      const end = Math.min(Math.max(state.anchor, state.focus), node.length);
      for (let offset = start + 1; offset < end; offset++) {
        const range = document.createRange(); range.setStart(node, offset); range.collapse(true);
        const rect = range.getBoundingClientRect();
        const x = rect.x + 1, y = rect.y + rect.height / 2;
        if (block.contains(document.elementFromPoint(x, y))) return { x, y, offset };
      }
      throw new Error('No uncovered text position inside the selection.');
    });
    if (contextMenu) {
      await a.mouse.click(collapse.x, collapse.y, { button: 'right' });
      // Safari's native menu creates a DOM selection over the rendered text,
      // separate from the editor and the shadow textarea's selection. Headless
      // WebKit does not open that OS menu, so reproduce its DOM side effect.
      await surface(a).evaluate((element, multiline) => {
        const blocks = [...element.querySelectorAll('[data-block-id]')];
        const range = document.createRange();
        range.setStart(blocks[0].firstChild, 1);
        range.setEnd((multiline ? blocks[1] : blocks[0]).firstChild, 16);
        const selection = document.getSelection(); selection.removeAllRanges(); selection.addRange(range);
      }, multiline);
    }
    await a.mouse.click(collapse.x, collapse.y);
    await a.waitForFunction(() => {
      const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
      const entry = manager.active;
      return entry && entry.state.anchor === entry.state.focus && !CSS.highlights.has('ourdocs-blocks-selection') &&
        !entry.element.parentElement.querySelector('[data-blocks-caret]').hidden;
    });
    check(await a.evaluate(() => window.__retiredHighlight.size === 0), 'integrated selection collapse invalidates the retired highlight ranges');
    const state = await surface(a).evaluate(element => {
      const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
      const state = manager.entries.get(element.id).state;
      return { anchor: state.anchor, focus: state.focus, native: window.getSelection()?.toString(),
        start: manager.context.selectionStart, end: manager.context.selectionEnd };
    });
    check(state.anchor === collapse.offset && state.focus === collapse.offset && state.start === collapse.offset && state.end === collapse.offset && !state.native,
      `integrated ${contextMenu ? 'context-menu ' : ''}${reverse ? 'backward' : 'forward'} ${multiline ? 'multiblock' : 'single-line'} selection collapses at the click without residual selection`);
  }
  const revisionBeforeSelection = (await (await api.get('/api/documents/welcome')).json()).content.revision;
  await clickWithinSelection(false, false);
  await clickWithinSelection(true, false);
  await clickWithinSelection(false, true);
  await clickWithinSelection(true, true);
  await clickWithinSelection(false, false, true);
  await clickWithinSelection(true, false, true);
  await clickWithinSelection(false, true, true);
  await clickWithinSelection(true, true, true);
  await new Promise(resolve => setTimeout(resolve, 900));
  check((await (await api.get('/api/documents/welcome')).json()).content.revision === revisionBeforeSelection,
    'selection-only changes repaint without triggering persistence');
  await insert(a, 'Saved  中文 🚀 ');
  await saved(a);
  const first = (await (await api.get('/api/documents/welcome')).json()).content;
  check(first.revision > 1, 'autosave acknowledged only after server revision advances');
  await a.reload();
  await hasText(a, 'Saved  中文 🚀 ');
  await saved(a);
  check(true, 'reload restores text and repeated whitespace');
  await stop();
  await start();
  await a.reload();
  await hasText(a, 'Saved  中文 🚀 ');
  await saved(a);
  check(true, 'server restart restores on-disk CRDT state and session');

  const b = await open('charlie');
  await insert(a, 'First tab ');
  await saved(a);
  await insert(b, 'Second tab ');
  await saved(b);
  await hasText(b, 'First tab ');
  await hasText(b, 'Second tab ');
  check(true, 'stale tab merges remote changes before retrying save');
  await b.keyboard.press('ControlOrMeta+z');
  await b.waitForFunction(() => !document.querySelector('.blocks-surface').textContent.includes('Second tab '));
  await saved(b);
  check((await surface(b).textContent()).includes('First tab '), 'undo preserves the other tab edit');
  await a.reload();
  await hasText(a, 'First tab ');
  await saved(a);
  check(!(await surface(a).textContent()).includes('Second tab '), 'merged undo persists');

  // Hold a durable acknowledgment, then edit again before it arrives.
  await a.evaluate(() => { window.__holdAcks = true; });
  await insert(a, 'In flight one ');
  await a.waitForFunction(() => window.__heldAcks.length > 0);
  await insert(a, 'In flight two ');
  await a.locator('[data-save-status="editing"]').waitFor({ state: 'attached' });
  check(await status(a).getAttribute('data-body-save-status') === 'saving', 'new edits show Editing without acknowledging an in-flight save');
  await a.evaluate(() => {
    window.__holdAcks = false;
    for (const [socket, data] of window.__heldAcks.splice(0)) socket.dispatchEvent(new MessageEvent('message', { data }));
  });
  await saved(a);
  await a.reload();
  await hasText(a, 'In flight one ');
  await hasText(a, 'In flight two ');
  await saved(a);
  check(true, 'edits made during save get a second durable save');

  await a.evaluate(() => {
    window.__failSync = true;
    for (const socket of window.__sockets.filter(socket => socket.readyState === WebSocket.OPEN)) {
      socket.dispatchEvent(new CloseEvent('close', { code: 1008, reason: 'access' }));
    }
  });
  await insert(a, 'Retry content ');
  await a.locator('[data-save-status="error"]').waitFor({ state: 'attached' });
  check((await surface(a).textContent()).includes('Retry content '), 'connection policy error preserves local edits');
  a.once('dialog', dialog => dialog.dismiss());
  await a.getByRole('link', { name: 'Design principles: let the content lead', exact: true }).click();
  check(new URL(a.url()).pathname === '/documents/welcome', 'canceling navigation retains unsaved editor');
  a.once('dialog', dialog => dialog.dismiss());
  await a.locator('#account-menu-trigger').click();await a.getByRole('menuitem',{name:'Sign out',exact:true}).click();
  check(await surface(a).count() === 1, 'canceling sign-out retains unsaved editor');
  // Confirming sign-out is not evidence that an asynchronous logout succeeded.
  await a.route('**/api/logout', route => route.abort());
  a.once('dialog', dialog => dialog.accept());
  await a.locator('#account-menu-trigger').click();await a.getByRole('menuitem',{name:'Sign out',exact:true}).click();
  await a.getByRole('alert').waitFor();
  check(await a.evaluate(() => [...window[Symbol.for('ourdocs.unsaved')].values()].some(Boolean)),
    'failed confirmed sign-out retains the unsaved-work guard');
  a.once('dialog', dialog => dialog.dismiss());
  await a.getByRole('link', { name: 'Design principles: let the content lead', exact: true }).click();
  check(new URL(a.url()).pathname === '/documents/welcome', 'failed sign-out still warns before discarding edits');
  await a.unroute('**/api/logout');
  await a.locator('#chrome-language-trigger').click(); await a.getByRole('option', {name:'中文',exact:true}).click();
  await a.waitForFunction(() => document.querySelector('[data-save-status=error]')?.dataset.tooltip === '文档已不存在或你已失去访问权限。修改尚未保存。');
  check(true, 'localized save failure remains available in the status tooltip');
  check((await surface(a).textContent()).includes('Retry content '), 'locale switch retains unsaved content');
  await a.evaluate(() => { window.__failSync = false; });
  await a.getByRole('button', { name: '重试保存', exact: true }).click();
  await saved(a);
  await a.locator('#chrome-language-trigger').click(); await a.getByRole('option', {name:'English',exact:true}).click();
  await a.reload();
  await hasText(a, 'Retry content ');
  await saved(a);
  check(true, 'explicit retry persists failed save');

  // An acknowledgment landing inside composition must wait for completion.
  await a.evaluate(() => { window.__holdAcks = true; });
  await insert(a, 'Before IME ');
  await a.waitForFunction(() => window.__heldAcks.length > 0);
  const releaseIme = () => a.evaluate(() => {
    window.__holdAcks = false;
    for (const [socket, data] of window.__heldAcks.splice(0)) socket.dispatchEvent(new MessageEvent('message', { data }));
  });
  // Native IME through CDP, plus adapter event ordering in Firefox/WebKit below.
  if (engine === 'chromium' && process.env.OURDOCS_FORCE_FALLBACK !== '1') {
    const cdp = await a.context().newCDPSession(a);
    await surface(a).click();
    await a.keyboard.press('ControlOrMeta+Home');
    const before = (await (await api.get('/api/documents/welcome')).json()).content.revision;
    await cdp.send('Input.imeSetComposition', { text: 'zhongwen', selectionStart: 8, selectionEnd: 8 });
    await releaseIme();
    await new Promise(resolve => setTimeout(resolve, 1100));
    check((await (await api.get('/api/documents/welcome')).json()).content.revision === before, 'active pinyin is not persisted');
    await cdp.send('Input.insertText', { text: '中文输入' });
    await saved(a);
    await a.reload();
    await hasText(a, '中文输入');
    check(!(await surface(a).textContent()).includes('zhongwen'), 'only finalized IME text survives reload');
    await cdp.detach();
  }
  if (engine !== 'chromium' || process.env.OURDOCS_FORCE_FALLBACK === '1') {
    await surface(a).click();
    await a.keyboard.press('ControlOrMeta+Home');
    const before = (await (await api.get('/api/documents/welcome')).json()).content.revision;
    await surface(a).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      window.__imeBase = { value: input.value, start: input.selectionStart, end: input.selectionEnd };
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
      for (const preedit of ['zh', 'zhongwen', 'zhongwen'.repeat(8)]) {
        const base = window.__imeBase;
        input.value = base.value.slice(0, base.start) + preedit + base.value.slice(base.end);
        input.setSelectionRange(base.start + preedit.length, base.start + preedit.length);
        input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: preedit }));
      }
    });
    await releaseIme();
    await new Promise(resolve => setTimeout(resolve, 1100));
    check((await (await api.get('/api/documents/welcome')).json()).content.revision === before, 'compatibility IME preedit is not persisted');
    await surface(a).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      const base = window.__imeBase;
      input.value = base.value.slice(0, base.start) + '中文输入' + base.value.slice(base.end);
      input.setSelectionRange(base.start + 4, base.start + 4);
      input.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '中文输入' }));
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertFromComposition', isComposing: false, data: '中文输入' }));
    });
    await saved(a);
    await a.reload();
    await hasText(a, '中文输入');
    check(!(await surface(a).textContent()).includes('zhongwen'), 'compatibility IME persists only the final Chinese text');
  }

  // Rich structure and inline marks must round-trip, not just plain text.
  await surface(a).click();
  await a.keyboard.press('ControlOrMeta+Home');
  await a.keyboard.press('ControlOrMeta+Shift+ArrowRight');
  await a.getByRole('button', { name: 'Bold', exact: true }).click();
  await chooseBlockType(a, 'heading2');
  await chooseBlockType(a, 'quote');
  await surface(a).locator('blockquote h2 strong').waitFor();
  await saved(a);
  await a.reload();
  await surface(a).locator('blockquote h2 strong').waitFor();
  await saved(a);
  check(true, 'headings, quotes and inline marks survive reload');
  if (engine === 'chromium' && process.env.OURDOCS_FORCE_FALLBACK !== '1') {
    const smoke = spawnSync(process.execPath, ['scripts/browser-test.mjs'], { cwd: root, env: { ...process.env, OURDOCS_URL: baseURL, OURDOCS_SCREENSHOTS: join(directory, 'smoke') }, encoding: 'utf8', timeout: 120000 });
    check(smoke.status === 0, `existing authenticated workspace acceptance: ${smoke.stdout} ${smoke.stderr}`);
    console.log(smoke.stdout.trim());
  }
  await surface(a).click(); await a.keyboard.press('ControlOrMeta+a'); await a.keyboard.press('Backspace');
  await chooseBlockType(a, 'paragraph');
  if (await surface(a).locator('blockquote').count()) await chooseBlockType(a, 'quote');
  await a.keyboard.type('## '); await a.keyboard.type('**Markdown**');
  await surface(a).locator('h2 strong').waitFor(); await saved(a);
  await a.reload(); await surface(a).locator('h2 strong').waitFor(); await saved(a);
  check(await surface(a).locator('h2 strong').textContent() === 'Markdown', 'typed Markdown structure and inline formatting persist after reload');
  await surface(a).click();
  await a.keyboard.press('ControlOrMeta+a');
  await a.keyboard.insertText('Code persistence');
  await hasText(a, 'Code persistence');
  await chooseBlockType(a, 'code-block');
  const code = 'fn main {\n\tprintln("中文😀")  \n}\n\n';
  await a.keyboard.press('ControlOrMeta+a');
  await a.keyboard.insertText(code);
  await hasText(a, 'println("中文😀")');
  await saved(a);
  const codeContent = (await (await api.get('/api/documents/welcome')).json()).content;
  check(codeContent.schema_version === 5, 'first code save activates schema 5');
  check((await api.put('/api/documents/welcome/state', { data: { ...codeContent, schema_version: 4 } })).status() === 400,
    'pre-code writer cannot overwrite code content');
  await a.reload();
  await surface(a).locator('[data-code-language="moonbit"]').waitFor();
  await saved(a);
  check(await surface(a).locator('[data-code-language="moonbit"]').textContent() === code,
    'code language, embedded LF, tabs, trailing spaces and Unicode survive reload');

  const codeHeightGrip = page => surface(page).getByRole('separator', { name: 'Resize code block' });
  const waitForCodeHeight = (page, expected) => page.waitForFunction(height =>
    document.querySelector('.blocks-code-container[data-code-height-limited="true"] .blocks-code-frame')
      ?.style.getPropertyValue('--blocks-code-height') === height, expected);
  const waitForCodeDisplay = page => page.waitForFunction(() =>
    document.querySelector('.blocks-code-block')?.dataset.wordWrap === 'true' &&
    document.querySelector('.blocks-code-block')?.dataset.bracketMatching === 'false' &&
    document.querySelector('.blocks-code-body')?.dataset.lineNumbers === 'false' &&
    document.querySelector('.blocks-code-filename')?.value === 'example.mbt');
  const filename = surface(a).getByRole('textbox', { name: 'File name', exact: true });
  await filename.fill('example.mbt');
  await filename.press('Enter');
  await surface(a).locator('[data-code-settings]').click();
  const codeHeightLimit = a.getByRole('menuitemcheckbox', { name: 'Limit maximum height' });
  await a.getByRole('menuitemcheckbox', { name: 'Word wrap' }).click();
  await a.getByRole('menuitemcheckbox', { name: 'Show line numbers' }).click();
  await a.getByRole('menuitemcheckbox', { name: 'Match brackets' }).click();
  await waitForCodeDisplay(a);
  await waitForCodeDisplay(b);
  check(true, 'filename, wrapping and line numbers are shared with the other session');
  check(await codeHeightLimit.getAttribute('aria-checked') === 'false', 'code saved without height metadata starts unlimited');
  await codeHeightLimit.click();
  await codeHeightGrip(a).waitFor();
  await waitForCodeHeight(b, '');
  await a.getByRole('menu', { name: 'Code settings' }).press('Escape');
  await saved(a);
  const beforeResize = await a.locator('.blocks-code-frame').boundingBox();
  await codeHeightGrip(a).scrollIntoViewIfNeeded();
  const edge = await codeHeightGrip(a).boundingBox();
  const x = edge.x + edge.width / 2;
  const y = edge.y + edge.height / 2;
  await a.mouse.move(x, y);
  await a.mouse.down();
  await a.mouse.move(x, y + 64, { steps: 4 });
  check((await a.locator('.blocks-code-frame').boundingBox()).height > beforeResize.height,
    'dragging previews the resize before release');
  await waitForCodeHeight(b, '');
  await a.mouse.up();
  const customCodeHeight = Math.round(beforeResize.height) + 64 + 'px';
  await waitForCodeHeight(a, customCodeHeight);
  await waitForCodeHeight(b, customCodeHeight);
  await saved(a);
  check(true, 'finishing the drag saves the same height for both collaborators');

  await a.reload();
  await waitForCodeHeight(a, customCodeHeight);
  await waitForCodeDisplay(a);
  await saved(a);
  await stop(); await start(); await a.reload();
  await surface(a).locator('[data-code-language="moonbit"]').waitFor();
  await waitForCodeHeight(a, customCodeHeight);
  await waitForCodeDisplay(a);
  await saved(a);
  check(await surface(a).locator('[data-code-language="moonbit"]').textContent() === code,
    'native server restart preserves all code block settings and exact source');
  await codeHeightGrip(a).dblclick();
  await waitForCodeHeight(a, '');
  await saved(a);
  await a.reload();
  await waitForCodeHeight(a, '');
  await saved(a);
  check(true, 'resetting to automatic height survives reload with the limit still enabled');
  await a.waitForFunction(() => {
    const surface = document.querySelector('.blocks-surface');
    const stats = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(surface.id).syntax.stats();
    return stats.length === 1 && stats[0].full === 1 && !stats[0].pending && !stats[0].error;
  });
  check(true, 'production assets restore syntax highlighting after reload');
  const trailingState = () => surface(a).evaluate(el => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
  await surface(a).locator('[data-trailing-area]').scrollIntoViewIfNeeded();
  const trailingBox = await surface(a).locator('[data-trailing-area]').boundingBox();
  const beforeTrailingRevision = (await (await api.get('/api/documents/welcome')).json()).content.revision;
  await a.mouse.click(trailingBox.x + 40, trailingBox.y + 20);
  await a.waitForFunction(() => {
    const el = document.querySelector('.blocks-surface'), s = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state;
    return s.leaves.length === 2 && s.leaves[1].text === '' && s.focus === s.leaves[1].start;
  });
  for (let attempt = 0; attempt < 100; attempt++) {
    const revision = (await (await api.get('/api/documents/welcome')).json()).content.revision;
    if (revision > beforeTrailingRevision) break;
    if (attempt === 99) throw new Error('Trailing paragraph did not reach durable storage: ' + JSON.stringify(await trailingState()));
    await a.waitForTimeout(100);
  }
  await saved(a);
  const trailingId = (await trailingState()).leaves[1].id;
  check((await trailingState()).leaves[0].text === code, 'clicking below production code preserves its exact source');
  await a.reload(); await surface(a).locator('[data-code-language="moonbit"]').waitFor(); await saved(a);
  check((await trailingState()).leaves.length === 2 && (await trailingState()).leaves[1].id === trailingId &&
    (await trailingState()).leaves[1].text === '', 'the empty appended paragraph and its identity persist across reload: ' + JSON.stringify({trailingId, state: await trailingState()}));
  const focusedRevision = (await (await api.get('/api/documents/welcome')).json()).content.revision;
  const blankHit = await surface(a).evaluate(el => {
    const block = [...el.querySelectorAll('[data-block-id]')].at(-1).getBoundingClientRect();
    return { x: block.left + 40, y: block.bottom + 20 };
  });
  await a.mouse.click(blankHit.x, blankHit.y);
  await a.waitForTimeout(900);
  check((await (await api.get('/api/documents/welcome')).json()).content.revision === focusedRevision &&
    (await trailingState()).leaves.length === 2, 'focusing the existing empty paragraph creates no save revision');
  await a.keyboard.type('After code click'); await saved(a);
  await a.reload(); await hasText(a, 'After code click'); await saved(a);
  check((await trailingState()).leaves[0].text === code && (await trailingState()).leaves[1].text === 'After code click',
    'typing in the appended paragraph persists independently of code');
  await surface(a).locator('[data-block-id]').last().hover();
  const lastBlockId=await surface(a).locator('[data-block-id]').last().getAttribute('data-block-id');
  await a.locator(`[data-block-rail=${JSON.stringify(lastBlockId)}] [data-drag-handle]`).click();
  await a.locator('[data-command-id="delete"]').click(); await saved(a);
  await chooseBlockType(a, 'divider');
  await surface(a).locator('[data-block-atomic="divider"]').waitFor();
  await a.keyboard.insertText('After divider 中文😀');
  await hasText(a, 'After divider 中文😀'); await saved(a);
  const dividerContent = (await (await api.get('/api/documents/welcome')).json()).content;
  check(dividerContent.schema_version === 6, 'first divider save activates schema 6');
  check((await api.put('/api/documents/welcome/state', { data: { ...dividerContent, schema_version: 5 } })).status() === 400,
    'pre-divider writer cannot overwrite divider content');
  await a.reload(); await surface(a).locator('[data-block-atomic="divider"]').waitFor(); await saved(a);
  check(await surface(a).locator('[data-code-language="moonbit"]').textContent() === code,
    'divider insertion preserves preceding code exactly');
  await stop(); await start(); await a.reload();
  await surface(a).locator('[data-block-atomic="divider"]').waitFor(); await hasText(a, 'After divider 中文😀'); await saved(a);
  check(await surface(a).locator('[data-block-atomic="divider"]').count() === 1,
    'native server restart restores the divider and following prose');
  await a.goto(`${baseURL}/documents/design-principles`);
  await surface(a).waitFor();
  await saved(a);
  await a.locator('#chrome-language-trigger').click(); await a.getByRole('option', {name:'中文',exact:true}).click();
  await saved(a);
  await a.screenshot({ path: join(directory, 'desktop.png'), fullPage: true, animations: 'disabled' });
  await a.setViewportSize({ width: 390, height: 844 });
  check(await a.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'narrow editor has no horizontal overflow');
  await a.screenshot({ path: join(directory, 'mobile.png'), fullPage: true, animations: 'disabled' });
  const blob = spawnSync('sqlite3', [env.OURDOCS_DB, 'SELECT typeof(state), revision, length(state), schema_version FROM document_states WHERE document_id = \'welcome\';'], { encoding: 'utf8' });
  check(blob.status === 0 && blob.stdout.startsWith('blob|'), 'SQLite stores raw binary, not base64 text');
  await writeFile(join(directory, 'database-proof.txt'), blob.stdout);
  check(errors.length === 0, `no uncaught browser errors: ${errors.join(', ')}`);
  console.log(`Persistence acceptance passed (${assertions} assertions; ${engine}). Evidence: ${directory}`);
} catch (error) {
  const diagnostics=[];
  for(const context of contexts)for(const page of context.pages())diagnostics.push(await page.evaluate(()=>({url:location.href,status:document.querySelector('[data-save-status]')?.outerHTML,sockets:window.__sockets?.map(socket=>({state:socket.readyState})),closes:window.__socketCloses,body:document.querySelector('.blocks-surface')?.textContent})).catch(()=>({closed:true})));
  await writeFile(join(directory,'failure.json'),JSON.stringify({error:String(error),errors,diagnostics},null,2));
  console.error(JSON.stringify(diagnostics));
  throw error;
} finally {
  for (const context of contexts) {
    for (const page of context.pages()) page.on('dialog', dialog => dialog.accept());
    await context.close();
  }
  await api.dispose();
  await browser.close();
  await stop();
  await writeFile(join(directory, 'server.log'), serverLog);
}
