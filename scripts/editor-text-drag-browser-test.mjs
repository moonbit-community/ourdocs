import assert from 'node:assert/strict';
import { chromium, webkit } from 'playwright';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const compatibility = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await { chromium, webkit }[engine].launch({ headless: true });
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
if (compatibility) {
  await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
}
const page = await context.newPage();
const errors = [];
page.on('pageerror', error => errors.push(error.message));
const panel = page.locator('[data-editor-panel="editor.left"]');
const surface = panel.locator('.blocks-surface');
const peer = page.locator('[data-editor-panel="editor.right"] .blocks-surface');
const handle = panel.getByRole('button', { name: 'Drag to move selected text' });
const preview = page.locator('[data-drag-preview="text"]');
const caret = page.locator('.editor-text-drop-caret');
const frames = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));

async function select(anchor, focus) {
  await surface.evaluate((element, [anchor, focus]) => {
    element.focus();
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor, focus }));
  }, [anchor, focus]);
  await frames();
}

async function expectText(text) {
  await page.waitForFunction(text => {
    const entries = document[Symbol.for('ourdocs.blocks.input.v1')]?.entries;
    return entries?.size === 2 && [...entries.values()].every(entry => entry.state.text === text);
  }, text, { timeout: 5000 });
}

async function point(owner, block, offset, edge = 0.25) {
  return owner.locator('[data-block-id]').nth(block).evaluate((element, [offset, edge]) => {
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
    let node;
    while ((node = walker.nextNode())) {
      if (offset < node.length) break;
      offset -= node.length;
    }
    const range = document.createRange();
    range.setStart(node, offset);
    range.setEnd(node, offset + 1);
    const box = range.getClientRects()[0];
    return { x: box.left + box.width * edge, y: box.top + box.height / 2 };
  }, [offset, edge]);
}

async function pressHandle() {
  await handle.waitFor();
  const box = await handle.boundingBox();
  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
  await page.mouse.down();
}

async function dragTo(target) {
  await pressHandle();
  await page.mouse.move(target.x, target.y, { steps: 8 });
  await preview.waitFor({ timeout: 5000 });
}

async function expectCleanup() {
  await preview.waitFor({ state: 'detached' });
  assert.equal(await caret.count(), 0);
  assert.equal(await surface.getAttribute('data-input-suspended'), null);
  assert.equal(await page.evaluate(() => CSS.highlights.has('ourdocs-blocks-drag-source')), false);
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface.focus();
  await page.keyboard.press('ControlOrMeta+a');
  const initial = 'Alpha beta gamma\nDelta epsilon';
  await page.keyboard.insertText(initial);
  await expectText(initial);

  const sourceStart = await point(surface, 0, 6);
  const sourceEnd = await point(surface, 0, 11);
  await page.mouse.move(sourceStart.x, sourceStart.y);
  await page.mouse.down();
  await page.mouse.move(sourceEnd.x, sourceEnd.y, { steps: 8 });
  await page.mouse.up();
  await handle.waitFor();
  await panel.getByRole('button', { name: 'Bold', exact: true }).click();
  await frames();
  assert.equal(await panel.locator('.editor-selection-toolbar button').first().getAttribute('data-text-drag'),
    await surface.getAttribute('id'), 'the drag handle leads the selection toolbar');
  assert.deepEqual(await handle.evaluate(button => {
    const box = button.getBoundingClientRect();
    const icon = button.querySelector('.blocks-drag-grip-icon svg').getBoundingClientRect();
    return [box.width, icon.left - box.left, box.right - icon.right];
  }), [20, 1, 1], 'the desktop text drag handle has the shared horizontal grip insets');
  await pressHandle();
  await page.mouse.up();
  await expectCleanup();
  assert.equal(await handle.count(), 1, 'a click keeps the selected range available');

  await dragTo(await point(surface, 0, 0));
  await caret.waitFor({ timeout: 5000 });
  assert.equal(await preview.textContent(), 'beta ');
  assert.equal(await surface.locator('strong').textContent(), 'beta ', 'the source remains intact during the gesture');
  const sourceHighlight = await page.evaluate(() => {
    const highlight = CSS.highlights.get('ourdocs-blocks-drag-source');
    const text = [...(highlight || [])].map(bounds => {
      const range = document.createRange();
      range.setStart(bounds.startContainer, bounds.startOffset);
      range.setEnd(bounds.endContainer, bounds.endOffset);
      return range.toString();
    }).join('');
    const rule = [...document.styleSheets].flatMap(sheet => {
      try {
        return [...sheet.cssRules];
      } catch {
        return [];
      }
    }).find(rule => rule.selectorText === '::highlight(ourdocs-blocks-drag-source)');
    return { text, color: rule?.style.color };
  });
  assert.equal(sourceHighlight.text, 'beta ', 'the original range remains highlighted while dragging');
  assert.match(sourceHighlight.color, /editor-chrome-muted/, 'the dragged source uses the muted text color');
  await page.mouse.up();
  await expectCleanup();
  await expectText('beta Alpha gamma\nDelta epsilon');
  assert.equal(await surface.locator('strong').textContent(), 'beta ');
  assert.equal(await surface.evaluate(element => {
    return document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state.focus;
  }), 5);
  await page.keyboard.press('ControlOrMeta+z');
  await expectText(initial);
  assert.equal(await surface.locator('strong').textContent(), 'beta ');

  await select(11, 6);
  await dragTo(await point(surface, 1, 6));
  await caret.waitFor({ timeout: 5000 });
  await page.mouse.up();
  await expectCleanup();
  await expectText('Alpha gamma\nDelta beta epsilon');
  assert.equal(await surface.locator('[data-block-id]').nth(1).locator('strong').textContent(), 'beta ');
  await page.keyboard.press('ControlOrMeta+z');
  await expectText(initial);

  await select(6, 11);
  for (const target of [await point(surface, 0, 8), await point(peer, 1, 6)]) {
    await dragTo(target);
    assert.equal(await caret.isVisible(), false, 'a drop inside the selection or in another editor has no caret');
    await page.mouse.up();
    await expectCleanup();
    await expectText(initial);
  }

  await dragTo(await point(surface, 1, 6));
  await caret.waitFor({ timeout: 5000 });
  await page.keyboard.press('Escape');
  await page.mouse.up();
  await expectCleanup();
  await expectText(initial);

  await dragTo(await point(surface, 1, 6));
  await caret.waitFor({ timeout: 5000 });
  await surface.dispatchEvent('pointercancel', { pointerId: 1 });
  await expectCleanup();
  await page.mouse.up();
  await expectText(initial);

  await dragTo(await point(surface, 1, 12, 0.8));
  await caret.waitFor({ timeout: 5000 });
  await page.mouse.up();
  await expectCleanup();
  await expectText('Alpha gamma\nDelta epsilonbeta ');
  await page.keyboard.press('ControlOrMeta+z');
  await expectText(initial);

  await select(6, 11);
  await dragTo(await point(surface, 1, 6));
  await caret.waitFor({ timeout: 5000 });
  await peer.evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    entry.callback(JSON.stringify({ kind: 'replace', start: 8, end: 8, text: 'X', anchor: 0, focus: 0 }));
  });
  const edited = 'Alpha beXta gamma\nDelta epsilon';
  await expectText(edited);
  await frames();
  await page.mouse.up();
  await expectCleanup();
  await expectText(edited);
  assert.deepEqual(errors, []);
  console.log(`Text drag passed (${engine}${compatibility ? '; compatibility' : ''}).`);
} finally {
  await context.close();
  await browser.close();
}
