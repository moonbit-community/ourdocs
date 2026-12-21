import { writeEditorCss } from './editor-css.mjs';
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
await writeEditorCss(root, assets);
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
const surface = page => page.locator('.document-editing .blocks-surface');
const panel = page => page.getByRole('dialog', { name: 'Comments', exact: true });
const composerField = (scope, name) => scope.getByRole('textbox', { name, exact: true }).and(scope.locator('[data-comment-focus=input]'));
const messages = page => panel(page).locator('.comment-message-text');
const trigger = page => page.locator('.document-panel-triggers').getByRole('button', { name: 'Comments', exact: true });
const resolvedList = page => panel(page).locator('.comment-resolved');
const openRows = page => panel(page).locator('.comments-body > .comment-list > [data-comment-on-page="true"]');
const card = (page, id) => panel(page).locator('[data-comment-thread="' + id + '"]:visible');
const cardHeading = (page, id) => card(page, id).locator('.comment-row');
const replyTrigger = (page, id) => card(page, id).locator('.comment-reply-trigger');
const cardAction = (page, id, name) => card(page, id).getByRole('button', { name, exact: true });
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
  page.on('pageerror', error => errors.push(error.stack ?? error.message));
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

const commentValue = field => field.evaluate(element => {
  const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
  return manager.entries.get(element.id)?.state.text ?? element.value;
});

async function fillComment(field, text) {
  const page = field.page();
  await field.focus();
  await page.waitForFunction(id => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id)?.element,
    await field.getAttribute('id'));
  await page.keyboard.press('ControlOrMeta+a');
  if (text) await page.keyboard.insertText(text);
  else await page.keyboard.press('Backspace');
  await page.waitForFunction(([id, text]) =>
    document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id)?.state.text === text,
  [await field.getAttribute('id'), text]);
}

const commentSelection = field => field.evaluate(element => {
  const { anchor, focus } = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
  return [anchor, focus];
});

async function chooseCommentMention(field, query, handle, key = true) {
  const page = field.page();
  const popup = page.locator('#' + await field.getAttribute('id') + '-mention-picker');
  await page.keyboard.insertText('@' + query);
  const option = popup.getByRole('option').filter({ hasText: '@' + handle });
  await option.waitFor();
  if (key) {
    await popup.and(page.locator('[data-positioned]')).waitFor();
    const optionId = await option.getAttribute('id');
    const count = await popup.getByRole('option').count();
    for (let index = 0; index < count && await field.getAttribute('aria-activedescendant') !== optionId; index++) {
      await page.keyboard.press('ArrowDown');
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    }
    assert.equal(await field.getAttribute('aria-activedescendant'), optionId);
    await page.keyboard.press('Enter');
  } else {
    await option.click();
  }
  await field.locator('.blocks-mention').filter({ hasText: '@' + handle }).waitFor();
  await popup.waitFor({ state: 'hidden' });
}

async function commentFieldAppearance(field) {
  await field.focus();
  return field.evaluate(input => {
    const style = getComputedStyle(input);
    return [style.padding, style.borderRadius, style.minBlockSize, style.outlineWidth, style.outlineOffset];
  });
}

