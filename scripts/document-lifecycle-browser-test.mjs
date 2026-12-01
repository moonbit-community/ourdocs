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
const directory = await mkdtemp(join(root, '.preview/document-lifecycle-'));
const assets = join(directory, 'public');
await mkdir(assets);
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) await copyFile(join(root, 'frontend/public', file), join(assets, file));
await copyFile(join(root, 'editor/theme.css'), join(assets, 'editor.css'));
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);
const port = Number(process.env.OURDOCS_LIFECYCLE_PORT || 4512);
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
if (process.env.OURDOCS_FORCE_FALLBACK === '1') await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const api = await request.newContext({ baseURL, extraHTTPHeaders: { 'X-Ourdocs-Request': '1' } });
const unprotected = await request.newContext({ baseURL });
const titleInput = () => page.getByRole('textbox', { name: 'Document title', exact: true });
const titleButton = title => page.getByRole('button', { name: 'Edit title: ' + title, exact: true });
const retryTitle = () => page.locator('.document-title-actions').getByRole('button', { name: 'Retry saving', exact: true });
const discardTitle = () => page.getByRole('button', { name: 'Discard title draft', exact: true });
const workspaceLink = page.locator('.breadcrumbs').getByRole('link', { name: 'Product & Design', exact: true });
async function saved() { await page.locator('[data-save-status="saved"]').waitFor({ state: 'attached' }); }
async function titleCaretAtEnd() {
  await page.waitForFunction(() => {
    const title = document.getElementById('document-title-input');
    return title && document.activeElement === title && title.selectionStart === title.value.length && title.selectionEnd === title.value.length;
  });
}
try {
  await start();
  const createData = { request_id: '0123456789abcdef0123456789abcdef', title: 'API document' };
  check((await api.post('/api/spaces/product/documents', { data: createData })).status() === 401, 'anonymous creation rejected');
  check((await api.put('/api/documents/welcome/title', { data: { title: 'Denied', title_revision: 1 } })).status() === 401, 'anonymous rename rejected');
  await api.post('/api/login', { data: { username: 'alice', password: 'Ourdocs123!' } });
  check((await api.post('/api/spaces/engineering/documents', { data: createData })).status() === 404, 'cross-space creation rejected');
  check((await api.put('/api/documents/architecture/title', { data: { title: 'Denied', title_revision: 1 } })).status() === 404, 'cross-space rename rejected');
  await unprotected.post('/api/login', { headers: { 'X-Ourdocs-Request': '1' }, data: { username: 'alice', password: 'Ourdocs123!' } });
  check((await unprotected.post('/api/spaces/product/documents', { data: createData })).status() === 403, 'creation requires request header');
  check((await unprotected.put('/api/documents/welcome/title', { data: { title: 'Denied', title_revision: 1 } })).status() === 403, 'rename requires request header');
  for (const title of ['', '  ', 'x'.repeat(201), 'a' + String.fromCharCode(10) + 'b', 'a' + String.fromCharCode(9) + 'b']) {
    check((await api.post('/api/spaces/product/documents', { data: { ...createData, title } })).status() === 400, 'invalid creation title rejected');
  }
  const created = await api.post('/api/spaces/product/documents', { data: createData });
  check(created.status() === 201 && created.headers()['cache-control'] === 'no-store', 'creation returns private metadata');
  const apiDoc = await created.json();
  const retried = await api.post('/api/spaces/product/documents', { data: createData });
  check(retried.status() === 200 && (await retried.json()).id === apiDoc.id, 'same request returns one document');
  const original = await (await api.get('/api/documents/' + apiDoc.id)).json();
  const rename = await api.put('/api/documents/' + apiDoc.id + '/title', { data: { title: 'API renamed', title_revision: 1 } });
  check(rename.status() === 200 && (await rename.json()).title_revision === 2, 'rename advances independent title revision');
  const conflict = await api.put('/api/documents/' + apiDoc.id + '/title', { data: { title: 'Stale title', title_revision: 1 } });
  check(conflict.status() === 409 && (await conflict.json()).title === 'API renamed', 'stale rename returns latest title');
  check((await (await api.get('/api/documents/' + apiDoc.id)).json()).content.state === original.content.state, 'rename preserves canonical body bytes');
  check((await api.put('/api/documents/' + apiDoc.id + '/title', { data: { title: 'Oversized', padding: 'x'.repeat(5000), title_revision: 2 } })).status() === 400, 'metadata request body is bounded');
  check((await api.put('/api/documents/' + apiDoc.id + '/title', { data: { title: 'Fractional', title_revision: 2.5 } })).status() === 400, 'fractional title revisions rejected');
  await page.goto(baseURL + '/login');
  await page.getByLabel('Username or email', { exact: true }).fill('alice');
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  const create = page.getByRole('button', { name: 'New document', exact: true });
  await create.waitFor();
  const sidebarDocument = id => page.locator('.sidebar .document-link[href="/documents/' + id + '"]');
  const firstDocumentApi = '**/api/documents/welcome';
  const { promise: documentGate, resolve: releaseDocument } = Promise.withResolvers();
  await page.route(firstDocumentApi, async route => {
    await documentGate;
    await route.continue();
  }, { times: 1 });
  const documentBreadcrumb = page.locator('[data-breadcrumb-title]');
  try {
    await sidebarDocument('welcome').click();
    await page.locator('.main-panel .loading-state').waitFor();
    await documentBreadcrumb.waitFor({ state: 'attached' });
    check(!await documentBreadcrumb.isVisible(), 'the last breadcrumb stays hidden while the document loads');
  } finally {
    releaseDocument();
  }
  await titleButton('Welcome to our shared space').waitFor();
  check(!await documentBreadcrumb.isVisible(), 'mounting the visible title keeps the last breadcrumb hidden');
  for (let iteration = 0; iteration < 3; iteration++) {
    for (const [id, title] of [['welcome', 'Welcome to our shared space'], [apiDoc.id, 'API renamed']]) {
      await sidebarDocument(id).click();
      await titleButton(title).waitFor();
      await page.locator('.blocks-surface').waitFor();
      await page.reload();
      await titleButton(title).waitFor();
      await page.locator('.blocks-surface').waitFor();
    }
  }
  check(true, 'opening a document from the sidebar and reloading settles on the correct document');
  await workspaceLink.click();
  await create.waitFor();
  await page.screenshot({ path: join(directory, 'workspace-desktop.png'), fullPage: true });
  const before = (await (await api.get('/api/spaces/product/documents')).json()).documents.length;
  let requests = 0;
  // Commit the first request but drop its response to reproduce an ambiguous retry.
  await page.route('**/api/spaces/product/documents', async route => {
    if (route.request().method() !== 'POST') return route.continue();
    requests++;
    if (requests === 1) { await route.fetch(); await route.abort(); }
    else await route.continue();
  });
  await create.evaluate(button => { button.click(); button.click(); });
  await page.getByRole('button', { name: 'Retry creating', exact: true }).waitFor();
  check((await (await api.get('/api/spaces/product/documents')).json()).documents.length === before + 1, 'lost response still creates exactly one document');
  await page.getByRole('button', { name: 'Retry creating', exact: true }).click();
  await page.waitForURL('**/documents/doc-*');
  await page.locator('.blocks-surface').waitFor(); await saved();
  const docId = new URL(page.url()).pathname.split('/').at(-1);
  check((await (await api.get('/api/spaces/product/documents')).json()).documents.length === before + 1 && requests === 2, 'retry opens the same document without duplication');
  const body = page.locator('.blocks-surface');
  check(await body.textContent() === '', 'new document starts with an empty body');
  check(await body.evaluate(element => document.activeElement === element || element.shadowRoot?.contains(document.activeElement)), 'new document focuses its editor');
  const bodyBlocks = () => body.locator('[data-block-id]').evaluateAll(blocks => blocks.map(block => block.dataset.blockId));
  const initialBlocks = await bodyBlocks();
  await page.keyboard.press('Backspace');
  await titleCaretAtEnd();
  assert.deepEqual(await bodyBlocks(), initialBlocks, 'Backspace preserves the sole empty paragraph in an empty document');
  await titleInput().press('Escape');
  await titleButton('Untitled document').waitFor();
  await body.focus();
  await page.keyboard.insertText('A new shared document 中文 🚀');
  await page.waitForFunction(() => document.querySelector('.blocks-surface')?.textContent.includes('A new shared document 中文 🚀'));
  await saved();
  await titleButton('Untitled document').click(); await titleInput().fill('Planning 中文 🚀');
  check(await page.locator('.document-title-actions').count() === 0, 'normal title editing has no save or cancel buttons');
  await page.locator('.document-meta').click();
  await titleButton('Planning 中文 🚀').waitFor();
  check(await titleInput().count() === 0, 'clicking outside commits the title and exits editing');
  await page.locator('.sidebar-documents').getByRole('link', { name: 'Planning 中文 🚀', exact: true }).waitFor();
  check((await (await api.get('/api/documents/' + docId)).json()).document.title === 'Planning 中文 🚀', 'title saved to the server and sidebar');
  await page.locator('.blocks-surface').focus(); await page.keyboard.press('ControlOrMeta+z');
  await page.waitForFunction(() => document.querySelector('.blocks-surface')?.textContent === '');
  check(await titleButton('Planning 中文 🚀').count() === 1, 'body undo does not undo a title change');
  await page.keyboard.press('ControlOrMeta+Shift+z');
  await page.waitForFunction(() => document.querySelector('.blocks-surface')?.textContent.includes('A new shared document 中文 🚀'));
  await saved();
  await page.screenshot({ path: join(directory, 'document-desktop.png'), fullPage: true });
  await page.reload(); await titleButton('Planning 中文 🚀').waitFor(); await saved();
  check((await page.locator('.blocks-surface').textContent()).includes('A new shared document 中文 🚀'), 'title and body survive reload');
  const titlePath = '**/api/documents/' + docId + '/title';
  let releaseTitle;
  const holdTitle = new Promise(resolve => { releaseTitle = resolve; });
  const submittedTitles = [];
  await page.route(titlePath, async route => {
    submittedTitles.push(route.request().postDataJSON().title);
    if (submittedTitles.length === 1) await holdTitle;
    await route.continue();
  });
  await titleButton('Planning 中文 🚀').click();
  await titleInput().fill('Throttled draft');
  await titleInput().press('End');
  const firstTitleRequest = page.waitForRequest(titlePath);
  await titleInput().pressSequentially(' while typing', { delay: 120 });
  await firstTitleRequest;
  check(submittedTitles.length === 1 && submittedTitles[0].startsWith('Throttled draft'), 'title autosaves while continuous typing without overlapping requests');
  await titleInput().fill('Latest throttled draft');
  await titleInput().blur();
  await titleInput().waitFor({ state: 'detached' });
  check(await titleInput().count() === 0, 'blur exits while an autosave is still in flight');
  releaseTitle();
  await saved();
  check(submittedTitles.length === 2 && submittedTitles[1] === 'Latest throttled draft', 'the final title flush preserves newer edits after an older response');
  await page.unroute(titlePath);
  await titleButton('Latest throttled draft').click();
  await titleInput().fill('Planning 中文 🚀'); await titleInput().blur(); await saved();
  await titleButton('Planning 中文 🚀').click();
  await titleInput().evaluate(input => {
    input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', keyCode: 229, bubbles: true, cancelable: true }));
  });
  check(await titleInput().count() === 1, 'an IME confirmation key does not exit the title or insert a paragraph');
  await titleInput().press('Enter');
  await page.waitForFunction(() => document.activeElement?.matches('.blocks-surface'));
  await page.keyboard.insertText('New first paragraph');
  await body.locator('p').first().filter({ hasText: 'New first paragraph' }).waitFor();
  check((await body.locator('p').nth(1).textContent()).includes('A new shared document'), 'Enter inserts and focuses a paragraph before existing content');
  await page.keyboard.press('ControlOrMeta+z');
  await page.keyboard.press('ControlOrMeta+z');
  await body.locator('p').first().filter({ hasText: 'A new shared document' }).waitFor();
  await saved();
  await body.focus(); await page.keyboard.press('ControlOrMeta+Home');
  const bodyBeforeBackspace = await body.textContent();
  await page.keyboard.type('## ');
  const firstHeading = body.locator('h2[data-block-id]').first();
  await firstHeading.filter({ hasText: 'A new shared document' }).waitFor();
  const firstHeadingId = await firstHeading.getAttribute('data-block-id');
  await page.keyboard.press('ControlOrMeta+Home');
  await page.keyboard.press('Backspace');
  const restoredParagraph = body.locator('p[data-block-id=' + JSON.stringify(firstHeadingId) + ']');
  await restoredParagraph.waitFor();
  check(await body.textContent() === bodyBeforeBackspace && await body.evaluate(element => document.activeElement === element), 'Backspace at the first heading removes its format and keeps the text and focus in the body');
  await page.keyboard.press('Backspace');
  await titleCaretAtEnd();
  check(await body.textContent() === bodyBeforeBackspace, 'Backspace at the start of the body focuses the end of the title without changing the body');

  const existingBlocks = await bodyBlocks();
  await titleInput().press('Enter');
  const firstParagraph = body.locator('p[data-block-id]').first();
  await body.locator('p[data-empty-paragraph]').waitFor();
  const emptyId = await firstParagraph.getAttribute('data-block-id');
  const empty = body.locator(`[data-block-id=${JSON.stringify(emptyId)}]`);
  check(await empty.getAttribute('data-empty-paragraph') !== null && emptyId !== existingBlocks[0], 'Enter adds an empty paragraph before existing content');
  await page.keyboard.press('Backspace');
  await titleCaretAtEnd();
  assert.deepEqual(await bodyBlocks(), existingBlocks, 'Backspace removes the first empty paragraph and focuses the title end');
  await titleInput().press('Escape'); await titleButton('Planning 中文 🚀').waitFor();
  await body.focus();
  await page.keyboard.press('ControlOrMeta+z');
  await empty.waitFor();
  check(await firstParagraph.getAttribute('data-block-id') === emptyId, 'one body undo restores the first empty paragraph with its original identity');
  await page.keyboard.press('ControlOrMeta+Shift+z');
  await empty.waitFor({ state: 'detached' });
  await saved();
  // Entering and leaving title editing must preserve wrapping and downstream geometry.
  for (const width of [1440, 390]) {
    await page.setViewportSize({width, height:1000});
    for (const title of ['Planning 中文 🚀', 'A longer title with 中文 characters and several sections '.repeat(3).trim()]) {
      await titleButton(await page.locator('.document-title-button').textContent()).click();
      await titleInput().fill(title); await titleInput().blur(); await titleButton(title).waitFor(); await saved();
      await page.evaluate(()=>window.scrollTo(0,0));
      const before = await page.locator('.document-title-heading').boundingBox();
      const meta = await page.locator('.document-meta').boundingBox();
      const height = await page.evaluate(()=>document.documentElement.scrollHeight);
      await titleButton(title).click();
      const after = await titleInput().boundingBox();
      const editMeta = await page.locator('.document-meta').boundingBox();
      check(Math.abs(before.height-after.height)<1 && Math.abs(before.y-after.y)<1, 'title field keeps its line wrapping and height at '+width+'px');
      check(Math.abs(meta.y-editMeta.y)<1 && Math.abs(height-await page.evaluate(()=>document.documentElement.scrollHeight))<1, 'title editing keeps page and metadata geometry at '+width+'px');
      await titleInput().press('Escape'); await titleButton(title).waitFor();
      check(Math.abs((await page.locator('.document-meta').boundingBox()).y-meta.y)<1, 'canceling title editing preserves metadata position');
    }
  }
  await page.setViewportSize({width:1440,height:1000});
  await page.locator('.document-title-button').click(); await titleInput().fill('Planning 中文 🚀'); await titleInput().blur(); await titleButton('Planning 中文 🚀').waitFor(); await saved();
  await titleButton('Planning 中文 🚀').click(); await titleInput().fill('Unsaved draft');
  await page.route('**/api/documents/' + docId + '/title', route => route.abort());
  page.once('dialog', dialog => dialog.dismiss()); await workspaceLink.click();
  check(new URL(page.url()).pathname === '/documents/' + docId, 'navigation protects unsaved title');
  await retryTitle().waitFor();
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'中文',exact:true}).click();
  await page.locator('.document-title-button').click();
  check(await page.getByRole('textbox', { name: '文档标题', exact: true }).inputValue() === 'Unsaved draft', 'locale change retains title draft');
  await page.unroute('**/api/documents/' + docId + '/title');
  await page.getByRole('textbox', { name: '文档标题', exact: true }).press('Escape'); await page.locator('.document-title-button').waitFor();
  check(await page.locator('.document-title-button').evaluate(element => document.activeElement === element), 'canceling restores keyboard focus');
  await page.locator('#chrome-language-trigger').click(); await page.getByRole('option', {name:'English',exact:true}).click();
  await titleButton('Planning 中文 🚀').click(); await titleInput().fill('Retry title');
  await page.route('**/api/documents/' + docId + '/title', route => route.abort());
  await titleInput().blur();
  await page.getByRole('alert').filter({ hasText: 'Could not save the title' }).waitFor();
  await page.locator('.document-title-button').click();
  check(await titleInput().inputValue() === 'Retry title', 'failed rename retains draft');
  await page.unroute('**/api/documents/' + docId + '/title');
  let titleRequests = 0;
  await page.route('**/api/documents/' + docId + '/title', async route => {
    titleRequests++;
    if (titleRequests === 1) { await route.fetch(); await route.abort(); } else await route.continue();
  });
  await retryTitle().click();
  await page.getByRole('alert').filter({ hasText: 'Could not save the title' }).waitFor();
  const committedTitle = (await (await api.get('/api/documents/' + docId)).json()).document;
  check(committedTitle.title === 'Retry title', 'lost rename response preserves committed title');
  await retryTitle().click(); await titleButton('Retry title').waitFor(); await saved();
  check((await (await api.get('/api/documents/' + docId)).json()).document.title_revision === committedTitle.title_revision, 'rename retry acknowledges the same value without another revision');
  await page.unroute('**/api/documents/' + docId + '/title');
  // A lost save response leaves the old title unacknowledged. Saving that old
  // value must still reach the server rather than trusting the stale cache.
  await titleButton('Retry title').click(); await titleInput().fill('Committed without response');
  await page.route('**/api/documents/' + docId + '/title', async route => {
    await route.fetch(); await route.abort();
  });
  await titleInput().blur();
  await page.getByRole('alert').filter({ hasText: 'Could not save the title' }).waitFor();
  await page.unroute('**/api/documents/' + docId + '/title');
  await page.locator('.document-title-button').click(); await titleInput().fill('Retry title');
  check(await page.evaluate(() => [...window[Symbol.for('ourdocs.unsaved')].values()].some(Boolean)), 'uncertain title save remains guarded even when the draft matches the old title');
  await titleInput().blur();
  await page.getByRole('alert').filter({ hasText: 'Someone changed the title' }).waitFor();
  check((await (await api.get('/api/documents/' + docId)).json()).document.title === 'Committed without response', 'reverting an uncertain rename checks the committed server title');
  await page.getByRole('button', { name: 'Save my title', exact: true }).click(); await titleButton('Retry title').waitFor(); await saved();
  await titleButton('Retry title').click(); await titleInput().fill('Committed before cancel');
  await page.route('**/api/documents/' + docId + '/title', async route => { await route.fetch(); await route.abort(); });
  await titleInput().blur();
  await page.getByRole('alert').filter({ hasText: 'Could not save the title' }).waitFor();
  await page.unroute('**/api/documents/' + docId + '/title');
  await page.route('**/api/documents/' + docId, route => route.abort());
  await discardTitle().click();
  await page.getByRole('alert').filter({ hasText: 'Could not save the title' }).waitFor();
  await page.locator('.document-title-button').click();
  check(await titleInput().inputValue() === 'Committed before cancel', 'failed cancel reconciliation retains the draft');
  check(await page.evaluate(() => [...window[Symbol.for('ourdocs.unsaved')].values()].some(Boolean)), 'failed cancel reconciliation retains unsaved ownership');
  await page.unroute('**/api/documents/' + docId);
  await discardTitle().click(); await titleButton('Committed before cancel').waitFor(); await saved();
  check(await page.locator('.sidebar-documents').getByRole('link', { name: 'Committed before cancel', exact: true }).count() === 1, 'cancel after an uncertain write reconciles the committed title and sidebar');
  await titleButton('Committed before cancel').click(); await titleInput().fill('Retry title');
  await titleInput().blur(); await titleButton('Retry title').waitFor(); await saved();
  await titleButton('Retry title').click(); await titleInput().fill('My conflicting title');
  const current = (await (await api.get('/api/documents/' + docId)).json()).document;
  await api.put('/api/documents/' + docId + '/title', { data: { title: 'Another writer title', title_revision: current.title_revision } });
  await titleInput().blur();
  await page.getByRole('alert').filter({ hasText: 'Someone changed the title' }).waitFor();
  await page.locator('.document-title-button').click();
  check(await titleInput().inputValue() === 'My conflicting title', 'conflict keeps the local draft without overwriting remote title');
  await page.getByRole('button', { name: 'Use latest title', exact: true }).click(); await titleButton('Another writer title').waitFor();
  await titleButton('Another writer title').click(); await titleInput().fill('   ');
  await titleInput().press('Enter');
  await page.getByRole('alert').filter({ hasText: 'Use a single-line title' }).waitFor();
  check(await titleInput().inputValue() === '   ', 'empty title validation retains the draft');
  await discardTitle().click();
  await workspaceLink.click();
  await page.locator('.document-table').getByRole('link', { name: 'Another writer title', exact: true }).waitFor();
  check(true, 'workspace list receives renamed title without reload');
  await page.locator('.document-table').getByRole('link', { name: 'Another writer title', exact: true }).click();
  await titleButton('Another writer title').waitFor();
  await page.setViewportSize({ width: 390, height: 844 });
  await titleButton('Another writer title').click(); await titleInput().fill('A longer mobile title 中文 '.repeat(5));
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'long title form fits narrow viewport');
  await page.screenshot({ path: join(directory, 'title-mobile.png'), fullPage: true });
  await titleInput().press('Escape');
  await page.locator('.breadcrumbs .breadcrumb-back').click();
  async function setCompactLanguage(preferences, option, save, lang) {
    await page.locator('#account-menu-trigger').click();
    await page.getByRole('menuitem', { name: preferences, exact: true }).click();
    await page.locator('#settings-language-trigger').click();
    await page.getByRole('option', { name: option, exact: true }).click();
    await page.getByRole('button', { name: save, exact: true }).click();
    await page.waitForFunction(lang => document.documentElement.lang === lang, lang);
    await page.locator('.breadcrumbs .breadcrumb-back').click();
  }
  await setCompactLanguage('Preferences', '中文', 'Save changes', 'zh-CN');
  await page.getByRole('button', { name: '新建文档', exact: true }).waitFor();
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'localized create action fits the narrow workspace');
  await page.screenshot({ path: join(directory, 'workspace-mobile-zh.png'), fullPage: true });
  await setCompactLanguage('偏好设置', 'English', '保存更改', 'en');
  let releaseCreate;
  const heldCreate = new Promise(resolve => { releaseCreate = resolve; });
  let notifyCommitted;
  const createCommitted = new Promise(resolve => { notifyCommitted = resolve; });
  let lateCreated;
  await page.unroute('**/api/spaces/product/documents');
  await page.route('**/api/spaces/product/documents', async route => {
    if (route.request().method() !== 'POST') return route.continue();
    const response = await route.fetch(); lateCreated = await response.json(); notifyCommitted();
    await heldCreate; await route.fulfill({ response });
  });
  await page.getByRole('button', { name: 'New document', exact: true }).click();
  await createCommitted;
  const createReturned = page.waitForResponse(response => response.request().method() === 'POST' && response.url().endsWith('/api/spaces/product/documents'));
  await page.locator('.document-table').getByRole('link', { name: 'Another writer title', exact: true }).click();
  await titleButton('Another writer title').waitFor();
  releaseCreate();
  await createReturned;
  await page.waitForFunction(id => [...document.querySelectorAll('.sidebar-documents a')].some(link => link.getAttribute('href') === '/documents/' + id), lateCreated.id);
  check(new URL(page.url()).pathname === '/documents/' + docId, 'late create response cannot replace a document opened afterward');
  let releaseSpace, notifySpace;
  const heldSpace = new Promise(resolve => { releaseSpace = resolve; });
  const spaceFetched = new Promise(resolve => { notifySpace = resolve; });
  await page.unroute('**/api/spaces/product/documents');
  await page.route('**/api/spaces/product/documents', async route => {
    if (route.request().method() !== 'GET') return route.continue();
    const response = await route.fetch(); notifySpace(); await heldSpace;
    await route.fulfill({ response });
  });
  await page.reload(); await spaceFetched; await titleButton('Another writer title').waitFor();
  await titleButton('Another writer title').click(); await titleInput().fill('Renamed before sidebar load');
  await titleInput().blur(); await titleButton('Renamed before sidebar load').waitFor(); await saved();
  releaseSpace();
  await page.waitForFunction(id => {
    const link = [...document.querySelectorAll('.sidebar-documents a')].find(link => link.getAttribute('href') === '/documents/' + id);
    return link?.textContent === 'Renamed before sidebar load';
  }, docId);
  check(true, 'a delayed space response cannot discard a completed title change');
  await page.unroute('**/api/spaces/product/documents');
  await titleButton('Renamed before sidebar load').click(); await titleInput().fill('Another writer title');
  await titleInput().blur(); await titleButton('Another writer title').waitFor(); await saved();
  await stop(); await start(); await page.reload(); await titleButton('Another writer title').waitFor(); await saved();
  check((await page.locator('.blocks-surface').textContent()).includes('A new shared document 中文 🚀'), 'server restart preserves created document, title and body');
  await page.goto(baseURL + '/documents/' + apiDoc.id); await page.locator('.blocks-surface').waitFor();
  await page.locator('.blocks-surface').click();
  await page.keyboard.type('/h4');
  await page.locator('[data-command-id="heading4"]').click();
  await page.locator('.blocks-surface h4').waitFor();
  await page.keyboard.insertText('Persisted fourth level'); await saved();
  check((await (await api.get('/api/documents/' + apiDoc.id)).json()).content.schema_version === 10, 'H4 activates its durable document schema');
  await page.reload(); await page.locator('.blocks-surface h4').waitFor(); await saved();
  check(await page.locator('.blocks-surface h4').textContent() === 'Persisted fourth level', 'H4 type and source survive browser reload');
  check(errors.length === 0, 'no browser exceptions: ' + errors.join(', '));
  console.log('Document lifecycle passed (' + assertions + ' assertions). Evidence: ' + directory);
} catch (error) {
  await page.screenshot({ path: join(directory, 'failure.png'), fullPage: true });
  console.error(await page.locator('body').innerText()); throw error;
} finally {
  page.on('dialog', dialog => dialog.accept());
  await context.close(); await browser.close(); await api.dispose(); await unprotected.dispose(); await stop();
  await writeFile(join(directory, 'server.log'), serverLog);
}
