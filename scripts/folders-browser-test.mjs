import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { copyFile, mkdir, mkdtemp, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium, webkit } from 'playwright';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';
import { shellAssets } from './shell-assets.mjs';
import { syntaxAssets } from './syntax-assets.mjs';

const root = resolve(import.meta.dirname, '..');
await mkdir(join(root, '.preview'), { recursive: true });
const directory = await mkdtemp(join(root, '.preview/folders-'));
const assets = join(directory, 'public');
await syntaxAssets(assets);
for (const name of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) {
  await copyFile(join(root, 'frontend/public', name), join(assets, name));
}
await writeEditorCss(root, assets);
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);

const port = process.env.OURDOCS_FOLDERS_PORT || '4593';
const baseURL = 'http://127.0.0.1:' + port;
const env = {
  ...process.env,
  OURDOCS_DB: join(directory, 'folders.sqlite'),
  OURDOCS_ASSETS: assets,
  OURDOCS_PORT: port,
  OURDOCS_ORIGIN: baseURL,
};
const native = join(root, '_build/native/release/build/ourdocs/backend');
const seeded = spawnSync(join(native, 'seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seeded.status, 0, seeded.stderr);
const server = spawn(join(native, 'server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
let log = '';
for (const stream of [server.stdout, server.stderr]) stream.on('data', data => { log += data; });
const errors = [];
const headers = { 'X-Ourdocs-Request': '1' };
const space = '/spaces/product';
const api = '/api' + space;
const welcome = '/documents/welcome';
const documentTitle = 'Welcome to our shared space';
const main = page => page.locator('.workspace-index');
const crumbs = page => page.getByRole('navigation', { name: 'Breadcrumbs' });
const siblingIds = (folders, parent) => folders.filter(folder => (folder.parent_id ?? null) === parent).map(folder => folder.id);
const renderedIds = list => list.locator(':scope > [data-sort-id]').evaluateAll(rows => rows.map(row => row.dataset.sortId));
let browser;

async function ready() {
  for (let attempt = 0; attempt < 100; attempt++) {
    if (await fetch(baseURL + '/api/health').then(response => response.ok, () => false)) return;
    if (server.exitCode !== null) break;
    await delay(50);
  }
  assert.fail(log);
}

async function login(username, mobile = false) {
  const context = await browser.newContext({
    baseURL,
    serviceWorkers: 'block',
    reducedMotion: 'reduce',
    ...(mobile
      ? { viewport: { width: 320, height: 844 }, isMobile: true, hasTouch: true, colorScheme: 'dark' }
      : { viewport: { width: 1440, height: 920 } }),
  });
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  await page.goto('/login');
  await page.getByLabel('Username or email', { exact: true }).fill(username);
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await page.locator('#notification-bell').waitFor();
  return page;
}

async function json(response, status = 200) {
  assert.equal(response.status(), status, await response.text());
  return response.json();
}

async function createFolder(page, value) {
  await main(page).getByRole('button', { name: 'New folder', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: 'New folder', exact: true });
  const name = dialog.getByRole('textbox', { name: 'Folder name' });
  await name.waitFor();
  assert.equal(await name.evaluate(input => document.activeElement === input), true);
  await name.fill(value);
  await name.press('Enter');
  await dialog.waitFor({ state: 'hidden' });
  const link = main(page).getByRole('link', { name: value, exact: true });
  await link.waitFor();
  return link.getAttribute('href');
}

async function openAction(page, row, item, action) {
  await row.scrollIntoViewIfNeeded();
  await row.hover();
  await row.getByRole('button', { name: 'Actions for ' + item, exact: true }).click();
  await page.getByRole('button', { name: action, exact: true }).click();
  const modal = page.getByRole('dialog', { name: action, exact: true });
  await modal.waitFor();
  return modal;
}

async function choose(page, dialog, destination) {
  await dialog.getByRole('combobox', { name: 'Destination' }).click();
  await page.getByRole('option', { name: destination, exact: true }).click();
}

async function assertSidebarAlignment(folder, document) {
  const [folderIcon, documentIcon, folderName, documentName] = await Promise.all([
    folder.locator('.sidebar-folder-disclosure svg').boundingBox(),
    document.locator('.document-link svg').boundingBox(),
    folder.locator('.sidebar-folder-link > span').boundingBox(),
    document.locator('.document-link > span:not(.icon)').boundingBox(),
  ]);
  assert.ok(folderIcon && documentIcon && folderName && documentName);
  assert.ok(Math.abs(folderIcon.x - documentIcon.x) < 0.5, 'Folder and document icons share a column');
  assert.equal(folderIcon.width, documentIcon.width);
  assert.ok(Math.abs(folderName.x - documentName.x) < 0.5, 'Folder and document names share a column');
}

async function assertWorkspaceRowHeight(folder, document) {
  const [folderBox, documentBox] = await Promise.all([folder.boundingBox(), document.boundingBox()]);
  assert.ok(folderBox && documentBox);
  assert.ok(Math.abs(folderBox.height - documentBox.height) < 1,
    `Workspace folder and document rows share a height (${folderBox.height}px and ${documentBox.height}px)`);
}

async function dragTo(page, source, destination, vertical = 0.5) {
  await source.hover();
  const from = await source.boundingBox();
  const to = await destination.boundingBox();
  assert.ok(from && to);
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2);
  await page.mouse.down();
  await page.mouse.move(to.x + Math.min(to.width / 2, 120), to.y + vertical * to.height, { steps: 12 });
}

async function dragDocument(page, source, destination, { valid = true } = {}) {
  await dragTo(page, source, destination);
  await destination.locator('xpath=self::*[@data-folder-drop-active]').waitFor({ state: valid ? 'visible' : 'hidden' });
  assert.equal(await page.locator('[data-sort-scope="documents"][data-drop]').count(), 0);
  assert.equal(await page.locator('.document-drag-preview').isVisible(), true);
}

try {
  await ready();
  const engine = process.env.OURDOCS_BROWSER === 'webkit' ? webkit : chromium;
  browser = await engine.launch({
    headless: true,
    ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  });
  const alice = await login('alice');
  const charlie = await login('charlie', true);
  const bob = await login('bob');
  const sidebar = alice.locator('#workspace-sidebar');
  const before = await json(await alice.request.get('/api' + welcome));
  assert.deepEqual((await json(await alice.request.get(api + '/documents'))).structure, { folders: [], locations: {} });
  assert.equal((await bob.request.get(api + '/documents')).status(), 404);

  const project = await createFolder(alice, 'Projects');
  const projectId = project.split('/').at(-1);
  const newFolder = main(alice).getByRole('button', { name: 'New folder', exact: true });
  await newFolder.click();
  const duplicate = alice.getByRole('dialog', { name: 'New folder' });
  await duplicate.getByRole('textbox', { name: 'Folder name' }).fill(' projects ');
  await duplicate.getByRole('button', { name: 'Create folder' }).click();
  await duplicate.getByRole('alert').getByText('A folder with this name already exists here.').waitFor();
  await alice.keyboard.press('Escape');
  await duplicate.waitFor({ state: 'hidden' });
  await alice.waitForFunction(() => document.activeElement?.id === 'new-workspace-folder');
  await alice.reload();
  const projectSidebar = sidebar.locator('[data-sidebar-folder="' + projectId + '"]');
  const projectSidebarLink = projectSidebar.getByRole('link', { name: 'Projects', exact: true });
  const welcomeSidebar = sidebar.locator('[data-sort-id="welcome"]');
  await projectSidebarLink.waitFor();
  await assertSidebarAlignment(projectSidebar, welcomeSidebar);
  const closedIcon = await projectSidebar.getByRole('button', { name: 'Expand Projects' }).locator('path').getAttribute('d');
  await projectSidebarLink.click();
  await alice.waitForURL('**' + project);
  await main(alice).getByRole('heading', { name: 'This folder is empty' }).waitFor();
  assert.equal(await projectSidebarLink.getAttribute('aria-current'), 'page');
  const notes = await createFolder(alice, 'Notes');
  const notesId = notes.split('/').at(-1);
  const notesSidebarLink = sidebar.getByRole('link', { name: 'Notes', exact: true });
  const collapse = projectSidebar.getByRole('button', { name: 'Collapse Projects' });
  const expand = projectSidebar.getByRole('button', { name: 'Expand Projects' });
  assert.notEqual(await collapse.locator('path').getAttribute('d'), closedIcon);
  await assertSidebarAlignment(projectSidebar, welcomeSidebar);
  const historyLength = await alice.evaluate(() => history.length);
  await projectSidebarLink.click();
  await notesSidebarLink.waitFor({ state: 'hidden' });
  assert.equal(await projectSidebarLink.getAttribute('aria-expanded'), 'false');
  assert.equal(await expand.getAttribute('aria-expanded'), 'false');
  assert.equal(await expand.locator('path').getAttribute('d'), closedIcon);
  await main(alice).getByRole('link', { name: 'Notes', exact: true }).waitFor();
  await projectSidebarLink.press('Enter');
  await notesSidebarLink.waitFor();
  assert.equal(await projectSidebarLink.getAttribute('aria-expanded'), 'true');
  assert.equal(await collapse.getAttribute('aria-expanded'), 'true');
  assert.ok(await projectSidebarLink.evaluate(link => link === document.activeElement));
  assert.equal(await alice.evaluate(() => history.length), historyLength);
  assert.equal(new URL(alice.url()).pathname, project);
  await notesSidebarLink.click();
  await alice.waitForURL('**' + notes);
  assert.equal(await crumbs(alice).getByRole('link', { name: 'Notes' }).getAttribute('aria-current'), 'page');

  await main(alice).getByRole('button', { name: 'New document', exact: true }).click();
  await alice.waitForURL(/\/documents\/doc-[a-f0-9]{32}$/);
  const newDocument = new URL(alice.url()).pathname;
  const newDocumentId = newDocument.split('/').at(-1);
  await crumbs(alice).getByRole('link', { name: 'Notes', exact: true }).waitFor();
  assert.equal((await json(await alice.request.get(api + '/documents'))).structure.locations[newDocumentId], notesId);
  await crumbs(alice).getByRole('link', { name: 'Product & Design', exact: true }).click();
  await alice.waitForURL('**' + space);
  assert.equal(await main(alice).getByRole('link', { name: /Untitled document/ }).count(), 0);

  const welcomeRow = main(alice).locator('[data-sort-id="welcome"]');
  const projectRow = main(alice).locator('[data-folder-row="' + projectId + '"]');
  await assertWorkspaceRowHeight(projectRow, welcomeRow);
  const moveRequests = [];
  alice.on('request', req => {
    if (req.method() === 'PUT' && /\/api\/documents\/[^/]+\/folder$/.test(req.url())) {
      moveRequests.push(req.postDataJSON());
    }
  });
  const applied = id => alice.waitForResponse(res => res.url().endsWith('/api/documents/' + id + '/folder') && res.request().method() === 'PUT');
  const welcomeTitle = welcomeRow.locator('.document-title-link');
  await dragDocument(alice, welcomeTitle, projectRow);
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'folders-workspace-drop.png') });
  }
  await alice.keyboard.press('Escape');
  await alice.mouse.up();
  assert.equal(await alice.locator('[data-list-dragging], [data-folder-drop-active], .document-drag-preview').count(), 0);
  assert.deepEqual(moveRequests, []);
  assert.equal(new URL(alice.url()).pathname, space);

  const failedMove = '**/api/documents/welcome/folder';
  await alice.route(failedMove, route => route.fulfill({
    status: 500, contentType: 'application/json', body: JSON.stringify({ error: 'server' }),
  }));
  await dragDocument(alice, welcomeTitle, projectRow);
  const failed = applied('welcome');
  await alice.mouse.up();
  assert.equal((await failed).status(), 500);
  await alice.getByRole('region', { name: 'Notifications', exact: true })
    .getByText('Could not move the document. Try again.', { exact: true }).waitFor();
  await welcomeRow.waitFor();
  assert.equal(new URL(alice.url()).pathname, space);
  await alice.unroute(failedMove);
  moveRequests.length = 0;

  await dragDocument(alice, welcomeTitle, projectRow);
  const intoProject = applied('welcome');
  await alice.mouse.up();
  assert.equal((await intoProject).status(), 204);
  await welcomeRow.waitFor({ state: 'hidden' });
  assert.deepEqual(moveRequests, [{ folder_id: projectId }]);
  assert.equal(new URL(alice.url()).pathname, space);
  const folderLink = projectRow.getByRole('link', { name: 'Projects', exact: true });
  assert.ok(await folderLink.evaluate(link => link === document.activeElement));
  await folderLink.click();
  await alice.waitForURL('**' + project);
  await welcomeRow.waitFor();
  const move = await openAction(alice, welcomeRow, documentTitle, 'Move to folder');
  assert.equal(await move.getByRole('button', { name: 'Move here' }).isDisabled(), true);
  await choose(alice, move, 'Projects / Notes');
  await move.getByRole('button', { name: 'Move here' }).click();
  await move.waitFor({ state: 'hidden' });
  await welcomeRow.waitFor({ state: 'hidden' });

  await alice.goto(notes);
  await welcomeRow.waitFor();
  const archiveId = (await createFolder(alice, 'Archive')).split('/').at(-1);
  const archiveSelector = '[data-sidebar-folder="' + archiveId + '"]';
  await assertSidebarAlignment(sidebar.locator(archiveSelector), welcomeSidebar);

  await charlie.goto(notes);
  await main(charlie).getByRole('link', { name: new RegExp(documentTitle) }).waitFor();
  await assertWorkspaceRowHeight(
    main(charlie).locator('[data-folder-row="' + archiveId + '"]'),
    main(charlie).locator('[data-sort-id="' + newDocumentId + '"]'),
  );
  assert.ok(await charlie.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  assert.ok((await main(charlie).getByRole('heading', { name: 'Notes', exact: true }).boundingBox()).width > 40);
  const compactTrail = crumbs(charlie);
  assert.equal(await compactTrail.locator('ol').isVisible(), false);
  assert.equal(await compactTrail.getByRole('link', { name: 'Back', exact: true }).getAttribute('href'), project);
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await charlie.screenshot({ path: join(directory, 'folders-mobile.png') });
  }

  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'folders-desktop.png') });
  }
  await charlie.setViewportSize({ width: 1024, height: 844 });
  await charlie.goto(notes);
  const touchSidebar = charlie.locator('#workspace-sidebar');
  const touchFolder = touchSidebar.locator(archiveSelector);
  await touchFolder.waitFor();
  await assertSidebarAlignment(touchFolder, touchSidebar.locator('[data-sort-id="welcome"]'));
  const touchToggle = touchFolder.getByRole('button', { name: 'Expand Archive' });
  const target = await touchToggle.boundingBox();
  assert.ok(target && target.width >= 44 && target.height >= 44, 'Folder icons have a 44px touch target');
  await touchToggle.tap();
  await touchFolder.getByRole('button', { name: 'Collapse Archive' }).waitFor();
  const touchNotes = touchSidebar.getByRole('link', { name: 'Notes', exact: true });
  await touchNotes.tap();
  await touchFolder.waitFor({ state: 'hidden' });
  assert.equal(await touchNotes.getAttribute('aria-expanded'), 'false');
  await touchNotes.tap();
  await touchFolder.waitFor();
  assert.equal(await touchNotes.getAttribute('aria-expanded'), 'true');
  assert.equal(new URL(charlie.url()).pathname, notes);
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await charlie.screenshot({ path: join(directory, 'folders-touch-sidebar.png') });
  }
  await charlie.setViewportSize({ width: 320, height: 844 });
  const sorted = alice.waitForResponse(response => response.url().endsWith('/documents/order') && response.request().method() === 'PUT');
  await welcomeRow.locator('.document-grip').press('ArrowUp');
  const savedOrder = await sorted;
  assert.equal(savedOrder.status(), 200);
  assert.deepEqual(savedOrder.request().postDataJSON(), { documents: ['welcome', newDocumentId], folder_id: notesId });
  await alice.reload();
  await welcomeRow.waitFor();
  assert.equal(await main(alice).locator('[data-sort-scope="documents"] [data-sort-id]').first().getAttribute('data-sort-id'), 'welcome');
  await dragDocument(alice, welcomeRow.locator('.document-title-link'), sidebar.locator(archiveSelector));
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'folders-sidebar-drop.png') });
  }
  const intoArchive = applied('welcome');
  await alice.mouse.up();
  assert.equal((await intoArchive).status(), 204);
  await welcomeRow.waitFor({ state: 'hidden' });
  assert.deepEqual(moveRequests.at(-1), { folder_id: archiveId });
  await sidebar.locator(archiveSelector).getByRole('button', { name: 'Expand Archive' }).click();
  await welcomeSidebar.waitFor();
  await dragDocument(alice, welcomeSidebar.locator('.document-link'), sidebar.locator('[data-sidebar-folder="' + notesId + '"]'));
  const backToNotes = applied('welcome');
  await alice.mouse.up();
  assert.equal((await backToNotes).status(), 204);
  await welcomeRow.waitFor();
  assert.deepEqual(moveRequests.at(-1), { folder_id: notesId });
  const moveCount = moveRequests.length;
  await dragDocument(alice, welcomeSidebar.locator('.document-link'), sidebar.locator('[data-sidebar-folder="' + notesId + '"]'), { valid: false });
  await alice.mouse.up();
  assert.equal(moveRequests.length, moveCount);
  assert.equal(new URL(alice.url()).pathname, notes);
  await welcomeRow.getByRole('link', { name: new RegExp(documentTitle) }).click();
  await alice.waitForURL('**' + welcome);
  await crumbs(alice).getByRole('link', { name: 'Notes' }).waitFor();

  const share = await json(await alice.request.post('/api' + welcome + '/shares', { headers, data: { role: 'editor' } }), 201);
  await json(await bob.request.post('/api/document-shares/claim', { headers, data: { token: share.token } }));
  await bob.goto(welcome);
  await bob.locator('.blocks-surface').waitFor();
  assert.equal(await crumbs(bob).getByRole('link', { name: 'Notes' }).count(), 0);
  assert.equal((await bob.request.put('/api' + welcome + '/folder', { headers, data: { folder_id: null } })).status(), 404);
  assert.equal((await bob.request.put(api + '/folders/' + notesId, { headers, data: { name: 'Forbidden' } })).status(), 404);
  assert.equal((await json(await alice.request.delete(api + '/folders/' + notesId, { headers }), 409)).error, 'folders.notEmpty');
  assert.equal((await json(await alice.request.put(api + '/folders/' + projectId, { headers, data: { parent_id: notesId } }), 409)).error, 'folders.invalidMove');

  await crumbs(alice).getByRole('link', { name: 'Projects', exact: true }).click();
  const notesRow = main(alice).locator('[data-folder-row="' + notesId + '"]');
  const rename = await openAction(alice, notesRow, 'Notes', 'Rename folder');
  await rename.getByRole('textbox', { name: 'Folder name' }).fill('Meeting notes');
  await rename.getByRole('button', { name: 'Save name' }).click();
  await rename.waitFor({ state: 'hidden' });
  const relocate = await openAction(alice, notesRow, 'Meeting notes', 'Move folder');
  await choose(alice, relocate, 'Space root');
  await relocate.getByRole('button', { name: 'Move here' }).click();
  await relocate.waitFor({ state: 'hidden' });
  await notesRow.waitFor({ state: 'hidden' });
  await alice.goto(welcome);
  await crumbs(alice).getByRole('link', { name: 'Meeting notes', exact: true }).waitFor();
  assert.equal(await crumbs(alice).getByRole('link', { name: 'Projects', exact: true }).count(), 0);
  const after = await json(await alice.request.get('/api' + welcome));
  assert.equal(after.content.state, before.content.state);
  assert.equal(after.content.revision, before.content.revision);

  await alice.goto(space);
  const meetingNotes = main(alice).locator('[data-folder-row="' + notesId + '"]');
  await meetingNotes.getByRole('link', { name: 'Meeting notes' }).click();
  const moveToRoot = await openAction(alice, welcomeRow, documentTitle, 'Move to folder');
  await choose(alice, moveToRoot, 'Space root');
  await moveToRoot.getByRole('button', { name: 'Move here' }).click();
  await moveToRoot.waitFor({ state: 'hidden' });
  await welcomeRow.waitFor({ state: 'hidden' });
  assert.equal((await json(await alice.request.get(api + '/documents'))).structure.locations.welcome, undefined);
  await crumbs(alice).getByRole('link', { name: 'Product & Design' }).click();
  const remove = await openAction(alice, projectRow, 'Projects', 'Delete folder');
  assert.equal(await remove.getByRole('button', { name: 'Cancel' }).evaluate(element => document.activeElement === element), true);
  await remove.getByRole('button', { name: 'Delete folder', exact: true }).click();
  await remove.waitFor({ state: 'hidden' });
  await projectRow.waitFor({ state: 'hidden' });
  await alice.waitForFunction(() => document.activeElement?.id === 'workspace-main');
  await alice.goto(project);
  await alice.getByText('This content is unavailable, or you do not have access.', { exact: true }).waitFor();

  await alice.goto(space);
  const aardvark = await createFolder(alice, 'Aardvark');
  const renamedId = aardvark.split('/').at(-1);
  const buffaloId = (await createFolder(alice, 'Buffalo')).split('/').at(-1);
  const workspaceRow = main(alice).locator('[data-folder-row="' + renamedId + '"]');
  const sidebarRow = alice.locator('#workspace-sidebar [data-sidebar-folder="' + renamedId + '"]');
  async function assertRootFolderOrder() {
    const { structure } = await json(await alice.request.get(api + '/documents'));
    const expected = siblingIds(structure.folders, null);
    assert.deepEqual(await renderedIds(main(alice).locator('.workspace-folder-rows')), expected, 'Folder rows match saved alphabetical order');
    assert.deepEqual(await renderedIds(sidebar.locator('.sidebar-folders[data-folder-parent=""]')), expected, 'Sidebar folders match saved alphabetical order');
  }
  await assertRootFolderOrder();
  for (const [row, oldName, newName, location] of [
    [workspaceRow, 'Aardvark', 'Zebra', 'workspace'],
    [sidebarRow, 'Zebra', 'Aardvark', 'sidebar'],
  ]) {
    const dialog = await openAction(alice, row, oldName, 'Rename folder');
    await dialog.getByRole('textbox', { name: 'Folder name' }).fill(newName);
    await dialog.getByRole('button', { name: 'Save name' }).click();
    await dialog.waitFor({ state: 'hidden' });
    await row.getByRole('link', { name: newName, exact: true }).waitFor();
    const trigger = `folder-actions-${location}-${renamedId}-trigger`;
    await alice.waitForFunction(id => document.activeElement?.id === id, trigger);
    await assertRootFolderOrder();
  }

  async function addDocument(folderId, title) {
    return json(await alice.request.post(api + '/documents', {
      headers,
      data: { title, folder_id: folderId, request_id: randomBytes(16).toString('hex') },
    }), 201);
  }
  const moving = await addDocument(renamedId, 'Source document');
  const second = await addDocument(buffaloId, 'Second target document');
  const first = await addDocument(buffaloId, 'First target document');
  await alice.reload();
  await sidebarRow.getByRole('button', { name: 'Expand Aardvark' }).click();
  await sidebar.locator('[data-sidebar-folder="' + buffaloId + '"]').getByRole('button', { name: 'Expand Buffalo' }).click();
  const buffaloList = sidebar.locator('[data-document-folder="' + buffaloId + '"]');
  const movingLink = sidebar.getByRole('link', { name: moving.title, exact: true });
  const anchor = buffaloList.locator('[data-sort-id="' + second.id + '"]');
  const buffaloMarker = buffaloList.and(sidebar.locator('[data-drop]'));
  const requestCount = moveRequests.length;
  await dragTo(alice, movingLink, anchor, 0.25);
  await buffaloMarker.waitFor({ timeout: 3000 });
  assert.equal(await sidebar.locator('[data-drop]').count(), 1);
  assert.ok(await buffaloMarker.evaluate(list => {
    const indent = parseFloat(getComputedStyle(list).getPropertyValue('--folder-indent'));
    const line = getComputedStyle(list, '::after');
    return indent > 0 && parseFloat(line.insetInlineStart) === indent && parseFloat(line.insetInlineEnd) === 0;
  }), 'A nested insertion line starts after the destination indentation');
  await alice.keyboard.press('Escape');
  await alice.mouse.up();
  await buffaloMarker.waitFor({ state: 'hidden' });
  assert.equal(moveRequests.length, requestCount);

  await dragTo(alice, movingLink, anchor, 0.25);
  await buffaloMarker.waitFor();
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'folders-between-branches.png') });
  }
  const between = applied(moving.id);
  await alice.mouse.up();
  assert.equal((await between).status(), 204);
  assert.equal(moveRequests.length, requestCount + 1);
  assert.deepEqual(moveRequests.at(-1), { folder_id: buffaloId, before_id: second.id });
  await buffaloList.getByRole('link', { name: moving.title, exact: true }).waitFor();
  const targetOrder = [first.id, moving.id, second.id];
  assert.deepEqual(await buffaloList.locator('[data-sort-id]').evaluateAll(rows => rows.map(row => row.dataset.sortId)), targetOrder);
  assert.equal(new URL(alice.url()).pathname, space);
  const persisted = await json(await alice.request.get(api + '/documents'));
  assert.equal(persisted.structure.locations[moving.id], buffaloId);
  assert.deepEqual(persisted.documents.filter(doc => persisted.structure.locations[doc.id] === buffaloId).map(doc => doc.id), targetOrder);

  const rootDrop = sidebar.locator('.sidebar-tree-heading[data-folder-drop-target]');
  await dragDocument(alice, movingLink, rootDrop);
  const toRoot = applied(moving.id);
  await alice.mouse.up();
  assert.equal((await toRoot).status(), 204);
  assert.deepEqual(moveRequests.at(-1), { folder_id: null });
  await main(alice).getByRole('link', { name: moving.title, exact: true }).waitFor();

  await sidebarRow.getByRole('button', { name: 'Collapse Aardvark' }).click();
  await dragDocument(alice, movingLink, sidebarRow);
  await sidebarRow.getByRole('button', { name: 'Collapse Aardvark' }).waitFor();
  const revealed = applied(moving.id);
  await alice.mouse.up();
  assert.equal((await revealed).status(), 204);
  assert.deepEqual(moveRequests.at(-1), { folder_id: renamedId });
  await sidebar.locator('[data-document-folder="' + renamedId + '"]').getByRole('link', { name: moving.title, exact: true }).waitFor();

  const tree = sidebar.locator('.sidebar-tree');
  const rootList = tree.locator('.sidebar-documents[data-document-folder=""]');
  const rootMarker = rootList.and(tree.locator('[data-drop]'));
  async function dragToRootEnd(source, marker = rootMarker) {
    const fraction = await tree.evaluate(nav => {
      const { top, bottom, height } = nav.getBoundingClientRect();
      const end = nav.lastElementChild.getBoundingClientRect().bottom;
      return ((end + bottom) / 2 - top) / height;
    });
    assert.ok(fraction > 0 && fraction < 1, 'The sidebar has blank space below its last row');
    await dragTo(alice, source, tree, fraction);
    await marker.waitFor({ state: 'attached' });
    assert.equal(await sidebar.locator('[data-folder-drop-active]').count(), 0);
    assert.ok(await marker.evaluate(list => {
      const line = getComputedStyle(list, '::after');
      const top = list.getBoundingClientRect().top;
      const end = list.lastElementChild?.getBoundingClientRect().bottom ?? top;
      return parseFloat(line.insetInlineStart) === 0 && Math.abs(top + parseFloat(line.top) - end) < 1;
    }), 'The normal insertion line sits at the root list end');
  }
  await dragToRootEnd(movingLink);
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'folders-root-drop.png') });
  }
  const out = applied(moving.id);
  await alice.mouse.up();
  assert.equal((await out).status(), 204);
  assert.deepEqual(moveRequests.at(-1), { folder_id: null });
  await main(alice).getByRole('link', { name: moving.title, exact: true }).waitFor();
  const rootRows = rootList.locator('[data-sort-id]');
  assert.equal(await rootRows.last().getAttribute('data-sort-id'), moving.id);

  const firstRootId = await rootRows.first().getAttribute('data-sort-id');
  await dragToRootEnd(main(alice).locator('[data-sort-id="' + firstRootId + '"] .document-title-link'));
  const reorderRoot = alice.waitForResponse(response => response.url().endsWith('/documents/order') && response.request().method() === 'PUT');
  await alice.mouse.up();
  const savedRoot = await reorderRoot;
  assert.equal(savedRoot.status(), 200);
  assert.equal(savedRoot.request().postDataJSON().documents.at(-1), firstRootId);
  await rootList.locator('[data-sort-id="' + firstRootId + '"]:last-child').waitFor();
  const staleAnchor = await alice.request.put('/api/documents/' + moving.id + '/folder', {
    headers, data: { folder_id: renamedId, before_id: second.id },
  });
  assert.equal(staleAnchor.status(), 400);
  const rootState = await json(await alice.request.get(api + '/documents'));
  assert.equal(rootState.structure.locations[moving.id], undefined);

  for (const doc of rootState.documents.filter(doc => !rootState.structure.locations[doc.id])) {
    assert.equal((await alice.request.put('/api/documents/' + doc.id + '/folder', {
      headers, data: { folder_id: renamedId },
    })).status(), 204);
  }
  await alice.reload();
  await sidebarRow.getByRole('button', { name: 'Expand Aardvark' }).click();
  assert.equal(await rootRows.count(), 0);
  await dragToRootEnd(movingLink);
  const intoEmptyRoot = applied(moving.id);
  await alice.mouse.up();
  assert.equal((await intoEmptyRoot).status(), 204);
  await rootList.getByRole('link', { name: moving.title, exact: true }).waitFor();
  assert.equal(await rootRows.count(), 1);

  async function addFolder(name, parentId) {
    return json(await alice.request.post(api + '/folders', {
      headers,
      data: { name, parent_id: parentId, request_id: randomBytes(16).toString('hex') },
    }), 201);
  }
  const movingFolder = await addFolder('Zulu drag source', null);
  const destination = await addFolder('Target drag folder', null);
  const carried = await addFolder('Carried subfolder', movingFolder.id);
  const placedBefore = await addFolder('Sibling in target', destination.id);
  const carriedDoc = await addDocument(carried.id, 'Document moving with its folder');
  const targetDoc = await addDocument(destination.id, 'Document after the target folders');
  const firstFolderTarget = await addDocument(placedBefore.id, 'Document in a folder without subfolders');
  const folderRow = id => main(alice).locator(`[data-folder-row="${id}"]`);
  const sidebarFolder = id => sidebar.locator(`[data-sidebar-folder="${id}"]`);
  const sidebarFolders = parent => sidebar.locator(`.sidebar-folders[data-folder-parent="${parent ?? ''}"]`);
  const folderMarker = list => list.and(alice.locator('[data-drop]'));
  const rootFolderList = sidebarFolders(null);
  const workspaceFolders = main(alice).locator('.workspace-folder-rows');
  const movingFolderLink = sidebarFolder(movingFolder.id).getByRole('link', { name: movingFolder.name });
  const expandMovingFolder = sidebarFolder(movingFolder.id).getByRole('button', { name: 'Expand ' + movingFolder.name });
  const placementPath = api + '/folders/' + movingFolder.id + '/placement';
  const isPlacement = req => req.url().endsWith(placementPath) && req.method() === 'PUT';
  const placements = [];
  alice.on('request', req => { if (isPlacement(req)) placements.push(req.postDataJSON()); });
  const placed = () => alice.waitForResponse(res => isPlacement(res.request()));
  async function placeFolder(parent, before) {
    const response = placed();
    await alice.mouse.up();
    const folders = await json(await response);
    assert.deepEqual(placements.at(-1), { parent_id: parent, before_id: before });
    assert.equal(folders.find(folder => folder.id === movingFolder.id).parent_id ?? null, parent);
    return folders;
  }
  await alice.reload();
  await expandMovingFolder.click();
  await sidebarFolder(carried.id).getByRole('button', { name: 'Expand ' + carried.name }).click();
  const carriedDocument = sidebar.getByRole('link', { name: carriedDoc.title, exact: true });
  await carriedDocument.waitFor();
  await folderRow(movingFolder.id).hover();
  const grip = folderRow(movingFolder.id).getByRole('button', { name: 'Reorder ' + movingFolder.name, exact: true });
  await dragTo(alice, grip, folderRow(destination.id), 0.15);
  await folderMarker(workspaceFolders).waitFor({ state: 'attached' });
  assert.equal(await alice.locator('[data-folder-drop-active]').count(), 0);
  const orderedFolders = await placeFolder(null, destination.id);
  const rootFolderIds = siblingIds(orderedFolders, null);
  const newPosition = rootFolderIds.indexOf(movingFolder.id) + 1;
  await alice.locator('.ui-toast').getByText(`Moved “${movingFolder.name}” to position ${newPosition}.`, { exact: true }).waitFor();
  await carriedDocument.waitFor({ state: 'hidden' });
  assert.deepEqual(await renderedIds(workspaceFolders), rootFolderIds);
  assert.deepEqual(await renderedIds(rootFolderList), rootFolderIds);
  assert.equal(rootFolderIds[rootFolderIds.indexOf(movingFolder.id) + 1], destination.id);
  assert.equal(await grip.evaluate(element => element === document.activeElement), true);
  await expandMovingFolder.click();
  await carriedDocument.waitFor();

  await dragTo(alice, movingFolderLink, sidebarFolder(carried.id));
  assert.equal(await alice.locator('html[data-list-dragging="folders"]').count(), 1);
  assert.equal(await alice.locator('[data-drop], [data-folder-drop-active]').count(), 0);
  await alice.mouse.up();
  assert.equal(placements.length, 1, 'A folder cannot be placed in its own subtree');
  assert.ok(await carriedDocument.isVisible(), 'An invalid drop keeps the branch expanded');

  const blockedPlacement = '**' + placementPath;
  await alice.route(blockedPlacement, route => route.fulfill({
    status: 500, contentType: 'application/json', body: JSON.stringify({ error: 'server' }),
  }));
  await dragTo(alice, movingFolderLink, sidebarFolder(destination.id), 0.85);
  await folderMarker(rootFolderList).waitFor({ state: 'attached' });
  const failedPlacement = placed();
  await alice.mouse.up();
  assert.equal((await failedPlacement).status(), 500);
  await alice.locator('.ui-toast').getByText('Could not save the folder position. Try again.', { exact: true }).waitFor();
  assert.deepEqual(await renderedIds(rootFolderList), rootFolderIds);
  assert.ok(await carriedDocument.isVisible(), 'A failed placement keeps the branch expanded');
  await alice.unroute(blockedPlacement);

  const dropFolder = sidebarFolder(destination.id);
  await dragTo(alice, movingFolderLink, dropFolder);
  await dropFolder.locator('xpath=self::*[@data-folder-drop-active]').waitFor();
  await dropFolder.getByRole('button', { name: 'Collapse ' + destination.name }).waitFor();
  await placeFolder(destination.id, null);
  const destinationList = sidebarFolders(destination.id);
  await destinationList.getByRole('link', { name: movingFolder.name, exact: true }).waitFor();
  await expandMovingFolder.waitFor();
  await carriedDocument.waitFor({ state: 'hidden' });
  assert.deepEqual(await renderedIds(destinationList), [placedBefore.id, movingFolder.id]);

  await dragToRootEnd(movingFolderLink, folderMarker(rootFolderList));
  await alice.keyboard.press('Escape');
  await alice.mouse.up();
  const lastRootDocument = rootList.locator('.sidebar-document-row').last();
  await dragTo(alice, movingFolderLink, lastRootDocument);
  async function expectMarkerAboveDocuments(folders) {
    const marker = folderMarker(folders);
    await marker.waitFor({ state: 'attached', timeout: 4000 });
    assert.equal(await sidebar.locator('[data-folder-drop-active]').count(), 0);
    assert.ok(await marker.evaluate(list => {
      const line = getComputedStyle(list, '::after');
      const documents = list.nextElementSibling;
      return list.getAttribute('data-folder-parent') === documents?.getAttribute('data-document-folder') &&
        Math.abs(list.getBoundingClientRect().top + parseFloat(line.top) - documents.getBoundingClientRect().top) < 1 &&
        parseFloat(line.insetInlineStart) === parseFloat(getComputedStyle(list).getPropertyValue('--folder-indent'));
    }), 'The insertion line sits at the end of the folder group above its documents');
  }
  await expectMarkerAboveDocuments(rootFolderList);
  await placeFolder(null, null);
  await rootFolderList.locator(`:scope > [data-sort-id="${movingFolder.id}"]:last-child`).waitFor();

  const targetDocument = sidebar.locator(`.sidebar-document-row[data-sort-id="${targetDoc.id}"]`);
  await dragTo(alice, movingFolderLink, targetDocument);
  await expectMarkerAboveDocuments(destinationList);
  await placeFolder(destination.id, null);
  await destinationList.locator(`:scope > [data-sort-id="${movingFolder.id}"]:last-child`).waitFor();

  await sidebarFolder(placedBefore.id).getByRole('button', { name: 'Expand ' + placedBefore.name }).click();
  await dragTo(alice, movingFolderLink, sidebar.locator(`.sidebar-document-row[data-sort-id="${firstFolderTarget.id}"]`));
  const firstFolderList = sidebarFolders(placedBefore.id);
  await expectMarkerAboveDocuments(firstFolderList);
  await placeFolder(placedBefore.id, null);
  await firstFolderList.getByRole('link', { name: movingFolder.name, exact: true }).waitFor();
  assert.deepEqual(await renderedIds(firstFolderList), [movingFolder.id]);

  await dragTo(alice, movingFolderLink, sidebarFolder(placedBefore.id), 0.15);
  const nestedMarker = folderMarker(destinationList);
  await nestedMarker.waitFor({ state: 'attached' });
  assert.ok(await nestedMarker.evaluate(list => {
    const inset = parseFloat(getComputedStyle(list, '::after').insetInlineStart);
    return inset > 0 && inset === parseFloat(getComputedStyle(list).getPropertyValue('--folder-indent'));
  }), 'Folder insertion lines start at the destination indentation');
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'folder-reorder-nested.png') });
  }
  await placeFolder(destination.id, placedBefore.id);
  await alice.goto(space + '/folders/' + destination.id);
  await workspaceFolders.locator(`[data-folder-row="${movingFolder.id}"]:first-child`).waitFor();
  await expandMovingFolder.click();
  await sidebarFolder(carried.id).getByRole('button', { name: 'Expand ' + carried.name }).click();
  await carriedDocument.waitFor();
  const keyboardMove = placed();
  await grip.press('ArrowDown');
  assert.equal((await keyboardMove).status(), 200);
  await workspaceFolders.locator(`[data-folder-row="${movingFolder.id}"]:last-child`).waitFor();
  await alice.waitForFunction(name => document.activeElement?.getAttribute('aria-label') === name, 'Reorder ' + movingFolder.name);
  assert.ok(await carriedDocument.isVisible(), 'Keyboard reordering keeps the branch expanded');
  const sharedPlacement = await json(await charlie.request.get(api + '/documents'));
  assert.deepEqual(siblingIds(sharedPlacement.structure.folders, destination.id), [placedBefore.id, movingFolder.id]);
  assert.equal(sharedPlacement.structure.locations[carriedDoc.id], carried.id);
  assert.ok(sharedPlacement.structure.folders.some(folder => folder.id === carried.id && folder.parent_id === movingFolder.id));
  assert.equal(new URL(alice.url()).pathname, space + '/folders/' + destination.id);

  const breadcrumbNames = ['Quarterly plans', 'Design reviews', 'Product operations', 'Rollout schedule', 'Release checklist'];
  const breadcrumbPaths = [];
  let parent = null;
  let upper = null;
  for (const name of breadcrumbNames) {
    upper = parent;
    const folder = await addFolder(name, parent);
    parent = folder.id;
    breadcrumbPaths.push(space + '/folders/' + parent);
  }
  const deep = breadcrumbPaths.at(-1);
  await charlie.setViewportSize({ width: 560, height: 844 });
  await charlie.goto(deep);
  await main(charlie).getByRole('heading', { name: 'Release checklist', exact: true }).waitFor();
  const trail = crumbs(charlie);
  const more = trail.getByRole('button', { name: 'Show collapsed folders', exact: true });
  const menu = trail.getByRole('menu', { name: 'Show collapsed folders', exact: true });
  const currentLink = trail.getByRole('link', { name: 'Release checklist', exact: true });
  const rootLink = trail.getByRole('link', { name: 'Product & Design', exact: true });
  await more.waitFor();
  for (const link of [rootLink, currentLink]) {
    await link.waitFor();
    const placement = await link.evaluate(element => {
      const { left, right, width } = element.getBoundingClientRect();
      const list = element.closest('ol').getBoundingClientRect();
      return { label: element.textContent.trim(), left, right, width, listLeft: list.left, listRight: list.right };
    });
    assert.ok(placement.width >= 24 && placement.left >= placement.listLeft &&
      placement.right <= placement.listRight + 1, JSON.stringify(placement));
  }
  assert.equal(await currentLink.getAttribute('aria-current'), 'page');
  const hiddenPaths = await trail.locator('.breadcrumb-ancestor[hidden] a').evaluateAll(links =>
    links.map(link => link.getAttribute('href')));
  assert.ok(hiddenPaths.length >= 2);
  assert.deepEqual(hiddenPaths, breadcrumbPaths.slice(0, hiddenPaths.length));
  await more.press('ArrowDown');
  await menu.waitFor();
  assert.deepEqual(await menu.getByRole('menuitem').evaluateAll(links => links.map(link => link.getAttribute('href'))), hiddenPaths);
  await charlie.keyboard.press('ArrowDown');
  await charlie.waitForFunction(() => {
    const menu = document.getElementById('workspace-breadcrumb-menu');
    const active = document.getElementById(menu?.getAttribute('aria-activedescendant'));
    return active?.textContent.trim() === 'Design reviews';
  });
  await charlie.keyboard.press('Escape');
  await menu.waitFor({ state: 'hidden' });
  assert.ok(await more.evaluate(element => element === document.activeElement));
  await more.press('ArrowDown');
  await menu.waitFor();
  // Give the full trail room even with the desktop sidebar, controls, and platform fonts.
  await charlie.setViewportSize({ width: 2400, height: 920 });
  await more.waitFor({ state: 'hidden' });
  assert.ok(await currentLink.evaluate(element => element === document.activeElement));
  for (const name of breadcrumbNames) {
    await trail.getByRole('link', { name, exact: true }).waitFor();
  }
  await trail.getByRole('link', { name: 'Quarterly plans', exact: true }).focus();
  await charlie.setViewportSize({ width: 560, height: 844 });
  await more.waitFor();
  assert.ok(await more.evaluate(element => element === document.activeElement),
    'Focus moves to the overflow trigger when its breadcrumb collapses');
  await more.tap();
  await menu.waitFor();
  assert.ok(await menu.evaluate(element => {
    const { left, right, top, bottom } = element.getBoundingClientRect();
    const { offsetLeft, offsetTop, width, height } = visualViewport;
    return left >= offsetLeft && right <= offsetLeft + width + 1 &&
      top >= offsetTop && bottom <= offsetTop + height + 1;
  }), 'The menu is fully on screen');
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await charlie.screenshot({ path: join(directory, 'folders-mobile-breadcrumb-menu.png') });
  }
  await charlie.keyboard.press('Enter');
  await charlie.waitForURL('**' + breadcrumbPaths[0]);
  await main(charlie).getByRole('heading', { name: 'Quarterly plans', exact: true }).waitFor();
  await charlie.goBack();
  await currentLink.waitFor();
  await more.waitFor();
  assert.equal(await more.getAttribute('aria-expanded'), 'false');
  await charlie.setViewportSize({ width: 320, height: 844 });
  for (const name of ['New folder', 'New document']) {
    const button = main(charlie).getByRole('button', { name, exact: true });
    await button.waitFor();
    const placement = await button.evaluate(element => {
      const { left, right, top, bottom } = element.getBoundingClientRect();
      const hit = document.elementFromPoint((left + right) / 2, (top + bottom) / 2);
      return {
        left, right, top, bottom, visible: element.contains(hit), width: innerWidth, height: innerHeight,
        hit: hit?.closest('button, [role="menu"], [role="menuitem"]')?.outerHTML.slice(0, 180),
      };
    });
    assert.ok(placement.visible && placement.left >= 0 && placement.right <= placement.width &&
      placement.top >= 0 && placement.bottom <= placement.height,
      name + ' fits the compact toolbar: ' + JSON.stringify(placement));
  }
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await charlie.screenshot({ path: join(directory, 'folders-mobile-deep.png') });
  }
  await trail.getByRole('link', { name: 'Back', exact: true }).tap();
  await charlie.waitForURL('**' + space + '/folders/' + upper);
  await charlie.setViewportSize({ width: 560, height: 844 });
  if (engine === chromium) {
    const touchFolder = await addFolder('Another checklist', upper);
    const touchDoc = await json(await charlie.request.post(api + '/documents', {
      headers,
      data: { title: 'Touch drag notes', folder_id: upper, request_id: randomBytes(16).toString('hex') },
    }), 201);
    await charlie.reload();
    const row = main(charlie).locator('[data-sort-id="' + touchDoc.id + '"]');
    const folder = main(charlie).locator('[data-folder-row="' + parent + '"]');
    const cdp = await charlie.context().newCDPSession(charlie);
    const touch = (type, touchPoints) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints });
    async function touchDrag(grip, destination, vertical = 0.5) {
      await grip.waitFor();
      await destination.waitFor();
      await grip.scrollIntoViewIfNeeded();
      assert.equal(await grip.evaluate(element => getComputedStyle(element).touchAction), 'none');
      const from = await grip.boundingBox();
      const to = await destination.boundingBox();
      assert.ok(from && to && from.width >= 44 && from.height >= 44,
        'Touch drag bounds: ' + JSON.stringify({ from, to }));
      const x = from.x + from.width / 2, y = from.y + from.height / 2;
      await touch('touchStart', [{ x, y }]);
      for (let step = 1; step <= 8; step++) {
        await touch('touchMove', [{
          x: x + (to.x + to.width / 2 - x) * step / 8,
          y: y + (to.y + to.height * vertical - y) * step / 8,
        }]);
      }
    }
    const touchList = main(charlie).locator('.workspace-folder-rows');
    const touchSibling = touchList.locator(`[data-folder-row="${touchFolder.id}"]`);
    await touchDrag(
      folder.getByRole('button', { name: 'Reorder Release checklist', exact: true }),
      touchSibling,
      0.15,
    );
    const touchMarker = touchList.and(charlie.locator('[data-drop]'));
    await touchMarker.waitFor({ state: 'attached', timeout: 4000 });
    const touchOrder = charlie.waitForResponse(response => response.url().endsWith('/folders/' + parent + '/placement'));
    await touch('touchEnd', []);
    assert.equal((await touchOrder).status(), 200);
    await touchList.locator(`[data-folder-row="${parent}"]:first-child`).waitFor();
    // Keep this tap immediately after the drag so browser gesture suppression is exercised.
    await folder.getByRole('link', { name: 'Release checklist', exact: true }).tap();
    await charlie.waitForURL('**' + deep);
    await main(charlie).getByRole('heading', { name: 'Release checklist', exact: true }).waitFor();
    assert.equal(await charlie.locator(`#workspace-sidebar [data-sidebar-folder="${parent}"]`)
      .getAttribute('data-folder-closed'), 'false', 'A previously closed folder still expands when opened');
    await charlie.goBack();

    const documentGrip = row.locator('.document-grip');
    await touchDrag(documentGrip, folder);
    await folder.locator('xpath=self::*[@data-folder-drop-active]').waitFor();
    if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
      await charlie.screenshot({ path: join(directory, 'folders-touch-drop.png') });
    }
    const touched = () => charlie.waitForResponse(response => response.url().endsWith('/documents/' + touchDoc.id + '/folder') && response.request().method() === 'PUT');
    const result = touched();
    await touch('touchEnd', []);
    assert.equal((await result).status(), 204);
    await row.waitFor({ state: 'hidden' });
    assert.equal((await json(await charlie.request.get(api + '/documents'))).structure.locations[touchDoc.id], parent);
    await charlie.goto(deep);
    const rootCrumb = crumbs(charlie).getByRole('link', { name: 'Product & Design', exact: true });
    await touchDrag(documentGrip, rootCrumb);
    await rootCrumb.locator('xpath=self::*[@data-folder-drop-active]').waitFor();
    const touchRoot = touched();
    await touch('touchEnd', []);
    assert.equal((await touchRoot).status(), 204);
    await row.waitFor({ state: 'hidden' });
    assert.equal(new URL(charlie.url()).pathname, deep);
    assert.equal((await json(await charlie.request.get(api + '/documents'))).structure.locations[touchDoc.id], undefined);
    await cdp.detach();
  }

  const breadcrumbDocument = await addDocument(parent, 'Release notes');
  await charlie.goto('/documents/' + breadcrumbDocument.id);
  await charlie.locator('#document-heading').waitFor();
  await more.waitFor();
  const documentCrumb = trail.locator('[data-breadcrumb-title]');
  await documentCrumb.waitFor({ state: 'attached' });
  assert.equal(await documentCrumb.getAttribute('aria-current'), 'page');
  assert.equal(await documentCrumb.isVisible(), false, 'A visible document title keeps its final breadcrumb hidden');
  // The parent can fit in the visible trail when there is more room in the header.
  const releaseFolder = trail.getByRole('link', { name: 'Release checklist', exact: true });
  if (await releaseFolder.isVisible()) {
    await releaseFolder.tap();
  } else {
    await more.tap();
    await menu.getByRole('menuitem', { name: 'Release checklist', exact: true }).tap();
  }
  await charlie.waitForURL('**' + deep);

  await alice.goto(welcome);
  await alice.locator('.blocks-surface').waitFor();
  const createRoot = sidebar.getByRole('button', { name: 'Create in space root', exact: true });
  const rootMenu = sidebar.locator('#sidebar-create');
  await createRoot.press('Enter');
  await alice.waitForFunction(() => !!document.activeElement?.closest('#sidebar-create'));
  await alice.keyboard.press('Escape');
  await rootMenu.waitFor({ state: 'hidden' });
  assert.equal(await createRoot.evaluate(button => button === document.activeElement), true);
  await createRoot.press('ArrowDown');
  assert.equal(await rootMenu.getByRole('button', { name: 'New document', exact: true })
    .evaluate(button => button === document.activeElement), true);
  const rootNewFolder = rootMenu.getByRole('button', { name: 'New folder', exact: true });
  await alice.keyboard.press('End');
  assert.equal(await rootMenu.getByRole('button', { name: 'Import Markdown', exact: true })
    .evaluate(button => button === document.activeElement), true);
  await alice.keyboard.press('ArrowUp');
  assert.equal(await rootNewFolder.evaluate(button => button === document.activeElement), true);
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'sidebar-create-menu.png') });
  }

  async function submitSidebarFolder(name) {
    const dialog = alice.getByRole('dialog', { name: 'New folder', exact: true });
    const field = dialog.getByRole('textbox', { name: 'Folder name' });
    await field.waitFor();
    assert.equal(await field.evaluate(input => input === document.activeElement), true);
    await field.fill(name);
    const response = alice.waitForResponse(res => res.url().endsWith(api + '/folders') && res.request().method() === 'POST');
    await field.press('Enter');
    const folder = await json(await response, 201);
    await dialog.waitFor({ state: 'hidden' });
    await sidebar.getByRole('link', { name, exact: true }).waitFor();
    return folder;
  }
  await alice.keyboard.press('Enter');
  const sidebarParent = await submitSidebarFolder('Created from the sidebar');
  assert.equal(sidebarParent.parent_id ?? null, null);
  await alice.waitForFunction(() => document.activeElement?.id === 'sidebar-create-trigger');
  assert.equal(new URL(alice.url()).pathname, welcome);

  const sidebarParentRow = sidebarFolder(sidebarParent.id);
  const sidebarParentTrigger = sidebarParentRow.getByRole('button', { name: 'Actions for ' + sidebarParent.name, exact: true });
  const sidebarParentMenu = sidebarParentRow.locator('[data-document-menu]');
  await sidebarParentRow.hover();
  await sidebarParentTrigger.click();
  await sidebarParentMenu.getByRole('button', { name: 'New folder', exact: true }).click();
  const sidebarChild = await submitSidebarFolder('Created inside the sidebar folder');
  assert.equal(sidebarChild.parent_id, sidebarParent.id);
  assert.equal(await sidebarParentRow.getAttribute('data-folder-closed'), 'false');
  await alice.waitForFunction(id => document.activeElement?.id === id, 'folder-actions-sidebar-' + sidebarParent.id + '-trigger');

  const documentEndpoint = '**' + api + '/documents';
  const documentRequests = [];
  await alice.route(documentEndpoint, async route => {
    const req = route.request();
    if (req.method() !== 'POST') return route.continue();
    documentRequests.push(req.postDataJSON());
    if (documentRequests.length === 1) {
      assert.equal((await route.fetch()).status(), 201);
      await route.abort();
    } else {
      await route.continue();
    }
  });
  const createdDocument = () => alice.waitForResponse(res => res.url().endsWith(api + '/documents') && res.request().method() === 'POST');
  async function openSidebarDocument(label, menu, status) {
    const previousEditor = await alice.locator('.blocks-surface').getAttribute('id');
    const response = createdDocument();
    await menu.getByRole('button', { name: label, exact: true }).click();
    const document = await json(await response, status);
    await alice.waitForURL('**/documents/' + document.id);
    const editor = alice.locator(`.blocks-surface:not([id="${previousEditor}"])`);
    await editor.waitFor();
    assert.equal(await editor.textContent(), '');
    await alice.waitForFunction(id => {
      const editor = document.getElementById(id);
      return editor === document.activeElement || editor?.shadowRoot?.contains(document.activeElement);
    }, await editor.getAttribute('id'));
    return document;
  }

  await createRoot.click();
  await rootMenu.getByRole('button', { name: 'New document', exact: true }).click();
  await alice.locator('.ui-toast').getByText('Could not create the document. Retry from the same menu.').waitFor();
  assert.equal(new URL(alice.url()).pathname, welcome);

  await sidebarParentRow.getByRole('button', { name: 'Collapse ' + sidebarParent.name, exact: true }).click();
  await sidebarParentTrigger.click();
  const childDocument = await openSidebarDocument('New document', sidebarParentMenu, 201);
  assert.equal(childDocument.folder_id, sidebarParent.id);
  await sidebar.locator(`[data-document-folder="${sidebarParent.id}"] [data-sort-id="${childDocument.id}"]`).waitFor();
  assert.equal(await sidebarParentRow.getAttribute('data-folder-closed'), 'false');

  await createRoot.click();
  const rootDocument = await openSidebarDocument('Retry creating', rootMenu, 200);
  assert.equal(rootDocument.folder_id, null);
  assert.deepEqual(documentRequests.map(request => request.folder_id), [null, sidebarParent.id, null]);
  assert.equal(documentRequests[0].request_id, documentRequests[2].request_id);
  await alice.unroute(documentEndpoint);
  const sidebarCreated = await json(await alice.request.get(api + '/documents'));
  assert.equal(sidebarCreated.documents.filter(doc => doc.id === rootDocument.id).length, 1);
  assert.equal(sidebarCreated.structure.locations[childDocument.id], sidebarParent.id);

  const sortFolder = await addFolder('Document sorting', null);
  const sortChild = await addFolder('Nested documents', sortFolder.id);
  // Creating documents adds each one to the front of its folder.
  const two = await addDocument(sortFolder.id, 'plan 2');
  const sameTitle = await addDocument(sortFolder.id, 'Plan 2');
  const ten = await addDocument(sortFolder.id, 'Plan 10');
  await addDocument(sortChild.id, 'A nested document');
  await addDocument(sortChild.id, 'Z nested document');
  const sortPath = space + '/folders/' + sortFolder.id;
  const sortListInSidebar = sidebar.locator(`[data-document-folder="${sortFolder.id}"]`);
  const sortListInWorkspace = main(alice).locator(`[data-document-folder="${sortFolder.id}"]`);
  const orderPath = api + '/documents/order';
  const isOrder = req => req.url().endsWith(orderPath) && req.method() === 'PUT';
  const orderSaved = () => alice.waitForResponse(res => isOrder(res.request()));
  async function openSort(row, name = sortFolder.name) {
    await row.hover();
    await row.getByRole('button', { name: 'Actions for ' + name, exact: true }).click();
    return row.getByRole('button', { name: 'Sort documents by name', exact: true });
  }
  const originalOrder = [ten.id, sameTitle.id, two.id];
  const alphabetical = [sameTitle.id, two.id, ten.id];
  await alice.goto(sortPath);
  await sortListInWorkspace.waitFor();
  assert.deepEqual(await renderedIds(sortListInWorkspace), originalOrder);

  const otherFolderOrder = list => list.documents
    .filter(doc => list.structure.locations[doc.id] !== sortFolder.id)
    .map(doc => doc.id);
  const beforeSort = await json(await alice.request.get(api + '/documents'));
  const sidebarSort = await openSort(sidebarFolder(sortFolder.id));
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'folder-sort-menu.png') });
  }
  await alice.route('**' + orderPath, route => route.fulfill({ json: { error: 'server' }, status: 500 }));
  const failedSort = orderSaved();
  await sidebarSort.click();
  assert.equal((await failedSort).status(), 500);
  await alice.getByRole('alert').getByText('Could not save the document order. The previous order has been restored.').waitFor();
  assert.deepEqual(await renderedIds(sortListInWorkspace), originalOrder);
  assert.deepEqual(await renderedIds(sortListInSidebar), originalOrder);
  await alice.unroute('**' + orderPath);

  const sidebarSortAgain = await openSort(sidebarFolder(sortFolder.id));
  const savedSort = orderSaved();
  await sidebarSortAgain.click();
  const sortedFolder = await savedSort;
  assert.equal(sortedFolder.status(), 200);
  assert.deepEqual(sortedFolder.request().postDataJSON(), { documents: alphabetical, folder_id: sortFolder.id });
  assert.deepEqual(await renderedIds(sortListInWorkspace), alphabetical);
  assert.deepEqual(await renderedIds(sortListInSidebar), alphabetical);
  const afterSort = await json(await charlie.request.get(api + '/documents'));
  assert.deepEqual(afterSort.structure, beforeSort.structure);
  assert.deepEqual(otherFolderOrder(afterSort), otherFolderOrder(beforeSort));
  await alice.reload();
  await sortListInWorkspace.waitFor();
  assert.deepEqual(await renderedIds(sortListInWorkspace), alphabetical);

  const manualOrder = orderSaved();
  await sortListInWorkspace.locator(`[data-sort-id="${ten.id}"] .document-grip`).press('ArrowUp');
  assert.equal((await manualOrder).status(), 200);
  await sortListInWorkspace.locator(`:scope > [data-sort-id="${two.id}"]:last-child`).waitFor();

  await crumbs(alice).getByRole('link', { name: 'Product & Design', exact: true }).click();
  const workspaceSort = await openSort(folderRow(sortFolder.id));
  const savedWorkspaceSort = orderSaved();
  await workspaceSort.press('Enter');
  const workspaceResponse = await savedWorkspaceSort;
  assert.equal(workspaceResponse.status(), 200);
  assert.deepEqual(workspaceResponse.request().postDataJSON(), { documents: alphabetical, folder_id: sortFolder.id });
  await alice.waitForFunction(id => document.activeElement?.id === id, `folder-actions-workspace-${sortFolder.id}-trigger`);
  const oneDocumentSort = await openSort(folderRow(sidebarParent.id), sidebarParent.name);
  assert.equal(await oneDocumentSort.isDisabled(), true);
  await alice.keyboard.press('Escape');

  assert.deepEqual(errors, []);
  console.log('Folder acceptance passed. Evidence: ' + directory);
} finally {
  if (browser) await closeBrowser(browser);
  await stopChildServer(server);
  await writeFile(join(directory, 'server.log'), log);
}
