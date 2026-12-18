import { writeEditorCss } from './editor-css.mjs';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFile, mkdir, mkdtemp, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from 'playwright';
import { syntaxAssets } from './syntax-assets.mjs';
import { shellAssets } from './shell-assets.mjs';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';
import { testPng } from './image-test-fixtures.mjs';

const root = resolve(import.meta.dirname, '..');
await mkdir(join(root, '.preview'), { recursive: true });
const directory = await mkdtemp(join(root, '.preview/document-sharing-'));
const assets = join(directory, 'public');
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) {
  await copyFile(join(root, 'frontend/public', file), join(assets, file));
}
await writeEditorCss(root, assets);
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);

const port = process.env.OURDOCS_SHARING_PORT || '4570';
const base = 'http://127.0.0.1:' + port;
const documentUrl = base + '/documents/welcome';
const apiPath = '/api/documents/welcome';
const headers = { 'X-Ourdocs-Request': '1' };
const env = { ...process.env, OURDOCS_DB: join(directory, 'test.sqlite'), OURDOCS_ASSETS: assets, OURDOCS_PORT: port, OURDOCS_ORIGIN: base };
const native = join(root, '_build/native/release/build/ourdocs/backend');
const seed = spawnSync(join(native, 'seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seed.status, 0, seed.stderr);
const server = spawn(join(native, 'server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
let log = '', browser;
for (const stream of [server.stdout, server.stderr]) stream.on('data', data => { log += data; });
const errors = [];

async function page() {
  const context = await browser.newContext({ baseURL: base, viewport: { width: 1440, height: 900 } });
  if (process.env.OURDOCS_FORCE_FALLBACK === '1') {
    await context.addInitScript(() => {
      Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true });
      const supports = CSS.supports.bind(CSS);
      CSS.supports = (...args) => args[0] === 'position-area: block-end span-inline-end' ? false : supports(...args);
    });
  }
  const result = await context.newPage();
  result.on('pageerror', error => errors.push(error.message));
  return result;
}

async function login(page, username) {
  const form = page.locator('.login-panel form');
  const user = form.getByLabel('Username or email', { exact: true });
  const password = form.getByLabel('Password', { exact: true });
  await form.waitFor();
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await user.fill(username);
  await password.fill('Ourdocs123!');
  assert.equal(await user.inputValue(), username);
  const [result] = await Promise.all([
    page.waitForResponse(r => new URL(r.url()).pathname === '/api/login' && r.request().method() === 'POST'),
    form.getByRole('button', { name: 'Sign in', exact: true }).click(),
  ]);
  assert.equal(result.status(), 200);
}

function packet(kind, sequence, vector, text = '') {
  const time = Buffer.from(text);
  const bytes = new Uint8Array(20 + vector.length + time.length);
  bytes.set([79, 68, 1, kind]);
  const view = new DataView(bytes.buffer);
  view.setUint32(4, sequence);
  view.setUint32(12, vector.length);
  view.setUint32(16, time.length);
  bytes.set(vector, 20);
  bytes.set(time, 20 + vector.length);
  return [...bytes];
}

try {
  let healthy = false;
  for (let attempt = 0; attempt < 100; attempt++) {
    healthy = await fetch(base + '/api/health').then(r => r.ok, () => false);
    if (healthy || server.exitCode !== null) break;
    await delay(50);
  }
  assert.ok(healthy, log);
  browser = await chromium.launch({ headless: true });
  const alice = await page();
  await alice.goto('/login');
  await login(alice, 'alice');
  await alice.getByRole('button', { name: 'New document', exact: true }).waitFor();
  await alice.goto(documentUrl);
  const png = testPng();
  const reservation = await alice.request.post(apiPath + '/attachments', { headers, data: {
    request_id: '1'.repeat(32), filename: 'diagram.png', size: png.length,
    sha256: createHash('sha256').update(png).digest('hex'), content_type: 'image/png',
  } });
  assert.equal(reservation.status(), 201);
  const attachment = await reservation.json();
  const attachmentPath = apiPath + '/attachments/' + attachment.id + '/content';
  assert.equal((await alice.request.put(attachmentPath, { headers, data: png })).status(), 200);
  const controls = alice.locator('.document-panel-triggers');
  const share = controls.getByRole('button', { name: 'Share', exact: true });
  assert.equal(await share.getAttribute('aria-expanded'), 'false');
  assert.ok(await share.locator('svg').count());
  const sizes = await controls.getByRole('button').evaluateAll(buttons =>
    buttons.map(button => [button.offsetWidth, button.offsetHeight]));
  assert.deepEqual(sizes, [sizes[0], sizes[0], sizes[0]]);
  await share.click();
  const dialog = alice.locator('.comments-dialog');
  await dialog.waitFor({ state: 'visible' });
  assert.equal(await alice.getByRole('dialog', { name: 'Share', exact: true }).count(), 1);
  assert.equal(await dialog.getByRole('button', { name: 'Share', exact: true }).getAttribute('aria-pressed'), 'true');
  const dialogId = await dialog.getAttribute('id');
  assert.equal(await share.getAttribute('aria-controls'), dialogId);
  assert.equal(await share.getAttribute('aria-expanded'), 'true');
  await alice.waitForFunction(id => {
    const element = document.getElementById(id);
    const paper = element?.parentElement.querySelector('.document-paper');
    return element?.open && paper && !element.matches(':modal') &&
      element.getBoundingClientRect().left >= paper.getBoundingClientRect().right;
  }, dialogId);
  assert.equal(await dialog.getByRole('button', { name: 'Comments', exact: true }).getAttribute('aria-pressed'), 'false');
  assert.equal(await dialog.getByRole('button', { name: 'Outline', exact: true }).getAttribute('aria-pressed'), 'false');
  await dialog.getByRole('button', { name: 'Comments', exact: true }).click();
  await dialog.locator('.comments-body').waitFor();
  assert.equal(await dialog.getAttribute('id'), dialogId);
  await dialog.getByRole('button', { name: 'Outline', exact: true }).click();
  await dialog.getByRole('navigation', { name: 'Document outline' }).waitFor();
  await dialog.getByRole('button', { name: 'Share', exact: true }).click();
  const role = dialog.getByRole('combobox', { name: 'Link permission' });
  await role.waitFor();
  assert.equal(await dialog.locator('.document-share-body').evaluate(body => getComputedStyle(body).overscrollBehaviorY), 'none');
  const roles = dialog.getByRole('listbox', { name: 'Link permission' });
  await role.press('ArrowDown');
  await roles.getByRole('option', { name: 'Read only', selected: true }).waitFor();
  await role.press('End');
  assert.equal(await role.getAttribute('aria-activedescendant'), await roles.getByRole('option', { name: 'Join space' }).getAttribute('id'));
  await role.press('ArrowUp');
  assert.equal(await role.getAttribute('aria-activedescendant'), await roles.getByRole('option', { name: 'Can edit' }).getAttribute('id'));
  await role.press('Escape');
  await roles.waitFor({ state: 'hidden' });
  assert.equal(await role.textContent(), 'Read only');
  assert.ok(await role.evaluate(el => el === document.activeElement));
  await dialog.getByRole('button', { name: 'Create link' }).click();
  const linkInput = dialog.getByRole('textbox', { name: 'Share link' });
  await linkInput.waitFor();
  const viewerLink = await linkInput.inputValue();
  assert.match(viewerLink, /\/shared\/[a-f0-9]{64}$/);
  const viewerToken = new URL(viewerLink).pathname.split('/').at(-1);
  await alice.context().grantPermissions(['clipboard-read', 'clipboard-write']);
  const copyLink = dialog.getByRole('button', { name: 'Copy link' });
  const desktopCopyToast = alice.locator('#ourdocs-toasts [data-toast-id="clipboard:copy"]');
  await copyLink.click();
  await desktopCopyToast.getByText('Link copied', { exact: true }).waitFor();
  assert.equal(await desktopCopyToast.getAttribute('data-toast-tone'), 'success');
  assert.ok(await copyLink.evaluate(button => button === document.activeElement));
  await copyLink.click();
  assert.equal(await desktopCopyToast.count(), 1);
  assert.equal(await alice.evaluate(() => navigator.clipboard.readText()), viewerLink);
  await alice.screenshot({ path: join(directory, 'share-desktop.png') });
  await desktopCopyToast.getByRole('button', { name: 'Dismiss notification' }).click();
  await desktopCopyToast.waitFor({ state: 'detached' });
  await alice.setViewportSize({ width: 768, height: 844 });
  await alice.locator('.comments-dialog:modal').waitFor();
  const modalCopyToast = dialog.locator('[data-toast-id="clipboard:copy"]');
  await copyLink.click();
  await modalCopyToast.getByText('Link copied', { exact: true }).waitFor();
  assert.ok(await modalCopyToast.evaluate(toast =>
    toast.getBoundingClientRect().top >= toast.closest('dialog').getBoundingClientRect().top));
  await modalCopyToast.getByRole('button', { name: 'Dismiss notification' }).press('Enter');
  await modalCopyToast.waitFor({ state: 'detached' });
  assert.ok(await copyLink.evaluate(button => button === document.activeElement));
  await alice.setViewportSize({ width: 390, height: 844 });
  await alice.locator('.comments-dialog:modal').waitFor();
  assert.ok(await dialog.evaluate(el => {
    const { left, right } = el.getBoundingClientRect();
    return left >= 0 && right <= innerWidth && el.scrollWidth <= el.clientWidth;
  }));
  await alice.evaluate(() => navigator.clipboard.writeText('previous clipboard text'));
  await copyLink.click();
  await modalCopyToast.getByText('Link copied', { exact: true }).waitFor();
  assert.equal(await modalCopyToast.getAttribute('data-toast-tone'), 'success');
  assert.equal(await alice.evaluate(() => navigator.clipboard.readText()), viewerLink);
  assert.equal(await desktopCopyToast.count(), 0);
  await alice.screenshot({ path: join(directory, 'share-mobile.png') });
  await alice.evaluate(() => {
    Object.defineProperty(navigator.clipboard, 'writeText', {
      configurable: true, value: () => Promise.reject(new DOMException('Denied', 'NotAllowedError')),
    });
    document.execCommand = () => false;
  });
  try {
    await copyLink.click();
    await modalCopyToast.getByText('Copy the selected link manually.', { exact: true }).waitFor();
    assert.equal(await modalCopyToast.getAttribute('data-toast-tone'), 'error');
    assert.ok(await linkInput.evaluate(input =>
      input === document.activeElement && input.selectionStart === 0 && input.selectionEnd === input.value.length));
  } finally {
    await alice.evaluate(() => {
      delete navigator.clipboard.writeText;
      delete document.execCommand;
    });
  }
  await role.click();
  assert.ok(await roles.evaluate(el => {
    const box = el.getBoundingClientRect();
    return box.left >= 0 && box.right <= innerWidth && box.top >= 0 && box.bottom <= innerHeight;
  }));
  await alice.screenshot({ path: join(directory, 'share-mobile-select.png') });
  await dialog.getByRole('button', { name: 'Share', exact: true }).click();
  await roles.waitFor({ state: 'hidden' });
  await dialog.getByRole('button', { name: 'Close sharing', exact: true }).press('Escape');
  await dialog.waitFor({ state: 'hidden' });
  await alice.waitForFunction(() => document.activeElement?.id === 'reader-actions-trigger');
  await alice.setViewportSize({ width: 1440, height: 900 });

  const bob = await page();
  const anon = await bob.request.post('/api/document-shares/claim', { headers, data: { token: viewerToken } });
  assert.equal(anon.status(), 401);
  const landing = await bob.goto(viewerLink);
  assert.equal(landing.status(), 200);
  assert.equal(landing.headers()['referrer-policy'], 'no-referrer');
  assert.equal(landing.headers()['cache-control'], 'no-store');
  await bob.getByRole('link', { name: 'Create account', exact: true }).click();
  await bob.getByRole('link', { name: 'Back to sign in', exact: true }).click();
  await bob.getByRole('heading', { name: 'Create your account', exact: true }).waitFor({ state: 'detached' });
  assert.equal(await bob.evaluate(() => sessionStorage.getItem('ourdocs.pending-share')?.length), 64);
  const [claim] = await Promise.all([
    bob.waitForResponse(r => new URL(r.url()).pathname === '/api/document-shares/claim'),
    login(bob, 'bob'),
  ]);
  assert.equal(claim.status(), 200);
  await bob.waitForURL(documentUrl);
  const shared = bob.locator('[data-shared-documents]');
  await shared.getByRole('link', { name: 'Welcome to our shared space', exact: true }).waitFor();
  await shared.getByRole('heading', { name: 'Shared with me', exact: true }).waitFor();
  const captions = await bob.locator('#workspace-sidebar .nav-caption').evaluateAll(headings =>
    headings.map(heading => {
      const style = getComputedStyle(heading);
      return [style.fontSize, style.fontWeight, style.letterSpacing, style.textTransform,
        heading.getBoundingClientRect().left];
    }));
  assert.equal(captions.length, 3);
  for (const caption of captions) assert.deepEqual(caption, captions[0]);
  const body = bob.locator('.blocks-surface');
  await bob.locator('.blocks-surface[aria-readonly=true]').waitFor();
  const onlinePeople = alice.locator('.presence-trigger');
  await onlinePeople.locator('[data-tooltip="Bob Chen"]').waitFor();
  await onlinePeople.click();
  const onlinePanel = alice.locator('.presence-panel');
  await onlinePanel.getByText('Bob Chen', { exact: true }).waitFor();
  await onlinePeople.press('Escape');
  await onlinePanel.waitFor({ state: 'hidden' });
  assert.equal(await bob.locator('.document-title-button').count(), 0);
  assert.equal(await bob.getByRole('button', { name: 'Share', exact: true }).count(), 0);
  assert.equal((await bob.request.get('/api/spaces/product/documents')).status(), 404);
  const original = await (await bob.request.get(apiPath)).json();
  assert.deepEqual(original.access, { can_edit: false, can_share: false, shared_only: true });
  assert.equal((await bob.request.put(apiPath + '/title', { headers, data: { title: 'Denied', title_revision: original.document.title_revision } })).status(), 404);
  assert.equal((await bob.request.put(apiPath + '/state', { headers, data: original.content })).status(), 404);
  assert.equal((await bob.request.post(apiPath + '/attachments', { headers, data: {} })).status(), 403);
  assert.equal((await bob.request.post(apiPath + '/shares', { headers, data: { role: 'editor' } })).status(), 403);
  const accessResponse = await bob.request.post(apiPath + '/attachment-access', { headers, data: { attachment_ids: [attachment.id] } });
  assert.equal(accessResponse.status(), 200);
  const access = (await accessResponse.json()).attachments[attachment.id].access;
  assert.equal(access.url, attachmentPath);
  assert.deepEqual(await (await bob.request.get(access.url)).body(), png);
  assert.equal(await bob.evaluate(({ hello, update }) => new Promise(resolve => {
    const socket = new WebSocket(location.origin.replace(/^http/, 'ws') + '/api/documents/welcome/sync');
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => socket.send(new Uint8Array(hello));
    socket.onmessage = event => { if (new Uint8Array(event.data)[3] === 1) socket.send(new Uint8Array(update)); };
    socket.onclose = event => resolve(event.code);
    setTimeout(() => { socket.close(); resolve(0); }, 4000);
  }), { hello: packet(0, 0, [0], 'awareness-v1'), update: packet(2, 1, [0]) }), 1008);

  const aliceBody = alice.locator('.blocks-surface');
  await aliceBody.press('ControlOrMeta+End');
  await alice.keyboard.insertText(' Live for viewers');
  await body.getByText(/Live for viewers/).waitFor();
  await share.click();
  await role.click();
  await roles.getByRole('option', { name: 'Can edit' }).click();
  await role.getByText('Can edit', { exact: true }).waitFor();
  await dialog.getByRole('button', { name: 'Create link' }).click();
  await linkInput.waitFor();
  const editorLink = await linkInput.inputValue();
  assert.match(editorLink, /\/shared\/[a-f0-9]{64}$/);
  assert.notEqual(editorLink, viewerLink);
  await bob.goto(editorLink);
  await bob.waitForURL(documentUrl);
  await bob.locator('.blocks-surface[aria-readonly=false]').waitFor();
  assert.equal(await bob.getByLabel('Username or email', { exact: true }).count(), 0);
  await body.press('ControlOrMeta+End');
  await bob.keyboard.insertText(' Shared edit');
  await aliceBody.getByText(/Shared edit/).waitFor();
  const editorAccess = await (await bob.request.get(apiPath)).json();
  assert.equal(editorAccess.access.can_edit, true);
  await bob.goto('/shared#' + viewerToken);
  await bob.waitForURL(documentUrl);
  await bob.locator('.blocks-surface[aria-readonly=false]').waitFor();
  assert.equal((await (await bob.request.get(apiPath)).json()).access.can_edit, true);

  await share.click();
  await dialog.waitFor({ state: 'hidden' });
  await share.click();
  await dialog.waitFor({ state: 'visible' });
  await dialog.getByRole('listitem').filter({ hasText: 'Bob' }).getByRole('button', { name: 'Remove access' }).click();
  await body.waitFor({ state: 'detached' });
  await shared.waitFor({ state: 'detached' });
  assert.equal((await bob.request.get(apiPath)).status(), 404);
  assert.equal((await bob.request.get(access.url)).status(), 404);
  await dialog.getByRole('listitem').filter({ hasText: 'Can edit' }).getByRole('button', { name: 'Disable link' }).click();
  await dialog.getByRole('listitem').filter({ hasText: 'Can edit' }).waitFor({ state: 'detached' });
  assert.equal((await bob.request.post('/api/document-shares/claim', { headers, data: { token: new URL(editorLink).pathname.split('/').at(-1) } })).status(), 404);

  const charlie = await page();
  const charlieLogin = await charlie.request.post('/api/login', {
    headers, data: { username: 'charlie', password: 'Ourdocs123!' },
  });
  assert.equal(charlieLogin.status(), 200);
  const created = await charlie.request.post('/api/spaces/product/documents', {
    headers, data: { request_id: '2'.repeat(32), title: 'A member’s document' },
  });
  assert.equal(created.status(), 201);
  const authorDocument = await created.json();
  const authorShares = '/api/documents/' + authorDocument.id + '/shares';
  assert.equal((await (await charlie.request.get(authorShares)).json()).can_invite, false);
  assert.equal((await charlie.request.post(authorShares, { headers, data: { role: 'space_member' } })).status(), 403);
  assert.equal((await charlie.request.post(authorShares, { headers, data: { role: 'viewer' } })).status(), 201);
  await charlie.goto('/documents/' + authorDocument.id);
  await charlie.locator('.document-panel-triggers').getByRole('button', { name: 'Share', exact: true }).click();
  await charlie.getByRole('combobox', { name: 'Link permission' }).press('ArrowDown');
  const authorRoles = charlie.getByRole('listbox', { name: 'Link permission' });
  await authorRoles.getByRole('option', { name: 'Read only' }).waitFor();
  assert.deepEqual(await authorRoles.getByRole('option').allTextContents(), ['Read only', 'Can edit']);

  const claimPath = '/api/document-shares/claim';
  await role.click();
  await roles.getByRole('option', { name: 'Join space' }).click();
  await dialog.getByText('People eligible for space membership can sign in and use this link to join the entire space.').waitFor();
  await dialog.getByRole('button', { name: 'Create link' }).click();
  await linkInput.waitFor();
  const revokedInvitation = await linkInput.inputValue();
  assert.match(revokedInvitation, /\/shared\/[a-f0-9]{64}$/);
  const firstInviteRow = dialog.getByRole('listitem').filter({ hasText: 'Join space' });
  await firstInviteRow.waitFor();
  await alice.screenshot({ path: join(directory, 'share-join-space.png') });
  await role.click();
  await roles.getByRole('option', { name: 'Read only' }).click();
  await linkInput.waitFor({ state: 'hidden' });
  await role.click();
  await roles.getByRole('option', { name: 'Join space' }).click();
  const firstToken = new URL(revokedInvitation).pathname.split('/').at(-1);
  await bob.goto(revokedInvitation);
  await bob.waitForURL(documentUrl);
  const joinModal = bob.getByRole('dialog', { name: 'Join space', exact: true });
  await joinModal.waitFor();
  const joinButton = joinModal.getByRole('button', { name: 'Join space', exact: true });
  await joinButton.waitFor();
  await bob.locator('.blocks-surface[aria-readonly="true"]').waitFor();
  assert.equal((await bob.request.get('/api/spaces/product/documents')).status(), 404);
  await firstInviteRow.getByRole('button', { name: 'Disable link' }).click();
  await firstInviteRow.waitFor({ state: 'detached' });
  const rejection = bob.waitForResponse(r => new URL(r.url()).pathname === claimPath);
  await joinButton.click();
  assert.equal((await rejection).status(), 404);
  await joinModal.getByRole('alert').getByText('This invitation is no longer available. You can still read this document.').waitFor();
  await joinModal.getByRole('button', { name: 'Don’t join', exact: true }).click();
  await joinModal.waitFor({ state: 'hidden' });
  assert.equal(bob.url(), documentUrl);
  assert.equal((await bob.request.get('/api/spaces/product/documents')).status(), 404);

  async function addFolder(name, requestId, parentId = null) {
    const response = await alice.request.post('/api/spaces/product/folders', {
      headers, data: { name, request_id: requestId.repeat(32), parent_id: parentId },
    });
    assert.equal(response.status(), 201);
    return (await response.json()).id;
  }
  const parentFolder = await addFolder('Planning', '3');
  const documentFolder = await addFolder('Weekly notes', '4', parentFolder);
  const move = await alice.request.put(apiPath + '/folder', { headers, data: { folder_id: documentFolder } });
  assert.ok(move.ok(), await move.text());

  await dialog.getByRole('button', { name: 'Create link' }).click();
  await alice.waitForFunction(old => document.getElementById('document-share-url')?.value &&
    document.getElementById('document-share-url').value !== old, revokedInvitation);
  const invitation = await linkInput.inputValue();
  assert.match(invitation, /\/shared\/[a-f0-9]{64}$/);
  const token = new URL(invitation).pathname.split('/').at(-1);
  const invitee = await page();
  assert.equal((await invitee.request.post(claimPath, { headers, data: { token, join_space: true } })).status(), 401);
  await invitee.goto(invitation);
  await login(invitee, 'bob');
  await invitee.waitForURL(documentUrl);
  const inviteMain = invitee.locator('#workspace-main');
  const inviteModal = inviteMain.getByRole('dialog', { name: 'Join space', exact: true });
  const confirmJoin = inviteModal.getByRole('button', { name: 'Join space', exact: true });
  const declineJoin = inviteModal.getByRole('button', { name: 'Don’t join', exact: true });
  await inviteModal.getByText(/Join Product & Design to read and edit/).waitFor();
  await inviteMain.locator('.blocks-surface[aria-readonly="true"]').waitFor();
  assert.ok(await inviteModal.evaluate(dialog => dialog.matches(':modal')));
  assert.ok(await declineJoin.evaluate(button => button === document.activeElement));
  await invitee.screenshot({ path: join(directory, 'share-join-confirmation.png') });
  await invitee.setViewportSize({ width: 390, height: 844 });
  assert.ok(await confirmJoin.evaluate(button => {
    const { left, right, bottom } = button.getBoundingClientRect();
    return left >= 0 && right <= innerWidth && bottom <= innerHeight;
  }));
  await invitee.screenshot({ path: join(directory, 'share-join-confirmation-mobile.png') });
  await declineJoin.click();
  await inviteModal.waitFor({ state: 'hidden' });
  assert.equal(invitee.url(), documentUrl);
  const sidebar = invitee.locator('#workspace-sidebar');
  const sharedRow = sidebar.locator('[data-shared-documents] a[href="/documents/welcome"]');
  await sharedRow.waitFor({ state: 'attached' });
  assert.match(await sharedRow.getAttribute('class'), /\bselected\b/);
  assert.ok(await inviteMain.locator('#document-heading').evaluate(heading => heading === document.activeElement));
  assert.equal(await invitee.evaluate(() => sessionStorage.getItem('ourdocs.pending-share')), null);
  assert.deepEqual((await (await invitee.request.get(apiPath)).json()).access,
    { can_edit: false, can_share: false, shared_only: true });
  assert.equal((await invitee.request.get('/api/spaces/product/documents')).status(), 404);
  assert.equal((await invitee.request.get('/api/documents/' + authorDocument.id)).status(), 404);
  const declinedState = (await (await invitee.request.get(apiPath)).json()).content;
  assert.equal((await invitee.request.put(apiPath + '/state', { headers, data: declinedState })).status(), 404);
  await invitee.reload();
  await inviteMain.locator('.blocks-surface[aria-readonly="true"]').waitFor();
  assert.equal(await inviteModal.count(), 0);
  await invitee.goto(invitation);
  await inviteModal.waitFor();
  await invitee.keyboard.press('Escape');
  await inviteModal.waitFor({ state: 'hidden' });
  assert.equal(invitee.url(), documentUrl);
  await invitee.goto(invitation);
  await confirmJoin.click();
  await inviteMain.locator('.blocks-surface[aria-readonly="false"]').waitFor();
  assert.equal(invitee.url(), documentUrl);
  await invitee.locator('#space-switcher .space-trigger-name').getByText('Product & Design', { exact: true }).waitFor({ state: 'attached' });
  await invitee.setViewportSize({ width: 1440, height: 900 });
  const treeRow = sidebar.locator('[data-document-folder="' + documentFolder + '"] .document-link[href="/documents/welcome"]');
  await treeRow.waitFor({ state: 'visible', timeout: 5000 });
  assert.equal(await treeRow.getAttribute('aria-current'), 'page');
  assert.equal(await sharedRow.count(), 0);
  assert.equal((await (await invitee.request.get('/api/shared-documents')).json()).documents.some(document => document.id === 'welcome'), false);
  await sidebar.screenshot({ path: join(directory, 'joined-space-document-tree.png') });
  assert.equal((await invitee.request.get('/api/documents/' + authorDocument.id)).status(), 200);
  assert.deepEqual((await (await invitee.request.get(apiPath)).json()).access,
    { can_edit: true, can_share: false, shared_only: false });
  assert.equal((await invitee.request.get('/api/spaces/product/members')).status(), 200);
  const roster = await (await alice.request.get('/api/spaces/product/members')).json();
  assert.equal(roster.members.find(person => person.id === 'bob').role, 'member');
  const retry = await invitee.request.post(claimPath, { headers, data: { token, join_space: true } });
  assert.equal(retry.status(), 200);
  assert.equal((await retry.json()).space_id, 'product');
  await invitee.goto(invitation);
  await invitee.waitForURL(documentUrl);
  await inviteMain.locator('.blocks-surface[aria-readonly="false"]').waitFor();
  assert.equal(await inviteModal.count(), 0);
  const shares = await (await alice.request.get(apiPath + '/shares')).json();
  assert.equal(shares.people.find(person => person.id === 'bob').role, 'viewer');
  await firstInviteRow.getByRole('button', { name: 'Disable link' }).click();
  await firstInviteRow.waitFor({ state: 'detached' });
  assert.equal((await invitee.request.get('/api/spaces/product/documents')).status(), 200);
  assert.equal((await alice.request.delete('/api/spaces/product/members/bob', { headers })).status(), 204);
  assert.equal((await invitee.request.get('/api/spaces/product/documents')).status(), 404);
  assert.equal((await (await invitee.request.get('/api/shared-documents')).json()).documents.some(document => document.id === 'welcome'), true);
  assert.deepEqual((await (await invitee.request.get(apiPath)).json()).access,
    { can_edit: false, can_share: false, shared_only: true });
  assert.equal((await alice.request.delete(apiPath + '/shares/people/bob', { headers })).status(), 204);
  assert.equal((await invitee.request.get(apiPath)).status(), 404);
  for (const disabledToken of [firstToken, token]) {
    assert.equal((await invitee.request.post(claimPath, { headers, data: { token: disabledToken, join_space: true } })).status(), 404);
  }
  assert.deepEqual(errors, []);
  console.log('Document sharing passed. Evidence: ' + directory);
} finally {
  await writeFile(join(directory, 'server.log'), log);
  if (browser) await closeBrowser(browser);
  await stopChildServer(server);
}