async function expectHighlightedQuote(page, quote) {
  await page.waitForFunction(quote => {
    const editor = document.querySelector('.blocks-surface');
    const highlight = CSS.highlights.get('ourdocs-annotation-' + editor.id);
    return [...highlight ?? []].some(target => {
      const range = document.createRange();
      range.setStart(target.startContainer, target.startOffset);
      range.setEnd(target.endContainer, target.endOffset);
      return range.toString() === quote;
    });
  }, quote);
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
  await panel(alice).waitFor();
  await alice.reload();
  await panel(alice).waitFor();
  await panel(alice).getByRole('button', { name: 'Outline', exact: true }).click();
  const outlinePanel = alice.getByRole('dialog', { name: 'Document outline', exact: true });
  await outlinePanel.waitFor();
  await alice.reload();
  await outlinePanel.waitFor();
  await outlinePanel.getByRole('button', { name: 'Close document outline', exact: true }).click();
  await outlinePanel.waitFor({ state: 'hidden' });
  await alice.reload();
  await trigger(alice).and(alice.locator('[aria-expanded="false"]')).waitFor();
  await open(alice);
  await open(charlie);
  await panel(charlie).getByText('No open comments.').waitFor();
  const panelSizing = await panel(charlie).locator('.comments-body').evaluate(body => {
    const scrollbarStyle = document.createElement('style');
    scrollbarStyle.textContent = '.comments-body::-webkit-scrollbar { width: 16px; }';
    document.head.append(scrollbarStyle);
    const width = body.clientWidth;
    const bounds = body.getBoundingClientRect();
    const content = body.querySelector('.comment-empty').getBoundingClientRect();
    const extra = document.createElement('div');
    extra.style.blockSize = '100vh';
    body.append(extra);
    const result = [
      getComputedStyle(body).scrollbarGutter,
      getComputedStyle(body).paddingInline,
      body.scrollHeight > body.clientHeight,
      body.clientWidth - width,
      Math.abs((content.left - bounds.left) - (bounds.right - content.right)),
    ];
    extra.remove();
    scrollbarStyle.remove();
    return result;
  });
  assert.deepEqual(panelSizing, ['stable both-edges', '10px', true, 0, 0], 'Overflow keeps the panel width stable with compact, equal side spacing');
  await expectUnresolvedCount(charlie, 0);
  assert.deepEqual(await responseJson(await alice.request.get(summary)), { anchors: [], unresolved_count: 0, resolved_count: 0, activity: {} });
  assert.equal(await resolvedList(charlie).count(), 0, 'Documents without resolved comments omit the disclosure');
  if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
    await charlie.screenshot({ path: join(directory, 'comments-empty.png') });
  }
  assert.equal(await panel(alice).evaluate(dialog => dialog.matches(':modal')), false);
  assert.equal(await resolvedList(alice).count(), 0);
  const panelWidth = (await panel(alice).boundingBox()).width;
  await alice.setViewportSize({ width: 1100, height: 920 });
  assert.ok(Math.abs((await panel(alice).boundingBox()).width - panelWidth) < 0.5);
  await alice.setViewportSize({ width: 1420, height: 920 });
  const newComment = panel(alice).locator('.comment-new-card');
  assert.equal(await newComment.getAttribute('data-comment-active'), 'false');
  await newComment.getByRole('button', { name: 'New comment' }).click();
  const draft = composerField(newComment, 'Comment');
  await draft.waitFor();
  assert.equal(await newComment.getAttribute('data-comment-active'), 'true');
  assert.equal(await draft.evaluate(input => input.closest('.comment-new-card') === input.closest('.comments-body').lastElementChild), true);
  const newFieldAppearance = await commentFieldAppearance(draft);
  assert.deepEqual(newFieldAppearance.slice(-2), ['1px', '-1px'], 'The new comment uses one thin inset focus ring');
  assert.equal(await panel(alice).getByText('Use @username to notify someone.').count(), 0);
  await fillComment(draft, 'Can we review this together? ');
  await chooseCommentMention(draft, 'charlie', 'charlie');
  const mention = draft.locator('.blocks-mention');
  const mentionId = await mention.getAttribute('data-mention-id');
  await alice.keyboard.press('ArrowLeft');
  const [, right] = await commentSelection(draft);
  await alice.keyboard.press('ArrowLeft');
  assert.deepEqual(await commentSelection(draft), [right - '@charlie'.length, right - '@charlie'.length]);
  await alice.keyboard.press('Shift+ArrowRight');
  assert.deepEqual(await commentSelection(draft), [right - '@charlie'.length, right]);
  await alice.keyboard.press('Backspace');
  await mention.waitFor({ state: 'detached' });
  assert.equal(await commentValue(draft), 'Can we review this together?  ');
  await alice.keyboard.press('ControlOrMeta+z');
  await mention.waitFor();
  assert.equal(await mention.getAttribute('data-mention-id'), mentionId);
  await alice.keyboard.press('ControlOrMeta+End');
  await alice.keyboard.insertText('@charlie');
  await draft.page().getByRole('option').filter({ hasText: '@charlie' }).waitFor();
  await alice.keyboard.press('Escape');
  assert.equal(await mention.count(), 1, 'typed handles stay editable text');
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
  assert.equal(await commentValue(draft), 'Can we review this together? @charlie @charlie');
  await alice.unroute('**' + comments);
  await newComment.getByRole('button', { name: 'Cancel', exact: true }).click();
  await newComment.getByRole('button', { name: 'Continue draft' }).waitFor();
  assert.equal(await newComment.getAttribute('data-comment-active'), 'false');
  await panel(alice).getByRole('button', { name: /Can we review this together/ }).waitFor();
  await panel(alice).getByRole('button', { name: 'Continue draft' }).click();
  assert.equal(await commentValue(draft), 'Can we review this together? @charlie @charlie');
  assert.equal(await mention.getAttribute('data-mention-id'), mentionId, 'the draft preserves the original atom');
  const posted = alice.waitForResponse(r => new URL(r.url()).pathname === comments && r.request().method() === 'POST');
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  const successful = await posted;
  assert.equal(successful.request().postDataJSON().request_id, lostRequests[0].request_id);
  const { id: thread } = await responseJson(successful, 201);
  await card(alice, thread).locator('.comment-message-text').waitFor();
  assert.deepEqual(await card(alice, thread).locator('.comment-mention').allTextContents(), ['@charlie', '@charlie']);
  const list = await responseJson(await alice.request.get(comments));
  assert.equal(list.threads.length, 1, 'retry after a lost response creates one thread');
  await expectUnresolvedCount(alice, 1);
  await trigger(alice).locator('.comment-unresolved-dot').waitFor();
  assert.equal(await trigger(alice).getAttribute('aria-description'), '1 unresolved discussion');
  assert.deepEqual(await responseJson(await alice.request.get(summary)), {
    anchors: [], unresolved_count: 1, resolved_count: 0,
    activity: { [thread]: { resolved: false, reply_count: 0 } },
  });
  await panel(charlie).getByRole('button', { name: /Can we review this together/ }).waitFor();
  await expectUnresolvedCount(charlie, 1);
  const commentRow = panel(charlie).locator('[data-comment-thread="' + thread + '"]');
  const profile = page => panel(page).locator('.comment-author-profile');
  const author = commentRow.locator('[data-comment-author]');
  const originalMessage = commentRow.locator('.comment-message').first();
  await charlie.mouse.move(0, 0);
  const idleMessage = await originalMessage.evaluate(message => getComputedStyle(message).backgroundColor);
  await author.locator('.presence-avatar').hover();
  await profile(charlie).getByText('@alice', { exact: true }).waitFor();
  assert.notEqual(await originalMessage.evaluate(message => getComputedStyle(message).backgroundColor), idleMessage);
  const avatar = await author.locator('.presence-avatar').boundingBox();
  const profileBox = await profile(charlie).boundingBox();
  assert.ok(Math.abs(profileBox.x - avatar.x) < 1, 'The profile aligns to the avatar');
  await author.locator('strong').hover();
  assert.equal(await profile(charlie).getByText('@alice', { exact: true }).isVisible(), true);
  assert.equal((await profile(charlie).boundingBox()).x, profileBox.x);
  assert.equal(await commentRow.getAttribute('data-comment-active'), 'false');
  await charlie.keyboard.press('Escape');
  await profile(charlie).waitFor({ state: 'hidden' });
  await panel(charlie).waitFor();
  const commentText = originalMessage.locator('.comment-message-text');
  const dragCommentText = async (messageText, length) => {
    await messageText.scrollIntoViewIfNeeded();
    const textBox = await messageText.evaluate((text, length) => {
      const range = document.createRange();
      range.setStart(text.firstChild, 0);
      range.setEnd(text.firstChild, length);
      const box = range.getBoundingClientRect();
      return { start: box.left + 1, end: box.right - 1, y: box.top + box.height / 2 };
    }, length);
    await charlie.mouse.move(textBox.start, textBox.y);
    await charlie.mouse.down();
    await charlie.mouse.move(textBox.end, textBox.y, { steps: 6 });
    await charlie.mouse.up();
    return charlie.evaluate(() => getSelection().toString());
  };
  assert.equal(await commentText.evaluate(text => getComputedStyle(text).cursor), 'pointer');
  assert.equal(await commentText.evaluate(text => getComputedStyle(text.closest('.comment-row')).userSelect), 'none');
  await commentText.click();
  const commentHeading = cardHeading(charlie, thread);
  await commentHeading.and(charlie.locator('[aria-current="true"]')).waitFor();
  assert.equal(await commentText.evaluate(text => getComputedStyle(text).cursor), 'text');
  assert.match(await dragCommentText(commentText, 13), /Can we review/);
  await card(charlie, thread).and(charlie.locator('[data-comment-active="false"]')).waitFor();
  await commentHeading.and(charlie.locator('[aria-expanded="false"]')).waitFor();
  await commentHeading.press('Enter');
  await commentHeading.and(charlie.locator('[aria-expanded="true"]')).waitFor();
  const commentDate = commentRow.locator('time');
  assert.equal(await commentDate.textContent(), 'Just now');
  const timestamp = await commentDate.getAttribute('datetime');
  assert.equal(timestamp, list.threads[0].root.created_at);
  const absolute = await commentDate.evaluate(element => new Intl.DateTimeFormat(document.documentElement.lang, {
    dateStyle: 'medium', timeStyle: 'long',
  }).format(new Date(element.dateTime)));
  await commentDate.hover();
  await charlie.locator('[data-ui-tooltip]:visible').getByText(absolute, { exact: true }).waitFor();
  await charlie.mouse.move(0, 0);
  await commentHeading.focus();
  await charlie.keyboard.press('Tab');
  if (process.env.OURDOCS_BROWSER === 'webkit' && process.platform === 'darwin' &&
      !await commentDate.evaluate(element => document.activeElement === element)) {
    await commentHeading.focus();
    await charlie.keyboard.press('Alt+Tab');
  }
  assert.ok(await commentDate.evaluate(element => document.activeElement === element));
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
  const reply = composerField(panel(charlie), 'Reply');
  await reply.waitFor();
  const replyActions = card(charlie, thread).locator('.comment-compose-actions');
  assert.deepEqual(await replyActions.getByRole('button').allTextContents(), ['Resolve', 'Cancel', 'Send']);
  await fillComment(reply, 'Reviewed. Looks good to me.');
  assert.deepEqual(await commentFieldAppearance(reply), newFieldAppearance, 'New comment and reply inputs share the same appearance');
  assert.deepEqual(await replyActions.getByRole('button').allTextContents(), ['Reply and resolve', 'Cancel', 'Send']);
  const actionCenters = await replyActions.getByRole('button').evaluateAll(buttons => buttons.map(button => {
    const box = button.getBoundingClientRect();
    return box.top + box.height / 2;
  }));
  assert.ok(Math.max(...actionCenters) - Math.min(...actionCenters) < 1, 'Reply actions share a row');
  assert.equal(await panel(charlie).getByText('Use @username to notify someone.').count(), 0);
  await surface(charlie).focus();
  await card(charlie, thread).and(charlie.locator('[data-comment-active="false"]')).waitFor();
  await reply.waitFor({ state: 'hidden' });
  await cardHeading(charlie, thread).click();
  await reply.waitFor();
  assert.equal(await commentValue(reply), 'Reviewed. Looks good to me.', 'Blur closes the active composer and preserves its draft');
  await cardAction(charlie, thread, 'Cancel').click();
  await replyTrigger(charlie, thread).click();
  assert.equal(await commentValue(reply), 'Reviewed. Looks good to me.');
  const listWithoutReply = await responseJson(await charlie.request.get(comments));
  const openCommentList = /\/comments\?resolved=0&before=0$/;
  await charlie.route(openCommentList, route => route.fulfill({ json: listWithoutReply }));
  try {
    await cardAction(charlie, thread, 'Send').click();
    await card(charlie, thread).getByText('Reviewed. Looks good to me.').waitFor();
    const replyMessage = card(charlie, thread).locator('.comment-messages .comment-message').first();
    await charlie.mouse.move(0, 0);
    const idleReply = await replyMessage.evaluate(message => getComputedStyle(message).backgroundColor);
    await replyMessage.locator('.comment-message-text').hover();
    assert.notEqual(await replyMessage.evaluate(message => getComputedStyle(message).backgroundColor), idleReply);
    await replyMessage.locator('[data-comment-author]').focus();
    await profile(charlie).getByText('@charlie', { exact: true }).waitFor();
    await charlie.keyboard.press('Escape');
    await profile(charlie).waitFor({ state: 'hidden' });
    await cardAction(charlie, thread, 'Cancel').click();
    await replyTrigger(charlie, thread).waitFor();
    const threadActions = card(charlie, thread).locator('.comment-thread-tools');
    assert.deepEqual(await threadActions.getByRole('button').allTextContents(), ['Resolve', 'Reply']);
    const layout = await card(charlie, thread).evaluate(card => {
      const resolve = card.querySelector('.comment-resolve');
      const actionStart = resolve.getBoundingClientRect().left + parseFloat(getComputedStyle(resolve).paddingInlineStart);
      const messages = [...card.querySelectorAll('.comment-message')];
      const aligned = messages.every(message => {
        const avatar = message.querySelector('.presence-avatar').getBoundingClientRect();
        const text = message.querySelector('.comment-message-text');
        const box = text.getBoundingClientRect();
        const author = message.querySelector('.comment-byline strong');
        const textStart = box.left + parseFloat(getComputedStyle(text).paddingInlineStart);
        return Math.abs(textStart - actionStart) < 1 && box.top >= avatar.bottom &&
          getComputedStyle(author).color !== getComputedStyle(text).color;
      });
      return {
        aligned,
        spacing: messages[1].getBoundingClientRect().top - messages[0].getBoundingClientRect().bottom,
        divider: getComputedStyle(card.querySelector('.comment-messages')).borderBlockStartWidth,
      };
    });
    assert.equal(layout.aligned, true, 'Comment text aligns with the left action below a muted author');
    assert.ok(layout.spacing >= 10, 'Space separates the original comment and the first reply');
    assert.equal(layout.divider, '0px', 'There is no divider between the original comment and replies');
    const replyText = replyMessage.locator('.comment-message-text');
    assert.equal(await replyText.evaluate(text => getComputedStyle(text).cursor), 'text');
    assert.match(await dragCommentText(replyText, 10), /eviewed/);
    assert.equal(await cardHeading(charlie, thread).getAttribute('aria-expanded'), 'true');
    await replyText.click();
    await cardHeading(charlie, thread).and(charlie.locator('[aria-expanded="false"]')).waitFor();
    await card(charlie, thread).getByText('1 reply', { exact: true }).waitFor();
  } finally {
    await charlie.unroute(openCommentList);
  }
  await messages(alice).filter({ hasText: 'Reviewed. Looks good to me.' }).waitFor();
  await expectUnresolvedCount(alice, 1);
  assert.equal((await responseJson(await alice.request.get(summary))).unresolved_count, 1);
  const aliceInbox = await responseJson(await alice.request.get(commentInbox));
  assert.deepEqual(aliceInbox.items.map(item => [item.thread_id, item.comment_kind]), [[thread, 'reply']]);
  const afterComments = await responseJson(await alice.request.get(api));
  assert.equal(afterComments.content.revision, initial.content.revision);
  await fillComment(composerField(card(alice, thread), 'Reply'), '   ');
  const resolvedWithoutReply = alice.waitForResponse(r =>
    new URL(r.url()).pathname === comments + '/' + thread && r.request().method() === 'PUT');
  await cardAction(alice, thread, 'Resolve').click();
  assert.equal((await resolvedWithoutReply).status(), 204);
  assert.equal((await responseJson(await alice.request.get(comments + '/' + thread))).thread.reply_count, 1);
  await cardAction(alice, thread, 'Reopen').waitFor();
  await expectUnresolvedCount(alice, 0);
  await trigger(alice).locator('.comment-unresolved-dot').waitFor({ state: 'detached' });
  assert.equal(await trigger(alice).getAttribute('aria-description'), null);
  await cardHeading(alice, thread).click();
  await panel(alice).getByText('No open comments.').waitFor();
  const resolvedSummary = resolvedList(alice).locator('summary');
  const resolvedThread = resolvedList(alice).locator('[data-comment-thread="' + thread + '"]');
  assert.equal(await resolvedSummary.getAttribute('aria-description'), '1 resolved discussion');
  assert.equal(await resolvedSummary.locator('.document-panel-count').innerText(), '1');
  assert.ok(await resolvedList(alice).evaluate(section =>
    section.previousElementSibling.matches('.comment-new-card')), 'New comment is above the resolved section divider');
  await resolvedList(charlie).locator('.document-panel-count').getByText('1', { exact: true }).waitFor();
  await charlie.evaluate(() => { location.hash = ''; });
  await charlie.waitForURL(url => url.hash === '');
  await charlie.reload();
  const charlieResolved = resolvedList(charlie);
  const charlieResolvedSummary = charlieResolved.locator('summary');
  await charlieResolvedSummary.press('Enter');
  const charlieResolvedHeading = charlieResolved.locator('.comment-row');
  await charlieResolvedHeading.waitFor({ state: 'visible' });
  await charlieResolvedHeading.press('Enter');
  await charlieResolved.getByRole('button', { name: 'Reopen', exact: true }).waitFor();
  assert.equal(await charlie.locator('.comments-body > .comment-list').count(), 0);
  assert.ok(await charlieResolvedHeading.evaluate(heading => document.activeElement === heading));
  await charlieResolvedSummary.press('Space');
  await charlieResolvedHeading.waitFor({ state: 'hidden' });
  assert.equal(await charlie.locator('.comments-body > .comment-list').count(), 0);
  await charlie.evaluate(id => { location.hash = 'comment-' + id; }, thread);
  await charlieResolvedHeading.and(charlie.locator('[aria-current="true"]')).waitFor();
  assert.ok(await charlieResolvedHeading.evaluate(heading => document.activeElement === heading));
  await resolvedSummary.press('Space');
  await resolvedThread.waitFor({ state: 'hidden' });
  assert.equal(await resolvedList(alice).evaluate(element => element.open), false);
  await resolvedSummary.press('Enter');
  await resolvedThread.waitFor({ state: 'visible' });
  await resolvedSummary.press('Space');
  await resolvedThread.waitFor({ state: 'hidden' });
  await resolvedSummary.click();
  await resolvedThread.locator('.comment-row').click();
  const reopenThread = resolvedThread.locator('button.comment-resolve:enabled');
  await reopenThread.waitFor();
  await reopenThread.press('Enter');
  await composerField(card(alice, thread), 'Reply').waitFor();
  assert.ok(await composerField(card(alice, thread), 'Reply')
    .evaluate(input => document.activeElement === input));
  await expectUnresolvedCount(alice, 1);
  await resolvedList(alice).waitFor({ state: 'detached' });
  await resolvedList(charlie).waitFor({ state: 'detached' });
  const aliceReply = composerField(panel(alice), 'Reply');
  const unsentReply = 'I will add a second pass.';
  await fillComment(aliceReply, unsentReply);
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
  const selectedCommentBounds = await panel(alice).locator('.comments-body').evaluate(body => {
    const frame = body.getBoundingClientRect();
    const top = frame.top + body.clientTop;
    const bottom = top + body.clientHeight;
    const card = body.querySelector('.comment-new-card').getBoundingClientRect();
    const actions = [...body.querySelectorAll('.comment-new-card .comment-compose-actions > button')]
      .map(button => button.getBoundingClientRect());
    return {
      cardVisible: card.top >= top - 1 && card.bottom <= bottom + 1,
      actionsVisible: actions.every(button => button.top >= top - 1 && button.bottom <= bottom + 1),
    };
  });
  assert.equal(selectedCommentBounds.cardVisible, true, 'The selected-text comment card stays in view');
  assert.equal(selectedCommentBounds.actionsVisible, true, 'Cancel and post actions stay in view');
  await saved(alice);
  await expectHighlight(alice, true);
  await alice.evaluate(() => {
    const bridge = document[Symbol.for('ourdocs.blocks.input.v1')];
    const annotate = bridge.annotate;
    window.commentAnnotationCalls = 0;
    bridge.annotate = (...args) => {
      window.commentAnnotationCalls++;
      return annotate(...args);
    };
    window.restoreCommentAnnotate = () => { bridge.annotate = annotate; };
  });
  await fillComment(draft, 'Can we document the retention policy?');
  const annotationCalls = await alice.evaluate(() => {
    window.restoreCommentAnnotate();
    return window.commentAnnotationCalls;
  });
  assert.equal(annotationCalls, 0, 'typing in a comment does not update the document annotation');
  assert.equal(await commentValue(draft), 'Can we document the retention policy?');
  await panel(alice).locator('.comment-new-card').getByRole('button', { name: 'Cancel', exact: true }).click();
  assert.equal(await resolvedList(alice).count(), 0);
  await cardHeading(alice, thread).click();
  assert.equal(await commentValue(aliceReply), unsentReply, 'a different composer leaves the reply draft intact');
  await panel(alice).locator('.comment-new').click();
  assert.equal(await commentValue(draft), 'Can we document the retention policy?');
  await panel(alice).getByText(anchorText, { exact: true }).waitFor();
  const rangePosted = alice.waitForResponse(r => new URL(r.url()).pathname === comments && r.request().method() === 'POST');
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  const { id: anchored } = await responseJson(await rangePosted, 201);
  const detail = await responseJson(await alice.request.get(comments + '/' + anchored));
  assert.equal(detail.thread.quote, anchorText);
  assert.ok(detail.thread.target.anchor && detail.thread.target.focus);
  assert.equal(await commentValue(composerField(card(alice, anchored), 'Reply')), '',
    'a second thread has its own reply draft');
  await expectMarkers(alice, [anchorText]);
  const expectedAnchors = [{
    id: anchored, target: detail.thread.target, document_revision: detail.thread.document_revision,
  }];
  assert.deepEqual(await responseJson(await alice.request.get(anchors)), expectedAnchors);
  assert.deepEqual(await responseJson(await alice.request.get(summary)), {
    anchors: expectedAnchors, unresolved_count: 2, resolved_count: 0,
    activity: {
      [thread]: { resolved: false, reply_count: 1 },
      [anchored]: { resolved: false, reply_count: 0 },
    },
  });
  await expectUnresolvedCount(alice, 2);

  await selectTail(alice, secondQuote, '. ' + anchorText);
  await alice.keyboard.press('ControlOrMeta+Alt+m');
  await panel(alice).getByText(secondQuote, { exact: true }).waitFor();
  await fillComment(draft, 'Check this schedule with the team.');
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  await messages(alice).filter({ hasText: 'Check this schedule with the team.' }).waitFor();
  await surface(alice).locator('p[data-block-id]').filter({ hasText: anchorText }).scrollIntoViewIfNeeded();
  const second = (await responseJson(await alice.request.get(comments))).threads
    .find(item => item.quote === secondQuote).id;
  for (const id of [anchored, second]) {
    await card(alice, id).locator('.comment-card-detail').waitFor();
    assert.equal(await card(alice, id).getAttribute('data-comment-in-view'), 'true');
  }
  const visibleOrder = await panel(alice).locator('[data-comment-in-view="true"]')
    .evaluateAll(cards => cards.map(card => card.dataset.commentThread));
  assert.deepEqual(visibleOrder, [second, anchored], 'Cards follow quote position within a paragraph');
  await alice.waitForFunction(() => {
    const body = document.querySelector('.comments-body');
    const cards = [...body.querySelectorAll('.comment-card[data-comment-in-view="true"]')]
      .filter(card => card.querySelector('.comment-row[aria-expanded="true"]'));
    return cards.length === 2 && cards.every(card =>
      [...card.querySelectorAll('.comment-card-expansion')]
        .flatMap(element => element.getAnimations())
        .every(animation => animation.playState !== 'running'));
  });
  const visibleCardGroup = await panel(alice).locator('.comments-body').evaluate(body => {
    const frame = body.getBoundingClientRect();
    const top = frame.top + body.clientTop;
    const bottom = top + body.clientHeight;
    const cards = [...body.querySelectorAll('.comment-card[data-comment-in-view="true"]')]
      .filter(card => card.querySelector('.comment-row[aria-expanded="true"]'))
      .map(card => card.getBoundingClientRect());
    const groupTop = Math.min(...cards.map(card => card.top));
    const groupBottom = Math.max(...cards.map(card => card.bottom));
    return {
      fits: groupBottom - groupTop <= bottom - top,
      visible: cards.every(card => card.top >= top - 1 && card.bottom <= bottom + 1),
    };
  });
  assert.equal(visibleCardGroup.fits, true, 'The expanded discussion group fits in the panel');
  assert.equal(visibleCardGroup.visible, true, 'Every visible expanded card stays in the panel viewport');
  for (const [index, text] of ['Check the meeting date.', 'Send the calendar invite.'].entries()) {
    await responseJson(await alice.request.post(comments + '/' + second + '/replies', {
      headers, data: { text, request_id: (index + 128).toString(16).padStart(32, '0') },
    }), 201);
  }
  await card(alice, second).getByText('Send the calendar invite.', { exact: true }).waitFor();
  const scheduleHeading = cardHeading(alice, second);
  await cardHeading(alice, anchored).click();
  await composerField(card(alice, anchored), 'Reply').waitFor();
  await scheduleHeading.and(alice.locator('[aria-current="false"][aria-expanded="true"]')).click();
  await scheduleHeading.and(alice.locator('[aria-current="true"][aria-expanded="true"]')).waitFor();
  await composerField(card(alice, second), 'Reply').waitFor();
  await scheduleHeading.click();
  const secondCount = card(alice, second).getByText('2 replies', { exact: true });
  await secondCount.waitFor();
  assert.equal(await card(alice, second).getAttribute('data-comment-in-view'), 'true');
  assert.equal(await cardHeading(alice, second).getAttribute('aria-expanded'), 'false');
  await card(alice, second).locator('.comment-card-detail').waitFor({ state: 'hidden' });
  await scheduleHeading.click();
  await scheduleHeading.and(alice.locator('[aria-current="true"][aria-expanded="true"]')).waitFor();
  await secondCount.waitFor({ state: 'hidden' });
  await composerField(card(alice, second), 'Reply').waitFor();
  await cardHeading(alice, anchored).click();
  await fillComment(composerField(card(alice, anchored)), 'Keep this draft with the retention discussion.');
  const nearComments = surface(alice).locator('p[data-block-id]').filter({ hasText: anchorText });
  await expectHighlightedQuote(alice, anchorText);
  await nearComments.evaluate(block => block.scrollIntoView({ block: 'center', behavior: 'instant' }));
  await card(alice, second).and(alice.locator('[data-comment-in-view="true"]')).waitFor();
  await scheduleHeading.click();
  assert.equal(await commentValue(composerField(card(alice, second))), '');
  assert.equal(await aliceReply.count(), 1);
  assert.equal(await composerField(card(alice, anchored)).count(), 0);
  await cardHeading(alice, anchored).click();
  assert.equal(await commentValue(composerField(card(alice, anchored))), 'Keep this draft with the retention discussion.');
  await expectHighlightedQuote(alice, anchorText);
  await nearComments.evaluate(block => {
    block.style.marginBlockStart = '120vh';
    block.closest('[data-editor-scrollport]').scrollTop = 0;
  });
  await alice.waitForFunction(id => document.querySelector('[data-comment-thread="' + id + '"]')
    ?.dataset.commentInView === 'false', anchored);
  await card(alice, second).locator('.comment-card-detail').waitFor({ state: 'hidden' });
  assert.equal(await commentValue(composerField(card(alice, anchored))), 'Keep this draft with the retention discussion.');
  await nearComments.evaluate(block => {
    block.style.removeProperty('margin-block-start');
    block.scrollIntoView({ block: 'center' });
  });
  await card(alice, second).locator('.comment-card-detail').waitFor();
  await alice.setViewportSize({ width: 1420, height: 470 });
  await nearComments.evaluate(block => {
    block.style.marginBlockStart = '120vh';
    block.closest('[data-editor-scrollport]').scrollTop = 0;
  });
  await alice.waitForFunction(id => document.querySelector('[data-comment-thread="' + id + '"]')
    ?.dataset.commentInView === 'false', anchored);
  await nearComments.evaluate(block => {
    block.style.removeProperty('margin-block-start');
    block.scrollIntoView({ block: 'center' });
  });
  await card(alice, second).and(alice.locator('[data-comment-in-view="true"]')).waitFor();
  await alice.waitForFunction(() => {
    const body = document.querySelector('.comments-body');
    return [...body.querySelectorAll('.comment-card[data-comment-in-view="true"]')]
      .filter(card => card.querySelector('.comment-row[aria-expanded="true"]'))
      .every(card => [...card.querySelectorAll('.comment-card-expansion')]
        .flatMap(element => element.getAnimations())
        .every(animation => animation.playState !== 'running'));
  });
  await alice.waitForFunction(() => {
    const body = document.querySelector('.comments-body');
    const frame = body.getBoundingClientRect();
    const top = frame.top + body.clientTop;
    const bottom = top + body.clientHeight;
    const active = body.querySelector('.comment-card[data-comment-in-view="true"][data-comment-active="true"]');
    if (!active) return true;
    const box = active.getBoundingClientRect();
    return box.top >= top - 1 && box.bottom <= bottom + 1;
  });
  const overflowGroup = await panel(alice).locator('.comments-body').evaluate(body => {
    const frame = body.getBoundingClientRect();
    const top = frame.top + body.clientTop;
    const bottom = top + body.clientHeight;
    const cards = [...body.querySelectorAll('.comment-card[data-comment-in-view="true"]')]
      .filter(card => card.querySelector('.comment-row[aria-expanded="true"]'))
      .map(card => ({
        active: card.dataset.commentActive === 'true',
        box: card.getBoundingClientRect(),
      }));
    return {
      groupTooTall: Math.max(...cards.map(({ box }) => box.bottom)) -
        Math.min(...cards.map(({ box }) => box.top)) > bottom - top,
      activeVisible: cards.filter(card => card.active).every(({ box }) => box.top >= top - 1 && box.bottom <= bottom + 1),
      actionsVisible: [...body.querySelectorAll('.comment-card[data-comment-active="true"] .comment-compose-actions > button')]
        .every(button => {
          const box = button.getBoundingClientRect();
          return box.top >= top - 1 && box.bottom <= bottom + 1;
        }),
    };
  });
  assert.equal(overflowGroup.groupTooTall, true, 'The test constrains the expanded group beyond the panel viewport');
  assert.equal(overflowGroup.activeVisible, true, 'The active card remains fully visible when the whole group cannot fit');
  assert.equal(overflowGroup.actionsVisible, true, 'Active reply actions stay visible when the expanded group overflows');
  await alice.setViewportSize({ width: 1420, height: 920 });
  assert.equal(await aliceReply.count(), 1);
  await cardAction(alice, anchored, 'Cancel').click();
  await cardHeading(alice, anchored).click();
  const headerGeometry = () => cardHeading(alice, second).evaluate(heading => {
    const card = heading.closest('.comment-card');
    const top = card.getBoundingClientRect().top;
    return [card.querySelector('.comment-card-quote'), heading.querySelector('.comment-message')]
      .map(child => child.getBoundingClientRect().top - top);
  });
  const secondHeading = cardHeading(alice, second);
  const secondQuotePreview = card(alice, second).locator('.comment-list-quote');
  const background = locator => locator.evaluate(element => getComputedStyle(element).backgroundColor);
  const headerBackground = await background(secondHeading);
  await secondHeading.hover();
  assert.equal(await background(secondHeading), headerBackground, 'Only the quote has hover fill');
  const quoteBackground = await background(secondQuotePreview);
  await secondQuotePreview.hover();
  assert.notEqual(await background(secondQuotePreview), quoteBackground, 'The quote uses the document hover surface');
  const expandedHeader = await headerGeometry();
  await panel(alice).evaluate(panel => {
    window.commentExpansionEvents = [];
    panel.addEventListener('transitionrun', event => {
      if (event.propertyName === 'grid-template-rows' && event.target.matches('.comment-card-expansion')) {
        window.commentExpansionEvents.push([event.target.closest('.comment-card').dataset.commentThread, event.target.dataset.expanded]);
      }
    });
  });
  await nearComments.evaluate(block => {
    block.style.marginBlockStart = '120vh';
    block.closest('[data-editor-scrollport]').scrollTop = 0;
  });
  await card(alice, second).locator('.comment-card-detail').waitFor({ state: 'hidden' });
  assert.deepEqual(await headerGeometry(), expandedHeader, 'Expanding a discussion keeps its quote and original message in place');
  await nearComments.evaluate(block => {
    block.style.removeProperty('margin-block-start');
    block.scrollIntoView({ block: 'center' });
  });
  await card(alice, second).locator('.comment-card-detail').waitFor();
  await alice.waitForFunction(id => ['false', 'true'].every(expanded =>
    window.commentExpansionEvents.some(([thread, value]) => thread === id && value === expanded)), second);
  await panel(alice).getByRole('button', { name: 'Outline', exact: true }).click();
  const commentsTab = outlinePanel.getByRole('button', { name: 'Comments', exact: true });
  await commentsTab.waitFor();
  await alice.evaluate(() => { window.commentExpansionEvents.length = 0; });
  await commentsTab.click();
  await card(alice, second).locator('.comment-card-detail').waitFor();
  await alice.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  assert.deepEqual(await alice.evaluate(() => window.commentExpansionEvents), [], 'Switching to Comments shows cards without animating them');
  await panel(alice).getByRole('button', { name: 'Close comments' }).click();
  await panel(alice).waitFor({ state: 'hidden' });
  await alice.evaluate(() => { window.commentExpansionEvents.length = 0; });
  await open(alice);
  await card(alice, second).locator('.comment-card-detail').waitFor();
  await alice.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  assert.deepEqual(await alice.evaluate(() => window.commentExpansionEvents), [], 'Opening Comments shows cards without animating them');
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
  await messages(alice).filter({ hasText: 'Can we document the retention policy?' }).waitFor();
  await expectHighlight(alice, true);
  const activeReply = composerField(card(alice, anchored), 'Reply');
  await activeReply.waitFor();
  assert.equal(await commentValue(activeReply), 'Keep this draft with the retention discussion.');
  await activeReply.evaluate(element => element === document.activeElement).then(focused => assert.equal(focused, true));
  assert.equal(await card(alice, anchored).getAttribute('data-comment-active'), 'true');
  assert.equal(await card(alice, second).getAttribute('data-comment-active'), 'false');
  assert.equal(await aliceReply.count(), 1);
  await cardHeading(alice, second).click({ delay: 100 });
  await card(alice, second).and(alice.locator('[data-comment-active="true"]')).waitFor();
  assert.equal(await card(alice, anchored).getAttribute('data-comment-active'), 'false');
  await expectHighlightedQuote(alice, secondQuote);
  await cardHeading(alice, anchored).locator('.comment-message-text').click({ delay: 100 });
  await card(alice, anchored).and(alice.locator('[data-comment-active="true"]')).waitFor();
  await activeReply.waitFor();
  assert.equal(await commentValue(activeReply), 'Keep this draft with the retention discussion.');
  assert.ok(await activeReply.evaluate(element => element === document.activeElement));
  const readingPosition = () => surface(alice).evaluate(editor => editor.closest('[data-editor-scrollport]').scrollTop);
  const positionBeforePreview = await readingPosition();
  await secondQuotePreview.hover();
  await expectHighlightedQuote(alice, secondQuote);
  assert.equal(await card(alice, anchored).getAttribute('data-comment-active'), 'true');
  assert.equal(await readingPosition(), positionBeforePreview);
  await cardHeading(alice, second).hover();
  await expectHighlightedQuote(alice, anchorText);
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
  const secondPoint = await markerPoint(alice, secondQuote);
  await alice.mouse.click(secondPoint.x, secondPoint.y);
  await composerField(card(alice, second), 'Reply').waitFor();
  assert.equal(await card(alice, second).getAttribute('data-comment-active'), 'true');
  assert.equal(await card(alice, anchored).getAttribute('data-comment-active'), 'false');
  assert.equal(await aliceReply.count(), 1);
  await cardHeading(alice, second).click();
  await expectHighlight(alice, false);
  await expectMarkers(alice, [anchorText, secondQuote]);
  await cardHeading(alice, anchored).press('Enter');
  await expectHighlight(alice, true);

  await panel(charlie).getByRole('button', { name: 'Close comments' }).click();
  await expectMarkers(charlie, [anchorText, secondQuote]);
  const combinedReply = composerField(card(alice, anchored), 'Reply');
  await fillComment(combinedReply, 'Retention policy documented. ');
  await chooseCommentMention(combinedReply, 'charlie', 'charlie');
  const combinedText = await commentValue(combinedReply);
  const repliesPath = comments + '/' + anchored + '/replies';
  const replyAndResolve = cardAction(alice, anchored, 'Reply and resolve');
  let droppedReply, droppedRequest;
  await alice.route('**' + repliesPath, async route => {
    if (route.request().method() !== 'POST') return route.continue();
    droppedRequest = route.request().postDataJSON();
    droppedReply = await responseJson(await route.fetch(), 201);
    await route.fulfill({ status: 503, json: { error: 'server' } });
  });
  await replyAndResolve.click();
  await card(alice, anchored).getByRole('alert').getByText('Couldn’t save your change. Try again.').waitFor();
  assert.equal(await commentValue(combinedReply), combinedText);
  assert.equal(await combinedReply.locator('.blocks-mention').count(), 1);
  await alice.unroute('**' + repliesPath);
  const combinedResponse = alice.waitForResponse(r => new URL(r.url()).pathname === repliesPath && r.request().method() === 'POST');
  await replyAndResolve.click();
  const combined = await combinedResponse;
  assert.deepEqual(combined.request().postDataJSON(), droppedRequest);
  assert.equal(droppedRequest.resolve, true);
  assert.deepEqual(await responseJson(combined, 201), { id: droppedReply.id, resolved: true });
  await cardAction(alice, anchored, 'Reopen').waitFor();
  await card(alice, anchored).getByText(combinedText.trim(), { exact: true }).waitFor();
  const combinedDetail = await responseJson(await alice.request.get(comments + '/' + anchored));
  assert.equal(combinedDetail.thread.resolved, true);
  assert.deepEqual(combinedDetail.replies.map(({ id, text }) => [id, text]), [[droppedReply.id, combinedText.trim()]]);
  const combinedInbox = await responseJson(await charlie.request.get(commentInbox));
  assert.deepEqual(combinedInbox.items.filter(item => item.thread_id === anchored).map(item => item.comment_kind), ['mention']);
  await panel(alice).locator('.comments-header').hover();
  await expectHighlight(alice, false);
  await expectMarkers(alice, [secondQuote]);
  await expectMarkers(charlie, [secondQuote]);
  assert.ok((await responseJson(await alice.request.get(anchors))).every(item => item.id !== anchored));
  await card(alice, anchored).locator('.comment-list-quote').hover();
  await expectHighlightedQuote(alice, anchorText);
  await panel(alice).getByRole('button', { name: 'Close comments' }).click();
  await expectHighlight(alice, false);
  await open(alice);
  const reopen = cardAction(alice, anchored, 'Reopen');
  await reopen.waitFor();
  await expectHighlight(alice, false);
  await reopen.click();
  await combinedReply.waitFor();
  assert.equal(await commentValue(combinedReply), '', 'Reopening starts with an empty reply');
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
  if (!await composerField(panel(alice), 'Reply').count()) {
    const heading = cardHeading(alice, thread);
    if (await heading.getAttribute('aria-current') === 'true') {
      await replyTrigger(alice, thread).click();
    } else {
      await heading.click();
    }
  }
  const mobileReply = composerField(panel(alice), 'Reply');
  const savedReply = await commentValue(mobileReply);
  await fillComment(mobileReply, 'Contact ');
  await chooseCommentMention(mobileReply, 'charlie', 'charlie', false);
  await alice.keyboard.press('Enter');
  if (process.env.OURDOCS_BROWSER === 'webkit' || process.env.OURDOCS_FORCE_FALLBACK === '1') {
    await mobileReply.evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      const start = input.selectionStart;
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true }));
      input.setRangeText('zhong', start, input.selectionEnd, 'end');
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, isComposing: true,
        inputType: 'insertCompositionText', data: 'zhong' }));
      input.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '中文回复' }));
    });
  } else {
    const cdp = await alice.context().newCDPSession(alice);
    await cdp.send('Input.imeSetComposition', { text: 'zhong', selectionStart: 5, selectionEnd: 5 });
    await cdp.send('Input.insertText', { text: '中文回复' });
    await cdp.detach();
  }
  assert.equal(await commentValue(mobileReply), 'Contact @charlie \n中文回复');
  await mobileReply.locator('.blocks-mention').filter({ hasText: '@charlie' }).waitFor();
  await fillComment(mobileReply, savedReply);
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
  assert.equal(await composerField(panel(bob)).count(), 0);
  assert.equal(await panel(bob).getByRole('button', { name: 'Resolve', exact: true }).count(), 0);
  assert.equal((await bob.request.post(comments, { headers, data: { text: 'no', request_id: 'c'.repeat(32) } })).status(), 403);
  assert.equal((await bob.request.put(comments + '/' + anchored, { headers, data: { resolved: true } })).status(), 403);
  assert.equal((await bob.request.post(repliesPath, {
    headers, data: { text: 'no', request_id: 'c'.repeat(32), resolve: true },
  })).status(), 403);
  assert.equal((await alice.request.get('/api/documents/product-notes/comments/' + anchored)).status(), 404);
  assert.equal((await panel(bob).boundingBox()).width <= 390, true);
  if (process.env.OURDOCS_COMMENTS_CAPTURE === '1') {
    await bob.screenshot({ path: join(directory, 'comments-mobile.png') });
  }
  await cardHeading(bob, anchored).click();
  await cardHeading(bob, anchored).and(bob.locator('[aria-expanded="false"]')).click();
  await expectHighlightedQuote(bob, anchorText);
  await bob.waitForFunction(() => {
    const surface = document.querySelector('.blocks-surface');
    const sheet = document.querySelector('.comments-dialog:modal');
    const [target] = CSS.highlights.get('ourdocs-annotation-' + surface.id) ?? [];
    if (!target || !sheet) return false;
    const range = document.createRange();
    range.setStart(target.startContainer, target.startOffset);
    range.setEnd(target.endContainer, target.endOffset);
    const box = range.getBoundingClientRect();
    return box.top >= surface.closest('[data-editor-scrollport]').getBoundingClientRect().top &&
      box.bottom <= sheet.getBoundingClientRect().top;
  });
  const mobileClose = panel(bob).getByRole('button', { name: 'Close comments', exact: true });
  await mobileClose.click();
  await panel(bob).waitFor({ state: 'hidden' });
  await open(bob);
  await mobileClose.focus();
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
  await cardHeading(alice, anchored).click();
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
  await fillComment(draft, 'Explain the value at the end of the line.');
  const codePosted = alice.waitForResponse(r => new URL(r.url()).pathname === comments && r.request().method() === 'POST');
  await panel(alice).getByRole('button', { name: 'Post comment' }).click();
  const { id: codeThread } = await responseJson(await codePosted, 201);
  const jump = cardHeading(alice, codeThread);
  await expectCodeQuoteVisible(alice, codeQuote);
  await jump.and(alice.locator('[aria-expanded="true"]')).click();
  await code.evaluate(element => {
    const port = element.closest('[data-code-scroll="true"]') ?? element;
    port.scrollLeft = 0;
  });
  assert.deepEqual(await underlineRows(alice, code), [], 'The code scrollport clips offscreen comment decoration');
  await jump.and(alice.locator('[aria-expanded="false"]')).locator('.comment-list-quote').click();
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
    await composerField(card(alice, codeThread), 'Reply').waitFor();
    await fillComment(aliceReply, 'This is the identifier from the specification.');
    await cardAction(alice, codeThread, 'Send').click();
    await sending;
    await alice.locator('#notification-bell').click();
    await alice.locator('#notification-inbox').locator('a[href$="#comment-' + thread + '"]').click();
    await alice.waitForURL('**#comment-' + thread);
  } finally {
    heldReply.resolve();
  }
  await messages(alice).filter({ hasText: 'Reviewed. Looks good to me.' }).waitFor();
  await composerField(card(alice, thread), 'Reply').waitFor();
  assert.equal(await commentValue(aliceReply), unsentReply, 'publishing the new comment leaves a reply draft in another thread');
  const sentReply = alice.waitForResponse(r => new URL(r.url()).pathname === comments + '/' + thread + '/replies');
  await cardAction(alice, thread, 'Send').click();
  await responseJson(await sentReply, 201);
  await messages(alice).filter({ hasText: unsentReply }).waitFor();
  assert.equal(await commentValue(aliceReply), '');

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
  await panel(alice).locator('.comments-body > .comment-pages').getByRole('button', { name: 'Older', exact: true }).click();
  await panel(alice).locator('.comments-body > .comment-pages').getByRole('button', { name: 'Back to newest', exact: true }).waitFor();
  assert.ok(await openRows(alice).count() < 20, 'Older comments have their own page');
  assert.equal((await charlie.request.put(comments + '/' + thread, {
    headers, data: { resolved: true },
  })).status(), 204);
  await expectUnresolvedCount(alice, 20);
  await panel(alice).locator('.comments-body > .comment-pages').getByRole('button', { name: 'Back to newest', exact: true }).click();
  await alice.waitForFunction(() => document.querySelectorAll('.comments-body > .comment-list > [data-comment-on-page="true"]').length === 20);
  await openRows(alice).and(card(alice, codeThread)).waitFor();
  await resolvedSummary.locator('.document-panel-count').getByText('5', { exact: true }).waitFor();
  assert.equal(await resolvedSummary.getAttribute('aria-description'), '5 resolved discussions');
  await resolvedSummary.click();
  const resolvedThreadRow = resolvedList(alice).locator('[data-comment-thread="' + thread + '"]');
  await resolvedThreadRow.waitFor();
  assert.equal(await openRows(alice).count(), 20, 'Resolved threads appear below the open list without replacing it');
  await expectUnresolvedCount(alice, 20);
  if (await panel(charlie).isVisible()) {
    await panel(charlie).getByRole('button', { name: 'Close comments', exact: true }).click();
  }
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
  await newComment.getByRole('button', { name: 'New comment' }).click();
  await draft.waitFor();
  assert.ok(await draft.evaluate(input => {
    const box = input.getBoundingClientRect();
    const body = input.closest('.comments-body').getBoundingClientRect();
    return document.activeElement === input && box.top >= body.top && box.bottom <= body.bottom;
  }), 'The focused composer stays in view above expanded resolved history');
  await newComment.getByRole('button', { name: 'Cancel', exact: true }).click();

  await stopChildServer(server);
  await start();
  await alice.goto(url + '#comment-' + anchored);
  await card(alice, anchored).locator('.comment-list-quote').getByText(anchorText, { exact: true }).waitFor();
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
  const pasteOptions = alice.locator('[data-paste-options]');
  await pasteOptions.waitFor({ state: 'attached' });
  await alice.keyboard.press('Escape');
  await pasteOptions.waitFor({ state: 'detached' });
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
  await tablePort.evaluate(async port => {
    port.scrollLeft = 0;
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  });
  assert.deepEqual(await underlineRows(alice, tablePort, tableClip), [], 'Horizontal table scrolling clips the underline');
  await tablePort.evaluate(async (port, left) => {
    port.scrollLeft = left;
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  }, tableScroll);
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

  const postedComment = await responseJson(await charlie.request.post(comments, {
    headers, data: { text: 'A new comment for the document author.', request_id: 'f'.repeat(32) },
  }), 201);
  await alice.getByRole('button', { name: 'Close comments' }).click();
  await alice.locator('#notification-bell').click();
  const newCommentNotification = alice.getByRole('link', { name: /Charlie Zhou posted a comment/ });
  await newCommentNotification.click();
  await alice.waitForURL('**#comment-' + postedComment.id);
  await card(alice, postedComment.id).getByText('A new comment for the document author.').waitFor();

  assert.deepEqual(errors, []);
  console.log('Document comments passed. Evidence:', directory);
} finally {
  try {
    if (browser) await closeBrowser(browser);
  } finally {
    if (server) await stopChildServer(server);
  }
}
