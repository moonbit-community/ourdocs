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
const item = (page, name) => outline(page).getByRole('button', { name, exact: true });
const saved = page => page.locator('[data-connection-status="connected"][data-body-save-status="saved"]').waitFor();

async function login(username, { fallback = false, ...options } = {}) {
  const context = await browser.newContext({
    baseURL, viewport: { width: 1440, height: 900 }, reducedMotion: 'reduce', serviceWorkers: 'block', ...options,
  });
  if (fallback) await context.addInitScript(() => Reflect.deleteProperty(HTMLElement.prototype, 'popover'));
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  await page.goto('/login');
  await page.getByLabel('Username', { exact: true }).fill(username);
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
  await trigger(alice).press('Enter');
  await outline(alice).getByText('No headings yet.', { exact: true }).waitFor();
  await alice.keyboard.press('Escape');
  await outline(alice).waitFor({ state: 'hidden' });
  assert.ok(await trigger(alice).evaluate(button => button === document.activeElement));

  const detail = '<p>Each team keeps decisions and background together. Use the section titles to find the right part of the plan before the review.</p>';
  const html = [
    '<h2>Overview</h2>', detail.repeat(5), '<h3><strong>Delivery plan</strong></h3>', detail.repeat(5),
    '<h4>Milestones</h4>', detail.repeat(7), '<h2>Follow-up</h2>', detail,
    '<h1>Appendix</h1>', '<h2>Reference notes</h2>', detail, '<h2> </h2>', '<h3>Supporting documents</h3>', detail,
  ].join('');
  await pasteDocument(alice, html);
  await heading(alice, 'Milestones').waitFor();
  await saved(alice);
  await collapse(alice, 'Follow-up');
  await collapse(alice, 'Delivery plan');
  await collapse(alice, 'Overview');
  await heading(alice, 'Milestones').waitFor({ state: 'hidden' });

  await trigger(alice).click();
  await outline(alice).waitFor();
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
  await alice.screenshot({ path: join(directory, 'outline-desktop.png'), animations: 'disabled' });
  await item(alice, 'Milestones').press('Enter');
  await outline(alice).waitFor({ state: 'hidden' });
  const destination = heading(alice, 'Milestones');
  await destination.waitFor();
  assert.ok(await destination.evaluate(element => {
    const viewport = element.closest('#workspace-main');
    return document.activeElement === element && viewport.scrollTop > 0 &&
      Math.abs(element.getBoundingClientRect().top - viewport.getBoundingClientRect().top - 16) < 2;
  }));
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
  await trigger(bob).tap();
  await item(bob, 'Milestones').waitFor();
  assert.ok(await outline(bob).evaluate(panel => {
    const bounds = panel.getBoundingClientRect();
    return bounds.left >= 0 && bounds.right <= innerWidth && bounds.bottom <= innerHeight;
  }));
  await bob.screenshot({ path: join(directory, 'outline-mobile.png'), animations: 'disabled' });

  await pasteDocument(alice, '<h2>Revised overview</h2><p>Notes after the review.</p><h3>Next steps</h3>');
  await heading(alice, 'Revised overview').waitFor();
  await trigger(alice).click();
  await item(alice, 'Revised overview').waitFor();
  await item(bob, 'Next steps').waitFor();
  assert.equal(await item(bob, 'Milestones').count(), 0);
  await item(bob, 'Next steps').tap();
  await outline(bob).waitFor({ state: 'hidden' });
  assert.ok(await heading(bob, 'Next steps').evaluate(element => element === document.activeElement));

  const fallback = await login('alice', { fallback: true });
  await fallback.goto(documentUrl);
  const disclosure = fallback.locator('details.document-outline > summary');
  const fallbackPanel = fallback.locator('.document-outline-panel');
  await disclosure.waitFor();
  assert.equal(await fallbackPanel.isVisible(), false);
  await disclosure.press('Enter');
  const close = fallbackPanel.getByRole('button', { name: 'Close document outline' });
  await close.press('Escape');
  await fallbackPanel.waitFor({ state: 'hidden' });
  assert.ok(await disclosure.evaluate(button => button === document.activeElement));
  await disclosure.press('Enter');
  await close.click();
  await fallbackPanel.waitFor({ state: 'hidden' });
  assert.ok(await disclosure.evaluate(button => button === document.activeElement));
  await disclosure.press('Enter');
  await item(fallback, 'Next steps').click();
  await fallbackPanel.waitFor({ state: 'hidden' });
  assert.ok(await heading(fallback, 'Next steps').evaluate(element => element === document.activeElement));
  assert.deepEqual(errors, []);
  console.log('Document outline acceptance passed. Evidence: ' + directory);
} finally {
  try { if (browser) await closeBrowser(browser); }
  finally {
    await stopChildServer(preview);
    await writeFile(join(directory, 'server.log'), log);
  }
}
