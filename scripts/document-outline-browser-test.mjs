import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdir, mkdtemp, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium, webkit } from 'playwright';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';

await mkdir('.preview', { recursive: true });
const directory = await mkdtemp('.preview/document-outline-');
const port = process.env.OURDOCS_OUTLINE_PORT || '4598';
const baseURL = 'http://127.0.0.1:' + port;
const documentUrl = '/documents/welcome';
const headers = { 'X-Ourdocs-Request': '1' };
const preview = spawn(process.execPath, ['scripts/preview.mjs'], {
  env: {
    ...process.env,
    OURDOCS_PREVIEW_DIR: directory,
    OURDOCS_DB: join(directory, 'outline.sqlite'),
    OURDOCS_PORT: port,
    OURDOCS_ORIGIN: baseURL,
  },
  stdio: ['ignore', 'pipe', 'pipe'],
});
let log = '', browser;
for (const stream of [preview.stdout, preview.stderr]) stream.on('data', bytes => { log += bytes; });

const errors = [];
const surface = page => page.locator('.blocks-surface');
const heading = (page, name) => surface(page).locator('h1, h2, h3, h4').filter({ hasText: name });
const trigger = page => page.getByRole('button', { name: 'Document outline', exact: true });
const outline = page => page.getByRole('navigation', { name: 'Document outline' });
const outlinePanel = page => page.getByRole('dialog', { name: 'Document outline', exact: true });
const item = (page, name) => outline(page).getByRole('button', { name, exact: true });
const current = page => outline(page).locator('[aria-current="location"]');
const currentItem = (page, name) => current(page).and(item(page, name));
const saved = page => page.locator('[data-connection-status="connected"][data-body-save-status="saved"]').waitFor({ state: 'attached' });
const scrollRange = pane => pane.evaluate(main => main.scrollHeight - main.clientHeight);
const sidebarDocument = (page, path) => page.locator(`.sidebar .document-link[href="${path}"]`);
const documentHeading = (page, name) => page.locator('#document-heading').getByRole('heading', { name, exact: true });

