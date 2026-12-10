import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdir } from 'node:fs/promises';
import { join } from 'node:path';
import { chromium } from 'playwright';

const baseURL = process.env.OURDOCS_URL || 'http://127.0.0.1:4500';
const channel = process.env.PLAYWRIGHT_CHANNEL;
const captureDir = process.env.OURDOCS_SEARCH_SCREENSHOTS;
const browser = await chromium.launch({ ...(channel ? { channel } : {}) });
const title = 'Block search fixture ' + randomBytes(4).toString('hex');
const query = 'blockseeker' + randomBytes(4).toString('hex');
const importer = '/api/spaces/product/import';
const errors = [];

async function search(page, keyword = query) {
  await page.locator('#space-document-search-trigger').click();
  await page.locator('#space-document-search input').fill(keyword);
  const group = page.locator('.space-search-group').filter({ hasText: title });
  await group.waitFor();
  return group;
}

const highlight = (page, duration) => page.waitForFunction(duration =>
  document.getAnimations().some(animation => animation.id === 'search-block-highlight' &&
    animation.effect.getTiming().duration === duration), duration);

async function capture(page, name) {
  if (!captureDir) return;
  await mkdir(captureDir, { recursive: true });
  await page.screenshot({ path: join(captureDir, name + '.png') });
}

try {
  const context = await browser.newContext({
    baseURL, viewport: { width: 1360, height: 900 }, serviceWorkers: 'block',
  });
  const page = await context.newPage();
  page.setDefaultTimeout(6000);
  page.on('pageerror', error => errors.push(error.message));
  await page.goto('/login');
  await page.getByLabel('Username or email', { exact: true }).fill('alice');
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await page.locator('#space-document-search-trigger').waitFor();
  const data = Buffer.from('# Folded section\n\n' + Array.from({ length: 4 }, (_, index) =>
    query + ' ' + (index + 1) + '\n\n' + 'A separate filler paragraph for distance.\n\n'.repeat(22)).join(''));
  const headers = {
    'X-Ourdocs-Request': '1',
    'X-Ourdocs-Filename': 'Block-search.md',
    'Content-Type': 'application/octet-stream',
  };
  const prepared = await page.request.post(importer + '/preview', { headers, data });
  assert.equal(prepared.status(), 200, await prepared.text());
  const { digest } = await prepared.json();
  const created = await page.request.post(importer, {
    headers: {
      ...headers, 'X-Ourdocs-Title': title, 'X-Ourdocs-Import-Digest': digest,
      'X-Ourdocs-Import-Request': randomBytes(16).toString('hex'),
    },
    data,
  });
  assert.equal(created.status(), 201, await created.text());
  const path = '/documents/' + (await created.json()).id;

  const group = await search(page);
  const visibleBlocks = group.locator('a[href*="#block-"]:visible');
  assert.equal(await visibleBlocks.count(), 3);
  await group.getByText('4 matching blocks').click();
  assert.equal(await visibleBlocks.count(), 4);
  await capture(page, 'search-desktop');

  const fourth = group.getByRole('link', { name: query + ' 4' });
  const href = await fourth.getAttribute('href');
  await fourth.click();
  await page.waitForURL('**' + href);
  await highlight(page, 1300);
  const block = page.locator('.blocks-surface [data-block-id]').filter({ hasText: new RegExp('^' + query + ' 4$') });
  assert.equal(await block.evaluate(node => node.dataset.blockId), decodeURIComponent(href.split('#block-')[1]));
  await page.waitForFunction(() => !document.getAnimations().some(animation => animation.id === 'search-block-highlight'));

  await page.locator('[data-heading-toggle]').press('Enter');
  await block.waitFor({ state: 'hidden' });
  await search(page);
  await group.getByText('4 matching blocks').click();
  await fourth.press('Enter');
  await highlight(page, 1300);
  assert.ok(await block.evaluate(element => {
    const box = element.getBoundingClientRect();
    const viewport = element.closest('[data-editor-scrollport]').getBoundingClientRect();
    return box.top >= viewport.top && box.bottom <= viewport.bottom;
  }));

  await page.goto(href);
  await highlight(page, 1300);
  await search(page, title);
  await group.getByRole('link', { name: title }).click();
  await page.waitForURL('**' + path);
  const missing = await context.newPage();
  missing.on('pageerror', error => errors.push(error.message));
  await missing.goto(path + '#block-deleted');
  await missing.locator('.blocks-surface').waitFor();
  assert.equal(await missing.evaluate(() => document.getAnimations().filter(animation =>
    animation.id === 'search-block-highlight').length), 0);

  const mobile = await browser.newContext({
    baseURL, viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true,
    reducedMotion: 'reduce', serviceWorkers: 'block', storageState: await context.storageState(),
  });
  const touch = await mobile.newPage();
  touch.setDefaultTimeout(6000);
  touch.on('pageerror', error => errors.push(error.message));
  await touch.goto('/spaces/product');
  await touch.locator('#workspace-sidebar-navigation-trigger:visible').click();
  const mobileGroup = await search(touch);
  await capture(touch, 'search-mobile');
  await mobileGroup.getByRole('link', { name: query + ' 1' }).tap();
  await touch.waitForURL('**/documents/*#block-*');
  await highlight(touch, 1000);
  assert.deepEqual(errors, []);
  console.log('Document search passed on desktop and mobile.');
} finally {
  await browser.close();
}
