import assert from 'node:assert/strict';
import { chromium, webkit } from 'playwright';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const browser = await ({ chromium, webkit }[engine]).launch({ headless: true });
const context = await browser.newContext({ viewport: { width: 1440, height: 1100 }, reducedMotion: 'reduce' });
if (process.env.OURDOCS_EDITOR_POLYFILL === '1') {
  await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
}
const page = await context.newPage();
page.setDefaultTimeout(10000);
const errors = [];
page.on('pageerror', error => errors.push(error.message));
const leftPanel = page.locator('[data-editor-panel="editor.left"]');
const rightPanel = page.locator('[data-editor-panel="editor.right"]');
const left = leftPanel.locator('.blocks-surface');
const right = rightPanel.locator('.blocks-surface');
const tree = panel => panel.locator('.panel-footer pre').textContent();
const textBlock = (surface, selector, text) => surface.locator(selector).filter({ hasText: text });
const button = heading => heading.locator('[data-heading-toggle]');
const ids = surface => surface.locator('[data-block-id]').evaluateAll(nodes => nodes.map(node => node.dataset.blockId));
const frames = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));

async function waitForOrder(firstHeading) {
  await page.waitForFunction(id => {
    const editors = [...document.querySelectorAll('[data-editor-panel] .blocks-surface')];
    return editors.length === 2 && editors.every(editor => editor.querySelector('h2')?.dataset.blockId === id);
  }, firstHeading);
}

