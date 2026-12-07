import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdir, mkdtemp } from 'node:fs/promises';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from 'playwright';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';

await mkdir('.preview', { recursive: true });
const directory = await mkdtemp('.preview/open-documents-');
const port = process.env.OURDOCS_OPEN_DOCUMENTS_PORT || '4599';
const baseURL = 'http://127.0.0.1:' + port;
const preview = spawn(process.execPath, ['scripts/preview.mjs'], {
  env: {
    ...process.env,
    OURDOCS_PREVIEW_DIR: directory,
    OURDOCS_DB: join(directory, 'documents.sqlite'),
    OURDOCS_PORT: port,
    OURDOCS_ORIGIN: baseURL,
  },
  stdio: ['ignore', 'pipe', 'pipe'],
});
let log = '', browser;
for (const stream of [preview.stdout, preview.stderr]) stream.on('data', bytes => { log += bytes; });

const headers = { 'X-Ourdocs-Request': '1' };
const errors = [];
const surface = page => page.locator('.blocks-surface');
const shelf = page => page.locator('.sidebar-open-documents');
const openLink = (page, id) => shelf(page).locator('a.sidebar-open-link[href="/documents/' + id + '"]');
const treeLink = (page, id) => page.locator('.sidebar-tree .document-link[href="/documents/' + id + '"]');
const saved = page => page.locator('[data-connection-status="connected"][data-body-save-status="saved"]').waitFor({ state: 'attached' });

async function login(username, options = {}) {
  const ctx = await browser.newContext({ baseURL, viewport: { width: 1400, height: 900 }, reducedMotion: 'reduce', serviceWorkers: 'block', ...options });
  if (process.env.OURDOCS_FORCE_FALLBACK === '1') {
    await ctx.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
  }
  const page = await ctx.newPage();
  page.on('pageerror', error => errors.push(error.message));
  await page.goto('/login');
  await page.getByLabel('Username or email', { exact: true }).fill(username);
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await page.locator('#notification-bell').waitFor();
  return page;
}

async function insert(page, text) {
  await surface(page).click();
  await page.keyboard.press('ControlOrMeta+End');
  await page.keyboard.press('Enter');
  await page.keyboard.insertText(text);
  await surface(page).getByText(text, { exact: true }).waitFor();
}

async function expectSocketClosed(socket) {
  if (!socket.isClosed()) await socket.waitForEvent('close', { timeout: 5000 });
}

async function expectOpen(page, ids) {
  await page.waitForFunction(expected => {
    const links = document.querySelectorAll('.sidebar-open-document-lists > ul > li > .sidebar-open-link');
    return JSON.stringify(Array.from(links, link => link.pathname)) ===
      JSON.stringify(expected.map(id => '/documents/' + id));
  }, ids);
}

async function monitorQuickAccessMotion(page) {
  await page.evaluate(() => {
    window.quickAccessMotion = [];
    const animate = Element.prototype.animate;
    Element.prototype.animate = function animateWithProbe(frames, options) {
      if (options?.id === 'quick-access-rows') {
        window.quickAccessMotion.push({
          path: (this.matches('a') ? this : this.firstElementChild).getAttribute('href'),
          frames,
        });
      }
      return animate.call(this, frames, options);
    };
  });
}

async function expectQuickAccessMotion(page, expected) {
  await page.waitForFunction(expected => expected.every(([id, property]) =>
    window.quickAccessMotion.some(({ path, frames }) =>
      path === '/documents/' + id && frames[property])), expected);
  await page.evaluate(async () => {
    await Promise.allSettled(document.getAnimations()
      .filter(animation => animation.id === 'quick-access-rows')
      .map(animation => animation.finished));
    window.quickAccessMotion.length = 0;
  });
}

