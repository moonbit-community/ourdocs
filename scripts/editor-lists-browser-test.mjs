import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit } from 'playwright';
import { chooseBlockType, openBlockActions } from './editor-test-actions.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const compatibility = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await ({ chromium, webkit }[engine]).launch({
  headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
if (compatibility) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const right = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const output = resolve(`.preview/editor-lists-${engine}${compatibility ? '-fallback' : ''}`);
await mkdir(output, { recursive: true });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const frames = () => page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
const projection = panel => surface(panel).evaluate(element => [...element.querySelectorAll('[data-block-id]')].map(block => [block.dataset.blockId, block.tagName, block.innerHTML]));
async function synced(expected) {
  await page.waitForFunction(expected => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    const surfaces = [...document.querySelectorAll('.blocks-surface')];
    const render = element => [...element.querySelectorAll('[data-block-id]')].map(block => [block.dataset.blockId, block.tagName, block.innerHTML]);
    return surfaces.length === 2 && surfaces.every(element => manager.entries.get(element.id).state.text === expected && [...element.querySelectorAll('[data-block-id]')].map(block => block.textContent).join('\n') === expected) && JSON.stringify(render(surfaces[0])) === JSON.stringify(render(surfaces[1]));
  }, expected);
}
async function select(index, start = 0, end = start) {
  await surface(left).locator('[data-block-id]').nth(index).scrollIntoViewIfNeeded();
  await surface(left).evaluate((element, { index, start, end }) => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const at = entry.state.leaves[index].start;
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: at + start, focus: at + end }));
  }, { index, start, end });
  await frames();
}
async function waitTags(tags) {
  await page.waitForFunction(tags => [...document.querySelectorAll('[data-editor-panel="editor.left"] .blocks-surface [data-block-id]')].map(block => block.hasAttribute('data-list-depth') ? 'LI' : block.tagName).join(',') === tags, tags.join(','));
}
try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface(left).click();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText('/bullet');
  await left.getByRole('option', { name: /Bulleted list/ }).waitFor();
  await page.keyboard.press('Enter');
  await waitTags(['LI']);
  await left.locator('[data-command-menu]').waitFor({ state: 'hidden' });
  check(await surface(left).locator('ul > li').count() === 1, 'slash command creates a semantic unordered list');
  const original = await surface(left).locator('li > [data-block-id]').getAttribute('data-block-id');
  await page.keyboard.insertText('First item');
  await page.keyboard.press('Enter');
  await page.keyboard.insertText('Second item');
  await page.keyboard.press('Enter');
  await waitTags(['LI', 'LI', 'LI']);
  check(await surface(left).locator('ul').count() === 1 && await surface(left).locator('ul > li').count() === 3, 'Enter continues one list without typed bullet characters');
  await page.keyboard.press('Enter');
  await waitTags(['LI', 'LI', 'LI', 'LI']);
  check(await surface(left).locator('li > [data-block-id]').first().getAttribute('data-block-id') === original, 'continuing the list retains the original item identity');
  await synced('First item\nSecond item\n\n');
  await page.keyboard.press('ControlOrMeta+z');
  await waitTags(['LI', 'LI', 'LI']);
  await page.keyboard.press('ControlOrMeta+Shift+z');
  await waitTags(['LI', 'LI', 'LI', 'LI']);
  check(true, 'Enter continues an empty item in one undoable step');
  await page.keyboard.press('Backspace');
  await waitTags(['LI', 'LI', 'LI', 'P']);
  await synced('First item\nSecond item\n\n');
  await page.keyboard.press('Backspace');
  await waitTags(['LI', 'LI', 'LI']);
  await select(2);
  await page.keyboard.press('Backspace');
  await waitTags(['LI', 'LI', 'P']);

  await select(0);
  await page.keyboard.press('Backspace');
  await waitTags(['P', 'LI', 'P']);
  check(await surface(left).locator('p').first().textContent() === 'First item', 'Backspace at the first item removes its list marker without deleting text');
  await page.keyboard.press('ControlOrMeta+z'); await waitTags(['LI', 'LI', 'P']);
  await select(1); await page.keyboard.press('Backspace'); await waitTags(['LI', 'P']);
  await synced('First itemSecond item\n');
  check(await surface(left).locator('li > [data-block-id]').first().textContent() === 'First itemSecond item', 'Backspace joins the last nonempty item to the adjacent list item');
  await page.keyboard.press('ControlOrMeta+z'); await waitTags(['LI', 'LI', 'P']);

  await select(1);
  await openBlockActions(left, await surface(left).locator('[data-block-id]').nth(1).getAttribute('data-block-id'));
  const menu = left.locator('[data-command-menu]');
  await menu.locator('[data-tip-active="true"]').filter({ hasText: 'Press Tab to indent or Shift+Tab to outdent' }).waitFor();
  check(await menu.locator('[data-tip-active="true"]').isVisible(), 'list block actions display the indentation tip');
  await page.keyboard.press('Escape');
  await menu.waitFor({ state: 'hidden' });

  await select(0, 0, 5); await left.getByRole('toolbar').waitFor();
  await left.getByRole('button', { name: 'Bold', exact: true }).click();
  await surface(left).locator('li strong').waitFor();
  check(await surface(left).locator('li strong').textContent() === 'First', 'list items preserve inline formatting and selection');
  await select(0); await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.press('ControlOrMeta+Shift+Digit7');
  await waitTags(['LI', 'LI', 'P']);
  await page.waitForFunction(() => document.querySelectorAll('[data-editor-panel="editor.left"] .blocks-surface ol > li').length === 2);
  check(await surface(left).locator('ol').count() === 1 && await surface(left).locator('ol strong').count() === 1, 'numbered-list shortcut converts a multi-block selection and preserves rich text');
  await select(2); await chooseBlockType(left, 'numbered-list'); await waitTags(['LI', 'LI', 'LI']);
  await select(0, 0, 5); await left.getByRole('toolbar').waitFor();
  check(await left.getByRole('toolbar').getByRole('button', { name: 'Turn into', exact: true }).count()===0, 'list text selections keep block conversion in the block menu');
  await select(1); await chooseBlockType(left, 'paragraph'); await waitTags(['LI', 'P', 'LI']);
  check(await surface(left).locator('ol').count() === 2, 'a paragraph splits adjacent ordered lists into independent sequences');
  await select(1); await chooseBlockType(left, 'numbered-list'); await waitTags(['LI', 'LI', 'LI']);
  check(await surface(left).locator('ol').count() === 1, 'converting the separating paragraph rejoins the ordered list');

  await select(0); await chooseBlockType(left, 'bulleted-list');
  check(await surface(left).locator('ul > li').count() === 1 && await surface(left).locator('ol > li').count() === 2, 'different list kinds have separate semantic containers');
  await select(0); await chooseBlockType(left, 'quote');
  await surface(left).locator('blockquote ul > li').waitFor();
  check(true, 'lists render correctly inside existing quote containers');
  await select(0); await chooseBlockType(left, 'quote');
  await page.waitForFunction(() => !document.querySelector('[data-editor-panel="editor.left"] blockquote'));

  await select(0, 0, 5); await page.keyboard.press('ControlOrMeta+k');
  await left.getByRole('textbox', { name: 'Link address', exact: true }).fill('https://example.com/list');
  await left.getByRole('button', { name: 'Apply link', exact: true }).click();
  await surface(left).locator('li a').waitFor();
  check(await surface(left).locator('li a').textContent() === 'First', 'links use the intended text range inside list items');
  await synced('First item\nSecond item\n');
  const beforeMove = await projection(left);
  await select(1); await page.keyboard.press('Alt+Shift+ArrowUp');
  await page.waitForFunction(id => document.querySelector('[data-editor-panel="editor.left"] [data-block-id]')?.dataset.blockId === id, beforeMove[1][0]);
  await synced('Second item\nFirst item\n');
  check((await projection(right))[1][0] === original && await surface(right).locator('ul a').textContent() === 'First', 'moving a list item retains identity rich text and converges across replicas');
  await surface(left).focus(); await page.keyboard.press('ControlOrMeta+z');
  await synced('First item\nSecond item\n');

  await page.getByRole('button', { name: 'Pause sync', exact: true }).click();
  await select(0); await page.keyboard.press('ControlOrMeta+Shift+Digit7');
  await surface(right).evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    entry.callback(JSON.stringify({ kind: 'text', start: 0, end: 0, text: 'Remote ', anchor: 7, focus: 7 }));
  });
  await page.getByRole('button', { name: 'Resume sync', exact: true }).click();
  await synced('Remote First item\nSecond item\n');
  check(await surface(left).locator('ol > li').count() === 3, 'concurrent list conversion and remote text insertion converge');

  await select(0); await page.keyboard.press('ControlOrMeta+a');
  const sample = 'Bring the team together\nCapture ideas with enough room for a longer item to wrap naturally on a narrow screen\nRead the shared notes\nAgree on the next step\nPut the plan into action';
  await page.keyboard.insertText(sample);
  await synced(sample);
  check(await surface(left).locator('ol > li').count() === 5, 'multiline paste continues the current list');
  for (const index of [0, 1]) {
    await select(index); await page.keyboard.press('ControlOrMeta+Shift+Digit8');
    await page.waitForFunction(count => document.querySelectorAll('[data-editor-panel="editor.left"] ul > li').length === count, index + 1);
    await synced(sample);
  }
  await page.waitForFunction(() => document.querySelectorAll('[data-editor-panel="editor.left"] ul > li').length === 2);
  await synced(sample);
  check(await surface(left).locator('ul > li').count() === 2 && await surface(left).locator('ol > li').count() === 3, 'mixed unordered and numbered lists render in independent groups');
  await select(3); await frames();
  const marker = await surface(left).locator('li').nth(3).evaluate(item => ({ display: getComputedStyle(item).display, type: getComputedStyle(item.parentElement).listStyleType }));
  check(marker.display === 'list-item' && marker.type === 'decimal', 'ordered markers come from native list layout');
  await page.screenshot({ path: resolve(output, 'desktop.png'), fullPage: true });
  await page.setViewportSize({ width: 390, height: 1000 });
  await select(3); await surface(left).locator('li').nth(3).hover(); await frames();
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'wrapped lists and block controls fit a narrow viewport');
  const hoveredId = await surface(left).locator('li').nth(3).locator('[data-block-id]').getAttribute('data-block-id');
  const rail = await left.locator(`[data-block-rail=${JSON.stringify(hoveredId)}]`).boundingBox();
  const item = await surface(left).locator('li').nth(3).boundingBox();
  check(rail.x + rail.width < item.x - 12 && Math.abs(rail.y - item.y) < 1.1, 'block controls leave the list marker gutter clear');
  await page.screenshot({ path: resolve(output, 'mobile.png'), fullPage: true });
  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  await surface(left).click(); await page.keyboard.press('ControlOrMeta+Shift+Digit8');
  check(await surface(left).locator('ol > li').count() === 3, 'read-only list types cannot be changed through shortcuts');
  check(errors.length === 0, `no browser errors: ${errors.join(', ')}`);
  console.log(`Editor lists passed (${assertions} assertions; ${engine}${compatibility ? ', compatibility' : ''}). Evidence: ${output}`);
} catch (error) {
  await page.screenshot({ path: resolve(output, 'failure.png'), fullPage: true });
  console.error(await surface(left).innerHTML());
  throw error;
} finally { await context.close(); await browser.close(); }
