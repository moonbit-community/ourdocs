import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdir, mkdtemp, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from 'playwright';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';

const externalURL = process.env.OURDOCS_URL;
const port = process.env.OURDOCS_SEARCH_PORT || '4599';
const baseURL = externalURL || 'http://127.0.0.1:' + port;
const channel = process.env.PLAYWRIGHT_CHANNEL;
const captureDir = process.env.OURDOCS_SEARCH_SCREENSHOTS;
const title = 'Block search fixture ' + randomBytes(4).toString('hex');
const query = 'blockseeker' + randomBytes(4).toString('hex');
const importer = '/api/spaces/product/import';
const errors = [];
let browser, preview, directory;
let log = '';

async function startPreview() {
  await mkdir('.preview', { recursive: true });
  directory = await mkdtemp('.preview/document-search-');
  const env = {
    ...process.env,
    OURDOCS_PREVIEW_DIR: directory,
    OURDOCS_DB: join(directory, 'search.sqlite'),
    OURDOCS_PORT: port,
    OURDOCS_ORIGIN: baseURL,
  };
  delete env.OURDOCS_PG_DSN;
  preview = spawn(process.execPath, ['scripts/preview.mjs'], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  for (const stream of [preview.stdout, preview.stderr]) stream.on('data', bytes => { log += bytes; });
  for (let attempt = 0; attempt < 600; attempt++) {
    if (preview.exitCode !== null || preview.signalCode !== null) break;
    if (await fetch(baseURL + '/api/health', { signal: AbortSignal.timeout(200) })
      .then(response => response.ok, () => false)) return;
    await delay(100);
  }
  assert.fail('Search preview failed to start:\n' + log);
}

async function search(page, keyword = query) {
  await page.locator('#space-document-search-trigger').click();
  await page.locator('#space-document-search input').fill(keyword);
  const group = page.locator('.space-search-group').filter({ hasText: title });
  await group.waitFor();
  return group;
}

const matchHighlight = 'ourdocs-search-match';

async function highlightedText(page) {
  await page.waitForFunction(name => CSS.highlights.has(name), matchHighlight);
  return page.evaluate(name => [...CSS.highlights.get(name)].map(match => {
    const range = document.createRange();
    range.setStart(match.startContainer, match.startOffset);
    range.setEnd(match.endContainer, match.endOffset);
    return range.toString();
  }), matchHighlight);
}

function rgbChannels(color) {
  const channels = color.match(/[-\d.]+/g).slice(0, 3).map(Number);
  return color.startsWith('color(srgb ') ? channels.map(channel => Math.round(channel * 255)) : channels;
}

async function capture(page, name) {
  if (!captureDir) return;
  await mkdir(captureDir, { recursive: true });
  await page.screenshot({ path: join(captureDir, name + '.png') });
}

try {
  if (!externalURL) await startPreview();
  browser = await chromium.launch({ ...(channel ? { channel } : {}) });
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
  const words = ['one', 'two', 'three', 'four'];
  const data = Buffer.from('# Folded section\n\n' + words.map((word, index) => {
    const keyword = index === 3 ? `**${query.slice(0, 6)}**${query.slice(6)}` : query;
    return `Match ${keyword} ${word}.\n\n` + 'A separate filler paragraph for distance.\n\n'.repeat(22);
  }).join(''));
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
  const { id, updated_at: updatedAt } = await created.json();
  const path = '/documents/' + id;

  const group = await search(page);
  const updated = group.locator('time');
  await updated.waitFor();
  assert.equal(await updated.getAttribute('datetime'), updatedAt);
  assert.equal(await updated.textContent(), await updated.evaluate(time => {
    const zone = window[Symbol.for('ourdocs.timezone')];
    const date = new Intl.DateTimeFormat('en', {
      dateStyle: 'medium', timeStyle: 'short', timeZone: zone && zone !== 'system' ? zone : undefined,
    }).format(new Date(time.dateTime));
    return 'Updated ' + date;
  }));
  assert.ok(await group.getByRole('link', { name: title, exact: true }).isVisible());
  const visibleBlocks = group.locator('a[href*="#block-"]:visible');
  assert.equal(await visibleBlocks.count(), 3);
  const resultMatch = group.locator('mark').first();
  const searchMatchColors = await resultMatch.evaluate(mark => ({
    background: getComputedStyle(mark).backgroundColor,
    foreground: getComputedStyle(mark).color,
  }));
  assert.notEqual(searchMatchColors.background, 'rgba(0, 0, 0, 0)');
  await group.getByText('4 matching blocks').click();
  assert.equal(await visibleBlocks.count(), 4);
  await capture(page, 'search-desktop');

  const fourth = group.getByRole('link', { name: `Match ${query} four.` });
  const href = await fourth.getAttribute('href');
  await fourth.click();
  await page.waitForURL('**' + href);
  assert.deepEqual(await highlightedText(page), [query]);
  const block = page.locator('.blocks-surface [data-block-id][data-search-anchor]');
  assert.equal(await block.evaluate(node => node.dataset.blockId), decodeURIComponent(href.split('#block-')[1]));
  assert.equal(await block.evaluate(node => getComputedStyle(node).outlineStyle), 'solid');
  assert.equal(await block.evaluate(node => getComputedStyle(node).backgroundColor), 'rgba(0, 0, 0, 0)');
  assert.ok(await page.evaluate(name => [...CSS.highlights.get(name)]
    .some(range => range.startContainer !== range.endContainer), matchHighlight));
  const jumpedMatchColors = await page.evaluate(name => {
    const range = [...CSS.highlights.get(name)][0];
    return {
      background: getComputedStyle(range.startContainer.parentElement, `::highlight(${name})`).backgroundColor,
      foreground: getComputedStyle(range.startContainer.parentElement, `::highlight(${name})`).color,
    };
  }, matchHighlight);
  assert.deepEqual(rgbChannels(jumpedMatchColors.background), rgbChannels(searchMatchColors.background));
  assert.deepEqual(rgbChannels(jumpedMatchColors.foreground), rgbChannels(searchMatchColors.foreground));
  await capture(page, 'search-match-highlight');
  await page.waitForFunction(() => document.querySelector('[data-search-anchor]')
    ?.style.getPropertyValue('--search-match-strength'));
  await page.waitForFunction(name => !CSS.highlights.has(name), matchHighlight);
  assert.equal(await block.evaluate(node => getComputedStyle(node).outlineStyle), 'solid');

  await page.locator('[data-heading-toggle]').press('Enter');
  await block.waitFor({ state: 'hidden' });
  await search(page);
  await group.getByText('4 matching blocks').click();
  await fourth.press('Enter');
  assert.deepEqual(await highlightedText(page), [query]);
  assert.ok(await block.evaluate(element => {
    const box = element.getBoundingClientRect();
    const viewport = element.closest('[data-editor-scrollport]').getBoundingClientRect();
    return box.top >= viewport.top && box.bottom <= viewport.bottom;
  }));

  const direct = await context.newPage();
  direct.on('pageerror', error => errors.push(error.message));
  await direct.goto(href);
  await direct.locator('[data-search-anchor]').waitFor();
  assert.equal(await direct.evaluate(name => CSS.highlights.has(name), matchHighlight), false);
  await direct.close();
  await search(page, title);
  await group.getByRole('link', { name: title }).click();
  await page.waitForURL('**' + path);
  const missing = await context.newPage();
  missing.on('pageerror', error => errors.push(error.message));
  await missing.goto(path + '#block-deleted');
  await missing.locator('.blocks-surface').waitFor();
  assert.equal(await missing.locator('[data-search-anchor]').count(), 0);
  assert.equal(await missing.evaluate(name => CSS.highlights.has(name), matchHighlight), false);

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
  assert.ok(await mobileGroup.locator('time').isVisible());
  await capture(touch, 'search-mobile');
  await mobileGroup.getByRole('link', { name: `Match ${query} one.` }).tap();
  await touch.waitForURL('**/documents/*#block-*');
  assert.deepEqual(await highlightedText(touch), [query]);
  await touch.waitForFunction(name => !CSS.highlights.has(name), matchHighlight);
  assert.equal(await touch.locator('[data-search-anchor]').evaluate(node =>
    node.style.getPropertyValue('--search-match-strength')), '');
  assert.deepEqual(errors, []);
  console.log('Document search passed on desktop and mobile.');
} finally {
  try {
    if (browser) await closeBrowser(browser);
  } finally {
    if (preview) {
      await stopChildServer(preview);
      await writeFile(join(directory, 'server.log'), log);
    }
  }
}