async function expectAlignedSidebarActions(page, { touch = false } = {}) {
  const triggers = [
    page.locator('#sidebar-open-history-trigger'),
    page.locator('#sidebar-create-trigger'),
    shelf(page).locator('.sidebar-open-document .document-more').first(),
    page.locator('.sidebar-tree .sidebar-document-row .document-more').first(),
  ];
  if (!touch) triggers.push(page.locator('.sidebar-collapse'));
  const boxes = await Promise.all(triggers.map(trigger => trigger.boundingBox()));
  for (const box of boxes) {
    assert.ok(Math.abs(box.x - boxes[0].x) < 1, 'Sidebar actions share the same horizontal column: ' + JSON.stringify(boxes));
    assert.equal(box.width, touch ? 44 : 30);
    assert.equal(box.height, touch ? 44 : 32);
  }
  if (touch) return;
  await page.locator('.sidebar-tree-heading > .nav-caption').hover({ position: { x: 10, y: 10 } });
  for (const trigger of triggers) {
    assert.equal(await trigger.evaluate(button => getComputedStyle(button).backgroundColor), 'rgba(0, 0, 0, 0)');
  }
  let highlight;
  for (const trigger of triggers) {
    if (await trigger.evaluate(button => getComputedStyle(button).pointerEvents === 'none')) {
      await trigger.locator('../..').hover({ position: { x: 10, y: 10 } });
    }
    await trigger.hover();
    const background = await trigger.evaluate(button => getComputedStyle(button).backgroundColor);
    assert.notEqual(background, 'rgba(0, 0, 0, 0)');
    highlight ??= background;
    assert.equal(background, highlight, 'Sidebar actions share the same hover highlight');
  }
}

async function expectMatchingRowMetrics(page, height) {
  const metrics = await page.evaluate(() => {
    const measure = (headingSelector, scrollportSelector, rowSelector) => {
      const heading = document.querySelector(headingSelector).getBoundingClientRect();
      const scrollport = document.querySelector(scrollportSelector);
      const rows = Array.from(scrollport.querySelectorAll(rowSelector), row => row.getBoundingClientRect());
      return {
        firstGap: rows[0].top + scrollport.scrollTop - heading.bottom,
        gaps: rows.slice(1).map((row, index) => row.top - rows[index].bottom),
        heights: rows.map(row => row.height),
      };
    };
    return {
      tree: measure('.sidebar-tree-heading', '.sidebar-tree', '.sidebar-documents > .sidebar-document-row'),
      open: measure('.sidebar-open-heading', '.sidebar-open-document-lists', '.sidebar-open-document'),
    };
  });
  for (const list of Object.values(metrics)) {
    assert.equal(list.firstGap, 4, 'The first row sits 4px below its heading');
    assert.ok(list.gaps.length > 0 && list.gaps.every(gap => gap === 3),
      'Open, pinned, and document tree rows use a 3px gap');
    assert.ok(list.heights.every(rowHeight => rowHeight === height),
      'Open, pinned, and document tree rows share a height');
  }
}

