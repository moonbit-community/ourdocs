import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, firefox, webkit } from 'playwright';
import { chooseBlockType } from './editor-test-actions.mjs';
import { pngPixelSamples } from './image-test-fixtures.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const compatibility = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await ({ chromium, firefox, webkit }[engine]).launch({
  headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 1100 }, reducedMotion: 'reduce' });
if (compatibility) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const right = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const toolbar = left.locator('[data-floating-panel="selection"]');
const output = resolve(`.preview/editor-pointer-selection-${engine}${compatibility ? '-fallback' : ''}`);
await mkdir(output, { recursive: true });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const frames = () => page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
async function replace(text) {
  await surface(left).focus(); await frames(); await page.keyboard.press('ControlOrMeta+a');
  if (text) await page.keyboard.insertText(text);
  else await page.keyboard.press('Backspace');
  await page.waitForFunction(text => {
    const entries = [...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()];
    return entries.length === 2 && entries.every(entry => entry.state.text === text);
  }, text);
  await frames();
}
async function select(start, end = start) {
  await surface(left).evaluate((element, [anchor, focus]) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor, focus }));
  }, [start, end]);
  await frames();
}
async function point(offset, edge = 0.4) {
  await frames();
  return surface(left).evaluate((element, [offset, edge]) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const leaf = entry.state.leaves.find(leaf => offset <= leaf.start + leaf.text.length);
    const block = [...element.querySelectorAll('[data-block-id]')].find(block => block.dataset.blockId === leaf.id);
    const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
    let remaining = offset - leaf.start, node;
    while ((node = walker.nextNode())) {
      if (remaining < node.length) break;
      remaining -= node.length;
    }
    const range = document.createRange();
    if (node) { range.setStart(node, remaining); range.setEnd(node, remaining + 1); }
    else range.selectNodeContents(block);
    const rect = range.getClientRects()[0] || block.getBoundingClientRect();
    return { x: rect.left + Math.max(1, rect.width * edge), y: rect.top + rect.height / 2 };
  }, [offset, edge]);
}
async function state() {
  await frames();
  return surface(left).evaluate(element => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    const { anchor, focus, text } = manager.entries.get(element.id).state;
    const highlight = CSS.highlights.get('ourdocs-blocks-selection');
    const highlighted = [...(highlight || [])].map(bounds => {
      const range = document.createRange();
      range.setStart(bounds.startContainer, bounds.startOffset); range.setEnd(bounds.endContainer, bounds.endOffset);
      return range.toString();
    }).join('');
    const native = document.getSelection();
    return { anchor, focus, selected: text.slice(Math.min(anchor, focus), Math.max(anchor, focus)), highlighted,
      native: native?.toString(), nativeInContent: element.contains(native?.anchorNode) || element.contains(native?.focusNode),
      input: [manager.context.selectionStart, manager.context.selectionEnd] };
  });
}
async function selected(expected, message) {
  const actual = await state();
  check(actual.selected === expected, `${message}: ${JSON.stringify(actual)}`);
  check(actual.highlighted === expected.replaceAll('\n', '').replaceAll('\u2028', '\n') && !(actual.native && actual.nativeInContent), message + ': the custom highlight matches the logical selection: ' + JSON.stringify(actual));
  check(JSON.stringify(actual.input) === JSON.stringify([Math.min(actual.anchor, actual.focus), Math.max(actual.anchor, actual.focus)]), message + ': native input selection stays synchronized');
  return actual;
}
async function checkSpaceHighlight(offset, expected) {
  // A registered Highlight can be invisible in WebKit. Sample a space to avoid glyph ink.
  const { x, y } = await point(offset, 0.5);
  const clip = { x: Math.floor(x), y: Math.floor(y), width: 1, height: 1 };
  const [pixel] = pngPixelSamples(await page.screenshot({ clip, scale: 'css' }));
  const [red, , blue] = pixel;
  check((blue - red > 20) === expected, `space at ${offset} should be ${expected ? 'highlighted' : 'clear'}, got rgb(${pixel})`);
}
async function click(offset, clickCount, edge) {
  const hit = await point(offset, edge);
  const target = await page.evaluate(hit => document.elementFromPoint(hit.x, hit.y)?.closest('[data-block-id]')?.textContent, hit);
  check(target !== undefined, `mouse hit at ${offset} targets document text: ${JSON.stringify({ hit, target })}`);
  await page.mouse.click(hit.x, hit.y, { clickCount });
}
try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface(left).waitFor();
  await page.waitForFunction(() => {
    const entries = document[Symbol.for('ourdocs.blocks.input.v1')]?.entries;
    return entries?.size === 2 && [...entries.values()].every(entry => entry.element);
  });
  await replace('Alpha beta, gamma delta.');
  await select(0); await chooseBlockType(left, 'paragraph'); await frames();
  await click(7, 2);
  await selected('beta', 'double-click selects the word under the mouse');
  await toolbar.waitFor();
  await page.screenshot({ path: resolve(output, 'double-click.png'), fullPage: true });
  await click(7, 3);
  await selected('Alpha beta, gamma delta.', 'triple-click selects the entire paragraph');
  await click(7, 1);
  const collapsed = await state();
  check(collapsed.anchor === collapsed.focus && !collapsed.highlighted, 'single-click collapses a multi-click selection');
  await click(0, 1);
  await page.keyboard.down('Shift'); await click(4, 1); await page.keyboard.up('Shift');
  await selected('Alph', 'Shift-click keeps character-based range extension');

  await click(9, 2, 0.85);
  await selected('beta', 'double-click on the right half of a word-ending glyph stays on that word');
  await click(10, 2);
  await selected(',', 'double-click can select punctuation');
  await click(11, 2);
  await selected(' ', 'double-click can select whitespace');
  await toolbar.waitFor();
  await checkSpaceHighlight(11, true);

  const origin = await point(7), forward = await point(14), backward = await point(2);
  await page.mouse.move(origin.x, origin.y); await page.mouse.down({ clickCount: 2 });
  await page.mouse.move(origin.x + 1, origin.y);
  await selected('beta', 'small pointer movement preserves the initially selected word');
  check(!(await toolbar.isVisible()), 'starting a word selection hides the existing toolbar');
  await page.mouse.move(forward.x, forward.y, { steps: 5 });
  await selected('beta, gamma', 'double-click drag extends by whole words');
  await page.mouse.move(backward.x, backward.y, { steps: 5 });
  const reversed = await selected('Alpha beta', 'double-click drag can reverse past its initial word');
  check(reversed.anchor > reversed.focus, 'backward word selection retains backward direction');
  await page.mouse.up({ clickCount: 2 });
  await page.mouse.move(forward.x, forward.y);
  await selected('Alpha beta', 'pointer release ends word dragging');
  await toolbar.waitFor();
  await page.mouse.move(backward.x, backward.y); await page.mouse.down({ clickCount: 1 });
  await page.mouse.move(origin.x, origin.y, { steps: 5 });
  // Keep the selection held across two toolbar refresh intervals.
  await page.evaluate(() => new Promise(resolve => setTimeout(resolve, 140)));
  await selected('pha b', 'ordinary dragging keeps character-level selection');
  check(!(await toolbar.isVisible()), 'a held text selection stays highlighted with the toolbar hidden');
  await checkSpaceHighlight(5, true);
  await page.mouse.up();
  await toolbar.waitFor();

  await page.mouse.move(backward.x, backward.y); await page.mouse.down();
  await page.mouse.move(origin.x, origin.y, { steps: 5 });
  await page.mouse.move(backward.x, backward.y, { steps: 5 }); await page.mouse.up();
  await selected('', 'dragging back to the starting point collapses the selection');
  check(!(await toolbar.isVisible()), 'releasing a collapsed selection keeps the toolbar hidden');
  await checkSpaceHighlight(5, false);
  await click(5, 1, 0.15);
  await page.keyboard.press('Shift+ArrowRight');
  await selected(' ', 'keyboard extension selects the next space');
  await toolbar.waitFor();
  await checkSpaceHighlight(5, true);

  for (const kind of ['blur', 'pointercancel', 'lostpointercapture', 'released-buttons', 'focus-loss', 'hidden']) {
    await surface(left).focus(); await frames();
    await surface(left).evaluate(element => element.addEventListener('pointerdown', event => { window.__selectionPointerId = event.pointerId; }, { once: true }));
    await page.mouse.move(origin.x, origin.y); await page.mouse.down({ clickCount: 2 });
    await page.mouse.move(origin.x + 1, origin.y);
    const beforeCancel = await state();
    if (kind === 'focus-loss') await page.getByRole('button', { name: 'Pause sync', exact: true }).focus();
    else await surface(left).evaluate((element, kind) => {
      if (kind === 'blur') window.dispatchEvent(new Event('blur'));
      if (kind === 'pointercancel') element.dispatchEvent(new PointerEvent('pointercancel', { bubbles: true, pointerId: window.__selectionPointerId }));
      if (kind === 'lostpointercapture') element.releasePointerCapture(window.__selectionPointerId);
      if (kind === 'hidden') {
        Object.defineProperty(document, 'hidden', { value: true, configurable: true });
        document.dispatchEvent(new Event('visibilitychange'));
        delete document.hidden;
      }
    }, kind);
    await frames();
    // Engines process a requested capture change before the next native
    // pointer event; a synthetic event alone does not run that browser step.
    if (kind === 'lostpointercapture') await page.mouse.move(forward.x, forward.y);
    await surface(left).evaluate((element, { hit, kind }) => element.dispatchEvent(new PointerEvent('pointermove', {
      bubbles: true, pointerId: window.__selectionPointerId, pointerType: 'mouse', buttons: kind === 'released-buttons' ? 0 : 1, clientX: hit.x, clientY: hit.y,
    })), { hit: forward, kind });
    const afterCancel = await state();
    check(afterCancel.anchor === beforeCancel.anchor && afterCancel.focus === beforeCancel.focus, kind + ' terminates a held word-selection gesture');
    check(await surface(left).evaluate(element => !element.hasPointerCapture(window.__selectionPointerId)), kind + ' releases pointer capture');
    await page.mouse.up({ clickCount: 2 });
    await page.evaluate(() => window.dispatchEvent(new Event('focus')));
    await select(0, 5);
    await surface(left).focus();
    await toolbar.waitFor();
  }

  await replace('First paragraph\nSecond paragraph\nThird paragraph');
  const middle = await point(19), first = await point(2), last = await point(37);
  await page.mouse.move(middle.x, middle.y); await page.mouse.down({ clickCount: 3 });
  await page.mouse.move(last.x, last.y, { steps: 5 });
  await selected('Second paragraph\nThird paragraph', 'triple-click drag extends across complete paragraphs');
  await page.mouse.move(first.x, first.y, { steps: 5 });
  await selected('First paragraph\nSecond paragraph', 'triple-click drag can reverse across complete paragraphs');
  await page.mouse.up({ clickCount: 3 });

  await replace('Alpha beta gamma'); await select(6, 8); await chooseBlockType(left, 'paragraph');
  await select(6, 8); await page.keyboard.press('ControlOrMeta+b'); await frames();
  await click(7, 2);
  await selected('beta', 'word selection spans inline formatting boundaries');
  await page.keyboard.insertText('WORD');
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] .blocks-surface').textContent === 'Alpha WORD gamma');
  check(await surface(left).textContent() === 'Alpha WORD gamma', 'typing replaces the complete double-clicked word');
  await page.keyboard.press('ControlOrMeta+z');
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] .blocks-surface').textContent === 'Alpha beta gamma');
  check(await surface(left).textContent() === 'Alpha beta gamma', 'word replacement is one undo item');

  await replace('讨论方案 中文输入 👩🏽‍💻');
  await click(6, 2);
  const chinese = await state();
  check(chinese.selected.length >= 2 && '中文输入'.includes(chinese.selected), 'double-click uses word segmentation for Chinese');
  await click(10, 2);
  await selected('👩🏽‍💻', 'double-click keeps a joined emoji intact');

  await replace('Parent item\nChild item\nSibling item');
  await select(0, 35); await page.keyboard.press('ControlOrMeta+Shift+Digit8'); await frames();
  await select(12); await page.keyboard.press('Tab'); await frames();
  await click(2, 3);
  await selected('Parent item', 'triple-click on a parent item excludes nested descendants');
  await click(15, 3);
  await selected('Child item', 'triple-click selects only the nested item text');
  await page.screenshot({ path: resolve(output, 'triple-click-list.png'), fullPage: true });
  await select(15); await page.keyboard.press('Shift+Enter'); await page.keyboard.insertText('soft line'); await frames();
  await click(15, 3);
  check((await state()).selected.includes('\u2028'), 'triple-click includes soft lines within the same item');

  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  await click(15, 2);
  const readOnly = await state();
  check(readOnly.anchor !== readOnly.focus, 'read-only editors still allow double-click selection');
  await left.getByRole('button', { name: 'Enable editing', exact: true }).click();
  await replace('');
  await chooseBlockType(left, 'paragraph'); await frames();
  const empty = await surface(left).locator('[data-block-id]').boundingBox();
  await page.mouse.click(empty.x + 2, empty.y + 10, { clickCount: 3 });
  check((await state()).selected === '', 'triple-click on an empty paragraph keeps a valid collapsed selection');
  await page.keyboard.insertText('Still editable'); await frames();
  check(await surface(left).textContent() === 'Still editable', 'the editor remains usable after selecting an empty paragraph');
  check(await surface(right).count() === 1 && errors.length === 0, 'no browser exceptions: ' + errors.join(', '));
  console.log(`Pointer selection passed (${assertions} assertions; ${engine}${compatibility ? ', compatibility' : ''}). Evidence: ${output}`);
} catch (error) {
  await page.screenshot({ path: resolve(output, 'failure.png'), fullPage: true });
  console.error(await page.evaluate(() => [...(document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.values() || [])].map(entry => ({ text: entry.state.text, anchor: entry.state.anchor, focus: entry.state.focus, attached: !!entry.element }))));
  throw error;
} finally { await context.close(); await browser.close(); }
