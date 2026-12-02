import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { copyFile, mkdir, mkdtemp } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium, webkit } from 'playwright';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';
import { shellAssets } from './shell-assets.mjs';
import { syntaxAssets } from './syntax-assets.mjs';

const root = resolve(import.meta.dirname, '..');
await mkdir(join(root, '.preview'), { recursive: true });
const directory = await mkdtemp(join(root, '.preview/document-comments-'));
const assets = join(directory, 'public');
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) {
  await copyFile(join(root, 'frontend/public', file), join(assets, file));
}
await copyFile(join(root, 'editor/theme.css'), join(assets, 'editor.css'));
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);

const port = process.env.OURDOCS_COMMENTS_PORT || '4587';
const baseURL = 'http://127.0.0.1:' + port;
const url = '/documents/welcome';
const api = '/api' + url;
const comments = api + '/comments';
const anchors = comments + '?anchors=1';
const summary = anchors + '&summary=1';
const notifications = '/api/notifications';
const commentInbox = notifications + '?comments=1';
const headers = { 'X-Ourdocs-Request': '1' };
const env = {
  ...process.env, OURDOCS_DB: join(directory, 'comments.sqlite'),
  OURDOCS_ASSETS: assets, OURDOCS_PORT: port, OURDOCS_ORIGIN: baseURL,
};
const native = join(root, '_build/native/release/build/ourdocs/backend');
const seed = spawnSync(join(native, 'seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seed.status, 0, seed.stderr);
let server, browser, log = '';
const errors = [];
const surface = page => page.locator('.blocks-surface');
const panel = page => page.getByRole('dialog', { name: 'Comments', exact: true });
const trigger = page => page.locator('.document-panel-triggers').getByRole('button', { name: 'Comments', exact: true });
const resolvedList = page => panel(page).locator('.comment-resolved');
const openRows = page => panel(page).locator('.comments-body > .comment-list [data-comment-thread]');
const saved = page => page.locator('[data-connection-status="connected"][data-body-save-status="saved"]').waitFor({ state: 'attached' });
const open = async page => {
  if (await trigger(page).isVisible()) return trigger(page).click();
  await page.getByRole('button', { name: 'Document actions', exact: true }).click();
  await page.locator('#reader-actions').getByRole('button', { name: 'Comments', exact: true }).click();
};

async function start() {
  server = spawn(join(native, 'server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  for (const stream of [server.stdout, server.stderr]) stream.on('data', data => { log += data; });
  for (let attempt = 0; attempt < 100; attempt++) {
    if (await fetch(baseURL + '/api/health').then(response => response.ok, () => false)) return;
    if (server.exitCode !== null) break;
    await delay(50);
  }
  assert.fail(log);
}

async function login(username, options = {}) {
  const context = await browser.newContext({
    baseURL, viewport: { width: 1420, height: 920 }, serviceWorkers: 'block', ...options,
  });
  if (process.env.OURDOCS_FORCE_FALLBACK === '1') {
    await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
  }
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  await page.goto('/login');
  const form = page.locator('.login-panel form');
  await form.getByLabel('Username or email', { exact: true }).fill(username);
  await form.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  const [response] = await Promise.all([
    page.waitForResponse(r => new URL(r.url()).pathname === '/api/login' && r.request().method() === 'POST'),
    form.getByRole('button', { name: 'Sign in', exact: true }).click(),
  ]);
  assert.equal(response.status(), 200);
  await page.locator('#notification-bell').waitFor();
  return page;
}

async function responseJson(response, status = 200) {
  assert.equal(response.status(), status, await response.text());
  return response.json();
}

async function expectUnresolvedCount(page, count) {
  const tab = page.locator('.comments-dialog[open] .document-panel-switcher')
    .getByRole('button', { name: 'Comments', exact: true });
  await tab.waitFor();
  const badge = tab.locator('.document-panel-count');
  if (count === 0) {
    await badge.waitFor({ state: 'detached' });
    assert.equal(await tab.getAttribute('aria-description'), null);
  } else {
    await badge.filter({ hasText: new RegExp('^' + count + '$') }).waitFor();
    assert.equal(await tab.getAttribute('aria-description'),
      count + (count === 1 ? ' unresolved discussion' : ' unresolved discussions'));
  }
}

async function selectTail(page, value, trailing = '') {
  await surface(page).focus();
  await page.keyboard.press('ControlOrMeta+End');
  for (const _ of trailing) await page.keyboard.press('ArrowLeft');
  for (const _ of value) await page.keyboard.press('Shift+ArrowLeft');
}

async function expectMarkers(page, quotes) {
  await page.waitForFunction(({ expected, webkitFallback }) => {
    const editor = document.querySelector('.blocks-surface');
    if (!editor) return false;
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(editor.id);
    const markers = [...entry?.annotationTargets?.values() ?? []].flat();
    const actual = markers.map(marker => marker.range.toString()).sort();
    const painted = CSS.highlights.get('ourdocs-annotation-markers-' + editor.id);
    // Several comments can refer to the same text.
    return JSON.stringify(actual) === JSON.stringify(expected) &&
      (painted?.size ?? 0) === (webkitFallback ? 0 : actual.length);
  }, { expected: quotes.toSorted(), webkitFallback: process.env.OURDOCS_BROWSER === 'webkit' });
}

async function underlineRows(page, locator, clip) {
  const png = clip
    ? await page.screenshot({ clip, scale: 'css' })
    : await locator.screenshot({ scale: 'css' });
  return page.evaluate(async base64 => {
    const image = new Image();
    image.src = 'data:image/png;base64,' + base64;
    await image.decode();
    const canvas = document.createElement('canvas');
    canvas.width = image.width;
    canvas.height = image.height;
    const context = canvas.getContext('2d');
    context.drawImage(image, 0, 0);
    const { data } = context.getImageData(0, 0, canvas.width, canvas.height);
    const rows = [];
    for (let y = 0; y < canvas.height; y++) {
      for (let x = 0; x < canvas.width; x++) {
        const offset = 4 * (y * canvas.width + x);
        if (Math.abs(data[offset] - 250) < 5 && Math.abs(data[offset + 1] - 211) < 5 &&
          Math.abs(data[offset + 2] - 85) < 5) {
          rows.push(y);
          break;
        }
      }
    }
    return rows;
  }, png.toString('base64'));
}

async function markerPoint(page, quote) {
  await surface(page).getByText(quote, { exact: false }).scrollIntoViewIfNeeded();
  return surface(page).evaluate((editor, quote) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(editor.id);
    for (const marker of [...entry.annotationTargets.values()].flat()) {
      if (marker.range.toString() !== quote) continue;
      const box = marker.range.getClientRects()[0];
      return { x: box.left + box.width / 2, y: box.top + box.height / 2 };
    }
    throw new Error('Missing marker for ' + quote);
  }, quote);
}

async function expectHighlight(page, expected) {
  await page.waitForFunction(has => {
    const editor = document.querySelector('.blocks-surface');
    return CSS.highlights.has('ourdocs-annotation-' + editor.id) === has;
  }, expected);
}

async function expectCodeQuoteVisible(page, quote) {
  await page.waitForFunction(text => {
    const editor = document.querySelector('.blocks-surface');
    const highlight = CSS.highlights.get('ourdocs-annotation-' + editor.id);
    const [target] = highlight ?? [];
    if (!target) return false;
    const range = document.createRange();
    range.setStart(target.startContainer, target.startOffset);
    range.setEnd(target.endContainer, target.endOffset);
    if (range.toString() !== text) return false;
    const code = range.startContainer.parentElement.closest('.blocks-code-block');
    const scrollport = code.closest('[data-code-scroll="true"]') ?? code;
    const pane = code.closest('[data-editor-scrollport]');
    const box = range.getBoundingClientRect();
    return [scrollport, pane].every(element => {
      const frame = element.getBoundingClientRect();
      const left = frame.left + element.clientLeft;
      const top = frame.top + element.clientTop;
      return box.left >= left - 1 && box.right <= left + element.clientWidth + 1 &&
        box.top >= top - 1 && box.bottom <= top + element.clientHeight + 1;
    });
  }, quote);
}

async function expectBodyRevision(page, previous) {
  for (let attempt = 0; attempt < 100; attempt++) {
    const { content } = await responseJson(await page.request.get(api));
    if (content.revision > previous) return;
    await delay(50);
  }
  assert.fail('The server did not acknowledge the body edit');
}

try {
  await start();
  const engine = process.env.OURDOCS_BROWSER === 'webkit' ? webkit : chromium;
  browser = await engine.launch({
    headless: true,
    ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  });
  const alice = await login('alice');
  const charlie = await login('charlie');
  const bob = await login('bob', {
    viewport: { width: 390, height: 844 }, deviceScaleFactor: 2,
    isMobile: true, hasTouch: true, colorScheme: 'dark',
  });
  assert.equal((await bob.request.get(comments)).status(), 404);
  assert.equal((await bob.request.get(anchors)).status(), 404);
  assert.equal((await bob.request.get(summary)).status(), 404);
  await alice.goto(url);
  await charlie.goto(url);
  await saved(alice);
  await saved(charlie);
  const initial = await responseJson(await alice.request.get(api));
  await open(alice);
  await open(charlie);
  await panel(charlie).getByText('No open comments.').waitFor();
  await expectUnresolvedCount(charlie, 0);
  assert.deepEqual(await responseJson(await alice.request.get(summary)), { anchors: [], unresolved_count: 0 });
  const emptyResolved = resolvedList(charlie);
  await emptyResolved.locator('summary').click();
  await emptyResolved.getByText('No resolved comments.').waitFor();
  assert.ok(await panel(charlie).evaluate(dialog => {
    const messages = Array.from(dialog.querySelectorAll('.comment-empty'), element => {
      const text = document.createRange();
      text.selectNodeContents(element);
      return text.getBoundingClientRect().left;
    });
    return messages.length === 2 && Math.abs(messages[0] - messages[1]) < 0.5;
  }), 'The open and resolved comment empty states share a text edge');
  if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
    await charlie.screenshot({ path: join(directory, 'comments-empty.png') });
  }
  await emptyResolved.locator('summary').click();
  assert.equal(await panel(alice).evaluate(dialog => dialog.matches(':modal')), false);
  assert.equal(await resolvedList(alice).evaluate(element => element.open), false);
  const panelWidth = (await panel(alice).boundingBox()).width;
  await alice.setViewportSize({ width: 1100, height: 920 });
  assert.equal((await panel(alice).boundingBox()).width, panelWidth);
  await alice.setViewportSize({ width: 1420, height: 920 });
  await panel(alice).getByRole('button', { name: 'New comment' }).click();
  const draft = panel(alice).getByRole('textbox', { name: 'Comment', exact: true });
  await draft.fill('Can we review this together? @charlie @charlie');
  const lostRequests = [];
  await alice.route('**' + comments, async route => {
    if (route.request().method() !== 'POST') return route.continue();
    lostRequests.push(route.request().postDataJSON());
    const response = await route.fetch();
    assert.equal(response.status(), 201);
    await route.fulfill({ status: 503, json: { error: 'server' } });
  });
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  await panel(alice).getByRole('alert').getByText('Couldn’t save your change. Try again.').waitFor();
  assert.equal(await draft.inputValue(), 'Can we review this together? @charlie @charlie');
  await alice.unroute('**' + comments);
  await panel(alice).getByRole('button', { name: 'All comments' }).click();
  await panel(alice).getByRole('button', { name: /Can we review this together/ }).waitFor();
  await panel(alice).getByRole('button', { name: 'Continue draft' }).click();
  assert.equal(await draft.inputValue(), 'Can we review this together? @charlie @charlie');
  const posted = alice.waitForResponse(r => new URL(r.url()).pathname === comments && r.request().method() === 'POST');
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  const successful = await posted;
  assert.equal(successful.request().postDataJSON().request_id, lostRequests[0].request_id);
  const { id: thread } = await responseJson(successful, 201);
  await panel(alice).getByText('Can we review this together? @charlie @charlie', { exact: true }).waitFor();
  const list = await responseJson(await alice.request.get(comments));
  assert.equal(list.threads.length, 1, 'retry after a lost response creates one thread');
  await expectUnresolvedCount(alice, 1);
  assert.deepEqual(await responseJson(await alice.request.get(summary)), { anchors: [], unresolved_count: 1 });
  await panel(charlie).getByRole('button', { name: /Can we review this together/ }).waitFor();
  await expectUnresolvedCount(charlie, 1);
  const commentRow = panel(charlie).locator('[data-comment-thread="' + thread + '"]');
  const commentDate = commentRow.locator('time');
  assert.equal(await commentDate.textContent(), 'Just now');
  const timestamp = await commentDate.getAttribute('datetime');
  assert.equal(timestamp, list.threads[0].root.created_at);
  const absolute = await commentDate.evaluate(element => new Intl.DateTimeFormat(document.documentElement.lang, {
    dateStyle: 'medium', timeStyle: 'long',
  }).format(new Date(element.dateTime)));
  await commentDate.hover();
  await charlie.locator('[data-ui-tooltip]:visible').getByText(absolute, { exact: true }).waitFor();
  const charlieInbox = await responseJson(await charlie.request.get(commentInbox));
  assert.deepEqual(charlieInbox.items.map(item => [item.thread_id, item.comment_kind]), [[thread, 'mention']]);
  assert.deepEqual(await responseJson(await charlie.request.get(notifications)), { items: [], unread: 0 });
  assert.deepEqual(await responseJson(await charlie.request.get(notifications + '?summary=1')), { items: [], unread: 0 });
  assert.equal((await charlie.request.post(notifications + '/read', {
    headers, data: { id: charlieInbox.items[0].id },
  })).status(), 400, 'the legacy API rejects a comment notification ID');
  assert.equal((await charlie.request.post(notifications + '/read', { headers, data: { all: true } })).status(), 204);
  const optedInSummary = await responseJson(await charlie.request.get(commentInbox + '&summary=1'));
  assert.equal(optedInSummary.unread, 1, 'legacy Mark all as read leaves comment events unread');
  await charlie.locator('#notification-bell').click();
  await charlie.getByRole('link', { name: /Alice Lin mentioned you in a comment/ }).click();
  await charlie.waitForURL('**#comment-' + thread);
  const reply = panel(charlie).getByRole('textbox', { name: 'Reply' });
  await reply.fill('Reviewed. Looks good to me.');
  await panel(charlie).getByRole('button', { name: 'All comments' }).click();
  await panel(charlie).getByRole('button', { name: /Can we review this together/ }).click();
  assert.equal(await reply.inputValue(), 'Reviewed. Looks good to me.');
  await panel(charlie).getByRole('button', { name: 'Reply', exact: true }).click();
  await panel(alice).getByText('Reviewed. Looks good to me.').waitFor();
  await expectUnresolvedCount(alice, 1);
  assert.equal((await responseJson(await alice.request.get(summary))).unresolved_count, 1);
  const aliceInbox = await responseJson(await alice.request.get(commentInbox));
  assert.deepEqual(aliceInbox.items.map(item => [item.thread_id, item.comment_kind]), [[thread, 'reply']]);
  const afterComments = await responseJson(await alice.request.get(api));
  assert.equal(afterComments.content.revision, initial.content.revision);
  await panel(alice).getByRole('button', { name: 'Resolve', exact: true }).click();
  await panel(alice).getByRole('button', { name: 'Reopen', exact: true }).waitFor();
  await expectUnresolvedCount(alice, 0);
  await panel(alice).getByRole('button', { name: 'All comments' }).click();
  await panel(alice).getByText('No open comments.').waitFor();
  const resolvedSummary = resolvedList(alice).locator('summary');
  const resolvedThread = resolvedList(alice).locator('[data-comment-thread="' + thread + '"]');
  assert.equal(await resolvedSummary.innerText(), 'Resolved comments');
  assert.equal(await resolvedList(alice).evaluate(element => element.open), false);
  assert.equal(await resolvedThread.isVisible(), false);
  await resolvedSummary.press('Enter');
  await resolvedThread.waitFor({ state: 'visible' });
  await resolvedSummary.press('Space');
  await resolvedThread.waitFor({ state: 'hidden' });
  await resolvedSummary.click();
  await resolvedThread.click();
  await panel(alice).getByRole('button', { name: 'Reopen', exact: true }).click();
  await panel(alice).getByRole('button', { name: 'Resolve', exact: true }).waitFor();
  await expectUnresolvedCount(alice, 1);
  const aliceReply = panel(alice).getByRole('textbox', { name: 'Reply', exact: true });
  const unsentReply = 'I will add a second pass.';
  await aliceReply.fill(unsentReply);
  await panel(alice).getByRole('button', { name: 'Close comments' }).click();
  await panel(alice).waitFor({ state: 'hidden' });

  const anchorText = 'A durable audit trail 审计记录';
  const secondQuote = 'Review cadence';
  await surface(alice).focus();
  await alice.keyboard.press('ControlOrMeta+End');
  await alice.keyboard.press('Enter');
  await alice.keyboard.insertText(secondQuote + '. ' + anchorText);
  await selectTail(alice, anchorText);
  await alice.getByRole('button', { name: 'Comment on selection' }).waitFor();
  await alice.keyboard.press('ControlOrMeta+Alt+m');
  await panel(alice).getByText(anchorText, { exact: true }).waitFor();
  await saved(alice);
  await expectHighlight(alice, true);
  const annotationCalls = await draft.evaluate(async (input, text) => {
    const bridge = document[Symbol.for('ourdocs.blocks.input.v1')];
    const annotate = bridge.annotate;
    let calls = 0;
    bridge.annotate = (...args) => {
      calls++;
      return annotate(...args);
    };
    try {
      input.value = text;
      input.dispatchEvent(new Event('input', { bubbles: true }));
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      return calls;
    } finally {
      bridge.annotate = annotate;
    }
  }, 'Can we document the retention policy?');
  assert.equal(annotationCalls, 0, 'typing in a comment does not update the document annotation');
  assert.equal(await draft.inputValue(), 'Can we document the retention policy?');
  await panel(alice).getByRole('button', { name: 'All comments' }).click();
  await resolvedList(alice).getByText('No resolved comments.').waitFor();
  await openRows(alice).filter({ hasText: 'Can we review this together?' }).click();
  assert.equal(await aliceReply.inputValue(), unsentReply, 'a different composer leaves the reply draft intact');
  await panel(alice).getByRole('button', { name: 'All comments' }).click();
  await panel(alice).getByRole('button', { name: 'Continue draft' }).click();
  assert.equal(await draft.inputValue(), 'Can we document the retention policy?');
  await panel(alice).getByText(anchorText, { exact: true }).waitFor();
  const rangePosted = alice.waitForResponse(r => new URL(r.url()).pathname === comments && r.request().method() === 'POST');
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  const { id: anchored } = await responseJson(await rangePosted, 201);
  const detail = await responseJson(await alice.request.get(comments + '/' + anchored));
  assert.equal(detail.thread.quote, anchorText);
  assert.ok(detail.thread.target.anchor && detail.thread.target.focus);
  assert.equal(await aliceReply.inputValue(), '', 'a second thread has its own reply draft');
  await expectMarkers(alice, [anchorText]);
  const expectedAnchors = [{
    id: anchored, target: detail.thread.target, document_revision: detail.thread.document_revision,
  }];
  assert.deepEqual(await responseJson(await alice.request.get(anchors)), expectedAnchors);
  assert.deepEqual(await responseJson(await alice.request.get(summary)), { anchors: expectedAnchors, unresolved_count: 2 });
  await expectUnresolvedCount(alice, 2);

  await selectTail(alice, secondQuote, '. ' + anchorText);
  await alice.keyboard.press('ControlOrMeta+Alt+m');
  await panel(alice).getByText(secondQuote, { exact: true }).waitFor();
  await draft.fill('Check this schedule with the team.');
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  await panel(alice).getByText('Check this schedule with the team.', { exact: true }).waitFor();
  await expectMarkers(alice, [anchorText, secondQuote]);
  await panel(alice).getByRole('button', { name: 'Close comments' }).click();
  await panel(alice).waitFor({ state: 'hidden' });
  await expectMarkers(alice, [anchorText, secondQuote]);
  await expectHighlight(alice, false);
  const markedParagraph = surface(alice).locator('p[data-block-id]').filter({ hasText: anchorText });
  if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
    await markedParagraph.screenshot({ path: join(directory, 'comments-markers.png') });
  }
  assert.ok((await underlineRows(alice, markedParagraph)).length > 0,
    'Closed-panel comment underlines paint in yellow');

  const point = await markerPoint(alice, anchorText);
  await alice.mouse.move(point.x, point.y);
  assert.equal(await surface(alice).evaluate(element => getComputedStyle(element).cursor), 'pointer');
  await alice.mouse.down();
  await alice.mouse.move(point.x + 24, point.y, { steps: 3 });
  await alice.mouse.up();
  assert.equal(await panel(alice).isVisible(), false, 'dragging across a marker selects text');
  await alice.mouse.click(point.x, point.y);
  await panel(alice).getByText('Can we document the retention policy?', { exact: true }).waitFor();
  await expectHighlight(alice, true);
  assert.ok(await surface(alice).evaluate(element => element === document.activeElement));
  await markedParagraph.evaluate(block => block.style.maxInlineSize = '110px');
  try {
    const rows = await underlineRows(alice, markedParagraph);
    assert.ok(rows.some((row, index) => row - rows[index - 1] > 10),
      'The native underline paints on multiple lines of the wrapped range');
    if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
      await markedParagraph.screenshot({ path: join(directory, 'comments-wrapped-highlight.png') });
    }
  } finally {
    await markedParagraph.evaluate(block => block.style.removeProperty('max-inline-size'));
  }
  await expectMarkers(alice, [anchorText, secondQuote]);
  await panel(alice).getByRole('button', { name: 'All comments' }).click();
  await expectHighlight(alice, false);
  await expectMarkers(alice, [anchorText, secondQuote]);
  await panel(alice).getByRole('button', { name: /Can we document the retention policy/ }).press('Enter');
  await expectHighlight(alice, true);

  await panel(charlie).getByRole('button', { name: 'Close comments' }).click();
  await expectMarkers(charlie, [anchorText, secondQuote]);
  await panel(alice).getByRole('button', { name: 'Resolve', exact: true }).click();
  await panel(alice).getByRole('button', { name: 'Reopen', exact: true }).waitFor();
  await expectHighlight(alice, false);
  await expectMarkers(alice, [secondQuote]);
  await expectMarkers(charlie, [secondQuote]);
  assert.ok((await responseJson(await alice.request.get(anchors))).every(item => item.id !== anchored));
  await panel(alice).getByRole('button', { name: 'View in document' }).click();
  await expectHighlight(alice, true);
  await panel(alice).getByRole('button', { name: 'Close comments' }).click();
  await expectHighlight(alice, false);
  await open(alice);
  const reopen = panel(alice).getByRole('button', { name: 'Reopen', exact: true });
  await reopen.waitFor();
  await expectHighlight(alice, false);
  await reopen.click();
  await expectMarkers(alice, [anchorText, secondQuote]);
  await expectMarkers(charlie, [anchorText, secondQuote]);
  await expectHighlight(alice, true);
  if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
    await alice.screenshot({ path: join(directory, 'comments-desktop.png') });
  }

  const sidebarDocument = alice.locator('.sidebar-document-row[data-sort-id="welcome"]');
  await sidebarDocument.hover();
  await sidebarDocument.locator('.document-more').click();
  await alice.getByRole('button', { name: 'Move to trash', exact: true }).click();
  const trashConfirmation = alice.locator('#document-trash-confirm');
  await trashConfirmation.waitFor();
  await alice.setViewportSize({ width: 390, height: 844 });
  await alice.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  assert.equal(await alice.locator('.comments-dialog:modal').count(), 0);
  const cancelTrash = trashConfirmation.getByRole('button', { name: 'Cancel', exact: true });
  assert.ok(await cancelTrash.evaluate(button => document.activeElement === button));
  await alice.keyboard.press('Escape');
  await trashConfirmation.waitFor({ state: 'hidden' });
  await alice.locator('.comments-dialog:modal').waitFor();
  await alice.setViewportSize({ width: 1420, height: 920 });
  await alice.locator('.comments-dialog[open]:not(:modal)').waitFor();

  const { token } = await responseJson(await alice.request.post(api + '/shares', { headers, data: { role: 'viewer' } }), 201);
  await responseJson(await bob.request.post('/api/document-shares/claim', { headers, data: { token } }));
  await bob.goto(url);
  await expectMarkers(bob, [anchorText, secondQuote]);
  await expectHighlight(bob, false);
  const touch = await markerPoint(bob, anchorText);
  await bob.touchscreen.tap(touch.x, touch.y);
  await panel(bob).getByText('Can we document the retention policy?').waitFor();
  assert.equal(await panel(bob).evaluate(dialog => dialog.matches(':modal')), true);
  await expectUnresolvedCount(bob, 3);
  assert.equal(await panel(bob).getByRole('textbox').count(), 0);
  assert.equal(await panel(bob).getByRole('button', { name: 'Resolve', exact: true }).count(), 0);
  assert.equal((await bob.request.post(comments, { headers, data: { text: 'no', request_id: 'c'.repeat(32) } })).status(), 403);
  assert.equal((await bob.request.put(comments + '/' + anchored, { headers, data: { resolved: true } })).status(), 403);
  assert.equal((await alice.request.get('/api/documents/product-notes/comments/' + anchored)).status(), 404);
  assert.equal((await panel(bob).boundingBox()).width <= 390, true);
  if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
    await bob.screenshot({ path: join(directory, 'comments-mobile.png') });
  }
  await panel(bob).getByRole('button', { name: 'View in document' }).click();
  await panel(bob).waitFor({ state: 'hidden' });
  await expectHighlight(bob, true);
  await open(bob);
  await panel(bob).waitFor();
  await panel(bob).getByRole('button', { name: 'Close comments', exact: true }).focus();
  await bob.setViewportSize({ width: 1420, height: 920 });
  await bob.waitForFunction(() => document.querySelector('.comments-dialog[open]:not(:modal)'));
  assert.ok(await panel(bob).getByRole('button', { name: 'Close comments', exact: true })
    .evaluate(button => document.activeElement === button));
  await bob.setViewportSize({ width: 390, height: 844 });
  await bob.waitForFunction(() => document.querySelector('.comments-dialog:modal'));
  await bob.keyboard.press('Escape');
  await panel(bob).waitFor({ state: 'hidden' });
  await bob.waitForFunction(() => {
    const trigger = document.querySelector('.comments-trigger');
    return document.activeElement?.id === 'reader-actions-trigger' && trigger.getAttribute('aria-expanded') === 'false';
  });

  await selectTail(alice, anchorText);
  await alice.keyboard.press('Backspace');
  await expectBodyRevision(alice, detail.thread.document_revision);
  await saved(alice);
  await panel(alice).getByText('The original text can no longer be located.').waitFor();
  await expectHighlight(alice, false);
  await expectMarkers(alice, [secondQuote]);
  const remainingAnchor = (await responseJson(await alice.request.get(anchors)))
    .find(item => item.id !== anchored).target;
  const stale = await alice.request.post(comments, {
    headers, data: { request_id: 'd'.repeat(32), text: 'Stale selection', target: detail.thread.target },
  });
  assert.equal((await responseJson(stale, 400)).error, 'account.invalid.commentAnchor');

  await panel(alice).getByRole('button', { name: 'Close comments' }).click();
  await surface(alice).focus();
  await alice.keyboard.press('ControlOrMeta+End');
  await alice.keyboard.press('Enter');
  await alice.keyboard.type('/code');
  await alice.locator('[data-command-id="code-block"]').click();
  const code = surface(alice).locator('.blocks-code-block');
  await code.waitFor();
  const codeQuote = 'COMMENT_TARGET';
  await alice.keyboard.insertText('x'.repeat(240) + ' ' + codeQuote);
  await selectTail(alice, codeQuote);
  await alice.keyboard.press('ControlOrMeta+Alt+m');
  await panel(alice).getByText(codeQuote, { exact: true }).waitFor();
  await draft.fill('Explain the value at the end of the line.');
  const codePosted = alice.waitForResponse(r => new URL(r.url()).pathname === comments && r.request().method() === 'POST');
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  const { id: codeThread } = await responseJson(await codePosted, 201);
  const jump = panel(alice).getByRole('button', { name: 'View in document' });
  await jump.waitFor();
  await expectCodeQuoteVisible(alice, codeQuote);
  await code.evaluate(element => {
    const port = element.closest('[data-code-scroll="true"]') ?? element;
    port.scrollLeft = 0;
  });
  assert.deepEqual(await underlineRows(alice, code), [], 'The code scrollport clips offscreen comment decoration');
  await jump.click();
  await expectCodeQuoteVisible(alice, codeQuote);
  assert.ok((await underlineRows(alice, code)).length > 0, 'The code underline paints after scrolling to the quote');

  const heldReply = Promise.withResolvers();
  const codeReplyPath = comments + '/' + codeThread + '/replies';
  await alice.route('**' + codeReplyPath, async route => {
    await heldReply.promise;
    await route.continue();
  }, { times: 1 });
  const sending = alice.waitForRequest(r => new URL(r.url()).pathname === codeReplyPath);
  try {
    await aliceReply.fill('This is the identifier from the specification.');
    await panel(alice).getByRole('button', { name: 'Reply', exact: true }).click();
    await sending;
    await alice.locator('#notification-bell').click();
    await alice.locator('#notification-inbox').locator('a[href$="#comment-' + thread + '"]').click();
    await alice.waitForURL('**#comment-' + thread);
  } finally {
    heldReply.resolve();
  }
  await panel(alice).getByText('Reviewed. Looks good to me.').waitFor();
  assert.equal(await aliceReply.inputValue(), unsentReply, 'publishing the new comment leaves a reply draft in another thread');
  const sentReply = alice.waitForResponse(r => new URL(r.url()).pathname === comments + '/' + thread + '/replies');
  await panel(alice).getByRole('button', { name: 'Reply', exact: true }).click();
  await responseJson(await sentReply, 201);
  await panel(alice).getByText(unsentReply, { exact: true }).waitFor();
  assert.equal(await aliceReply.inputValue(), '');

  const openPage = await responseJson(await alice.request.get(comments));
  for (let index = openPage.threads.length; index < 25; index++) {
    const request_id = (index + 256).toString(16).padStart(32, '0');
    await responseJson(await alice.request.post(comments, {
      headers, data: { request_id, text: 'Pagination comment ' + index, target: remainingAnchor },
    }), 201);
  }
  assert.ok((await responseJson(await alice.request.get(anchors))).length > 20);
  await expectMarkers(alice, [secondQuote, codeQuote, ...Array(25 - openPage.threads.length).fill(secondQuote)]);
  await expectUnresolvedCount(alice, 25);
  for (const item of (await responseJson(await alice.request.get(comments))).threads.slice(0, 4)) {
    assert.equal((await charlie.request.put(comments + '/' + item.id, {
      headers, data: { resolved: true },
    })).status(), 204);
  }
  await panel(alice).getByRole('button', { name: 'All comments' }).click();
  await panel(alice).getByRole('button', { name: 'Older', exact: true }).click();
  await openRows(alice).filter({ hasText: 'Can we review this together?' }).waitFor();
  assert.equal(await openRows(alice).count(), 1);
  assert.equal((await charlie.request.put(comments + '/' + thread, {
    headers, data: { resolved: true },
  })).status(), 204);
  await panel(alice).getByText('No comments on this page.', { exact: true }).waitFor();
  await panel(alice).getByRole('button', { name: 'Back to newest' }).click();
  await panel(alice).locator('.comments-body > .comment-list [data-comment-thread="' + codeThread + '"]').waitFor();
  assert.equal(await openRows(alice).count(), 20);
  assert.deepEqual(await openRows(alice).evaluateAll(rows => [
    getComputedStyle(rows[0].closest('li')).borderBlockEndWidth,
    getComputedStyle(rows.at(-1).closest('li')).borderBlockEndWidth,
    getComputedStyle(document.querySelector('.comment-resolved')).borderBlockStartWidth,
  ]), ['1px', '0px', '1px'], 'Only the disclosure separator follows the last open comment');
  const resolvedThreadRow = resolvedList(alice).locator('[data-comment-thread="' + thread + '"]');
  await resolvedThreadRow.waitFor();
  assert.equal(await openRows(alice).count(), 20, 'Resolved threads appear below the open list without replacing it');
  await expectUnresolvedCount(alice, 20);
  await charlie.goto(url);
  await saved(charlie);
  await open(charlie);
  const timestampView = openRows(charlie).first().locator('time');
  const timestampValue = await timestampView.getAttribute('datetime');
  await charlie.clock.setFixedTime(new Date(Date.parse(timestampValue) + 5 * 60_000 + 30_000));
  await timestampView.getByText('5 minutes ago', { exact: true }).waitFor();
  if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
    await resolvedSummary.scrollIntoViewIfNeeded();
    await alice.screenshot({ path: join(directory, 'comments-resolved.png') });
  }

  await stopChildServer(server);
  await start();
  await alice.goto(url + '#comment-' + anchored);
  await panel(alice).getByText(anchorText, { exact: true }).waitFor();
  await panel(alice).getByText('The original text can no longer be located.').waitFor();
  assert.equal((await alice.request.delete(api + '/shares/people/bob', { headers })).status(), 204);
  assert.equal((await bob.request.get(comments)).status(), 404);
  assert.equal((await bob.request.get(anchors)).status(), 404);
  assert.equal((await bob.request.get(summary)).status(), 404);
  assert.equal((await bob.request.get(comments + '/' + anchored)).status(), 404);
  assert.equal((await alice.request.delete(api, { headers })).status(), 204);
  assert.equal((await charlie.request.get(comments)).status(), 404);
  assert.deepEqual(await responseJson(await alice.request.get(commentInbox)), { items: [], unread: 0 });
  await responseJson(await alice.request.post(api + '/restore', { headers }));
  assert.equal((await responseJson(await alice.request.get(comments + '/' + anchored))).thread.id, anchored);

  await alice.goto(url);
  await saved(alice);
  await surface(alice).locator(':scope > p[data-block-id]').first().click();
  await alice.keyboard.press('Home');
  const tableQuote = 'Tail 审计记录';
  await surface(alice).evaluate((editor, quote) => {
    const data = new DataTransfer();
    data.setData('text/html', '<table><colgroup><col data-ourdocs-column-width="960"><col data-ourdocs-column-width="120"></colgroup>' +
      '<tr><td>First column</td><td>' + quote + '</td></tr></table><p>After table</p>');
    editor.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
  }, tableQuote);
  const tableText = surface(alice).getByText(tableQuote, { exact: true });
  const tablePort = surface(alice).locator('.blocks-table-scroller').filter({ hasText: tableQuote });
  await tableText.scrollIntoViewIfNeeded();
  await tablePort.evaluate(port => { port.scrollLeft = port.scrollWidth; });
  const { start: selectionStart, end: selectionEnd } = await tableText.evaluate(block => {
    const range = document.createRange();
    range.selectNodeContents(block);
    const rows = [...range.getClientRects()];
    const first = rows[0], last = rows.at(-1);
    return {
      start: { x: first.left + 0.5, y: first.top + first.height / 2 },
      end: { x: last.right - 0.5, y: last.top + last.height / 2 },
    };
  });
  await alice.mouse.move(selectionStart.x, selectionStart.y);
  await alice.mouse.down();
  await alice.mouse.move(selectionEnd.x, selectionEnd.y, { steps: 5 });
  await alice.mouse.up();
  assert.equal(await surface(alice).evaluate(editor => {
    const { anchor, focus, text } = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(editor.id).state;
    return text.slice(Math.min(anchor, focus), Math.max(anchor, focus));
  }), tableQuote, 'The selection covers the complete table quote across visual lines');
  await alice.keyboard.press('ControlOrMeta+Alt+m');
  await panel(alice).getByText(tableQuote, { exact: true }).waitFor();
  await expectHighlight(alice, true);
  await alice.waitForFunction(() => {
    const main = document.querySelector('#workspace-main');
    const dialog = main.querySelector('.comments-dialog[open]');
    if (!dialog || getComputedStyle(main).getPropertyValue('--document-panel-space').trim() !== '1') return false;
    const frame = dialog.getBoundingClientRect();
    return Math.abs(document.documentElement.clientWidth - frame.right) < 1 &&
      Math.abs(main.getBoundingClientRect().right - frame.left) < 1;
  });
  await tablePort.scrollIntoViewIfNeeded();
  const tableScroll = await tablePort.evaluate(port => {
    port.scrollLeft = port.scrollWidth;
    return port.scrollLeft;
  });
  assert.ok(tableScroll > 0, 'The quoted cell requires horizontal scrolling');
  const tableClip = await tablePort.boundingBox();
  assert.ok(tableClip, 'The table scrollport is visible');
  if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
    await alice.screenshot({ clip: tableClip, path: join(directory, 'comments-table-highlight.png') });
  }
  assert.ok((await underlineRows(alice, tablePort, tableClip)).length > 0,
    'Comment underlines are painted inside the table scrollport');
  await tablePort.evaluate(port => { port.scrollLeft = 0; });
  assert.deepEqual(await underlineRows(alice, tablePort, tableClip), [], 'Horizontal table scrolling clips the underline');
  await tablePort.evaluate((port, left) => { port.scrollLeft = left; }, tableScroll);
  assert.ok((await underlineRows(alice, tablePort, tableClip)).length > 0,
    'The comment underline reappears when its table cell scrolls back into view');

  await tableText.evaluate(block => {
    const underlined = document.createElement('span');
    underlined.className = 'blocks-underline';
    underlined.append(block.firstChild);
    block.append(underlined);
  });
  const commentLine = alice.locator('.blocks-annotation-lines[data-visible] .blocks-annotation-line');
  await commentLine.last().waitFor();
  assert.ok((await underlineRows(alice, tablePort, tableClip)).length > 0,
    'The in-cell comment underline remains visible over existing underline formatting');

  assert.deepEqual(errors, []);
  console.log('Document comments passed. Evidence:', directory);
} finally {
  try {
    if (browser) await closeBrowser(browser);
  } finally {
    if (server) await stopChildServer(server);
  }
}