try {
  for (let attempt = 0; ; attempt++) {
    if (await fetch(baseURL + '/api/health').then(res => res.ok, () => false)) break;
    assert.ok(attempt < 600 && preview.exitCode === null, log);
    await delay(50);
  }
  browser = await chromium.launch({ headless: true });
  const alice = await login('alice');
  const charlie = await login('charlie');
  const sockets = new Map();
  const fetches = new Map();
  alice.on('websocket', socket => {
    const match = /^\/api\/documents\/([^/]+)\/sync$/.exec(new URL(socket.url()).pathname);
    if (!match) return;
    const opened = (sockets.get(match[1]) ?? []).concat(socket);
    sockets.set(match[1], opened);
  });
  alice.on('request', request => {
    const match = /^\/api\/documents\/([^/]+)$/.exec(new URL(request.url()).pathname);
    if (match && request.method() === 'GET') fetches.set(match[1], (fetches.get(match[1]) ?? 0) + 1);
  });
  await treeLink(alice, 'welcome').click();
  await saved(alice);
  await expectOpen(alice, ['welcome']);
  assert.equal(fetches.get('welcome'), 1, 'Opening a document fetches its body once');
  await charlie.goto('/documents/welcome');
  await saved(charlie);

  // Acknowledged local edits refresh the offline baseline through the same GET.
  const refreshedBaseline = alice.waitForResponse(response =>
    new URL(response.url()).pathname === '/api/documents/welcome' &&
    response.request().method() === 'GET' && response.ok());
  await insert(alice, 'Saved while another document was active');
  await alice.emulateMedia({ reducedMotion: 'no-preference' });
  await monitorQuickAccessMotion(alice);
  await treeLink(alice, 'product-notes').click();
  await saved(alice);
  await expectOpen(alice, ['product-notes', 'welcome']);
  await alice.waitForFunction(() => window.quickAccessMotion.length === 2);
  assert.deepEqual(await alice.evaluate(() => window.quickAccessMotion.splice(0)), [
    { path: '/documents/product-notes', frames: { translate: ['0 -6px', '0 0'], opacity: [.45, 1] } },
    { path: '/documents/welcome', frames: { translate: ['0 -42px', '0 0'] } },
  ]);
  await alice.evaluate(async () => {
    await Promise.allSettled(document.getAnimations()
      .filter(animation => animation.id === 'quick-access-rows')
      .map(animation => animation.finished));
  });
  await surface(charlie).getByText('Saved while another document was active', { exact: true }).waitFor();
  await insert(charlie, 'Received by the background document');
  await saved(charlie);
  const welcomeSocket = sockets.get('welcome')[0];
  assert.equal(welcomeSocket.isClosed(), false);
  await (await refreshedBaseline).finished();
  const fetchesBeforeReturning = fetches.get('welcome');
  const welcomeLink = await openLink(alice, 'welcome').elementHandle();
  await openLink(alice, 'welcome').click();
  await surface(alice).getByText('Received by the background document', { exact: true }).waitFor();
  await expectOpen(alice, ['welcome', 'product-notes']);
  await alice.waitForFunction(() => window.quickAccessMotion.length === 2);
  assert.deepEqual(await alice.evaluate(() => window.quickAccessMotion.splice(0)), [
    { path: '/documents/welcome', frames: { translate: ['0 42px', '0 0'] } },
    { path: '/documents/product-notes', frames: { translate: ['0 -42px', '0 0'] } },
  ]);
  await alice.emulateMedia({ reducedMotion: 'reduce' });
  assert.ok(await welcomeLink.evaluate(link => link.parentElement === document.querySelector('.sidebar-open-document')), 'Opening a recent document moves its original row to the top');
  await welcomeLink.dispose();
  assert.equal(fetches.get('welcome'), fetchesBeforeReturning, 'Returning to an open document does not reload its body');
  assert.deepEqual(sockets.get('welcome'), [welcomeSocket], 'Returning does not rejoin collaboration');
  assert.equal(await openLink(alice, 'welcome').getAttribute('aria-current'), 'page');
  assert.equal(await surface(alice).count(), 1, 'Only the active editor is in the DOM');

  const documents = [];
  for (let index = 1; index <= 14; index++) {
    const response = await alice.request.post('/api/spaces/product/documents', {
      headers, data: { request_id: index.toString(16).padStart(32, '0'), title: 'Open documents test ' + index },
    });
    assert.equal(response.status(), 201, await response.text());
    documents.push((await response.json()).id);
  }
  await alice.locator('.sidebar-heading .brand').click();
  for (const [index, id] of documents.slice(0, 4).entries()) {
    await treeLink(alice, id).click();
    await alice.waitForURL('**/documents/' + id);
    await alice.locator('#document-heading').getByRole('heading', { name: 'Open documents test ' + (index + 1), exact: true }).waitFor();
    await saved(alice);
  }
  const fourNewest = documents.slice(0, 4).reverse();
  await expectOpen(alice, [...fourNewest, 'welcome']);
  await expectSocketClosed(sockets.get('product-notes')[0]);
  assert.equal([...sockets.values()].flat().filter(socket => !socket.isClosed()).length, 5);
  const row = id => openLink(alice, id).locator('..');
  const { promise: bodyGate, resolve: releaseBody } = Promise.withResolvers();
  let created;
  const newBody = /\/api\/documents\/doc-[a-f0-9]+$/;
  await alice.route(newBody, async route => {
    await bodyGate;
    await route.continue();
  }, { times: 1 });
  const heldBody = alice.waitForRequest(request => newBody.test(request.url()) && request.method() === 'GET');
  try {
    await alice.getByRole('button', { name: 'Create in space root', exact: true }).click();
    await alice.locator('#sidebar-create').getByRole('button', { name: 'New document', exact: true }).click();
    const request = await heldBody;
    created = new URL(request.url()).pathname.split('/').at(-1);
    await expectOpen(alice, [created, ...fourNewest]);
    assert.equal(await openLink(alice, created).getAttribute('aria-current'), 'page');
    await expectSocketClosed(welcomeSocket);
  } finally {
    releaseBody();
  }
  await saved(alice);
  const chooseAction = async (id, name) => {
    const trigger = row(id).locator('[data-document-menu-trigger]');
    await row(id).hover();
    await trigger.click();
    const menu = alice.locator('#sidebar-open-action-' + id);
    await menu.getByRole('button', { name, exact: true }).click();
  };
  const close = id => chooseAction(id, 'Close');
  await close(documents[0]);
  await expectOpen(alice, [created, ...fourNewest.slice(0, 3)]);
  await close(created);
  await alice.waitForURL('**/documents/' + documents[3]);
  await expectOpen(alice, fourNewest.slice(0, 3));
  assert.equal(fetches.get(documents[3]), 1);

  const treeHeading = alice.locator('.sidebar-tree-heading');
  const workspaceCaption = treeHeading.getByRole('heading', { name: 'All documents', exact: true });
  assert.equal(await treeHeading.getByRole('link').count(), 0);
  assert.equal(await alice.getByText('IN THIS SPACE', { exact: true }).count(), 0);
  assert.ok(await workspaceCaption.isVisible());
  const tree = alice.locator('.sidebar-tree');
  assert.equal(await tree.locator('.sidebar-tree-heading').count(), 0);
  const before = [await shelf(alice).boundingBox(), await treeHeading.boundingBox()];
  await tree.evaluate(tree => { tree.scrollTop = tree.scrollHeight; });
  assert.deepEqual([await shelf(alice).boundingBox(), await treeHeading.boundingBox()], before);
  assert.ok(await tree.evaluate(tree => tree.scrollTop > 0), 'The document tree scrolls independently');
  await expectMatchingRowMetrics(alice, 39);
  await alice.screenshot({ path: join(directory, 'desktop.png') });

  await alice.setViewportSize({ width: 375, height: 667 });
  await alice.locator('#workspace-sidebar-navigation-trigger').click();
  await shelf(alice).waitFor();
  const compactBefore = [await shelf(alice).boundingBox(), await treeHeading.boundingBox()];
  await tree.evaluate(tree => { tree.scrollTop = tree.scrollHeight; });
  assert.deepEqual([await shelf(alice).boundingBox(), await treeHeading.boundingBox()], compactBefore);
  assert.ok(await tree.evaluate(tree => tree.scrollTop > 0));
  await expectMatchingRowMetrics(alice, 39);
  await alice.screenshot({ path: join(directory, 'mobile.png') });
  await openLink(alice, documents[1]).click();
  await alice.locator('#workspace-sidebar-navigation').waitFor({ state: 'hidden' });
  await alice.waitForURL('**/documents/' + documents[1]);
  await expectOpen(alice, [documents[1], documents[3], documents[2]]);
  await alice.setViewportSize({ width: 1400, height: 900 });
  await alice.emulateMedia({ reducedMotion: 'no-preference' });
  await chooseAction(documents[3], 'Pin');
  await row(documents[3]).locator('.document-more-alternate-icon').waitFor({ state: 'attached' });
  await expectOpen(alice, [documents[3], documents[1], documents[2]]);
  await expectQuickAccessMotion(alice, [[documents[3], 'translate'], [documents[1], 'translate']]);
  await chooseAction(documents[3], 'Unpin');
  await expectOpen(alice, [documents[1], documents[3], documents[2]]);
  await expectQuickAccessMotion(alice, [[documents[3], 'translate'], [documents[1], 'translate']]);
  await alice.emulateMedia({ reducedMotion: 'reduce' });
  await chooseAction(documents[1], 'Pin');
  await row(documents[1]).locator('.document-more-alternate-icon').waitFor({ state: 'attached' });
  await chooseAction(documents[3], 'Pin');
  await row(documents[3]).locator('.document-more-alternate-icon').waitFor({ state: 'attached' });
  await expectOpen(alice, [documents[1], documents[3], documents[2]]);
  await expectMatchingRowMetrics(alice, 39);
  await expectAlignedSidebarActions(alice);
  const pinnedItem = row(documents[1]);
  const pinGlyph = pinnedItem.locator('.document-more-alternate-icon');
  const moreGlyph = pinnedItem.locator('.document-more-primary-icon');
  const glyphPath = id => openLink(alice, id).locator(':scope > .icon path').getAttribute('d');
  assert.equal(await glyphPath(documents[1]), await glyphPath(documents[2]));
  await treeHeading.hover();
  await pinGlyph.waitFor();
  await moreGlyph.waitFor({ state: 'hidden' });
  await pinnedItem.hover();
  await moreGlyph.waitFor();
  await pinGlyph.waitFor({ state: 'hidden' });
  await openLink(alice, documents[2]).click();
  await alice.waitForURL('**/documents/' + documents[2]);
  await expectOpen(alice, [documents[1], documents[3], documents[2]]);
  assert.deepEqual(await alice.evaluate(() => window.quickAccessMotion), []);
  const firstPin = await openLink(alice, documents[1]).boundingBox();
  const secondPin = await openLink(alice, documents[3]).boundingBox();
  const x = secondPin.x + 60;
  await alice.mouse.move(x, secondPin.y + secondPin.height / 2);
  await alice.mouse.down();
  await alice.mouse.move(x, firstPin.y + 5, { steps: 8 });
  await alice.mouse.up();
  await expectOpen(alice, [documents[3], documents[1], documents[2]]);
  assert.equal(new URL(alice.url()).pathname, '/documents/' + documents[2]);
  assert.equal(await shelf(alice).locator('.nav-caption').textContent(), 'Quick access');
  const isolatedPins = await charlie.request.get('/api/account/pinned-documents');
  assert.ok(isolatedPins.ok());
  assert.deepEqual(await isolatedPins.json(), []);
  await chooseAction(documents[3], 'Reveal in document tree');
  await alice.waitForFunction(id => document.activeElement?.getAttribute('href') === '/documents/' + id &&
    document.activeElement.closest('.sidebar-tree'), documents[3]);
  assert.equal(new URL(alice.url()).pathname, '/documents/' + documents[2]);

  await alice.getByRole('button', { name: 'Recently opened', exact: true }).click();
  const history = alice.locator('#sidebar-open-history');
  await history.getByRole('link', { name: 'Welcome to our shared space', exact: true }).click();
  await alice.waitForURL('**/documents/welcome');
  await saved(alice);
  await expectOpen(alice, [documents[3], documents[1], 'welcome', documents[2]]);

  await alice.locator('#account-menu-trigger').click();
  await alice.getByRole('menuitem', { name: 'Personal settings', exact: true }).click();
  await alice.getByRole('link', { name: 'Preferences', exact: true }).click();
  const limit = alice.locator('#settings-open-document-limit-trigger');
  await limit.waitFor();
  assert.match(await limit.innerText(), /5/);
  await limit.click();
  await alice.getByRole('option', { name: '1', exact: true }).click();
  await expectOpen(alice, [documents[3], documents[1], 'welcome']);
  await openLink(alice, 'welcome').click();
  await saved(alice);
  await treeLink(alice, 'product-notes').click();
  await alice.waitForURL('**/documents/product-notes');
  await saved(alice);
  await expectOpen(alice, [documents[3], documents[1], 'product-notes']);
  await alice.waitForFunction(async () => {
    const response = await fetch('/api/account/recent-documents');
    return response.ok && (await response.json())[0]?.id === 'product-notes';
  });
  assert.equal(await alice.evaluate(() => localStorage.getItem('ourdocs.open-document-limit:alice')), '1');

  const { promise: pinsGate, resolve: releasePins } = Promise.withResolvers();
  const heldPins = new Promise(resolve => {
    void alice.route('**/api/account/pinned-documents', async route => {
      resolve();
      await pinsGate;
      await route.continue();
    }, { times: 1 });
  });
  await alice.reload();
  try {
    await heldPins;
    await saved(alice);
    const loadingNavigation = alice.locator('.sidebar-navigation[aria-busy="true"]');
    await loadingNavigation.waitFor({ state: 'attached' });
    assert.equal(await treeHeading.isVisible(), false, 'The document tree waits for the pinned layout on reload');
  } finally {
    releasePins();
  }
  await expectOpen(alice, [documents[3], documents[1], 'product-notes']);
  await treeHeading.waitFor();

  const touch = await login('alice', { viewport: { width: 375, height: 667 }, hasTouch: true, isMobile: true });
  const touchNavigation = touch.locator('#workspace-sidebar-navigation-trigger');
  const openedPins = [];
  touch.on('request', request => {
    const match = /^\/api\/documents\/([^/]+)$/.exec(new URL(request.url()).pathname);
    if (match && documents.includes(match[1])) openedPins.push(match[1]);
  });
  await touchNavigation.tap();
  await expectOpen(touch, [documents[3], documents[1]]);
  assert.deepEqual(openedPins, [], 'Restoring pinned shortcuts does not load their documents');
  await touch.getByRole('button', { name: 'Recently opened', exact: true }).tap();
  const touchHistory = touch.locator('#sidebar-open-history');
  await touchHistory.locator('a[href="/documents/product-notes"]').first().waitFor();
  await touchHistory.getByRole('link', { name: 'Welcome to our shared space', exact: true }).waitFor();
  assert.equal(await touchHistory.locator('a').first().getAttribute('href'), '/documents/product-notes');
  await touch.getByRole('button', { name: 'Recently opened', exact: true }).tap();
  const touchSheet = touch.locator('#workspace-sidebar-navigation');
  await treeLink(touch, 'welcome').tap();
  await touch.waitForURL('**/documents/welcome');
  await touchSheet.waitFor({ state: 'hidden' });
  await saved(touch);
  await touchNavigation.tap();
  await treeLink(touch, 'product-notes').tap();
  await touch.waitForURL('**/documents/product-notes');
  await touchSheet.waitFor({ state: 'hidden' });
  await saved(touch);
  await touchNavigation.tap();
  await shelf(touch).waitFor();
  await expectOpen(touch, [documents[3], documents[1], 'product-notes', 'welcome']);
  assert.equal(await touch.evaluate(() => matchMedia('(pointer: coarse)').matches), true);
  await expectMatchingRowMetrics(touch, 44);
  await expectAlignedSidebarActions(touch, { touch: true });
  await openLink(touch, documents[3]).tap();
  await touch.waitForURL('**/documents/' + documents[3]);
  await touchSheet.waitFor({ state: 'hidden' });
  await saved(touch);
  assert.deepEqual(openedPins, [documents[3]]);
  await touchNavigation.tap();
  await expectOpen(touch, [documents[3], documents[1], 'product-notes', 'welcome']);
  const pinMenu = touch.locator('#sidebar-open-action-' + documents[3]);
  const pinMenuTrigger = openLink(touch, documents[3]).locator('..').locator('[data-document-menu-trigger]');
  await pinMenuTrigger.tap();
  await pinMenu.getByRole('button', { name: 'Close', exact: true }).tap();
  await touch.waitForURL('**/documents/product-notes');
  await pinMenu.waitFor({ state: 'hidden' });
  await expectOpen(touch, [documents[3], documents[1], 'product-notes', 'welcome']);
  await touch.emulateMedia({ reducedMotion: 'no-preference' });
  await monitorQuickAccessMotion(touch);
  await pinMenuTrigger.tap();
  await pinMenu.getByRole('button', { name: 'Unpin', exact: true }).tap();
  await expectOpen(touch, [documents[1], 'product-notes', 'welcome']);
  await expectQuickAccessMotion(touch, [[documents[3], 'opacity'], [documents[1], 'translate']]);
  await touch.reload();
  await touchNavigation.tap();
  await expectOpen(touch, [documents[1], 'product-notes']);
  await charlie.evaluate(() => localStorage.setItem('ourdocs.document-history:charlie', JSON.stringify([
    { id: 'product-notes', title: 'Stale local title' },
    { id: 'missing-document', title: 'Missing document' },
  ])));
  await charlie.goto('/spaces/product');
  await charlie.waitForFunction(() => localStorage.getItem('ourdocs.document-history:charlie') === null);
  const migrated = await charlie.request.get('/api/account/recent-documents');
  assert.ok(migrated.ok());
  const migratedDocuments = await migrated.json();
  assert.deepEqual(migratedDocuments.map(item => item.id), ['welcome', 'product-notes']);
  assert.notEqual(migratedDocuments[1].title, 'Stale local title');
  assert.deepEqual(errors, []);
  console.log('Open documents acceptance passed. Evidence:', directory);
} finally {
  try { if (browser) await closeBrowser(browser); }
  finally { await stopChildServer(preview); }
}
