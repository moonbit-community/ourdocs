import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit } from 'playwright';
import { chooseBlockType, openTableActions, revealTableControls } from './editor-test-actions.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const compatibility = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await ({ chromium, webkit }[engine]).launch({
  headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 1100 }, reducedMotion: 'reduce' });
if (compatibility) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage();
const errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const surface = left.locator('.blocks-surface');
const blocks = surface.locator('[data-block-id]');
const output = resolve(`.preview/editor-drop-indicators-${engine}${compatibility ? '-fallback' : ''}`);
await mkdir(output, { recursive: true });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const frames = () => page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
const snapshot = () => blocks.evaluateAll(elements => elements.map(element => ({ id: element.dataset.blockId, text: element.textContent, depth: element.dataset.listDepth, tag: element.tagName, quote: element.closest('[data-quote-id]')?.dataset.quoteId })));
async function settle() {
  await page.waitForFunction(() => {
    const surfaces = [...document.querySelectorAll('.blocks-surface')];
    const content = surface => [...surface.querySelectorAll('[data-block-id]')].map(element => ({
      id: element.dataset.blockId, depth: element.dataset.listDepth, tag: element.tagName, html: element.innerHTML, quoted: !!element.closest('blockquote'),
    }));
    return surfaces.length === 2 && JSON.stringify(content(surfaces[0])) === JSON.stringify(content(surfaces[1]));
  });
  await frames();
}
async function select(index) {
  await surface.evaluate((element, index) => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const position = entry.state.leaves[index].start;
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: position, focus: position }));
  }, index);
  await frames();
}
async function convert(index, command) {
  await select(index); await chooseBlockType(left, command); await settle();
}
async function fixture() {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface.waitFor(); await surface.focus();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText('Move this paragraph\nPlan together\nCapture details\nDiscuss options\nChoose next step\nKeep a paragraph\nA heading\nQuoted destination');
  await settle(); await select(0);
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.press('ControlOrMeta+Shift+Digit8'); await settle();
  await select(2); await page.keyboard.press('Tab'); await settle();
  await select(3); await page.keyboard.press('Tab'); await page.keyboard.press('Tab'); await settle();
  await convert(0, 'paragraph'); await convert(5, 'paragraph');
  await convert(6, 'heading2'); await convert(7, 'paragraph'); await convert(7, 'quote');
  const structure = await snapshot();
  check(JSON.stringify(structure.map(block => block.depth ?? '-')) === JSON.stringify(['-', '0', '1', '2', '0', '-', '-', '-']), 'fixture has paragraphs, a nested list, a heading and a quote: ' + JSON.stringify(structure));
}
async function beginDrag(sourceId, targetId, after) {
  const source = surface.locator(`[data-block-id=${JSON.stringify(sourceId)}]`);
  const target = surface.locator(`[data-block-id=${JSON.stringify(targetId)}]`);
  await source.scrollIntoViewIfNeeded(); await source.hover();
  const handle = await left.locator(`[data-block-rail=${JSON.stringify(sourceId)}] [data-drag-handle]`).boundingBox();
  const to = await target.boundingBox();
  await page.mouse.move(handle.x + handle.width / 2, handle.y + handle.height / 2); await page.mouse.down();
  await page.mouse.move(to.x + Math.min(50, to.width / 2), after ? to.y + to.height - 2 : to.y + 2, { steps: 12 });
  await page.locator('.editor-drop-indicator').waitFor(); await frames();
  assert.equal(await surface.locator('[data-drag-source-preview]').count(), 0);
}