async function login(username, options = {}) {
  const context = await browser.newContext({
    baseURL, viewport: { width: 1440, height: 900 }, reducedMotion: 'reduce', serviceWorkers: 'block', ...options,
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

async function pasteDocument(page, html) {
  await surface(page).focus();
  await page.keyboard.press('ControlOrMeta+a');
  await surface(page).evaluate((editor, html) => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', html);
    editor.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  }, html);
}

async function collapse(page, label) {
  const target = heading(page, label);
  await target.hover();
  await target.getByRole('button', { name: 'Collapse section' }).click();
  await target.locator('[data-heading-toggle][aria-expanded="false"]').waitFor({ state: 'attached' });
}

async function desktopPanelFrame(button) {
  return button.evaluate(async control => {
    const main = control.closest('#workspace-main');
    const dialog = document.getElementById(control.getAttribute('aria-controls'));
    const paper = main.querySelector('.document-paper');
    const opening = !dialog.open;
    const before = main.getBoundingClientRect().right;
    dialog.getBoundingClientRect();
    control.click();
    const deadline = performance.now() + 1000;
    let motion, space;
    do {
      await new Promise(resolve => requestAnimationFrame(resolve));
      motion = dialog.getAnimations().find(animation => animation.transitionProperty === 'transform');
      space = main.getAnimations().find(animation => animation.transitionProperty === '--document-panel-space');
    } while (!motion && performance.now() < deadline);
    if (!motion) throw new Error('Expected the right sidebar to slide');
    const duration = motion.effect.getTiming().duration;
    motion.pause();
    space?.pause();
    const sample = progress => {
      motion.currentTime = duration * progress;
      if (space) space.currentTime = duration * progress;
      return {
        left: dialog.getBoundingClientRect().left,
        mainRight: main.getBoundingClientRect().right,
        paperWidth: paper.getBoundingClientRect().width,
      };
    };
    const frame = {
      duration, width: dialog.getBoundingClientRect().width, first: sample(.25), second: sample(.5), before,
      spaceDelay: space?.effect.getTiming().delay,
      interactive: !dialog.inert, visible: getComputedStyle(dialog).visibility === 'visible',
      outlineText: dialog.querySelector('.document-outline-empty')?.textContent,
      scrollRange: main.scrollHeight - main.clientHeight,
    };
    motion.finish();
    space?.finish();
    const expected = before + (opening ? -frame.width : frame.width);
    return { ...frame, expected, after: main.getBoundingClientRect().right };
  });
}

async function watchRestoredPanel(page) {
  await page.evaluate(() => {
    const main = document.querySelector('#workspace-main');
    const previous = main.querySelector('.comments-dialog[open]');
    window.restoredPanelFrame = null;
    const observer = new MutationObserver(() => {
      const panel = main.querySelector('.comments-dialog[open]');
      if (!panel || panel === previous) return;
      observer.disconnect();
      window.restoredPanelFrame = {
        gap: innerWidth - main.getBoundingClientRect().right,
        inset: innerWidth - panel.getBoundingClientRect().right,
        sliding: panel.getAnimations().some(animation => animation.transitionProperty === 'transform'),
        resizing: main.getAnimations().some(animation => animation.transitionProperty === '--document-panel-space'),
      };
    });
    observer.observe(main, { childList: true, subtree: true, attributes: true, attributeFilter: ['open'] });
  });
}

async function assertRestoredPanelStill(page, gap) {
  await page.waitForFunction(() => window.restoredPanelFrame !== null);
  const frame = await page.evaluate(() => window.restoredPanelFrame);
  assert.ok(Math.abs(frame.gap - gap) < 1 && Math.abs(frame.inset) < 1 && !frame.sliding && !frame.resizing,
    'A restored desktop panel is in its final position as soon as it opens: ' + JSON.stringify(frame));
}

try {
  for (let attempt = 0; ; attempt++) {
    if (await fetch(baseURL + '/api/health').then(response => response.ok, () => false)) break;
    assert.ok(attempt < 600 && preview.exitCode === null, log);
    await delay(50);
  }
  const engine = process.env.OURDOCS_BROWSER === 'webkit' ? webkit : chromium;
  browser = await engine.launch({ headless: true });
  const alice = await login('alice');
  await alice.goto(documentUrl);
  await saved(alice);
  const shortBody = 'A short document for checking the panel layout.';
  await pasteDocument(alice, '<p>' + shortBody + '</p>');
  await surface(alice).getByText(shortBody, { exact: true }).waitFor();
  await saved(alice);
  assert.equal(await trigger(alice).getAttribute('aria-expanded'), 'false');
  assert.equal(await trigger(alice).getAttribute('aria-haspopup'), null);
  const scrollport = alice.locator('#workspace-main');
  assert.equal(await scrollRange(scrollport), 0, 'A short document fits before the sidebar opens');
  await trigger(alice).press('Enter');
  await outline(alice).getByText('No headings yet.', { exact: true }).waitFor();
  const rightPanel = outlinePanel(alice);
  assert.ok(await rightPanel.evaluate(dialog => {
    const panel = dialog.getBoundingClientRect();
    const main = dialog.closest('#workspace-main').getBoundingClientRect();
    const topbar = document.querySelector('.workspace-topbar').getBoundingClientRect();
    return !dialog.matches(':modal') && getComputedStyle(dialog).position === 'fixed' &&
      Math.abs(panel.top - topbar.bottom) < 1 && Math.abs(panel.bottom - main.bottom) < 1 &&
      Math.abs(panel.left - main.right) < 1 && Math.abs(panel.right - innerWidth) < 1;
  }), 'The desktop panel fills the space from the top bar to the bottom of the window');
  assert.equal(await scrollRange(scrollport), 0,
    'Opening the desktop panel on a short document does not create a scrollbar');
  assert.deepEqual(await alice.locator('.document-panel-triggers > button').evaluateAll(buttons =>
    buttons.map(button => button.getAttribute('aria-label'))), ['Document outline', 'Comments', 'Share']);
  assert.deepEqual(await rightPanel.locator('.document-panel-option').allTextContents(), ['Outline', 'Comments', 'Share']);
  assert.equal(await outline(alice).evaluate(nav => getComputedStyle(nav).overscrollBehaviorY), 'none');
  const panelId = await rightPanel.getAttribute('id');
  await rightPanel.getByRole('button', { name: 'Comments', exact: true }).press('Enter');
  const comments = alice.getByRole('dialog', { name: 'Comments', exact: true });
  await comments.getByText('No open comments.', { exact: true }).waitFor();
  assert.equal(await comments.locator('.comments-body').evaluate(body => getComputedStyle(body).overscrollBehaviorY), 'none');
  assert.equal(await comments.getAttribute('id'), panelId);
  await comments.getByRole('button', { name: 'Outline', exact: true }).click();
  await rightPanel.waitFor();
  assert.equal(await rightPanel.getByRole('button', { name: 'Outline', exact: true }).getAttribute('aria-pressed'), 'true');
  await alice.keyboard.press('Escape');
  await outline(alice).waitFor({ state: 'hidden' });
  assert.ok(await trigger(alice).evaluate(button => button === document.activeElement));
  await trigger(alice).click();
  await rightPanel.waitFor();
  assert.equal(await trigger(alice).getAttribute('aria-expanded'), 'true');
  await trigger(alice).click();
  await alice.locator('.comments-dialog[open]').waitFor({ state: 'detached' });
  assert.equal(await trigger(alice).getAttribute('aria-expanded'), 'false');

  await alice.emulateMedia({ reducedMotion: 'no-preference' });
  for (const [duration, interactive] of [[220, true], [180, false]]) {
    const frame = await desktopPanelFrame(trigger(alice));
    assert.equal(frame.duration, duration);
    assert.equal(frame.width, 344);
    assert.equal(frame.interactive, interactive);
    assert.equal(frame.visible, true);
    assert.equal(frame.outlineText, 'No headings yet.', 'Outline content stays visible throughout the slide');
    assert.equal(frame.scrollRange, 0, 'A short document fits during the sidebar transition');
    assert.ok(Math.abs(frame.first.mainRight - (interactive ? frame.before : frame.expected)) < 1 &&
      frame.first.mainRight === frame.second.mainRight && Math.abs(frame.after - frame.expected) < 1 &&
      frame.first.paperWidth === frame.second.paperWidth && frame.spaceDelay === (interactive ? duration : undefined),
    'The document widens before the sidebar exits and narrows after the sidebar enters: ' + JSON.stringify(frame));
    assert.ok(interactive ? frame.first.left > frame.second.left : frame.first.left < frame.second.left,
      'The fixed-width sidebar moves independently of the document');
  }
  await rightPanel.waitFor({ state: 'hidden' });
  assert.equal(await scrollRange(scrollport), 0, 'Closing the desktop sidebar leaves no extra scroll range');
  await alice.emulateMedia({ reducedMotion: 'reduce' });

  const detail = '<p>Each team keeps decisions and background together. Use the section titles to find the right part of the plan before the review.</p>';
  const html = [
    '<h2>Overview</h2>', detail.repeat(5), '<h3><strong>Delivery plan</strong></h3>', detail.repeat(5),
    '<h4>Milestones</h4>', detail.repeat(7), '<h2>Follow-up</h2>', detail,
    '<h1>Appendix</h1>', '<h2>Reference notes</h2>', detail, '<h2> </h2>', '<h3>Supporting documents</h3>', detail,
  ].join('');
  await pasteDocument(alice, html);
  await heading(alice, 'Milestones').waitFor();
  assert.ok(await scrollRange(scrollport) > 0, 'A long document can still scroll with the sidebar closed');
  await saved(alice);
  const inlineTools = alice.locator('.document-paper-tools');
  const dockedTools = alice.locator('.workspace-topbar .topbar-document-tools');
  const breadcrumb = alice.locator('.workspace-topbar .breadcrumbs');
  const documentBreadcrumb = breadcrumb.locator('[data-breadcrumb-title]');
  assert.equal(await documentBreadcrumb.isVisible(), false, 'The visible page title takes the place of the final breadcrumb');
  const inlineBounds = await inlineTools.boundingBox();
  const breadcrumbWidth = (await breadcrumb.boundingBox()).width;
  await trigger(alice).focus();
  await scrollport.evaluate(main => {
    const title = main.querySelector('.document-page-title');
    main.scrollTop += title.getBoundingClientRect().bottom - main.getBoundingClientRect().top + 4;
  });
  await documentBreadcrumb.waitFor();
  assert.equal(await dockedTools.count(), 0, 'The title breadcrumb returns while the document buttons are still visible');
  await scrollport.evaluate(main => {
    const tools = main.querySelector('.document-paper-tools');
    main.scrollTop += tools.getBoundingClientRect().bottom - main.getBoundingClientRect().top + 32;
  });
  await dockedTools.waitFor();
  assert.deepEqual(await dockedTools.getByRole('button').evaluateAll(buttons =>
    buttons.map(button => button.getAttribute('aria-label'))),
  ['Document outline', 'Comments', 'Share', 'Document actions']);
  assert.equal(await inlineTools.getByRole('button').count(), 0);
  assert.equal((await inlineTools.boundingBox()).width, inlineBounds.width,
    'Docking reserves the original toolbar width so document content stays put');
  await alice.waitForFunction(() => document.activeElement?.matches('.topbar-document-tools .document-outline-trigger'));
  for (const width of [1440, 650]) {
    await alice.setViewportSize({ width, height: 900 });
    await alice.waitForFunction(() => {
      const tools = document.querySelector('.topbar-document-tools');
      if (!tools) return false;
      const bar = tools.closest('.workspace-topbar');
      const crumb = bar.querySelector('.breadcrumbs').getBoundingClientRect();
      const bounds = tools.getBoundingClientRect();
      const account = bar.querySelector('.account-menu-trigger').getBoundingClientRect();
      return bounds.left - crumb.right >= 5 && bounds.right < account.left &&
        account.right <= bar.getBoundingClientRect().right &&
        getComputedStyle(tools).borderInlineEndWidth === '1px';
    }, null, { timeout: 5000 });
    if (width === 1440) assert.ok((await breadcrumb.boundingBox()).width < breadcrumbWidth);
  }
  await alice.setViewportSize({ width: 375, height: 667 });
  const compactMore = dockedTools.getByRole('button', { name: 'Document actions' });
  await compactMore.waitFor();
  await scrollport.evaluate(main => { main.scrollTop = 0; });
  assert.equal(await inlineTools.isVisible(), false);
  assert.equal(await alice.locator('[data-save-status=saved]').isVisible(), false);
  assert.equal(await dockedTools.getByRole('button').count(), 1);
  await breadcrumb.getByRole('link', { name: 'Back', exact: true }).waitFor();
  assert.equal(await breadcrumb.locator('ol').isVisible(), false);
  await compactMore.press('ArrowDown');
  const compactMenu = alice.locator('#reader-actions:popover-open');
  const compactOutline = compactMenu.getByRole('button', { name: 'Document outline' });
  assert.ok(await compactOutline.evaluate(button => button === document.activeElement));
  await compactMenu.getByRole('button', { name: 'Comments', exact: true }).waitFor();
  await compactMenu.getByRole('button', { name: 'Share', exact: true }).waitFor();
  await compactOutline.press('Enter');
  await outlinePanel(alice).waitFor();
  await alice.keyboard.press('Escape');
  await outlinePanel(alice).waitFor({ state: 'hidden' });
  await alice.waitForFunction(() => document.activeElement?.id === 'reader-actions-trigger');
  await alice.setViewportSize({ width: 1440, height: 900 });
  await scrollport.evaluate(main => {
    const tools = main.querySelector('.document-paper-tools');
    main.scrollTop += tools.getBoundingClientRect().bottom - main.getBoundingClientRect().top + 32;
  });
  await dockedTools.getByRole('button', { name: 'Document outline' }).click();
  await rightPanel.waitFor();
  await alice.keyboard.press('Escape');
  await outline(alice).waitFor({ state: 'hidden' });
  assert.ok(await trigger(alice).evaluate(button => button === document.activeElement),
    'Closing the outline restores focus to the docked trigger');
  const more = dockedTools.getByRole('button', { name: 'Document actions' });
  await more.press('ArrowDown');
  const exportItem = dockedTools.getByRole('button', { name: 'Export Markdown' });
  await exportItem.press('Enter');
  const exportDialog = alice.getByRole('dialog', { name: 'Export Markdown' });
  await exportDialog.waitFor();
  await alice.keyboard.press('Escape');
  await exportDialog.waitFor({ state: 'hidden' });
  await alice.waitForFunction(() => document.activeElement?.matches('.topbar-document-tools .reader-actions-trigger'));
  await scrollport.evaluate(main => { main.scrollTop = 0; });
  await dockedTools.waitFor({ state: 'detached' });
  await inlineTools.getByRole('button', { name: 'Document outline' }).waitFor();
  await documentBreadcrumb.waitFor({ state: 'hidden' });
  await alice.waitForFunction(() => document.activeElement?.matches('.document-paper-tools .reader-actions-trigger'));
  await collapse(alice, 'Follow-up');
  await collapse(alice, 'Delivery plan');
  await collapse(alice, 'Overview');
  await heading(alice, 'Milestones').waitFor({ state: 'hidden' });

  await trigger(alice).click();
  await current(alice).waitFor();
  assert.deepEqual(await outline(alice).locator('.document-outline-item').allTextContents(), [
    'Overview', 'Delivery plan', 'Milestones', 'Follow-up', 'Appendix', 'Reference notes', 'Supporting documents',
  ]);
  assert.equal(await item(alice, 'Supporting documents').evaluate(button => {
    return button.closest('li').previousElementSibling?.firstElementChild.textContent;
  }), 'Reference notes', 'An unnamed section ends the preceding section’s hierarchy');
  assert.equal(await item(alice, 'Milestones').evaluate(button => {
    let depth = 0;
    for (let parent = button.parentElement; parent.tagName !== 'NAV'; parent = parent.parentElement) {
      if (parent.tagName === 'OL') depth++;
    }
    return depth;
  }), 3);
  const panelBeforeJump = await rightPanel.boundingBox();
  await alice.emulateMedia({ reducedMotion: 'no-preference' });
  await item(alice, 'Milestones').press('Enter');
  await currentItem(alice, 'Milestones').waitFor();
  assert.equal(await trigger(alice).getAttribute('aria-expanded'), 'true');
  const destination = heading(alice, 'Milestones');
  await destination.waitFor();
  assert.ok(await destination.evaluate(element => {
    const viewport = element.closest('#workspace-main');
    return document.activeElement === element && viewport.scrollTop > 0 &&
      Math.abs(element.getBoundingClientRect().top - viewport.getBoundingClientRect().top - 16) < 2;
  }));
  assert.deepEqual(await rightPanel.boundingBox(), panelBeforeJump);
  const firstHighlight = await destination.evaluateHandle(element =>
    element.getAnimations().find(animation => animation.id === 'outline-jump-highlight'));
  assert.ok(await firstHighlight.evaluate(async animation => {
    const { effect } = animation;
    animation.pause();
    animation.currentTime = 100;
    await animation.ready;
    const style = getComputedStyle(effect.target);
    return effect.getTiming().iterations === 1 && style.backgroundColor !== 'rgba(0, 0, 0, 0)' &&
      style.outlineStyle === 'none';
  }), 'The keyboard jump briefly tints the focused heading');
  await item(alice, 'Milestones').press('Enter');
  await alice.waitForFunction(animation => animation.playState === 'idle', firstHighlight);
  await firstHighlight.dispose();
  assert.ok(await destination.evaluate(async element => {
    const highlights = element.getAnimations().filter(animation => animation.id === 'outline-jump-highlight');
    if (highlights.length !== 1) return false;
    await highlights[0].finished;
    const style = getComputedStyle(element);
    return document.activeElement === element && style.backgroundColor === 'rgba(0, 0, 0, 0)' &&
      style.outlineStyle === 'none';
  }), 'Repeating the jump replays one highlight and leaves the heading focused');
  await alice.emulateMedia({ reducedMotion: 'reduce' });

  const scrollBeforeReflow = await destination.evaluate(element => {
    const viewport = element.closest('#workspace-main');
    viewport.style.overflowAnchor = 'none';
    element.style.marginBlockStart = '240px';
    return viewport.scrollTop;
  });
  await currentItem(alice, 'Delivery plan').waitFor({ timeout: 5000 });
  assert.equal(await scrollport.evaluate(element => element.scrollTop), scrollBeforeReflow);
  await destination.evaluate(element => {
    element.style.removeProperty('margin-block-start');
    element.closest('#workspace-main').style.removeProperty('overflow-anchor');
  });
  await currentItem(alice, 'Milestones').waitFor({ timeout: 5000 });

  const viewportBox = await scrollport.boundingBox();
  const mainTop = await scrollport.evaluate(viewport => viewport.scrollTop);
  const panelBox = await outline(alice).boundingBox();
  await alice.mouse.move(panelBox.x + panelBox.width / 2, panelBox.y + panelBox.height / 2);
  await alice.mouse.wheel(0, 240);
  await alice.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  assert.equal(await scrollport.evaluate(viewport => viewport.scrollTop), mainTop);
  await alice.mouse.move(viewportBox.x + 20, viewportBox.y + viewportBox.height / 2);
  await alice.mouse.wheel(0, -viewportBox.height * 3);
  await alice.waitForFunction(() => document.querySelector('#workspace-main').scrollTop <= 1);
  await currentItem(alice, 'Overview').waitFor({ timeout: 5000 });
  assert.ok(await destination.evaluate(element => document.activeElement === element),
    'Scrolling changes the active outline entry without moving focus');

  await rightPanel.getByRole('button', { name: 'Comments', exact: true }).click();
  await outline(alice).waitFor({ state: 'hidden' });
  await heading(alice, 'Delivery plan').evaluate(element => {
    element.scrollIntoView({ block: 'start', behavior: 'instant' });
  });
  await comments.getByRole('button', { name: 'Outline', exact: true }).click();
  await currentItem(alice, 'Delivery plan').waitFor({ timeout: 5000 });
  await alice.mouse.move(viewportBox.x + 20, viewportBox.y + viewportBox.height / 2);
  await alice.mouse.wheel(0, viewportBox.height * 3);
  await alice.waitForFunction(() => {
    const viewport = document.querySelector('#workspace-main');
    return Math.abs(viewport.scrollHeight - viewport.clientHeight - viewport.scrollTop) <= 1;
  });
  await currentItem(alice, 'Supporting documents').waitFor({ timeout: 5000 });
  assert.equal(await current(alice).count(), 1);
  await alice.screenshot({ path: join(directory, 'outline-desktop.png'), animations: 'disabled' });
  assert.equal(new URL(alice.url()).pathname, documentUrl);
  assert.equal(new URL(alice.url()).hash, '');
  assert.equal(await heading(alice, 'Follow-up').getAttribute('data-heading-section'), 'collapsed');

  const sharing = await alice.request.post('/api' + documentUrl + '/shares', { headers, data: { role: 'viewer' } });
  assert.equal(sharing.status(), 201, await sharing.text());
  const { token } = await sharing.json();
  const bob = await login('bob', { viewport: { width: 320, height: 844 }, isMobile: true, hasTouch: true, colorScheme: 'dark' });
  const claim = await bob.request.post('/api/document-shares/claim', { headers, data: { token } });
  assert.equal(claim.status(), 200, await claim.text());
  await bob.goto(documentUrl);
  await bob.locator('.blocks-surface[aria-readonly="true"]').waitFor();
  await bob.getByRole('button', { name: 'Document actions', exact: true }).tap();
  await bob.locator('#reader-actions').getByRole('button', { name: 'Document outline', exact: true }).tap();
  await item(bob, 'Milestones').waitFor();
  assert.deepEqual(await outlinePanel(bob).locator('.document-panel-option').allTextContents(), ['Outline', 'Comments']);
  assert.ok(await outlinePanel(bob).evaluate(panel => {
    const bounds = panel.getBoundingClientRect();
    return panel.matches(':modal') && bounds.left >= 0 && bounds.right <= innerWidth &&
      Math.abs(bounds.bottom - innerHeight) <= 1;
  }));
  await current(bob).waitFor();
  await bob.screenshot({ path: join(directory, 'outline-mobile.png'), animations: 'disabled' });

  await pasteDocument(alice, '<h2>Revised overview</h2><p>Notes after the review.</p><h3>Next steps</h3>');
  await heading(alice, 'Revised overview').waitFor();
  if (!await outlinePanel(alice).isVisible()) await trigger(alice).click();
  await item(alice, 'Revised overview').waitFor();
  await item(bob, 'Next steps').waitFor();
  assert.equal(await item(bob, 'Milestones').count(), 0);
  await item(bob, 'Next steps').tap();
  await currentItem(bob, 'Next steps').waitFor();
  assert.equal(await outlinePanel(bob).evaluate(panel => panel.matches(':modal')), true);
  assert.ok(await heading(bob, 'Next steps').evaluate(async element => {
    const highlight = element.getAnimations().find(animation => animation.id === 'outline-jump-highlight');
    if (!highlight) return false;
    const [start, end] = highlight.effect.getKeyframes();
    await highlight.finished;
    return start.backgroundColor === end.backgroundColor &&
      getComputedStyle(element).backgroundColor === 'rgba(0, 0, 0, 0)';
  }), 'Reduced motion keeps a brief, stationary highlight');
  assert.ok(await heading(bob, 'Next steps').evaluate(element => {
    const dialog = document.querySelector('.comments-dialog[open]');
    const viewport = element.closest('#workspace-main');
    const heading = element.getBoundingClientRect();
    return heading.top >= viewport.getBoundingClientRect().top &&
      heading.bottom <= dialog.getBoundingClientRect().top;
  }), 'The destination remains visible above the bottom sheet');

  await outlinePanel(bob).getByRole('button', { name: 'Close document outline' }).tap();
  await outlinePanel(bob).waitFor({ state: 'hidden' });
  assert.equal(await scrollRange(bob.locator('#workspace-main')), 0,
    'Closing the bottom sheet removes its scroll allowance from a short document');
  await bob.emulateMedia({ reducedMotion: 'no-preference' });
  await bob.getByRole('button', { name: 'Document actions', exact: true }).click();
  await bob.locator('#reader-actions').getByRole('button', { name: 'Document outline', exact: true }).click();
  await bob.waitForFunction(() => {
    const sheet = document.querySelector('.comments-dialog:modal');
    const motion = sheet?.getAnimations().find(animation => animation.animationName === 'ui-bottom-sheet-enter');
    return motion && motion.effect.getKeyframes()[0].translate === '0px 100%';
  });
  await outlinePanel(bob).evaluate(sheet => Promise.all(sheet.getAnimations().map(animation => animation.finished)));
  assert.equal(await outlinePanel(bob).evaluate(sheet => getComputedStyle(sheet).translate), 'none');

  const close = rightPanel.getByRole('button', { name: 'Close document outline' });
  await close.click();
  await rightPanel.waitFor({ state: 'hidden' });
  await alice.waitForFunction(() => document.activeElement?.matches('.document-outline-trigger'));
  assert.equal(await trigger(alice).getAttribute('aria-expanded'), 'false');

  const nextDocument = '/documents/product-notes';
  const nextThread = await alice.request.post('/api' + nextDocument + '/comments', {
    headers, data: { request_id: '0'.repeat(32), text: 'Product notes discussion' },
  });
  assert.equal(nextThread.status(), 201, await nextThread.text());
  await trigger(alice).press('Enter');
  await item(alice, 'Revised overview').waitFor();
  const panelMargin = () => scrollport.evaluate(viewport => innerWidth - viewport.getBoundingClientRect().right);
  const openMargin = await panelMargin();
  assert.ok(openMargin > 0);
  await alice.emulateMedia({ reducedMotion: 'no-preference' });
  await watchRestoredPanel(alice);
  const { promise: nextGate, resolve: releaseNext } = Promise.withResolvers();
  await alice.route('**/api' + nextDocument, async route => {
    await nextGate;
    await route.continue();
  }, { times: 1 });
  try {
    await sidebarDocument(alice, nextDocument).press('Enter');
    await scrollport.locator('.loading-state').waitFor();
    assert.equal(await panelMargin(), openMargin, 'The desktop panel width is reserved while the new document loads');
  } finally {
    releaseNext();
  }
  await saved(alice);
  await item(alice, 'The outcome we want').waitFor();
  await assertRestoredPanelStill(alice, openMargin);
  assert.equal(await item(alice, 'Revised overview').count(), 0);
  assert.equal(await panelMargin(), openMargin);
  assert.equal(await sidebarDocument(alice, nextDocument).evaluate(link => link === document.activeElement), true);
  const restoredClose = await desktopPanelFrame(trigger(alice));
  assert.equal(restoredClose.duration, 180, 'A restored panel still slides out when closed');
  const manualReopen = await desktopPanelFrame(trigger(alice));
  assert.equal(manualReopen.duration, 220, 'Reopening the same panel manually restores its entry transition');
  assert.equal(manualReopen.spaceDelay, 220, 'Manual reopening delays the document resize until after the slide');
  await rightPanel.getByRole('button', { name: 'Comments', exact: true }).click();
  await comments.getByText('Product notes discussion', { exact: true }).waitFor();
  await watchRestoredPanel(alice);
  await sidebarDocument(alice, documentUrl).press('Enter');
  await saved(alice);
  await comments.getByText('No open comments.', { exact: true }).waitFor();
  await assertRestoredPanelStill(alice, openMargin);
  assert.equal(await comments.getByText('Product notes discussion', { exact: true }).count(), 0);

  await alice.emulateMedia({ reducedMotion: 'reduce' });
  await alice.setViewportSize({ width: 800, height: 900 });
  await alice.locator('.comments-dialog:modal').waitFor();
  await alice.goBack();
  await alice.waitForURL('**' + nextDocument);
  // History changes the URL before the new document replaces the old editor.
  await documentHeading(alice, 'Product direction and our first milestone').waitFor();
  await saved(alice);
  assert.equal(await alice.locator('.comments-dialog[open]').count(), 0, 'The compact panel closes on document navigation');
  await alice.setViewportSize({ width: 1440, height: 900 });
  assert.equal(await panelMargin(), 0, 'Widening the window leaves no gap for the closed panel');
  await alice.reload();
  await saved(alice);
  await comments.getByText('Product notes discussion', { exact: true }).waitFor();
  await comments.getByRole('button', { name: 'Close comments', exact: true }).click();
  await comments.waitFor({ state: 'hidden' });
  await trigger(alice).press('Enter');
  await rightPanel.waitFor();
  await rightPanel.getByRole('button', { name: 'Close document outline' }).click();
  await alice.locator('.comments-dialog[open]').waitFor({ state: 'detached' });
  await sidebarDocument(alice, documentUrl).press('Enter');
  await documentHeading(alice, 'Welcome to our shared space').waitFor();
  await saved(alice);
  assert.equal(await alice.locator('.comments-dialog[open]').count(), 0, 'An explicitly closed panel stays closed');

  const bobDesktop = await login('bob');
  await bobDesktop.goto('/documents/architecture');
  await saved(bobDesktop);
  await bobDesktop.locator('.document-panel-triggers').getByRole('button', { name: 'Share', exact: true }).click();
  await bobDesktop.getByRole('dialog', { name: 'Share', exact: true }).waitFor();
  await sidebarDocument(bobDesktop, documentUrl).press('Enter');
  await bobDesktop.locator('.blocks-surface[aria-readonly="true"]').waitFor();
  await item(bobDesktop, 'Revised overview').waitFor();
  assert.equal(await outlinePanel(bobDesktop).getByRole('button', { name: 'Share', exact: true }).count(), 0,
    'Navigating to a document without share permission falls back to Outline');

  assert.deepEqual(errors, []);
  console.log('Document outline acceptance passed. Evidence: ' + directory);
} finally {
  try { if (browser) await closeBrowser(browser); }
  finally {
    await stopChildServer(preview);
    await writeFile(join(directory, 'server.log'), log);
  }
}
