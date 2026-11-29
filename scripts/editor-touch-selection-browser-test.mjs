import assert from 'node:assert/strict';
import { chromium, webkit } from 'playwright';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const browser = await { chromium, webkit }[engine].launch();
const context = await browser.newContext({
  viewport: { width: 430, height: 820 },
  isMobile: true,
  hasTouch: true,
  reducedMotion: 'reduce',
});
if (process.env.OURDOCS_EDITOR_POLYFILL === '1') {
  await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined }));
}
context.setDefaultTimeout(9000);
const page = await context.newPage();
const nativeTouch = engine === 'chromium' ? await context.newCDPSession(page) : null;
const panel = page.locator('[data-editor-panel="editor.left"]');
const surface = panel.locator('.blocks-surface');
const handles = panel.locator('[data-selection-handle]:visible');
const toolbar = panel.locator('[data-floating-panel="selection"]');
const errors = [];
page.on('pageerror', error => errors.push(error.message));

async function setDocument(html) {
  await surface.focus();
  await page.keyboard.press('ControlOrMeta+a');
  await surface.evaluate((element, html) => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', html);
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  }, html);
}

function state() {
  return surface.evaluate(element => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    const entry = manager.entries.get(element.id);
    const { anchor, focus, text } = entry.state;
    return {
      anchor, focus, selection: text.slice(Math.min(anchor, focus), Math.max(anchor, focus)),
      active: document.activeElement === element, attached: manager.attached === entry,
    };
  });
}

async function point(word, index = 1) {
  return surface.getByText(word, { exact: false }).first().evaluate((element, { word, index }) => {
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
    let node;
    while ((node = walker.nextNode())) {
      const start = node.data.indexOf(word);
      if (start < 0) continue;
      const range = document.createRange();
      range.setStart(node, start + index);
      range.setEnd(node, start + index + 1);
      const rect = range.getBoundingClientRect();
      return { x: rect.x + rect.width * .4, y: rect.y + rect.height / 2 };
    }
    throw Error('Missing text: ' + word);
  }, { word, index });
}

async function touch(type, point) {
  await nativeTouch.send('Input.dispatchTouchEvent', {
    type,
    touchPoints: point ? [{ ...point, id: 1 }] : [],
  });
}

async function swipe(start, dx, dy) {
  await touch('touchStart', start);
  for (let step = 1; step <= 8; step++) {
    await touch('touchMove', { x: start.x + dx * step / 8, y: start.y + dy * step / 8 });
  }
  // Lift after scrolling settles so inertia does not move the next tap target.
  await page.waitForTimeout(200);
  await touch('touchEnd');
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface.waitFor();
  await setDocument('<p>Alpha beta gamma delta.</p><p>Second paragraph here.</p>' +
    '<table><colgroup><col data-ourdocs-column-width="320"><col data-ourdocs-column-width="320"><col data-ourdocs-column-width="320"></colgroup><tr><td>First column</td><td>Second column</td><td>Third column</td></tr></table>' +
    Array.from({ length: 20 }, (_, i) => '<p>Scroll row ' + i + '</p>').join(''));
  await surface.getByText('Scroll row 19', { exact: true }).waitFor();
  await panel.locator('h2').first().click();
  await page.evaluate(() => window.scrollTo(0, 0));
  await page.waitForFunction(() => !document.activeElement?.matches('.blocks-surface'));
  const original = await state();
  const beta = await point('beta');
  if (nativeTouch) {
    await swipe(beta, 0, -Math.min(100, beta.y - 15));
    await page.waitForFunction(() => window.scrollY > 20);
    assert.deepEqual(await state(), original, 'scrolling from text does not focus the editor or change its selection');
    await page.evaluate(() => { window.scrollTo(0, 0); });
    await page.waitForFunction(() => window.scrollY === 0);
  }

  const tap = await point('beta');
  await page.touchscreen.tap(tap.x, tap.y);
  const single = await state();
  assert.ok(single.active && single.anchor === single.focus, 'one tap positions the caret');
  await page.touchscreen.tap(tap.x, tap.y);
  await handles.first().waitFor();
  assert.equal((await state()).selection, 'beta', 'two taps select the word');
  assert.equal(await handles.count(), 2, 'the selected word has two endpoints');
  await toolbar.waitFor();
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] [data-floating-panel="selection"]')?.dataset.positioning === 'docked');

  if (nativeTouch) {
    const beforeScroll = await state();
    const second = await point('paragraph');
    await swipe(second, 0, -Math.min(100, second.y - 10));
    await page.waitForFunction(() => window.scrollY > 20);
    assert.deepEqual(await state(), beforeScroll, 'a swipe preserves the existing range and editor focus');
    await page.evaluate(() => window.scrollTo(0, 0));
    const end = panel.getByRole('button', { name: 'Adjust selection end' });
    await end.waitFor();
    const box = await end.boundingBox();
    const target = await point('paragraph', 5);
    // Grab inside the handle, then drag relative to its text endpoint.
    await touch('touchStart', { x: box.x + 5, y: box.y + 9 });
    await touch('touchMove', { x: target.x + 5, y: target.y + 18 });
    await page.waitForFunction(() => {
      const element = document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');
      const { anchor, focus, text } = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
      return text.slice(Math.min(anchor, focus), Math.max(anchor, focus)).includes('Second para');
    });
    await touch('touchEnd');
    assert.match((await state()).selection, /^beta gamma delta\.\nSecond para/, 'dragging the end can extend selection into the next paragraph');

    const start = panel.getByRole('button', { name: 'Adjust selection start' });
    const startBox = await start.boundingBox();
    const alpha = await point('Alpha', 0);
    await touch('touchStart', { x: startBox.x + 23, y: startBox.y + 9 });
    await touch('touchMove', { x: alpha.x - 1, y: alpha.y + 16 });
    await touch('touchEnd');
    assert.match((await state()).selection, /^Alpha beta gamma delta\.\nSecond para/, 'dragging the start preserves the other endpoint');

    const scroller = surface.locator('.blocks-table-scroller');
    const horizontalStart = await point('First column');
    const selectionBeforePan = await state();
    await swipe({ x: horizontalStart.x + 90, y: horizontalStart.y }, -115, 0);
    await page.waitForFunction(el => el.scrollLeft > 20, await scroller.elementHandle());
    assert.deepEqual(await state(), selectionBeforePan, 'horizontal table scrolling leaves document selection alone');
  }

  await page.waitForTimeout(350);
  const collapse = await point('gamma');
  await page.touchscreen.tap(collapse.x, collapse.y);
  await handles.first().waitFor({ state: 'hidden' });
  assert.equal((await state()).selection, '', 'tapping text collapses the range');
  assert.deepEqual(errors, []);
  console.log(`Touch selection passed (${engine}${nativeTouch ? ', native touch scrolling and drag' : ', touch taps'}).`);
} finally {
  await browser.close();
}