async function checkHandleOutline(index) {
  const source = blocks.nth(index);
  const sourceId = await source.getAttribute('data-block-id');
  const handle = left.locator(`[data-block-rail=${JSON.stringify(sourceId)}] [data-drag-handle]`);
  const outline = surface.locator('[data-drag-source-preview]');
  await source.hover();
  await handle.waitFor();
  check(await outline.count() === 0, 'hovering text alone leaves the source unoutlined');
  const before = await source.boundingBox();
  await handle.hover();
  await outline.waitFor();
  const visual = await outline.evaluate(element => {
    const border = getComputedStyle(element, '::after');
    const block = element.matches('li') ? element.querySelector(':scope > [data-block-id]') : element;
    return { id: block.dataset.blockId, opacity: getComputedStyle(element).opacity, border: border.borderStyle, radius: border.borderRadius, inset: parseFloat(border.insetInlineStart) };
  });
  check(visual.id === sourceId && visual.opacity === '1' && visual.border === 'dashed' && visual.radius === '4px', 'the handle outlines the draggable source at full opacity');
  if (index === 2) check(visual.inset < 0, 'the outline includes the nested list marker gutter');
  assert.deepEqual(await source.boundingBox(), before);
  await source.hover();
  await outline.waitFor({ state: 'detached' });
}
async function checkTableHandleOutline() {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface.click();
  await page.keyboard.press('ControlOrMeta+a');
  await surface.evaluate(element => {
    const data = new DataTransfer();
    data.setData('text/html', '<p>Before</p><table><tr><td>Owner</td><td>Status</td></tr><tr><td>Alice</td><td>Ready</td></tr></table><table><colgroup><col data-ourdocs-column-width="900"><col data-ourdocs-column-width="300"></colgroup><tr><td>Wide</td><td>Table</td></tr></table>');
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
  });
  const tables = surface.locator(':scope > [data-table-id]');
  const narrow = tables.first();
  await tables.nth(1).waitFor();
  const menu = await openTableActions(narrow);
  await menu.locator('[data-menu-item=table-alignment]').hover();
  await menu.getByRole('menuitemradio', { name: 'Align center' }).click();
  await menu.waitFor({ state: 'hidden' });
  await page.keyboard.press('Escape');
  const inspectOutline = async (table, label) => {
    const handle = table.locator(':scope > [data-table-axis-controls] > [data-table-block-handle]');
    await revealTableControls(handle);
    await handle.hover();
    await table.locator('xpath=self::*[@data-drag-source-preview]').waitFor();
    const geometry = await table.evaluate(element => {
      const viewport = element.querySelector(':scope > .blocks-table-scroller').getBoundingClientRect();
      const grid = element.querySelector(':scope > .blocks-table-scroller > .blocks-table-grid').getBoundingClientRect();
      const outline = getComputedStyle(element, '::after');
      const left = element.getBoundingClientRect().left + parseFloat(outline.left) + parseFloat(outline.marginLeft);
      return {
        left,
        right: left + parseFloat(outline.width),
        expectedLeft: Math.max(grid.left, viewport.left),
        expectedRight: Math.min(grid.right, viewport.right),
        border: outline.borderStyle,
      };
    });
    check(geometry.border === 'dashed' &&
      Math.abs(geometry.left - geometry.expectedLeft) < 1 &&
      Math.abs(geometry.right - geometry.expectedRight) < 1,
    label + ': the dashed border matches the visible table edges: ' + JSON.stringify(geometry));
    await page.mouse.move(5, 5);
  };
  await inspectOutline(narrow, 'Centered narrow table');
  const wide = tables.nth(1);
  const scroller = wide.locator(':scope > .blocks-table-scroller');
  await scroller.evaluate(element => { element.scrollLeft = 40; });
  check(await scroller.evaluate(element => element.scrollLeft) === 40, 'the wide table is horizontally scrolled');
  await inspectOutline(wide, 'Horizontally scrolled wide table');
}
async function inspect(name, sourceIndex, targetIndex, after, capture = false) {
  const before = await snapshot(), source = before[sourceIndex], target = before[targetIndex];
  const isList = source.depth !== undefined;
  await beginDrag(source.id, target.id, after);
  const preview = await page.locator('.editor-drop-indicator').evaluate(line => {
    const rect = line.getBoundingClientRect(), style = getComputedStyle(line), surface = line.closest('.blocks-surface');
    const border = getComputedStyle(line, '::after');
    return { left: rect.left, right: rect.right, height: rect.height, lineHeight: parseFloat(getComputedStyle(surface).lineHeight),
      position: style.position, border: border.borderBlockStartStyle, radius: border.borderRadius, target: line.dataset.dropTarget, after: line.dataset.dropAfter,
      previous: line.previousElementSibling?.outerHTML.slice(0,120), next: line.nextElementSibling?.outerHTML.slice(0,120) };
  });
  check(preview.target === target.id && preview.after === String(after), name + ': preview uses the intended insertion boundary: ' + JSON.stringify({target,preview}));
  check(preview.position === 'relative' && preview.border === 'dashed' && preview.radius === '4px' && Math.abs(preview.height - preview.lineHeight) < 1, name + ': the dashed slot occupies one body line in the destination flow');
  check(JSON.stringify(await snapshot()) === JSON.stringify(before), name + ': showing the slot leaves the document order and text intact');
  if (capture) await page.screenshot({ path: resolve(output, name + '.png'), fullPage: true });
  await page.mouse.up(); await settle();
  const dropped = await snapshot();
  check(JSON.stringify(dropped) !== JSON.stringify(before), name + ': drop changes order, level or quote membership before testing undo: ' + JSON.stringify(preview));
  const moved = surface.locator(`[data-block-id=${JSON.stringify(source.id)}]`);
  const actual = await moved.evaluate(element => {
    const rect = element.getBoundingClientRect();
    const listed = element.parentElement.matches('li');
    let outer = element.closest('ul,ol');
    while (outer?.parentElement.matches('li')) outer = outer.parentElement.parentElement;
    return { left: listed ? outer.getBoundingClientRect().left : rect.left, right: rect.right, list: listed, tag: element.tagName };
  });
  check(actual.list === isList && actual.tag === source.tag, name + ': dropping retains the source block type');
  check(Math.abs(preview.left - actual.left) < 1 && Math.abs(preview.right - actual.right) < 1, name + ': indicator spans the content column and includes any marker gutter');
  if (name.includes('paragraph-list')) check(await surface.locator(':scope > ul').count() === 2, name + ': a paragraph splits a list instead of becoming an item');
  await surface.focus(); await page.keyboard.press('ControlOrMeta+z');
  await page.waitForFunction(before => {
    const elements = [...document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]')];
    return JSON.stringify(elements.map(element => ({ id: element.dataset.blockId, text: element.textContent, depth: element.dataset.listDepth, tag: element.tagName, quote: element.closest('[data-quote-id]')?.dataset.quoteId }))) === JSON.stringify(before);
  }, before);
  await settle();
  const restored = await snapshot();
  check(JSON.stringify(restored) === JSON.stringify(before), name + ': one undo restores all block types and levels: ' + JSON.stringify({ before, restored }));
}
try {
  await checkTableHandleOutline();
  await fixture();
  await checkHandleOutline(0);
  await checkHandleOutline(2);
  await inspect('desktop-paragraph-list', 0, 1, true, true);
  await inspect('desktop-paragraph-nested', 0, 2, false);
  await inspect('desktop-heading-nested', 6, 2, true);
  await inspect('desktop-list-paragraph', 4, 5, true, true);
  await inspect('desktop-nested-paragraph', 2, 5, true);
  await inspect('desktop-list-nested', 4, 2, false, true);
  await inspect('desktop-parent-list', 1, 4, true);
  await inspect('desktop-paragraph-quote', 0, 7, false);
  await inspect('desktop-list-quote', 4, 7, true);
  await convert(4, 'numbered-list');
  await inspect('desktop-numbered-nested', 4, 2, false);
  await inspect('desktop-numbered-paragraph', 4, 5, true);
  // Rebuild the fixture before changing viewport so each mode starts with the same types.
  await fixture(); await page.setViewportSize({ width: 390, height: 1100 });
  await inspect('mobile-paragraph-nested', 0, 3, true, true);
  await inspect('mobile-list-paragraph', 4, 5, true, true);
  await inspect('mobile-list-nested', 4, 2, true);
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'drop indicators do not widen the narrow viewport');
  check(errors.length === 0, 'no browser exceptions: ' + errors.join(', '));
  console.log(`Drop indicators passed (${assertions} assertions; ${engine}${compatibility ? ', compatibility' : ''}). Evidence: ${output}`);
} catch (error) {
  await page.screenshot({ path: resolve(output, 'failure.png'), fullPage: true });
  throw error;
} finally { await context.close(); await browser.close(); }
