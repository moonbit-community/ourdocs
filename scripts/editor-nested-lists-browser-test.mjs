import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit } from 'playwright';
import { chooseBlockType } from './editor-test-actions.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const compatibility = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await ({ chromium, webkit }[engine]).launch({ headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
const context = await browser.newContext({ viewport: { width: 1440, height: 1100 }, reducedMotion: 'reduce' });
if (compatibility) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const right = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const output = resolve('.preview/editor-nested-lists-' + engine + (compatibility ? '-fallback' : ''));
await mkdir(output, { recursive: true });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const frames = () => page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
const depths = panel => surface(panel).locator('[data-block-id]').evaluateAll(nodes => nodes.map(node => +(node.dataset.listDepth ?? -1)));
async function waitDepths(expected) {
  await page.waitForFunction(expected => {
    const surfaces = [...document.querySelectorAll('.blocks-surface')];
    const values = element => [...element.querySelectorAll('[data-block-id]')].map(node => +(node.dataset.listDepth ?? -1));
    return surfaces.length === 2 && surfaces.every(element => JSON.stringify(values(element)) === JSON.stringify(expected));
  }, expected);
}
async function select(index, offset = 0, endIndex = index, endOffset = offset, panel = left) {
  await surface(panel).evaluate((element, values) => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const [index, offset, endIndex, endOffset] = values;
    element.querySelectorAll('[data-block-id]')[index].scrollIntoView({ block: 'nearest' });
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: entry.state.leaves[index].start + offset, focus: entry.state.leaves[endIndex].start + endOffset }));
  }, [index, offset, endIndex, endOffset]);
  await frames();
}
async function reset(text, list = true) {
  await surface(left).focus(); await frames(); await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText(text); await frames();
  await select(0); await page.keyboard.press('ControlOrMeta+a');
  if (list) await page.keyboard.press('ControlOrMeta+Shift+Digit7');
  else await chooseBlockType(left, 'paragraph');
  await frames();
}
async function undo(expected) {
  await surface(left).focus(); await page.keyboard.press('ControlOrMeta+z'); await waitDepths(expected);
}
try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await page.waitForFunction(() => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    return manager?.entries.size === 2 && [...manager.entries.values()].every(entry => entry.element);
  });
  await surface(left).focus();
  await page.keyboard.press('ControlOrMeta+a');
  await surface(left).evaluate(element => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', '<ul><li>Parent<ul><li><br></li></ul></li><li>Next</li></ul>');
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  });
  await waitDepths([0, 1, 0]);
  await select(1);
  await page.keyboard.press('Backspace');
  await waitDepths([0, -1, 0]);
  const parent = surface(left).locator(':scope > ul > li').first();
  const paragraph = parent.locator(':scope > [data-list-content] > p');
  await paragraph.waitFor();
  await page.keyboard.insertText('Paragraph inside the parent');
  await paragraph.filter({ hasText: 'Paragraph inside the parent' }).waitFor();
  check(await parent.locator(':scope > ul').count() === 0, 'Backspace turns the only empty child into content and places the caret inside');
  await select(0, 0, 1, 'Paragraph inside'.length);
  const exported = await surface(left).evaluate(element => {
    const clipboardData = new DataTransfer();
    element.dispatchEvent(new ClipboardEvent('copy', { clipboardData, bubbles: true, cancelable: true }));
    return [clipboardData.getData('text/html'), clipboardData.getData('text/plain')];
  });
  check(exported[0].includes('<li>Parent<span data-ourdocs-list-paragraph="true"><br>Paragraph inside</span></li>') &&
    exported[1] === '- Parent\n  Paragraph inside', 'copy keeps a selected content paragraph inside its list item');
  await select(2, 4);
  await surface(left).evaluate((element, html) => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', html);
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  }, exported[0].replace('data-open-end="true"', 'data-open-end="false"'));
  await surface(left).locator('[data-list-content] > p').filter({ hasText: /^Paragraph inside$/ }).waitFor();
  check(true, 'HTML-only paste restores a list content paragraph as its own block');
  await undo([0, -1, 0]);
  await undo([0, -1, 0]);
  await undo([0, 1, 0]);
  await reset('Plan together\nCapture ideas with enough room for a long item to wrap naturally on a narrow screen\n讨论方案 👩🏽‍💻\nChoose the next step\nShip the plan');
  await waitDepths([0, 0, 0, 0, 0]);
  const identities = await surface(left).locator('[data-block-id]').evaluateAll(nodes => nodes.map(node => node.dataset.blockId));
  await select(1, 4); await page.keyboard.press('Tab'); await waitDepths([0, 1, 0, 0, 0]);
  check(await surface(left).locator('ol > li > ol > li').count() === 1, 'Tab creates a semantic nested list under the preceding item');
  await select(2, 2); await page.keyboard.press('Tab'); await page.keyboard.press('Tab'); await waitDepths([0, 1, 2, 0, 0]);
  const markers = await surface(left).locator('ol').evaluateAll(nodes => nodes.map(node => getComputedStyle(node).listStyleType));
  check(JSON.stringify(markers) === JSON.stringify(['decimal', 'lower-alpha', 'lower-roman']), 'ordered levels rotate decimal alphabetic and roman markers');
  check(JSON.stringify(await surface(left).locator('[data-block-id]').evaluateAll(nodes => nodes.map(node => node.dataset.blockId))) === JSON.stringify(identities), 'indentation retains every block identity');
  const openContentArea = async () => {
    await select(1);
    await page.keyboard.press('Alt+F10');
    await left.locator('[data-command-menu] [data-menu-item="open-list-content"]').click();
    await waitDepths([0, 1, -1, 2, 0, 0]);
  };
  await openContentArea();
  const content = surface(left).locator('[data-list-content]');
  check(await content.evaluate(area => {
    const item = area.parentElement;
    return getComputedStyle(item).listStyleType === 'lower-alpha' &&
      area.getBoundingClientRect().left === item.firstElementChild.getBoundingClientRect().left;
  }), 'a content area keeps the native alphabetic marker and the item text alignment');
  const contentId = await content.locator('[data-block-id]').getAttribute('data-block-id');
  await openContentArea();
  const insideContent = await surface(left).evaluate((element, id) => {
    const { leaves, focus } = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
    return leaves.find(leaf => leaf.id === id)?.start === focus;
  }, contentId);
  check(insideContent && await content.locator('[data-block-id]').count() === 1, 'reopening the existing content area restores its caret without adding a block');
  await undo([0, 1, 2, 0, 0]);
  await select(2, 2);
  await page.keyboard.press('Shift+Tab'); await waitDepths([0, 1, 1, 0, 0]);
  await undo([0, 1, 2, 0, 0]);
  check(true, 'Tab and Shift+Tab work in the middle of list text, and outdent is one local undo item');
  await select(1); await page.keyboard.press('Shift+Tab'); await waitDepths([0, 0, 1, 0, 0]);
  await undo([0, 1, 2, 0, 0]);
  check(true, 'parent indentation carries descendants while retaining relative depth');
  await select(3, 0, 4, 0); await page.keyboard.press('Tab'); await waitDepths([0, 1, 2, 1, 0]);
  await undo([0, 1, 2, 0, 0]);
  check(true, 'multi item indentation excludes the item at the selection end boundary');
  await select(1); await page.keyboard.press('ControlOrMeta+Shift+Digit8'); await frames();
  check((await depths(left))[1] === 1 && await surface(left).locator('ul[data-list-style="1"]').count() === 1, 'converting a nested item preserves its level and changes its native marker');
  await undo([0, 1, 2, 0, 0]);
  await select(0); await page.keyboard.press('ControlOrMeta+a'); await page.keyboard.press('ControlOrMeta+Shift+Digit8'); await frames();
  const bullets = await surface(left).locator('ul').evaluateAll(nodes => nodes.map(node => getComputedStyle(node).listStyleType));
  check(JSON.stringify(bullets) === JSON.stringify(['disc', 'circle', 'square']), 'bulleted levels rotate disc circle and square markers');
  await select(3); await page.keyboard.press('Tab'); await waitDepths([0, 1, 2, 1, 0]);
  await select(1); await page.keyboard.press('ControlOrMeta+Enter'); await waitDepths([0, 1, -1, 2, 1, 0]);
  const nestedItems = surface(left).locator('ul[data-list-style="1"] > li');
  check(await nestedItems.count() === 2 && await nestedItems.evaluateAll(items => items.every(item => getComputedStyle(item).listStyleType === 'circle')), 'adding a content area keeps native hollow circles on the item and its sibling');
  await undo([0, 1, 2, 1, 0]);
  await undo([0, 1, 2, 0, 0]);
  await select(0); await page.keyboard.press('ControlOrMeta+a'); await page.keyboard.press('ControlOrMeta+Shift+Digit7');
  await select(2); await page.keyboard.press('ArrowUp'); await frames();
  const focus = await surface(left).evaluate(element => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state.focus);
  const previousRange = await surface(left).evaluate(element => { const leaf = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state.leaves[1]; return [leaf.start, leaf.start + leaf.text.length]; });
  check(focus >= previousRange[0] && focus <= previousRange[1], 'Arrow Up from a nested item reaches the preceding visual row');
  await select(2, 2); await page.keyboard.press('Shift+Enter'); await frames();
  check((await depths(left)).length === 5 && await surface(left).locator('[data-block-id]').nth(2).textContent().then(text => text.includes('\n')), 'Shift Enter inserts a rendered soft line break without another list marker');
  await undo([0, 1, 2, 0, 0]);
  await select(1); await chooseBlockType(left, 'duplicate'); await waitDepths([0, 1, 2, 1, 2, 0, 0]);
  check(true, 'duplicating a parent copies its subtree with fresh identities');
  await undo([0, 1, 2, 0, 0]);
  await select(0); await page.keyboard.press('Alt+Shift+ArrowDown'); await waitDepths([0, 0, 1, 2, 0]);
  check(await surface(left).locator('[data-block-id]').first().textContent() === 'Choose the next step', 'keyboard movement carries the entire parent subtree');
  await undo([0, 1, 2, 0, 0]);
  await select(1); await chooseBlockType(left, 'delete'); await waitDepths([0, 0, 0]);
  await undo([0, 1, 2, 0, 0]);
  check(true, 'parent deletion and undo restore nested formatting on both replicas');
  await select(0, 'Plan together'.length); await page.keyboard.press('Enter'); await waitDepths([0, 0, 1, 2, 0, 0]);
  const parentItems = surface(left).locator(':scope > ol > li');
  check(await parentItems.first().locator('ol').count() === 0 &&
    await parentItems.nth(1).locator('ol li').count() === 2 &&
    await parentItems.nth(1).locator(':scope > [data-block-id]').textContent() === '',
  'Enter at a parent end creates the next sibling before the descendants');
  const siblingCaret = await surface(left).evaluate(element => {
    const state = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
    return state.anchor === state.leaves[1].start && state.focus === state.anchor;
  });
  check(siblingCaret, 'the new list item receives the caret');
  await undo([0, 1, 2, 0, 0]);
  const blocks = surface(left).locator('[data-block-id]');
  await blocks.first().hover();
  await page.waitForFunction(() => {
    const panel=document.querySelector('[data-editor-panel="editor.left"]');
    return panel.querySelector('[data-block-rail]')?.dataset.blockRail===panel.querySelector('[data-block-id]')?.dataset.blockId;
  });
  const handle = await left.locator('[data-drag-handle]').boundingBox();
  const target = await blocks.nth(3).boundingBox();
  await page.mouse.move(handle.x + handle.width / 2, handle.y + handle.height / 2);
  await page.mouse.down();
  await page.mouse.move(target.x + 80, target.y + target.height - 2, { steps: 12 });
  await page.locator('.editor-drop-indicator').waitFor(); await frames();
  check(await page.locator('.editor-drag-preview').textContent().then(text => text.includes('讨论方案')), 'parent drag previews the whole subtree');
  await page.mouse.up(); await waitDepths([0, 0, 1, 2, 0]);
  check(await blocks.first().textContent() === 'Choose the next step', 'pointer sorting moves descendants with the parent');
  await undo([0, 1, 2, 0, 0]);
  await select(2); await page.keyboard.press('End'); await page.keyboard.press('Enter'); await waitDepths([0, 1, 2, 2, 0, 0]);
  await page.keyboard.insertText('Another nested sibling');
  await page.keyboard.press('Home');
  await page.keyboard.press('Enter'); await waitDepths([0, 1, 2, 2, 2, 0, 0]);
  const withBlank = await blocks.evaluateAll(nodes => nodes.map(node => node.dataset.blockId));
  await select(3);
  await page.keyboard.press('Backspace'); await waitDepths([0, 1, 2, 2, 0, 0]);
  check(await blocks.nth(3).textContent() === 'Another nested sibling', 'Backspace deletes a middle empty item and preserves the next nested sibling');
  assert.deepEqual(await blocks.evaluateAll(nodes => nodes.map(node => node.dataset.blockId)), withBlank.filter((_, index) => index !== 3));
  await undo([0, 1, 2, 2, 2, 0, 0]);
  assert.deepEqual(await blocks.evaluateAll(nodes => nodes.map(node => node.dataset.blockId)), withBlank);
  await undo([0, 1, 2, 2, 0, 0]);
  await undo([0, 1, 2, 2, 0, 0]);
  await frames();
  check(await blocks.nth(3).textContent() === '', 'undo restores the empty sibling for the Enter test');
  await select(3);
  await page.keyboard.press('Enter'); await waitDepths([0, 1, 2, 2, 2, 0, 0]);
  await page.keyboard.insertText('New nested item');
  await blocks.nth(4).filter({ hasText: 'New nested item' }).waitFor();
  check(await blocks.nth(3).textContent() === '', 'Enter on an empty nested item creates a sibling and moves the caret into it');
  await select(2);
  await page.keyboard.press('Backspace');
  await frames();
  check(await blocks.nth(2).textContent() === '讨论方案 👩🏽‍💻', 'the first nested item keeps its own text');
  await select(3);
  await page.keyboard.type('Middle');
  await blocks.nth(3).filter({ hasText: 'Middle' }).waitFor();
  await select(3);
  await page.keyboard.press('Backspace'); await waitDepths([0, 1, 2, 2, 0, 0]);
  check(await blocks.nth(2).textContent() === '讨论方案 👩🏽‍💻Middle', 'Backspace joins a middle item to the preceding sibling');
  await select(3, 'New nested item'.length);
  await page.keyboard.press('Enter'); await waitDepths([0, 1, 2, 2, 2, 0, 0]);
  await page.keyboard.press('Backspace'); await waitDepths([0, 1, 2, 2, 0, 0]);
  check(await blocks.nth(4).textContent() === 'Choose the next step', 'a shallower following item keeps the preceding blank inside the overall list');
  await select(3);
  await page.keyboard.press('Backspace'); await waitDepths([0, 1, 2, 0, 0]);
  check(await blocks.nth(2).textContent() === '讨论方案 👩🏽‍💻MiddleNew nested item', 'Backspace joins the last sibling at its depth to the preceding adjacent item');
  await undo([0, 1, 2, 2, 0, 0]);
  await select(4);
  await page.keyboard.press('Backspace'); await frames();
  assert.deepEqual(await depths(left), [0, 1, 2, 2, 0, 0]);
  check(await blocks.nth(4).textContent() === 'Choose the next step', 'Backspace does not merge across intervening nested items');
  await reset('Plan together\nCapture ideas with enough room for a long item to wrap naturally on a narrow screen\n讨论方案 👩🏽‍💻\nChoose the next step\nShip the plan');
  await select(1); await page.keyboard.press('Tab'); await select(2); await page.keyboard.press('Tab'); await page.keyboard.press('Tab');
  await waitDepths([0, 1, 2, 0, 0]);
  await select(0); await page.keyboard.press('Tab'); await waitDepths([0, 1, 2, 0, 0]);
  check(true, 'the first item cannot create an orphaned indentation level');
  await select(1, 3); await page.screenshot({ path: resolve(output, 'desktop.png'), fullPage: true });
  await page.setViewportSize({ width: 390, height: 1100 });
  await select(3); await chooseBlockType(left, 'indent-list'); await waitDepths([0, 1, 2, 1, 0]);
  await select(3); await chooseBlockType(left, 'outdent-list'); await waitDepths([0, 1, 2, 0, 0]);
  check(true, 'touch users can indent and outdent through the block menu');
  await select(2); await frames();
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'nested CJK emoji and long wrapped items fit the narrow viewport');
  const text = await surface(left).locator('[data-block-id]').nth(2).boundingBox();
  check(text.width > 150, 'three levels retain useful writing room on a narrow screen');
  await page.screenshot({ path: resolve(output, 'mobile.png'), fullPage: true });
  await page.setViewportSize({ width: 1440, height: 1100 });
  await reset('-', false); await select(0, 1); await page.keyboard.press('Space'); await waitDepths([0]);
  check(await surface(left).locator('ul > li').count() === 1 && await surface(left).locator('[data-block-id]').textContent() === '', 'typing a bullet prefix and space creates a list without literal marker text');
  await undo([-1]);
  check(await surface(left).locator('p').textContent() === '- ', 'automatic list creation undo restores complete Markdown source');
  await page.keyboard.press('ControlOrMeta+a'); await page.keyboard.insertText('1.'); await page.keyboard.press('Space'); await waitDepths([0]);
  check(await surface(left).locator('ol > li').count() === 1, 'typing a numbered prefix and space creates an ordered list');
  await page.keyboard.insertText('First'); await page.keyboard.press('Enter'); await page.keyboard.insertText('Second'); await frames();
  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  await surface(left).focus(); await page.keyboard.press('Tab'); await frames();
  check(JSON.stringify(await depths(left)) === '[0,0]', 'read-only Tab cannot change list structure');
  await left.getByRole('button', { name: 'Enable editing', exact: true }).click();
  await select(0); await page.keyboard.press('ControlOrMeta+a');
  await surface(left).evaluate(element => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', '<table><tr><td><ul><li>Parent</li><li>Middle words</li></ul></td><td>Next cell</td></tr></table>');
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  });
  await waitDepths([0, 0, -1]);
  await select(1, 4); await page.keyboard.press('Tab'); await waitDepths([0, 1, -1]);
  await page.keyboard.press('Shift+Tab'); await waitDepths([0, 0, -1]);
  const caret = await surface(left).evaluate(element => {
    const state = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
    return state.focus - state.leaves[1].start;
  });
  check(caret === 4, 'list indentation inside a table preserves the caret within text');
  check(errors.length === 0, 'no browser errors: ' + errors.join(', '));
  console.log('Nested lists passed (' + assertions + ' assertions; ' + engine + (compatibility ? ', compatibility' : '') + '). Evidence: ' + output);
} catch (error) {
  await page.screenshot({ path: resolve(output, 'failure.png'), fullPage: true });
  console.error(await surface(left).innerHTML()); throw error;
} finally { await context.close(); await browser.close(); }

