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
await copyFile(join(root, 'editor/theme.css'), join(assets, 'editor.css'));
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
  await page.getByLabel('Username', { exact: true }).fill(username);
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
  const sidebar = alice.locator('#workspace-sidebar');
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
  const intoProject = await openAction(alice, welcomeRow, documentTitle, 'Move to folder');
  await choose(alice, intoProject, 'Projects');
  await intoProject.getByRole('button', { name: 'Move here' }).click();
  await intoProject.waitFor({ state: 'hidden' });
  await welcomeRow.waitFor({ state: 'hidden' });
  const folderLink = projectRow.getByRole('link', { name: 'Projects', exact: true });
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
  assert.equal(await crumbs(charlie).getByRole('link', { name: 'Notes', exact: true }).getAttribute('aria-current'), 'page');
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
  await alice.goto(project);
  await alice.getByText('This content is unavailable, or you do not have access.', { exact: true }).waitFor();

  await alice.goto(space);
  const aardvark = await createFolder(alice, 'Aardvark');
  const renamedId = aardvark.split('/').at(-1);
  const buffaloId = (await createFolder(alice, 'Buffalo')).split('/').at(-1);
  const workspaceRow = main(alice).locator('[data-folder-row="' + renamedId + '"]');
  const sidebarRow = alice.locator('#workspace-sidebar [data-sidebar-folder="' + renamedId + '"]');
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
  }

  async function addFolder(name, parentId) {
    return json(await alice.request.post(api + '/folders', {
      headers,
      data: { name, parent_id: parentId, request_id: randomBytes(16).toString('hex') },
    }), 201);
  }

  let parent = null;
  let upper = null;
  for (const name of ['Quarterly plans', 'Design reviews', 'Product operations', 'Rollout schedule', 'Release checklist']) {
    upper = parent;
    const folder = await addFolder(name, parent);
    parent = folder.id;
  }
  const deep = space + '/folders/' + parent;
  await charlie.goto(deep);
  await main(charlie).getByRole('heading', { name: 'Release checklist', exact: true }).waitFor();
  const parentLink = crumbs(charlie).getByRole('link', { name: 'Rollout schedule', exact: true });
  const currentLink = crumbs(charlie).getByRole('link', { name: 'Release checklist', exact: true });
  for (const link of [parentLink, currentLink]) {
    await link.waitFor();
    assert.ok(await link.evaluate(element => {
      const link = element.getBoundingClientRect();
      const list = element.closest('ol').getBoundingClientRect();
      return link.width >= 24 && link.left >= list.left && link.right <= list.right + 1;
    }));
  }
  for (const name of ['New folder', 'New document']) {
    const button = main(charlie).getByRole('button', { name, exact: true });
    await button.waitFor();
    const placement = await button.evaluate(element => {
      const { left, right, top, bottom } = element.getBoundingClientRect();
      const hit = document.elementFromPoint((left + right) / 2, (top + bottom) / 2);
      return { left, right, top, bottom, visible: element.contains(hit), width: innerWidth, height: innerHeight };
    });
    assert.ok(placement.visible && placement.left >= 0 && placement.right <= placement.width &&
      placement.top >= 0 && placement.bottom <= placement.height,
      name + ' fits the compact toolbar: ' + JSON.stringify(placement));
  }
  if (process.env.OURDOCS_FOLDERS_CAPTURE === '1') {
    await charlie.screenshot({ path: join(directory, 'folders-mobile-deep.png') });
  }
  await parentLink.click();
  await charlie.waitForURL('**' + space + '/folders/' + upper);
  assert.deepEqual(errors, []);
  console.log('Folder acceptance passed. Evidence: ' + directory);
} finally {
  if (browser) await closeBrowser(browser);
  await stopChildServer(server);
  await writeFile(join(directory, 'server.log'), log);
}