async function fold(heading, expanded) {
  await heading.hover();
  await button(heading).click();
  await page.waitForFunction(({ id, expanded }) => {
    const disclosure = document.querySelector(`[data-editor-panel="editor.left"] [data-heading-toggle="${CSS.escape(id)}"]`);
    return disclosure?.getAttribute('aria-expanded') === String(expanded);
  }, { id: await heading.getAttribute('data-block-id'), expanded });
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await left.focus();
  await page.keyboard.press('ControlOrMeta+a');
  await left.evaluate(element => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', [
      '<p>Before the sections</p><h2>First section</h2><p>First detail</p>',
      '<h3>Nested section</h3><ul><li>List parent<ul><li>List child</li></ul></li></ul>',
      '<table><tr><td>Cell A</td><td>Cell B</td></tr></table>',
      '<h2>Second section</h2><p>Second detail</p>',
      '<h1>Higher heading</h1><p>Higher detail</p><h2>Heading without content</h2>',
    ].join(''));
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  });
  const first = textBlock(left, 'h2', 'First section');
  const second = textBlock(left, 'h2', 'Second section');
  const nested = textBlock(left, 'h3', 'Nested section');
  const standalone = textBlock(left, 'h2', 'Heading without content');
  const firstDetail = textBlock(left, 'p', 'First detail');
  const secondDetail = textBlock(left, 'p', 'Second detail');
  const higher = textBlock(left, 'h1', 'Higher heading');
  const table = left.locator('[data-table-id]');
  await button(first).waitFor();
  await textBlock(right, 'h2', 'Heading without content').waitFor();
  await page.mouse.move(5, 5);
  const initialTree = await tree(leftPanel);
  const initialIds = await ids(left);
  assert.equal(await button(standalone).count(), 0);
  assert.equal(await button(first).evaluate(el => getComputedStyle(el).opacity), '0');
  await first.hover();
  assert.equal(await button(first).evaluate(el => getComputedStyle(el).opacity), '1');
  const sourceId = await first.getAttribute('data-block-id');
  const targetId = await second.getAttribute('data-block-id');
  const handle = leftPanel.locator(`[data-block-rail=${JSON.stringify(sourceId)}] [data-drag-handle]`);
  await handle.waitFor();
  const headingBounds = await first.boundingBox();
  const iconBounds = await button(first).boundingBox();
  const railBounds = await handle.boundingBox();
  assert.ok(railBounds.x + railBounds.width <= iconBounds.x + .1 && iconBounds.x + iconBounds.width <= headingBounds.x + .1);

  const headingMenu = leftPanel.locator('[data-command-menu]');
  const moveTip = headingMenu.locator('[data-tips] [data-tip-active="true"]');
  const collapseSection = headingMenu.getByRole('menuitem', { name: 'Collapse section', exact: true });
  const expandSection = headingMenu.getByRole('menuitem', { name: 'Expand section', exact: true });
  await handle.click();
  await moveTip.waitFor();
  assert.match(await moveTip.textContent(), /Collapse the heading, then drag it to move the entire section\./);
  assert.equal(await expandSection.count(), 0);
  await collapseSection.click();
  await headingMenu.waitFor({ state: 'hidden' });
  await firstDetail.waitFor({ state: 'hidden' });
  assert.equal(await button(first).getAttribute('aria-expanded'), 'false');
  assert.equal(await textBlock(right, 'p', 'First detail').isVisible(), true);

  await first.hover();
  await handle.press('ArrowDown');
  await expandSection.waitFor();
  assert.equal(await collapseSection.count(), 0);
  assert.equal(await expandSection.getAttribute('data-active'), 'true');
  await headingMenu.press('Enter');
  await headingMenu.waitFor({ state: 'hidden' });
  await firstDetail.waitFor();
  assert.equal(await button(first).getAttribute('aria-expanded'), 'true');

  await standalone.hover();
  const standaloneId = await standalone.getAttribute('data-block-id');
  await leftPanel.locator(`[data-block-rail=${JSON.stringify(standaloneId)}] [data-drag-handle]`).click();
  await headingMenu.waitFor();
  assert.equal(await collapseSection.count() + await expandSection.count(), 0);
  await page.keyboard.press('Escape');
  await headingMenu.waitFor({ state: 'hidden' });

  await fold(nested, false);
  await table.waitFor({ state: 'hidden' });
  await fold(first, false);
  await firstDetail.waitFor({ state: 'hidden' });
  assert.equal(await nested.isVisible(), false);
  assert.equal(await second.isVisible(), true);
  assert.equal(await textBlock(right, 'p', 'First detail').isVisible(), true);
  assert.equal(await tree(leftPanel), initialTree);
  assert.equal(await tree(rightPanel), initialTree);
  await page.mouse.move(5, 5);
  assert.deepEqual(await button(first).evaluate(el => {
    const { opacity, pointerEvents, visibility } = getComputedStyle(el);
    return [opacity, pointerEvents, visibility];
  }), ['1', 'auto', 'visible']);
  await button(first).click();
  await firstDetail.waitFor();
  await page.mouse.move(5, 5);
  assert.equal(await button(first).evaluate(el => getComputedStyle(el).opacity), '0');
  assert.equal(await button(nested).getAttribute('aria-expanded'), 'false');
  assert.equal(await table.isVisible(), false);
  await fold(nested, true);
  await table.waitFor();

  await firstDetail.click();
  await fold(first, false);
  const readSelection = () => left.evaluate(element => {
    const state = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
    return { focus: state.focus, leaves: state.leaves.map(({ id, start, text }) => ({ id, start, end: start + text.length })) };
  });
  let selection = await readSelection();
  assert.equal(selection.focus, selection.leaves.find(leaf => leaf.id === sourceId).end);
  await left.focus();
  await page.keyboard.press('ArrowDown');
  selection = await readSelection();
  const secondLeaf = selection.leaves.find(leaf => leaf.id === targetId);
  assert.ok(selection.focus >= secondLeaf.start && selection.focus <= secondLeaf.end);
  await page.keyboard.press('Home');
  await page.keyboard.press('Backspace');
  await firstDetail.waitFor();
  assert.equal(await tree(leftPanel), initialTree);

  await button(first).focus();
  await page.keyboard.press('Space');
  await firstDetail.waitFor({ state: 'hidden' });
  assert.equal(await button(first).getAttribute('aria-expanded'), 'false');
  await fold(second, false);
  await secondDetail.waitFor({ state: 'hidden' });
  assert.equal(await higher.isVisible(), true);

  await first.hover();
  await handle.hover();
  const from = await handle.boundingBox();
  const to = await second.boundingBox();
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2);
  await page.mouse.down();
  await page.mouse.move(to.x + 55, to.y + to.height - 2, { steps: 9 });
  const slot = left.locator('.editor-drop-indicator');
  await slot.waitFor();
  assert.equal(await slot.getAttribute('data-drop-target'), targetId);
  assert.equal(await slot.getAttribute('data-drop-placement'), 'after-heading-section');
  assert.deepEqual(await button(first).evaluate(el => {
    const { pointerEvents, visibility } = getComputedStyle(el);
    return [pointerEvents, visibility];
  }), ['none', 'visible']);
  assert.equal(await tree(leftPanel), initialTree);
  await page.mouse.up();
  await waitForOrder(targetId);
  const movedIds = await ids(left);
  const secondIndex = initialIds.indexOf(targetId);
  assert.deepEqual(movedIds, [initialIds[0], ...initialIds.slice(secondIndex, secondIndex + 2), ...initialIds.slice(1, secondIndex), ...initialIds.slice(secondIndex + 2)]);
  assert.deepEqual(await ids(right), movedIds);
  assert.equal(await firstDetail.isVisible(), false);
  assert.equal(await secondDetail.isVisible(), false);
  assert.equal(await textBlock(right, 'p', 'First detail').isVisible(), true);
  assert.equal(await right.locator('[data-table-id]').isVisible(), true);
  await page.keyboard.press('ControlOrMeta+z');
  await waitForOrder(sourceId);
  assert.deepEqual(await ids(left), initialIds);
  assert.deepEqual(await ids(right), initialIds);
  await fold(first, true);
  await firstDetail.waitFor();

  await page.setViewportSize({ width: 390, height: 844 });
  await first.hover();
  await handle.waitFor();
  await frames();
  const narrowRail = await handle.boundingBox();
  const narrowFold = await button(first).boundingBox();
  const narrowHeading = await first.boundingBox();
  assert.ok(narrowFold.x >= 0 && narrowFold.x + narrowFold.width <= narrowHeading.x + .1);
  assert.ok(narrowRail.x >= 0 && (narrowRail.x + narrowRail.width <= narrowFold.x + .1 || narrowRail.x >= narrowHeading.x + narrowHeading.width - .1));
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth > innerWidth), false);
  await fold(first, false);
  await firstDetail.waitFor({ state: 'hidden' });
  await leftPanel.getByRole('button', { name: 'Make read-only', exact: true }).click();
  await fold(first, true);
  await firstDetail.waitFor();
  assert.equal(await left.getAttribute('aria-readonly'), 'true');
  assert.deepEqual(errors, []);
  console.log(`Heading folding passed (${engine}).`);
} finally {
  await browser.close();
}
