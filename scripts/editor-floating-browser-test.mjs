import assert from 'node:assert/strict';
import { mkdir, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit } from 'playwright';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const fallback = process.env.OURDOCS_ANCHOR_FALLBACK === '1';
const browser = await ({ chromium, webkit }[engine]).launch({
  headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, reducedMotion: 'reduce' });
if (fallback) await context.addInitScript(() => {
  const supports = CSS.supports.bind(CSS);
  CSS.supports = (...args) => args[0] === 'anchor-name' ? false : supports(...args);
});
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const right = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const output = resolve(`.preview/editor-floating-${engine}${fallback ? '-fallback' : ''}`);
await mkdir(output, { recursive: true });
const frames = () => page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };

async function selectBlock(panel, index, selection = true) {
  await surface(panel).locator('[data-block-id]').nth(index).scrollIntoViewIfNeeded();
  await surface(panel).evaluate((element, { index, selection }) => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id), leaf = entry.state.leaves[index];
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: leaf.start + 2, focus: leaf.start + (selection ? 16 : 2) }));
  }, { index, selection });
  await frames();
}
async function measure(panel, index, scrollContainer = false, selector = '[data-floating-panel]') {
  return surface(panel).evaluate((element, { index, scrollContainer, selector }) => new Promise(resolve => {
    const chrome = document.querySelector(`[data-editor-chrome="${element.id}"]`);
    const panel = chrome.querySelector(selector), anchor = element.parentElement.querySelector('[data-editor-anchor]');
    const scroller = scrollContainer ? element.closest('.editor-panel') : window;
    const block = element.querySelectorAll('[data-block-id]')[index];
    const position = () => {
      const r = block.getBoundingClientRect(), p = panel.getBoundingClientRect();
      return { x: p.left - r.left, y: p.top - r.top, top: p.top, anchor: r.top };
    };
    const baseline = position(), samples = [];
    let writes = 0;
    const observer = new MutationObserver(records => { writes += records.length; });
    if (anchor) observer.observe(anchor, { attributes: true, attributeFilter: ['style'] });
    let count = 0;
    const tick = () => {
      samples.push(position());
      if (count++ === 24) {
        observer.disconnect();
        resolve({ error: Math.max(...samples.map(p => Math.max(Math.abs(p.x - baseline.x), Math.abs(p.y - baseline.y)))), anchorWrites: writes, samples });
      } else { scroller.scrollBy(0, count <= 12 ? 3 : -3); requestAnimationFrame(tick); }
    };
    requestAnimationFrame(tick);
  }), { index, scrollContainer, selector });
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface(left).waitFor();
  await page.waitForFunction(() => [...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()].every(entry => entry.element));
  await surface(left).evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const text = Array.from({ length: 35 }, (_, i) => `Paragraph ${i}: Words for scrolling a selection toolbar through a long document.`).join('\n');
    entry.callback(JSON.stringify({ kind: 'text', start: 0, end: entry.state.text.length, text, anchor: 0, focus: 0 }));
  });
  await selectBlock(left, 12);
  const toolbar = left.locator('[data-floating-panel="selection"]'); await toolbar.waitFor(); await frames();
  check(await toolbar.getAttribute('data-positioning') === (fallback ? 'fallback' : 'anchor'), 'the expected CSS-anchor or compatibility path is active');
  const initialPlacement = await toolbar.evaluate(panel => {
    const owner = document.getElementById(panel.closest('[data-editor-chrome]').dataset.editorChrome);
    const selection = document[Symbol.for('ourdocs.blocks.input.v1')].geometry(owner.id);
    const box = panel.getBoundingClientRect();
    return { selectionTop: selection.top, panelBottom: box.bottom, panelHeight: box.height };
  });
  check(initialPlacement.selectionTop > initialPlacement.panelHeight + 16 && initialPlacement.panelBottom <= initialPlacement.selectionTop - 7, 'selection toolbar prefers above the selection when space permits');
  const pageScroll = await measure(left, 12);
  check(pageScroll.error <= 1, `selection toolbar follows every scroll frame: ${JSON.stringify(pageScroll)}`);
  check(pageScroll.anchorWrites === 0, 'scrolling leaves the content anchor coordinates unchanged');
  await page.screenshot({ path: resolve(output, 'selection-scroll.png') });
  await surface(left).locator('[data-block-id]').nth(12).hover();
  await left.locator('[data-block-rail]').waitFor(); await frames();
  const railScroll = await measure(left, 12, false, '[data-block-rail]');
  check(railScroll.error <= 1, `block controls follow every scroll frame: ${JSON.stringify(railScroll)}`);

  await page.keyboard.press('ControlOrMeta+k');
  await left.getByRole('dialog').waitFor(); await frames();
  const linkScroll = await measure(left, 12);
  check(linkScroll.error <= 1, `link form follows its selection while the input owns focus: ${JSON.stringify(linkScroll)}`);
  // Force the state-before-render interval that remote delivery can expose.
  const pendingPlacement = await surface(left).evaluate(element => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    const entry = manager.entries.get(element.id);
    const input = document.querySelector(`[data-editor-chrome="${element.id}"] [data-link-dialog] input`);
    entry.callback(JSON.stringify({ kind: 'text', start: 0, end: 0, text: 'Prefix ', anchor: entry.state.anchor + 7, focus: entry.state.focus + 7 }));
    const geometryPending = manager.geometry(element.id) === null;
    document[Symbol.for('ourdocs.chrome.position.v1')].get(element.id).place();
    return { geometryPending, visibility: getComputedStyle(input).visibility };
  });
  check(pendingPlacement.geometryPending, 'the regression places a form before its updated document has rendered');
  check(pendingPlacement.visibility === 'visible', 'a positioned link form stays visible while replacement geometry is pending');
  await frames();
  check(await left.getByRole('textbox', { name: 'Link address', exact: true }).evaluate(input => input === document.activeElement), 'rendering the updated document preserves native link-input focus');
  await left.getByRole('textbox', { name: 'Link address', exact: true }).fill('https://example.com/scroll');
  await left.getByRole('button', { name: 'Apply link', exact: true }).click();
  check(await surface(left).locator('a[href="https://example.com/scroll"]').textContent() === 'ragraph 12: Wo', 'scrolling the link form retains the captured text selection');

  await selectBlock(left, 12, false);
  await page.evaluate(() => scrollBy(0, 200)); await frames();
  await page.keyboard.press('Alt+F10');
  const menu = left.locator('[data-command-menu]'); await menu.waitFor(); await frames();
  const initialScroll = await page.evaluate(() => scrollY);
  await page.keyboard.press('End'); await frames();
  check(await page.evaluate(() => scrollY) === initialScroll, 'menu keyboard navigation scrolls only the option list');
  check(await surface(left).getAttribute('aria-activedescendant') === await menu.locator('[aria-selected="true"]').getAttribute('id'), 'menu navigation keeps its active option accessible');
  await page.keyboard.press('Home'); await frames();
  const menuScroll = await measure(left, 12);
  check(menuScroll.error <= 1, `block menu stays anchored while the document scrolls: ${JSON.stringify(menuScroll)}`);
  await page.keyboard.press('Escape');

  // A nested editor scroller shares its scroll chain with the DOM anchor.
  await left.evaluate(element => { element.style.height = '620px'; element.style.overflow = 'auto'; });
  await selectBlock(left, 6); await toolbar.waitFor(); await frames();
  const nested = await measure(left, 6, true);
  check(nested.error <= 1, `nested scrolling preserves selection alignment: ${JSON.stringify(nested)}`);
  await surface(left).locator('[data-block-id]').nth(6).hover();
  await left.locator('[data-block-rail]').waitFor(); await frames();
  const nestedRail = await measure(left, 6, true, '[data-block-rail]');
  check(nestedRail.error <= 1, `nested scrolling preserves block control alignment: ${JSON.stringify(nestedRail)}`);
  await left.evaluate(element => { element.style.removeProperty('height'); element.style.removeProperty('overflow'); element.scrollTop = 0; });

  await page.setViewportSize({ width: 390, height: 844 });
  await selectBlock(left, 12); await toolbar.waitFor(); await frames();
  const narrow = await toolbar.boundingBox();
  check(narrow.x >= 7 && narrow.x + narrow.width <= 383, 'CSS-anchor positioning keeps the toolbar inside the narrow viewport');
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'the selection anchor introduces no horizontal overflow');
  await page.screenshot({ path: resolve(output, 'narrow-toolbar.png') });
  await surface(left).evaluate(element => {
    const rect = document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);
    scrollBy(0, rect.top - 12);
  });
  await frames();
  const flipped = await toolbar.boundingBox();
  check(flipped.y >= 7 && flipped.y + flipped.height <= 837, 'the toolbar flips below a selection near the viewport top');

  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  await page.waitForFunction(() => !document.querySelector('[data-editor-anchor]'));
  check(await page.locator('[data-editor-anchor]').count() === 0, 'read-only mode retires the selection anchor');
  check(await surface(left).locator('[style*="anchor-name"]').count() === 0, 'read-only mode restores block anchor styles');
  await left.getByRole('button', { name: 'Enable editing', exact: true }).click();

  await page.setViewportSize({ width: 1440, height: 900 });
  await selectBlock(right, 12); await right.getByRole('toolbar').waitFor(); await frames();
  check(await page.locator('[data-editor-anchor]').count() === 1, 'switching editors retires the previous selection anchor');
  const peerAnchor = await right.locator('[data-floating-panel="selection"]').evaluate(element => getComputedStyle(element).getPropertyValue('position-anchor'));
  if (!fallback) check(peerAnchor.includes(await surface(right).getAttribute('id')), 'multiple editors use distinct CSS anchor names');
  await page.getByRole('button', { name: "Unmount Bob's editor", exact: true }).click();
  await page.waitForFunction(() => !document.querySelector('[data-editor-anchor]'));
  check(await page.locator('[data-editor-anchor]').count() === 0, 'unmount disposes selection anchors and positioning subscriptions');
  check(errors.length === 0, `no browser exceptions: ${errors.join(', ')}`);
  await writeFile(resolve(output, 'scroll-metrics.json'), JSON.stringify({ pageScroll, railScroll, linkScroll, menuScroll, nested, nestedRail }, null, 2));
  console.log(`Floating editor positioning passed (${assertions} assertions; ${engine}${fallback ? ', fallback' : ', CSS anchor'}). Evidence: ${output}`);
} finally { await context.close(); await browser.close(); }
