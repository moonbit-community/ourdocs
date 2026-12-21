import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { copyFile, mkdir, mkdtemp, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from 'playwright';
import { syntaxAssets } from './syntax-assets.mjs';
import { shellAssets } from './shell-assets.mjs';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';

const root = resolve(import.meta.dirname, '..');
const fallback = process.env.OURDOCS_FORCE_FALLBACK === '1';
const capture = process.env.OURDOCS_MENTION_CAPTURE === '1';
await mkdir(join(root, '.preview'), { recursive: true });
const directory = await mkdtemp(join(root, '.preview/document-mentions-'));
const assets = join(directory, 'public');
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) {
  await copyFile(join(root, 'frontend/public', file), join(assets, file));
}
await writeEditorCss(root, assets);
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);

const port = process.env.OURDOCS_MENTION_PORT || '4578';
const baseURL = `http://127.0.0.1:${port}`;
const url = '/documents/welcome';
const api = '/api/documents/welcome';
const headers = { 'X-Ourdocs-Request': '1' };
const env = { ...process.env, OURDOCS_DB: join(directory, 'test.sqlite'), OURDOCS_ASSETS: assets, OURDOCS_PORT: port, OURDOCS_ORIGIN: baseURL, OURDOCS_MAIL_TRANSPORT: 'file', OURDOCS_MAIL_DIR: join(directory, 'mail') };
const native = join(root, '_build/native/release/build/ourdocs/backend');
const seed = spawnSync(join(native, 'seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seed.status, 0, seed.stderr);
const server = spawn(join(native, 'server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
let log = '', browser;
for (const stream of [server.stdout, server.stderr]) stream.on('data', data => { log += data; });
const errors = [];
const surface = page => page.locator('.blocks-surface');
const bell = page => page.locator('#notification-bell');
const inbox = page => page.locator('#notification-inbox');
const picker = page => page.locator('.mention-picker');
const profile = page => page.locator('.mention-profile');
const wakeInbox = page => page.evaluate(() => window.dispatchEvent(new Event('focus')));
const saved = page => page.locator('[data-connection-status="connected"][data-body-save-status="saved"]').waitFor({ state: 'attached' });

async function page(username, options = {}) {
  const context = await browser.newContext({ baseURL, viewport: { width: 1400, height: 900 }, ...options });
  if (fallback) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
  const page = await context.newPage();
  if (username === 'charlie') await page.clock.install();
  page.on('pageerror', error => errors.push(error.message));
  await page.goto('/login');
  const form = page.locator('.login-panel form');
  await form.waitFor();
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await form.getByLabel('Username or email', { exact: true }).fill(username);
  await form.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  const [response] = await Promise.all([
    page.waitForResponse(r => new URL(r.url()).pathname === '/api/login' && r.request().method() === 'POST'),
    form.getByRole('button', { name: 'Sign in', exact: true }).click(),
  ]);
  assert.equal(response.status(), 200);
  await bell(page).waitFor();
  return page;
}

async function typeAtEnd(page, value) {
  await surface(page).focus();
  await page.keyboard.press('ControlOrMeta+End');
  await page.keyboard.insertText(value);
}

function elapseMentionCooldowns() {
  const db = new DatabaseSync(env.OURDOCS_DB);
  try {
    db.exec('PRAGMA busy_timeout = 5000; UPDATE document_mentions SET deliver_at = 0;');
  } finally {
    db.close();
  }
}

async function read(page, query = '') {
  const response = await page.request.get('/api/notifications' + query);
  assert.equal(response.status(), 200, await response.text());
  return response.json();
}

try {
  let healthy = false;
  for (let attempt = 0; attempt < 100; attempt++) {
    healthy = await fetch(baseURL + '/api/health').then(r => r.ok, () => false);
    if (healthy || server.exitCode !== null) break;
    await delay(50);
  }
  assert.ok(healthy, log);
  browser = await chromium.launch({ headless: true, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
  const alice = await page('alice');
  const charlie = await page('charlie');
  const bob = await page('bob', { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, colorScheme: 'dark' });
  assert.equal((await bob.request.get(api + '/mention-candidates')).status(), 404);
  assert.deepEqual(await read(charlie), { items: [], unread: 0 });
  await alice.goto(url);
  await surface(alice).waitFor();
  await saved(alice);
  await typeAtEnd(alice, ' preview@example');
  await alice.waitForFunction(() => document.querySelector('.blocks-surface').textContent.includes('preview@example'));
  assert.equal(await picker(alice).count(), 0, 'an email address does not open the picker');
  const initialViewport = alice.viewportSize();
  await alice.setViewportSize({ width: 390, height: 844 });
  await typeAtEnd(alice, ' @cha');
  const option = picker(alice).getByRole('option', { name: /Charlie Zhou/ });
  await option.waitFor();
  assert.equal(await picker(alice).getByRole('option').count(), 1);
  const mentionSheet = alice.locator('.mention-picker[data-editor-sheet]:popover-open');
  await mentionSheet.waitFor();
  await mentionSheet.evaluate(el => Promise.all(el.getAnimations().map(animation => animation.finished)));
  const mentionBounds = await mentionSheet.boundingBox();
  assert.ok(mentionBounds && Math.abs(mentionBounds.y + mentionBounds.height - 844) < 1, 'mention suggestions open at the bottom');
  assert.equal(await surface(alice).evaluate(el => el === document.activeElement), true, 'the editor keeps typing focus while showing suggestions');
  assert.equal((await read(charlie)).unread, 0, 'ordinary @ text does not notify');
  if (capture) await alice.screenshot({ path: join(directory, 'mention-picker.png') });
  await alice.keyboard.press('Escape');
  await picker(alice).waitFor({ state: 'hidden' });
  assert.ok(await surface(alice).getByText(/@cha/).count());
  await alice.setViewportSize(initialViewport);
  await typeAtEnd(alice, ' · ');
  await alice.keyboard.type('/mention');
  await alice.getByRole('option', { name: 'Mention a person' }).click();
  const search = picker(alice).getByRole('combobox', { name: 'Search people' });
  await search.waitFor();
  await alice.waitForFunction(() => document.activeElement?.hasAttribute('data-mention-search'));
  await search.press('Escape');
  await picker(alice).waitFor({ state: 'hidden' });
  assert.ok(await surface(alice).getByText(/\/mention/).count(), 'cancelling slash mention preserves the trigger');
  await typeAtEnd(alice, ' · ');
  await alice.keyboard.type('/mention');
  await alice.getByRole('option', { name: 'Mention a person' }).click();
  await alice.waitForFunction(() => document.activeElement?.hasAttribute('data-mention-search'));
  await option.waitFor();
  const filterRequest = url => url.pathname.endsWith('/mention-candidates') && url.searchParams.get('q') === 'cha';
  let releaseSearch;
  const pendingSearch = new Promise(resolve => { releaseSearch = resolve; });
  await alice.route(filterRequest, async route => {
    await pendingSearch;
    await route.continue();
  }, { times: 1 });
  try {
    await search.fill('cha');
    await picker(alice).getByRole('status').waitFor();
    assert.equal(await picker(alice).getByRole('option').count(), 0, 'pending queries remove previous choices');
    await search.press('Enter');
    assert.equal(await surface(alice).locator('[data-mention-id]').count(), 0, 'Enter cannot select a previous query result');
  } finally {
    releaseSearch();
  }
  await option.waitFor();
  assert.equal(await picker(alice).getByRole('option').count(), 1, 'keyboard selection uses the filtered candidates');
  await alice.keyboard.press('ArrowDown');
  await alice.keyboard.press('Enter');
  const mention = surface(alice).locator('[data-mention-id]').first();
  await mention.waitFor();
  assert.equal(await mention.textContent(), '@Charlie Zhou');
  const occurrence = await mention.getAttribute('data-mention-id');
  await saved(alice);
  assert.deepEqual(await read(charlie), { items: [], unread: 0 }, 'a saved mention still has a cooldown');
  const person = await mention.getAttribute('data-mention-user');
  const profilePath = api + '/mention-people/' + encodeURIComponent(person);
  assert.equal((await bob.request.get(profilePath)).status(), 404, 'account details require access to the document');
  await mention.hover();
  await profile(alice).getByText('@charlie', { exact: true }).waitFor();
  assert.equal(await profile(alice).locator('.mention-profile-name').textContent(), 'Charlie Zhou');
  if (capture) await alice.screenshot({ path: join(directory, 'mention-profile.png') });
  await profile(alice).hover();
  await delay(300);
  assert.ok(await profile(alice).isVisible(), 'the pointer can move onto the card');
  await alice.keyboard.press('Escape');
  await profile(alice).waitFor({ state: 'hidden' });
  await mention.focus();
  await profile(alice).getByText('@charlie', { exact: true }).waitFor();
  assert.equal(await mention.getAttribute('aria-describedby'), await profile(alice).getAttribute('id'));
  await alice.keyboard.press('Escape');
  await profile(alice).waitFor({ state: 'hidden' });
  assert.ok(await mention.evaluate(node=>node===document.activeElement), 'Escape keeps focus on the mention');
  const rect = await mention.boundingBox();
  const lineY = rect.y + rect.height / 2;
  await alice.mouse.move(rect.x + 2, lineY);
  await alice.mouse.down();
  await alice.mouse.move(rect.x + rect.width + 4, lineY, { steps: 5 });
  await delay(280);
  assert.equal(await profile(alice).isVisible(), false, 'dragging across the mention does not open a profile');
  await alice.mouse.up();
  await surface(alice).focus();
  const summary = response => new URL(response.url()).pathname === '/api/notifications' && response.url().includes('summary=1');
  await Promise.all([charlie.waitForResponse(summary), wakeInbox(charlie)]);
  elapseMentionCooldowns();
  await charlie.clock.fastForward(30_000);
  assert.equal(await bell(charlie).locator('.notification-count').count(), 0, 'the bell does not poll within 30 seconds');
  await Promise.all([charlie.waitForResponse(summary), charlie.clock.fastForward(46_000)]);
  await bell(charlie).locator('.notification-count').getByText('1').waitFor();
  await bell(charlie).click();
  const item = inbox(charlie).getByRole('link', { name: /Alice Lin mentioned you/ });
  await item.waitFor();
  assert.equal((await read(charlie)).unread, 1, 'opening the inbox does not mark notifications read');
  if (capture) await charlie.screenshot({ path: join(directory, 'notification-inbox.png') });
  await item.click();
  await charlie.waitForURL(`**${url}#mention-${occurrence}`);
  await surface(charlie).locator(`[data-mention-id="${occurrence}"][data-mention-highlight]`).waitFor();
  await bell(charlie).locator('.notification-count').waitFor({ state: 'hidden' });
  const seen = await read(charlie);
  assert.equal(seen.items[0].unread, false);
  assert.equal(seen.items[0].mention_id, occurrence);
  assert.equal((await alice.request.post('/api/notifications/read', { headers, data: { id: seen.items[0].id } })).status(), 204);

  await alice.keyboard.press('ControlOrMeta+z');
  await mention.waitFor({ state: 'detached' });
  assert.ok(await surface(alice).getByText(/\/mention/).count(), 'one undo restores the slash mention trigger');
  await saved(alice);
  await charlie.reload();
  await charlie.getByText('The original mention is no longer in this document.').waitFor();
  await alice.keyboard.press('ControlOrMeta+Shift+z');
  await mention.waitFor();
  await saved(alice);
  assert.equal(await mention.getAttribute('data-mention-id'), occurrence);
  assert.equal((await read(charlie)).items.length, 1, 'redo keeps the original notification');

  await typeAtEnd(alice, ' · @charlie');
  await option.click();
  const pendingMention = surface(alice).locator('[data-mention-id]').filter({ hasText: '@Charlie Zhou' }).nth(1);
  await pendingMention.waitFor();
  await saved(alice);
  assert.equal((await read(charlie)).items.length, 1, 'the second mention is pending');
  const tokenText = '@Charlie Zhou';
  const leaf = pendingMention.locator('xpath=ancestor::*[@data-block-id][1]');
  const withMention = await leaf.textContent();
  const pendingId = await pendingMention.getAttribute('data-mention-id');
  const at = withMention.lastIndexOf(tokenText);
  const withoutMention = withMention.slice(0, at) + withMention.slice(at + tokenText.length);
  const leafId = await leaf.getAttribute('data-block-id');
  await surface(alice).focus();
  await alice.keyboard.press('ControlOrMeta+End');
  await alice.keyboard.press('ArrowLeft'); // Step across the trailing space.
  await alice.keyboard.press('ArrowLeft'); // One step across the entire mention.
  await alice.keyboard.press('Delete');
  await pendingMention.waitFor({ state: 'detached' });
  assert.equal(await surface(alice).locator(`[data-block-id="${leafId}"]`).textContent(), withoutMention);
  await saved(alice);
  await alice.keyboard.press('ControlOrMeta+z');
  await pendingMention.waitFor();
  assert.equal(await pendingMention.getAttribute('data-mention-id'), pendingId);
  await saved(alice);
  await alice.keyboard.press('ControlOrMeta+End');
  await alice.keyboard.press('ArrowLeft');
  await alice.keyboard.press('Backspace');
  await pendingMention.waitFor({ state: 'detached' });
  assert.equal(await surface(alice).locator(`[data-block-id="${leafId}"]`).textContent(), withoutMention);
  await saved(alice);
  elapseMentionCooldowns();
  assert.equal((await read(charlie)).items.length, 1, 'deleting an atom during its cooldown cancels the reminder');

  const sharing = await alice.request.post(api + '/shares', { headers, data: { role: 'viewer' } });
  assert.equal(sharing.status(), 201);
  const { token } = await sharing.json();
  assert.equal((await bob.request.post('/api/document-shares/claim', { headers, data: { token } })).status(), 200);
  const asViewer = await bob.request.get(profilePath);
  assert.equal(asViewer.status(), 200);
  assert.deepEqual(await asViewer.json(), { name: 'Charlie Zhou', handle: 'charlie', has_avatar: false, access: 'member' });
  assert.equal((await bob.request.get(api + '/mention-candidates')).status(), 404);
  await bob.goto(url);
  await surface(bob).locator(`[data-mention-id="${occurrence}"]`).tap();
  await profile(bob).getByText('@charlie', { exact: true }).waitFor();
  assert.ok(await profile(bob).evaluate(el => {
    const r = el.getBoundingClientRect();
    return r.left >= 0 && r.right <= document.documentElement.clientWidth && r.top >= 0 && r.bottom <= innerHeight;
  }), 'profile fits a narrow viewport');
  if (capture) await bob.screenshot({ path: join(directory, 'mention-profile-mobile.png') });
  await bob.goto('/');
  await bell(bob).waitFor();
  await typeAtEnd(alice, ' · @');
  const bobOption = picker(alice).getByRole('option', { name: /Bob Chen/ });
  await bobOption.waitFor();
  await bobOption.click();
  await surface(alice).locator('[data-mention-id]').filter({ hasText: '@Bob Chen' }).hover();
  await profile(alice).getByText('Access via a share link').waitFor();
  await saved(alice);
  elapseMentionCooldowns();
  await wakeInbox(bob);
  await bell(bob).locator('.notification-count').getByText('1').waitFor();
  await bell(bob).tap();
  await inbox(bob).getByRole('link', { name: /Alice Lin mentioned you/ }).waitFor();
  await inbox(bob).evaluate(el => Promise.all(el.getAnimations().map(animation => animation.finished)));
  assert.ok(await inbox(bob).evaluate(el => {
    const r = el.getBoundingClientRect();
    return r.left >= 0 && r.right <= document.documentElement.clientWidth && r.top >= 0 && r.bottom <= innerHeight;
  }), 'inbox fits a narrow viewport');
  if (capture) await bob.screenshot({ path: join(directory, 'notification-mobile.png') });
  const unreadResponse = response => new URL(response.url()).pathname === '/api/notifications' && response.url().includes('unread=1');
  const [unread] = await Promise.all([
    bob.waitForResponse(unreadResponse),
    inbox(bob).getByRole('button', { name: 'Unread', exact: true }).tap(),
  ]);
  await unread.finished();
  await bob.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await inbox(bob).getByRole('link', { name: /Alice Lin mentioned you/ }).waitFor();
  assert.equal((await alice.request.delete(api + '/shares/people/bob', { headers })).status(), 204);
  await Promise.all([bob.waitForResponse(unreadResponse), wakeInbox(bob)]);
  await inbox(bob).getByText('You’re all caught up').waitFor();
  assert.equal((await bob.request.get(profilePath)).status(), 404, 'revoking access also hides account details');
  assert.equal((await read(bob, '?summary=1')).unread, 0);
  assert.equal((await read(bob)).items.length, 0);

  await typeAtEnd(alice, ' · @charlie');
  await option.waitFor();
  await alice.context().setOffline(true);
  await alice.keyboard.press('Enter');
  await surface(alice).locator('[data-mention-id]').filter({ hasText: '@Charlie Zhou' }).nth(1).waitFor();
  // The document can accept a locally selected mention before the server commits it.
  assert.equal((await read(charlie)).unread, 0);
  await alice.context().setOffline(false);
  await saved(alice);
  assert.equal((await read(charlie)).unread, 0, 'the cooldown begins after offline changes sync');
  elapseMentionCooldowns();
  await wakeInbox(charlie);
  await bell(charlie).locator('.notification-count').getByText('1').waitFor();
  await bell(charlie).click();
  await inbox(charlie).getByRole('button', { name: 'Mark all as read' }).click();
  await bell(charlie).locator('.notification-count').waitFor({ state: 'hidden' });
  assert.equal((await read(charlie, '?unread=1')).items.length, 0);
  const original = inbox(charlie).locator(`a[href$="#mention-${occurrence}"]`);
  await original.waitFor();
  await original.click();
  await surface(charlie).locator(`[data-mention-id="${occurrence}"][data-mention-highlight]`).waitFor();
  await inbox(charlie).waitFor({ state: 'hidden' });

  await typeAtEnd(alice, ' · @');
  await option.waitFor();
  if (!fallback) {
    const cdp = await alice.context().newCDPSession(alice);
    await cdp.send('Input.imeSetComposition', { text: 'cha', selectionStart: 3, selectionEnd: 3 });
    await picker(alice).waitFor({ state: 'hidden' });
    await cdp.send('Input.insertText', { text: '查理' });
    await cdp.detach();
  } else {
    await surface(alice).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
    });
    await picker(alice).waitFor({ state: 'hidden' });
    await surface(alice).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      const start = input.selectionStart, end = input.selectionEnd;
      input.value = input.value.slice(0, start) + '查理' + input.value.slice(end);
      input.setSelectionRange(start + 2, start + 2);
      input.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '查理' }));
    });
  }
  await picker(alice).getByText('No matching people.').waitFor();
  assert.equal(await surface(alice).locator('[data-mention-id]').count(), 3);
  await alice.keyboard.press('Escape');
  await typeAtEnd(alice, ' · @alice');
  const selfOption = picker(alice).getByRole('option', { name: /Alice Lin.*You/ });
  await selfOption.click();
  await surface(alice).locator('[data-mention-id]').filter({ hasText: '@Alice Lin' }).waitFor();
  await saved(alice);
  elapseMentionCooldowns();
  assert.deepEqual(await read(alice), { items: [], unread: 0 }, 'mentioning yourself does not notify you');
  const fixture = new DatabaseSync(env.OURDOCS_DB);
  try {
    fixture.exec("PRAGMA busy_timeout = 5000; INSERT INTO account_profiles(user_id,email,verified_at) VALUES ('bob','bob@example.test',unixepoch());");
  } finally {
    fixture.close();
  }
  assert.equal((await alice.request.post('/api/spaces/product/invitations', { headers, data: { email: 'bob@example.test' } })).status(), 202);
  await surface(alice).focus();
  await alice.keyboard.press('ControlOrMeta+End');
  await alice.keyboard.press('Enter');
  await alice.keyboard.insertText('/todo');
  await alice.locator('[data-command-id="todo-list"]').click();
  const task = surface(alice).locator('[data-todo-content]').last();
  await task.waitFor();
  await alice.keyboard.insertText('@bob');
  await bobOption.click();
  await task.locator('[data-mention-user="bob"]').hover();
  await profile(alice).getByText('Invited · Not yet in this space').waitFor();
  await alice.keyboard.press('Escape');
  await typeAtEnd(alice, ' @charlie');
  await option.click();
  await task.locator('[data-mention-user="charlie"]').waitFor();
  await saved(alice);
  await typeAtEnd(alice, 'Review the release notes');
  await task.getByText(/Review the release notes/).waitFor();
  await saved(alice);
  elapseMentionCooldowns();
  assert.deepEqual(await read(bob), { items: [], unread: 0 }, 'a pending invite does not create an inbox reminder');
  const taskNotification = (await read(charlie, '?unread=1')).items[0];
  assert.match(taskNotification.todo_preview, /Review the release notes/);
  await wakeInbox(charlie);
  await bell(charlie).locator('.notification-count').getByText('1').waitFor();
  await bell(charlie).click();
  const taskRow = inbox(charlie).locator(`a[href$="#mention-${taskNotification.mention_id}"]`);
  await taskRow.getByText(/To-do: .*Review the release notes/).waitFor();
  if (capture) await charlie.screenshot({ path: join(directory, 'notification-todo.png') });

  const members = new DatabaseSync(env.OURDOCS_DB);
  const extraPeople = Array.from({ length: 12 }, (_, index) => `scrollmember${String(index + 1).padStart(2, '0')}`);
  try {
    members.exec('PRAGMA busy_timeout = 5000; BEGIN;');
    const user = members.prepare("INSERT INTO users VALUES (?, ?, ?, 'fixture', 'product')");
    const membership = members.prepare("INSERT INTO space_members VALUES ('product', ?)");
    for (const handle of extraPeople) {
      user.run(handle, handle, `Scroll Member ${handle.slice(-2)}`);
      membership.run(handle);
    }
    members.exec('COMMIT;');
  } finally {
    members.close();
  }
  const matches = await alice.request.get(api + '/mention-candidates?q=scrollmember');
  assert.equal(matches.status(), 200);
  assert.deepEqual((await matches.json()).map(person => person.handle), extraPeople);

  const list = picker(alice).getByRole('listbox');
  const options = list.getByRole('option');
  const last = options.last();
  const waitForActiveOptionInView = handle => alice.waitForFunction(handle => {
    const list = document.querySelector('.mention-picker [role="listbox"]');
    const active = list?.querySelector('[aria-selected="true"]');
    if (!active?.textContent.includes(`@${handle}`)) return false;
    const row = active.getBoundingClientRect();
    const bounds = list.getBoundingClientRect();
    return row.top >= bounds.top - 1 && row.bottom <= bounds.bottom + 1;
  }, handle);
  const checkList = () => list.evaluate(list => {
    const popup = list.closest('.mention-picker').getBoundingClientRect();
    return list.clientHeight > 0 && list.scrollHeight > list.clientHeight && popup.height <= 281 &&
      popup.top >= 0 && popup.bottom <= innerHeight;
  });
  await typeAtEnd(alice, ' @scrollmember');
  await last.getByText('@scrollmember12', { exact: true }).waitFor();
  assert.equal(await options.count(), extraPeople.length);
  assert.ok(await checkList(), 'a long desktop list scrolls within a bounded picker');
  const documentScroll = alice.locator('[data-editor-scrollport]');
  const beforeScroll = await documentScroll.evaluate(pane => pane.scrollTop);
  await list.hover();
  await alice.mouse.wheel(0, 1600);
  await alice.waitForFunction(() => {
    const list = document.querySelector('.mention-picker [role="listbox"]');
    return list && list.scrollTop + list.clientHeight >= list.scrollHeight - 1;
  });
  assert.equal(await documentScroll.evaluate(pane => pane.scrollTop), beforeScroll, 'scrolling candidates leaves the document stationary');
  await last.click();
  await surface(alice).locator('[data-mention-user="scrollmember12"]').waitFor();

  await alice.setViewportSize({ width: 390, height: 844 });
  await typeAtEnd(alice, ' @scrollmember');
  await mentionSheet.waitFor();
  await last.getByText('@scrollmember12', { exact: true }).waitFor();
  await mentionSheet.evaluate(el => Promise.all(el.getAnimations().map(animation => animation.finished)));
  assert.ok(await checkList(), 'a long list scrolls inside the mobile sheet');
  await alice.keyboard.press('ArrowUp');
  await waitForActiveOptionInView('scrollmember12');
  await alice.keyboard.press('ArrowDown');
  await waitForActiveOptionInView('scrollmember01');
  await alice.keyboard.press('Enter');
  await surface(alice).locator('[data-mention-user="scrollmember01"]').waitFor();
  assert.deepEqual(errors, []);
  console.log(`Mention and notification acceptance passed (${fallback ? 'fallback input' : 'native input'}); ${directory}`);
} finally {
  await writeFile(join(directory, 'server.log'), log);
  try {
    if (browser) await closeBrowser(browser);
  } finally {
    await stopChildServer(server);
  }
}
