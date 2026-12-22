import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { copyFile, mkdir, mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { createServer } from 'node:net';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium, webkit } from 'playwright';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';
import { testPng } from './image-test-fixtures.mjs';
import { shellAssets } from './shell-assets.mjs';
import { syntaxAssets } from './syntax-assets.mjs';

const root = resolve(import.meta.dirname, '..');
await mkdir(join(root, '.preview'), { recursive: true });
const directory = await mkdtemp(join(root, '.preview/document-transfer-'));
const assets = join(directory, 'public');
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) {
  await copyFile(join(root, 'frontend/public', file), join(assets, file));
}
await writeEditorCss(root, assets);
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);
const portProbe = createServer();
await new Promise(resolve => portProbe.listen(0, '127.0.0.1', resolve));
const port = portProbe.address().port;
await new Promise(resolve => portProbe.close(resolve));
const origin = 'http://127.0.0.1:' + port;
const env = {
  ...process.env,
  OURDOCS_DB: join(directory, 'db.sqlite'),
  OURDOCS_ASSETS: assets,
  OURDOCS_PORT: String(port),
  OURDOCS_ORIGIN: origin,
};
for (const [name, executable] of [['OURDOCS_FFMPEG', 'ffmpeg'], ['OURDOCS_FFPROBE', 'ffprobe']]) {
  env[name] ||= execFileSync('which', [executable], { encoding: 'utf8' }).trim();
}
const native = join(root, '_build/native/release/build/ourdocs/backend');
const seeded = spawnSync(join(native, 'seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seeded.status, 0, seeded.stderr);
const server = spawn(join(native, 'server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
let log = '';
for (const stream of [server.stdout, server.stderr]) stream.on('data', data => { log += data; });

const requestHeaders = { 'X-Ourdocs-Request': '1' };
const importer = '/api/spaces/product/import';
const source = [
  '# Migration heading', '', '**Bold** and *italic*. 喵 🚀', '',
  'Inline $\\dfrac{x}{y}$ formula.', '',
  '- Parent', '  - [x] Child', '',
  '| Name | Value |', '| --- | ---: |', '| Widget | 42 |', '',
  '```mermaid', 'flowchart TD', '  A[Start] --> B[Review] --> C[Publish] --> D[Finish]', '```', '',
  '![Diagram](assets/sketch%20one.png)', '',
  '![External](https://example.test/remote.png)', '',
  '![Reference](assets/missing.png)',
].join('\n');
const image = testPng(24, 16);
let browser;

function makeZip(entries) {
  return execFileSync('python3', ['-c', [
    'import base64, io, json, sys, zipfile',
    'out = io.BytesIO()',
    'with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED) as archive:',
    '    for name, data in json.load(sys.stdin):',
    '        archive.writestr(name, base64.b64decode(data))',
    'sys.stdout.buffer.write(out.getvalue())',
  ].join('\n')], {
    input: JSON.stringify(entries.map(([name, bytes]) => [name, Buffer.from(bytes).toString('base64')])),
  });
}

function extractZip(file, target) {
  return execFileSync('python3', ['-c', [
    'import sys, zipfile',
    'with zipfile.ZipFile(sys.argv[1]) as archive:',
    '    sys.stdout.buffer.write(archive.read(sys.argv[2]))',
  ].join('\n'), file, target]);
}

async function json(response, status = 200) {
  assert.equal(response.status(), status, await response.text());
  return response.json();
}

async function ready() {
  for (let attempt = 0; attempt < 100 && server.exitCode === null; attempt++) {
    if (await fetch(origin + '/api/health').then(response => response.ok, () => false)) return;
    await delay(50);
  }
  assert.fail(log);
}

async function login(username, viewport = { width: 1320, height: 900 }) {
  const context = await browser.newContext({ baseURL: origin, serviceWorkers: 'block', acceptDownloads: true, viewport });
  const page = await context.newPage();
  await json(await page.request.post('/api/login', {
    headers: requestHeaders,
    data: { username, password: 'Ourdocs123!' },
  }));
  return page;
}

async function chooseImport(page, name, bytes, open = async () => {
  await page.locator('#workspace-import-markdown').click();
}) {
  await open();
  const dialog = page.getByRole('dialog', { name: 'Import Markdown' });
  const input = dialog.getByLabel('Markdown file or ZIP with images', { exact: true });
  await input.waitFor();
  assert.ok(await input.evaluate(element => element === document.activeElement));
  await input.setInputFiles({ name, mimeType: 'application/octet-stream', buffer: Buffer.from(bytes) });
  await dialog.getByRole('button', { name: 'Preview import' }).click();
  await dialog.getByRole('textbox', { name: 'Document title' }).waitFor();
  return dialog;
}

async function importFromDialog(page, dialog) {
  const response = page.waitForResponse(r => new URL(r.url()).pathname === importer);
  await dialog.getByRole('button', { name: 'Import as new document' }).click();
  const result = await json(await response, 201);
  await page.waitForURL('**/documents/' + result.id);
  return result;
}

async function openExport(page, sidebarDocument) {
  if (sidebarDocument) {
    const menu = page.locator('#document-actions-sidebar-' + sidebarDocument);
    await page.locator('#document-actions-sidebar-' + sidebarDocument + '-trigger').press('ArrowDown');
    await page.keyboard.press('ArrowDown');
    const exportAction = menu.getByRole('button', { name: 'Export Markdown' });
    assert.ok(await exportAction.evaluate(action => document.activeElement === action));
    await page.keyboard.press('Enter');
    await menu.waitFor({ state: 'hidden' });
  } else {
    await page.locator('#reader-actions-trigger').click();
    await page.getByRole('button', { name: 'Export Markdown' }).click();
  }
  const dialog = page.getByRole('dialog', { name: 'Export Markdown' });
  await dialog.locator('.transfer-filename').waitFor();
  return dialog;
}

async function download(page, dialog, name, action = 'Download') {
  const pending = page.waitForEvent('download');
  await dialog.getByRole('button', { name: action, exact: true }).click();
  const file = await pending;
  assert.equal(file.suggestedFilename(), name);
  await dialog.waitFor({ state: 'hidden' });
  return readFile(await file.path());
}

function transferHeaders(name, extra = {}) {
  return {
    ...requestHeaders, 'X-Ourdocs-Filename': encodeURIComponent(name),
    'Content-Type': 'application/octet-stream', ...extra,
  };
}

try {
  await ready();
  const engine = process.env.OURDOCS_TRANSFER_BROWSER === 'webkit' ? webkit : chromium;
  browser = await engine.launch({
    headless: true,
    ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  });
  const page = await login('alice');
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.goto('/spaces/product');
  const archive = makeZip([['Migration.md', source], ['assets/sketch one.png', image]]);
  const importDialog = await chooseImport(page, 'migration.zip', archive);
  assert.equal(await importDialog.getByRole('textbox', { name: 'Document title' }).inputValue(), 'Migration');
  await importDialog.getByText('Migration heading', { exact: false }).waitFor();
  await importDialog.getByText('External images are kept as links.').waitFor();
  await importDialog.getByText('Image unavailable · missing.png').waitFor();
  const imported = await importFromDialog(page, importDialog);
  const documentApi = '/api/documents/' + imported.id;
  const editor = page.locator('.blocks-editor');
  await editor.getByRole('heading', { name: 'Migration heading' }).waitFor();
  assert.equal(await editor.locator('.blocks-inline-math-fallback').textContent(), '\\dfrac{x}{y}');
  await editor.getByRole('table').getByText('Widget').waitFor();
  const mermaid = editor.locator('[data-mermaid-layout]');
  const mermaidPicker = mermaid.getByRole('combobox', { name: 'Mermaid layout' });
  const mermaidImage = mermaid.getByRole('img', { name: 'Mermaid diagram' });
  const mermaidSource = mermaid.locator('pre');
  const mermaidPreview = mermaid.locator('[data-mermaid-preview]');
  assert.ok(await mermaidImage.evaluate(async image => {
    await image.decode();
    return image.naturalWidth > 0 && (await (await fetch(image.src)).text()).includes('Finish');
  }));
  await mermaid.locator('[data-mermaid-size]').waitFor();
  await page.locator('.document-save-status[data-save-status="saved"]').waitFor({ state: 'attached' });
  await mermaidPicker.click();
  await mermaid.getByRole('option', { name: 'Side by side', exact: true }).click();
  await mermaidSource.waitFor();
  assert.equal(await mermaid.getAttribute('data-mermaid-layout'), 'split');
  await mermaidPicker.click();
  await mermaid.getByRole('option', { name: 'Source', exact: true }).click();
  await mermaidImage.waitFor({ state: 'detached' });
  assert.equal(await mermaid.getAttribute('data-mermaid-layout'), 'source');
  const block = await mermaidSource.getAttribute('data-block-id');
  const legacyKey = await page.evaluate(({ documentId, block }) => {
    const prefix = 'ourdocs.mermaid-layouts.';
    if (Object.keys(localStorage).some(key => key.startsWith(prefix))) {
      throw new Error('Mermaid layout must stay in memory');
    }
    const key = prefix + JSON.stringify([localStorage.getItem('ourdocs.active-preferences'), documentId]);
    localStorage.setItem(key, JSON.stringify({ [block]: 'source' }));
    return key;
  }, { documentId: imported.id, block });
  let releaseRender;
  const renderDelay = new Promise(resolve => { releaseRender = resolve; });
  const runtimePath = '**/mermaid/render.js';
  const delayRender = async route => { await renderDelay; await route.continue(); };
  await page.route(runtimePath, delayRender);
  let placeholder;
  try {
    await page.reload();
    await mermaid.locator('[data-mermaid-size][data-mermaid-status="loading"]').waitFor();
    placeholder = await mermaidPreview.boundingBox();
    assert.ok(placeholder.height > 150, 'the pending preview reserves its saved geometry');
  } finally {
    releaseRender();
  }
  await mermaidImage.waitFor();
  await page.unroute(runtimePath, delayRender);
  const rendered = await mermaidPreview.boundingBox();
  assert.ok(Math.abs(rendered.height - placeholder.height) < 2,
    `the preview height stays stable when rendered (${placeholder.height}px → ${rendered.height}px)`);
  assert.equal(await mermaid.getAttribute('data-mermaid-layout'), 'preview', 'reloading ignores a legacy stored layout');
  await mermaidSource.waitFor({ state: 'hidden' });
  await page.evaluate(key => localStorage.removeItem(key), legacyKey);
  await mermaidPicker.click();
  await mermaid.getByRole('option', { name: 'Side by side', exact: true }).click();
  await mermaidSource.waitFor();
  await page.locator('.breadcrumbs').getByRole('link', { name: 'Product & Design', exact: true }).click();
  await page.waitForURL('**/spaces/product');
  await page.locator(`.sidebar-document-row > a[href="/documents/${imported.id}"]`).click();
  await mermaidImage.waitFor();
  assert.equal(await mermaid.getAttribute('data-mermaid-layout'), 'preview', 'reopening within the app starts in preview');
  await editor.getByRole('link', { name: 'External', exact: true }).waitFor();
  const diagram = editor.getByRole('img', { name: 'Diagram', exact: true });
  await diagram.waitFor();
  await page.waitForFunction(() => document.querySelector('img[alt="Diagram"]')?.naturalWidth === 24);
  await page.goto('/spaces/product');
  const exportDialog = await openExport(page, imported.id);
  const exported = await download(page, exportDialog, 'Migration.zip');
  assert.equal(new URL(page.url()).pathname, '/spaces/product');
  await page.waitForFunction(id => document.activeElement?.id === 'document-actions-sidebar-' + id + '-trigger', imported.id);
  const zipPath = join(directory, 'exported.zip');
  await writeFile(zipPath, exported);
  assert.deepEqual(extractZip(zipPath, 'assets/1/sketch one.png'), image);
  const markdown = extractZip(zipPath, 'Migration.md').toString();
  assert.match(markdown, /!\[Diagram\]\(assets\/1\/sketch%20one\.png\)/);
  assert.match(markdown, /Inline \$\\dfrac\{x\}\{y\}\$(?:&#32;| )formula\./);
  assert.match(markdown, /```mermaid\nflowchart TD\n  A\[Start\] --> B\[Review\] --> C\[Publish\] --> D\[Finish\]\n```/);
  assert.doesNotMatch(markdown, /att-[a-f0-9]{32}|\/api\/documents/);

  const folder = await json(await page.request.post('/api/spaces/product/folders', {
    headers: requestHeaders,
    data: { name: 'Archive', request_id: randomBytes(16).toString('hex') },
  }), 201);
  await page.goto('/spaces/product/folders/' + folder.id);
  const roundTripDialog = await chooseImport(page, 'Migration.zip', exported, async () => {
    const menu = page.locator('#folder-actions-sidebar-' + folder.id);
    await page.locator('#folder-actions-sidebar-' + folder.id + '-trigger').press('Enter');
    await menu.getByRole('button', { name: 'Import Markdown', exact: true }).click();
  });
  await roundTripDialog.getByRole('textbox', { name: 'Document title' }).fill('Reimport');
  const reimported = await importFromDialog(page, roundTripDialog);
  assert.equal(reimported.folder_id, folder.id);
  await page.reload();
  await editor.getByRole('heading', { name: 'Migration heading' }).waitFor();
  await mermaidImage.waitFor();
  assert.equal(await mermaid.getAttribute('data-mermaid-layout'), 'preview');
  await page.waitForFunction(() => document.querySelector('img[alt="Diagram"]')?.naturalWidth === 24);
  assert.equal(await editor.getByRole('table').getByText('42', { exact: true }).count(), 1);
  const nestedExport = await openExport(page, reimported.id);
  assert.equal(await nestedExport.locator('.transfer-filename').textContent(), 'Reimport.zip');
  await page.keyboard.press('Escape');
  await nestedExport.waitFor({ state: 'hidden' });

  const plain = Buffer.from('# Plain heading\n\nA plain document.\n');
  const preview = await json(await page.request.post(importer + '/preview', {
    headers: transferHeaders('Plain.md'), data: plain,
  }));
  const importRequest = transferHeaders('Plain.md', {
    'X-Ourdocs-Title': 'Plain',
    'X-Ourdocs-Import-Request': randomBytes(16).toString('hex'),
    'X-Ourdocs-Import-Digest': preview.digest,
  });
  const [first, second] = await Promise.all([
    page.request.post(importer, { headers: importRequest, data: plain }),
    page.request.post(importer, { headers: importRequest, data: plain }),
  ]);
  assert.deepEqual([first.status(), second.status()].sort(), [200, 201]);
  const plainDocument = await first.json();
  assert.equal((await second.json()).id, plainDocument.id);
  assert.equal((await page.request.post(importer, {
    headers: { ...importRequest, 'X-Ourdocs-Title': 'Different' }, data: plain,
  })).status(), 409);

  await page.goto('/documents/' + plainDocument.id);
  let releaseTitle;
  const titleDelay = new Promise(resolve => { releaseTitle = resolve; });
  await page.route('/api/documents/' + plainDocument.id + '/title', async route => {
    await titleDelay;
    await route.continue();
  });
  const attemptedTitle = page.waitForRequest(request => request.method() === 'PUT' && request.url().endsWith('/title'));
  await page.locator('.document-title-button').click();
  await page.locator('#document-title-input').fill('New title');
  await page.locator('#document-title-input').blur();
  await attemptedTitle;
  try {
    const otherDocument = await openExport(page, imported.id);
    await otherDocument.getByRole('button', { name: 'Download', exact: true }).waitFor();
    await page.keyboard.press('Escape');
    // Wait for the close event to clear the previous export draft before opening another.
    await page.locator('#document-export-heading').waitFor({ state: 'detached' });
    const pendingDialog = await openExport(page, plainDocument.id);
    await pendingDialog.getByText('This page has edits waiting to sync.', { exact: false }).waitFor();
    assert.equal((await download(page, pendingDialog, 'Plain.md', 'Download synced version')).toString(), plain.toString());
  } finally {
    releaseTitle();
  }
  await attemptedTitle;
  await page.locator('.document-save-status[data-save-status="saved"]').waitFor({ state: 'attached' });

  const badImage = makeZip([
    ['Broken.md', '![Wrong data](assets/bad.png)'],
    ['assets/bad.png', image.subarray(0, 8)],
  ]);
  const brokenPreview = await json(await page.request.post(importer + '/preview', {
    headers: transferHeaders('Broken.zip'), data: badImage,
  }));
  const failed = await page.request.post(importer, {
    headers: transferHeaders('Broken.zip', {
      'X-Ourdocs-Title': 'Broken',
      'X-Ourdocs-Import-Request': randomBytes(16).toString('hex'),
      'X-Ourdocs-Import-Digest': brokenPreview.digest,
    }),
    data: badImage,
  });
  assert.equal((await json(failed, 422)).code, 'invalid_image');
  const workspace = await json(await page.request.get('/api/spaces/product/documents'));
  assert.ok(!workspace.documents.some(doc => doc.title === 'Broken'));

  const viewer = await login('bob', { width: 360, height: 780 });
  const viewerApi = documentApi + '/export';
  assert.equal((await viewer.request.get(viewerApi)).status(), 404);
  const share = await json(await page.request.post(documentApi + '/shares', {
    headers: requestHeaders, data: { role: 'viewer' },
  }), 201);
  await json(await viewer.request.post('/api/document-shares/claim', {
    headers: requestHeaders, data: { token: share.token },
  }));
  let releaseViewerRender;
  const viewerRender = new Promise(resolve => { releaseViewerRender = resolve; });
  await viewer.route(runtimePath, async route => { await viewerRender; await route.continue(); });
  const viewerMermaid = viewer.locator('[data-mermaid-preview][data-mermaid-size]');
  let viewerPlaceholder;
  try {
    await viewer.goto('/documents/' + imported.id);
    await viewerMermaid.and(viewer.locator('[data-mermaid-status="loading"]')).waitFor();
    viewerPlaceholder = await viewerMermaid.boundingBox();
  } finally {
    releaseViewerRender();
  }
  await viewer.getByRole('img', { name: 'Mermaid diagram' }).waitFor();
  assert.ok(Math.abs((await viewerMermaid.boundingBox()).height - viewerPlaceholder.height) < 2,
    'a reader on a separate device reserves the synchronized geometry at their viewport width');
  const formula = viewer.locator('.blocks-inline-math');
  await formula.locator('math').waitFor({ state: 'attached' });
  assert.ok(await formula.evaluate(async element => {
    await document.fonts.ready;
    const prose = element.closest('p').previousElementSibling;
    return element.closest('p').getBoundingClientRect().height > prose.getBoundingClientRect().height &&
      [...document.fonts].some(font => font.family.startsWith('KaTeX_') && font.status === 'loaded');
  }));
  const viewerDialog = await openExport(viewer);
  assert.ok(await viewerDialog.evaluate(element => {
    const box = element.getBoundingClientRect();
    return box.left >= 0 && box.right <= innerWidth && box.top >= 0 && box.bottom <= innerHeight;
  }));
  await viewer.screenshot({ path: join(directory, 'export-mobile.png') });
  await download(viewer, viewerDialog, 'Migration.zip');
  const viewerPreview = await json(await viewer.request.get(viewerApi + '/preview'));
  const user = await json(await viewer.request.get('/api/me'));
  assert.equal((await page.request.delete(documentApi + '/shares/people/' + user.id, { headers: requestHeaders })).status(), 204);
  assert.equal((await viewer.request.get(viewerApi, {
    headers: { 'X-Ourdocs-Export-Version': viewerPreview.version },
  })).status(), 404);
  assert.equal((await viewer.request.post(importer + '/preview', {
    headers: transferHeaders('Plain.md'), data: plain,
  })).status(), 404);

  assert.deepEqual(errors, []);
  console.log('Document Markdown and ZIP transfer browser regression passed.');
} finally {
  if (browser) await closeBrowser(browser);
  await stopChildServer(server);
  await writeFile(join(directory, 'server.log'), log);
}
