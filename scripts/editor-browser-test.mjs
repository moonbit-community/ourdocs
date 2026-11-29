import { chooseBlockType } from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, firefox, webkit } from 'playwright';

const baseURL = process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501';
const output = resolve(process.env.OURDOCS_EDITOR_SCREENSHOTS || '.preview/editor-screenshots');
const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const browserType = { chromium, firefox, webkit }[engine];
assert.ok(browserType, 'OURDOCS_EDITOR_BROWSER must be chromium, firefox, or webkit');
const forcePolyfill = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await browserType.launch({ headless: true, ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}), ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}) });
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
if (forcePolyfill) await context.addInitScript(() => { Object.defineProperty(window, 'EditContext', { value: undefined, writable: true, configurable: true }); });
const page = await context.newPage();
const errors = [];
page.on('pageerror', error => errors.push(error.message));
let assertions = 0;
function check(value, message) { assert.ok(value, message); assertions++; }
const left = page.locator('[data-editor-panel="editor.left"]');
const right = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const text = async panel => { await frames(); return (await surface(panel).locator("[data-block-id]").allTextContents()).join(String.fromCharCode(10)); };
async function frames() { await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))); }
async function highlighted(name) {
  return page.evaluate(name => [...(CSS.highlights.get(name) || [])].map(bounds => {
    // Highlight accepts StaticRange, which deliberately has no stringifier.
    const range = document.createRange();
    range.setStart(bounds.startContainer, bounds.startOffset);
    range.setEnd(bounds.endContainer, bounds.endOffset);
    return range.toString();
  }).join(''), name);
}
async function inputAnchor(panel) {
  await frames();
  return surface(panel).evaluate(element => {
    const input = element.shadowRoot.querySelector('textarea');
    const state = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
    const leaf = state.leaves.find(leaf => state.focus <= leaf.start + leaf.text.length) || state.leaves.at(-1);
    const block = [...element.querySelectorAll('[data-block-id]')].find(block => block.dataset.blockId === leaf.id);
    const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
    let remaining = state.focus - leaf.start, node;
    while ((node = walker.nextNode())) {
      if (remaining <= node.length) break;
      remaining -= node.length;
    }
    const range = document.createRange();
    if (node) range.setStart(node, remaining);
    else range.setStart(block, 0);
    range.collapse(true);
    const target = range.getClientRects()[0] || element.parentElement.querySelector('[data-blocks-caret]').getBoundingClientRect();
    const anchor = input.getBoundingClientRect();
    const style = getComputedStyle(input);
    const line = input.value.slice(0, state.focus).split(String.fromCharCode(10)).length - 1;
    return {
      target: { top: target.top, bottom: target.bottom, height: target.height, left: target.left },
      anchor: { top: anchor.top, bottom: anchor.bottom, height: anchor.height, left: anchor.left },
      font: style.fontSize,
      expectedFont: getComputedStyle(node?.parentElement || block).fontSize,
      lineHeight: parseFloat(style.lineHeight), scrollTop: input.scrollTop, line,
    };
  });
}
function checkInputAnchor(geometry, message) {
  check(geometry.target.height > 0 && Math.abs(geometry.anchor.top - geometry.target.top) < 1.1 && Math.abs(geometry.anchor.bottom - geometry.target.bottom) < 1.1, `${message}: native input aligns with the visible caret line`);
  check(geometry.font === geometry.expectedFont && Math.abs(geometry.lineHeight - geometry.target.height) < 1.1, `${message}: native input uses the current glyph metrics`);
  check(Math.abs(geometry.scrollTop - geometry.line * geometry.lineHeight) < 1.1, `${message}: native caret stays in the visible input row`);
}
async function eventually(predicate, message) {
  const deadline = Date.now() + 4000;
  while (!await predicate()) {
    if (Date.now() > deadline) throw new Error(message);
    await page.waitForTimeout(20);
  }
  await frames();
  check(true, message);
}
async function select(panel, anchor, focus = anchor) {
  await surface(panel).evaluate((element, [anchor, focus]) => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor, focus }));
  }, [anchor, focus]);
  await frames();
}
async function replace(panel, value) {
  await surface(panel).evaluate(element => element.focus({ preventScroll: true }));
  await page.keyboard.press('Control+a');
  if (value === '') await page.keyboard.press('Backspace');
  const lines = value.split(String.fromCharCode(10));
  for (let index = 0; index < lines.length; index++) {
    if (index) await page.keyboard.press('Enter');
    if (lines[index]) await page.keyboard.insertText(lines[index]);
  }
  await eventually(async () => await text(panel) === value, 'replacement updates the domain projection');
}
async function synced() { await eventually(async () => await text(left) === await text(right), 'independent replicas converge'); }
async function capture(name) {
  await page.mouse.move(0, 0);
  await page.evaluate(() => window.scrollTo(0, 0));
  await frames();
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `${name}: no horizontal overflow`);
  await page.screenshot({ path: resolve(output, `${name}.png`), fullPage: true, animations: 'disabled' });
}

try {
  await mkdir(output, { recursive: true });
  await page.goto(baseURL);
  await surface(left).waitFor();
  await frames();
  check(await page.locator('.blocks-surface').count() === 2, 'two editor components mount');
  await frames();
  check(await page.locator('[contenteditable=true]').count() === 0, 'rendered editor content stays outside contenteditable');
  await page.evaluate(() => { window.__editorContext = document[Symbol.for('ourdocs.blocks.input.v1')].context; });
  await page.waitForFunction(() => [...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()].every(entry => entry.element));
  if (process.env.OURDOCS_EDITOR_CAPTURE === '1') await capture('desktop');
  await page.setViewportSize({ width: 390, height: 844 });
  if (process.env.OURDOCS_EDITOR_CAPTURE === '1') await capture('mobile');
  await page.setViewportSize({ width: 1440, height: 1000 });

  await replace(left, '  a   b  ');
  await synced();
  const spaces = await surface(left).locator('[data-block-id]').first().evaluate(element => {
    const text = element.firstChild;
    const widths = [];
    for (let index = 0; index < text.length; index++) {
      if (text.textContent[index] !== ' ') continue;
      const range = document.createRange();
      range.setStart(text, index);
      range.setEnd(text, index + 1);
      widths.push(range.getBoundingClientRect().width);
    }
    return { value: element.textContent, widths, whiteSpace: getComputedStyle(element).whiteSpace };
  });
  check(spaces.value === '  a   b  ' && spaces.widths.length === 7 && spaces.widths.every(width => width > 1), 'leading, repeated, and trailing spaces retain visible width');
  await select(left, 0, 2);
  await left.getByRole('button', { name: 'Bold', exact: true }).click();
  await frames();
  check(await surface(left).locator('strong').textContent() === '  ', 'formatting retains whitespace-only runs');
  await synced();
  check(await text(right) === '  a   b  ', 'collaboration preserves whitespace exactly');

  await replace(left, 'Alpha beta\nGamma delta');
  await synced();
  const caretPaint = await surface(left).evaluate(element => {
    const native = document.getSelection();
    const nativeElement = native?.focusNode?.nodeType === Node.TEXT_NODE ? native.focusNode.parentElement : native?.focusNode;
    const input = element.shadowRoot?.querySelector('textarea');
    const caret = element.parentElement.querySelector('[data-blocks-caret]');
    return {
      hostColor: getComputedStyle(element).caretColor,
      nativeColor: nativeElement instanceof Element && element.contains(nativeElement) ? getComputedStyle(nativeElement).caretColor : null,
      inputColor: input ? getComputedStyle(input).caretColor : null,
      caretVisible: !caret.hidden && caret.getBoundingClientRect().height > 0 && getComputedStyle(caret).backgroundColor !== 'rgba(0, 0, 0, 0)',
      visibleCarets: [...document.querySelectorAll('[data-blocks-caret]')].filter(caret => !caret.hidden).length,
    };
  });
  check(caretPaint.hostColor === 'rgba(0, 0, 0, 0)' && [caretPaint.nativeColor, caretPaint.inputColor].every(color => color === null || color === 'rgba(0, 0, 0, 0)'), `native host, rendered text and compatibility input do not paint a second caret: ${JSON.stringify(caretPaint)}`);
  check(caretPaint.caretVisible && caretPaint.visibleCarets === 1, 'typing in one editor paints exactly one local caret');
  const caretState = () => surface(left).evaluate(element => {
    const caret = element.parentElement.querySelector('[data-blocks-caret]');
    const style = getComputedStyle(caret);
    const bounds = caret.getBoundingClientRect();
    return { hidden: caret.hidden, inactive: caret.hasAttribute('data-inactive'),
      animation: style.animationName, color: style.backgroundColor, opacity: style.opacity,
      position: [bounds.x, bounds.y, bounds.height] };
  });
  await page.emulateMedia({ reducedMotion: 'no-preference' });
  const activeCaret = await caretState();
  await page.evaluate(() => {
    Object.defineProperty(document, 'hasFocus', { value: () => false, configurable: true });
    window.dispatchEvent(new Event('blur'));
  });
  await frames();
  const inactiveCaret = await caretState();
  check(!inactiveCaret.hidden && inactiveCaret.inactive && inactiveCaret.animation === 'none' &&
    inactiveCaret.opacity === '1' && inactiveCaret.color !== activeCaret.color &&
    JSON.stringify(inactiveCaret.position) === JSON.stringify(activeCaret.position),
  'window blur shows a steady muted caret at the same position');
  await page.evaluate(() => {
    delete document.hasFocus;
    window.dispatchEvent(new Event('focus'));
  });
  await frames();
  const refocusedCaret = await caretState();
  check(!refocusedCaret.hidden && !refocusedCaret.inactive && refocusedCaret.animation === 'blocks-blink' &&
    refocusedCaret.color === activeCaret.color, 'returning to the window restores the active blinking caret');
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await select(left, 5, 0);
  await eventually(async () => await highlighted('ourdocs-blocks-selection') === 'Alpha', 'backward selection uses CSS Custom Highlights');
  await left.getByRole('button', { name: 'Bold', exact: true }).click();
  await frames();
  await frames();
  check(await surface(left).locator('strong').first().textContent() === 'Alpha', 'toolbar formats the selected text without losing selection');
  await left.getByRole('button', { name: 'Italic', exact: true }).click();
  await frames();
  await left.getByRole('button', { name: 'Inline code', exact: true }).click();
  await frames();
  await frames();
  check(await surface(left).locator('code em strong').textContent() === 'Alpha', 'overlapping inline formats are rendered semantically');
  await left.getByRole('button', { name: 'Link address', exact: true }).click();
  await left.getByRole('textbox', { name: 'Link address', exact: true }).fill('javascript:alert(1)');
  check(await left.getByRole('textbox', { name: 'Link address', exact: true }).evaluate(input => getComputedStyle(input).caretColor !== 'rgba(0, 0, 0, 0)'), 'ordinary form inputs retain their native visible caret');
  await frames();
  await left.getByRole('button', { name: 'Apply link', exact: true }).click();
  await frames();
  await frames();
  check(await left.getByRole('alert').isVisible() && await surface(left).locator('a').count() === 0, 'unsafe links are rejected');
  await left.getByRole('textbox', { name: 'Link address', exact: true }).fill('https://example.com/docs');
  await frames();
  await left.getByRole('button', { name: 'Apply link', exact: true }).click();
  await frames();
  await frames();
  check(await surface(left).locator('a').getAttribute('href') === 'https://example.com/docs', 'safe links preserve the editor selection through input focus');
  await page.keyboard.press('ControlOrMeta+k');
  await left.getByRole('button', { name: 'Remove link', exact: true }).click();
  await frames();
  await frames();
  check(await surface(left).locator('a').count() === 0, 'link removal preserves the other marks');
  await chooseBlockType(left, 'heading2');
  await frames();
  await frames();
  check(await surface(left).locator('h2').first().textContent() === 'Alpha beta', 'block type changes retain text and inline formats');
  await chooseBlockType(left, 'quote');
  await frames();
  await frames();
  check(await surface(left).locator('blockquote h2').count() === 1, 'block quotes are tree containers');
  await synced();
  await select(left, 5);
  await page.keyboard.press('Enter');
  await frames();
  check(await surface(left).locator('[data-block-id]').count() === 3, 'Enter splits a block');
  assert.deepEqual(await surface(left).locator('blockquote h2').allTextContents(), ['Alpha', ' beta']);
  await page.keyboard.press('Backspace');
  await frames();
  check(await surface(left).locator('blockquote p').textContent() === ' beta', 'Backspace first removes the new heading format');
  await page.keyboard.press('Backspace');
  await frames();
  check(await text(left) === 'Alpha beta\nGamma delta'&&await surface(left).locator('blockquote [data-block-id]').count()===1,'Backspace joins quoted siblings within their container');
  check(await surface(left).locator('blockquote h2').count()===1,'joining quoted siblings preserves the first block type');

  await replace(left, '');
  await page.keyboard.press('Enter'); // Exit the empty quote and normalize its heading.
  await page.keyboard.insertText('🚀é');
  await page.keyboard.press('Backspace');
  await frames();
  check(await text(left) === '🚀', 'Backspace removes one grapheme, including combining marks');
  await page.keyboard.press('Backspace');
  await frames();
  check(await text(left) === '', 'surrogate pairs remain intact during deletion');
  const caret = await surface(left).evaluate(element => {
    const rect = element.querySelector('[data-block-id]').getBoundingClientRect();
    const caret = element.parentElement.querySelector('[data-blocks-caret]').getBoundingClientRect();
    return { caret: { x: caret.x, y: caret.y, height: caret.height }, block: { x: rect.x, y: rect.y } };
  });
  await frames();
  check(caret.caret.height > 0 && Math.abs(caret.caret.y - caret.block.y) < 40, 'empty blocks have visible caret geometry');
  await replace(left, 'copy me');
  await select(left, 0, 4);
  const copied = await surface(left).evaluate(element => { const data = new DataTransfer(); const event = new Event('copy', { bubbles: true, cancelable: true }); Object.defineProperty(event, 'clipboardData', { value: data }); element.dispatchEvent(event); return data.getData('text/plain'); });
  await frames();
  check(copied === 'copy', 'copy exports the logical selection');
  await surface(left).evaluate(element => { const data = new DataTransfer(); data.setData('text/plain', 'one\ntwo\nthree'); const event = new Event('paste', { bubbles: true, cancelable: true }); Object.defineProperty(event, 'clipboardData', { value: data }); element.dispatchEvent(event); });
  await frames();
  check(await text(left) === 'one\ntwo\nthree me', 'plain-text paste normalizes line endings and creates blocks');

  await replace(left, 'Pointer selection crosses blocks');
  await surface(left).scrollIntoViewIfNeeded();
  const endpoints = await surface(left).evaluate(element => {
    const node = element.querySelector('[data-block-id]').firstChild;
    const rect = index => { const range = document.createRange(); range.setStart(node, index); range.collapse(true); const r = range.getBoundingClientRect(); return { x: r.x, y: r.y + r.height / 2 }; };
    return [rect(0), rect(7)];
  });
  await surface(left).evaluate(element => {
    window.__dragSamples = [];
    const sample = event => {
      if (!(event.buttons & 1)) return;
      const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
      if (entry.state.anchor === entry.state.focus) return;
      const highlight = CSS.highlights.get('ourdocs-blocks-selection');
      window.__dragSamples.push({ present: !!highlight?.size, same: !window.__dragHighlight || highlight === window.__dragHighlight });
      window.__dragHighlight ||= highlight;
    };
    // Bubble after the editor's handler and sample rendered frames as well.
    window.addEventListener('pointermove', sample);
    window.__stopDragSampling = () => window.removeEventListener('pointermove', sample);
  });
  await page.mouse.move(endpoints[0].x + 1, endpoints[0].y);
  await page.mouse.down();
  await page.evaluate(() => { window.__dragSamples = []; window.__dragHighlight = null; });
  for (let step = 1; step <= 12; step++) {
    await page.mouse.move(endpoints[0].x + 1 + (endpoints[1].x - endpoints[0].x) * step / 12, endpoints[0].y);
    await frames();
    await page.evaluate(() => {
      const h = CSS.highlights.get('ourdocs-blocks-selection');
      const state = document[Symbol.for('ourdocs.blocks.input.v1')].active.state;
      if (state.anchor !== state.focus) window.__dragSamples.push({ present: !!h?.size, same: h === window.__dragHighlight });
    });
  }
  await page.mouse.up();
  await eventually(async () => await highlighted('ourdocs-blocks-selection') === 'Pointer', 'pointer hit testing creates a logical text selection');
  const dragSamples = await page.evaluate(() => { window.__stopDragSampling(); return window.__dragSamples; });
  check(dragSamples.length >= 12 && dragSamples.every(sample => sample.present), 'drag selection never has an empty highlight between pointer events and rendered frames');
  check(dragSamples.every(sample => sample.same), `drag updates retain one registered Highlight instead of clearing and recreating it: ${JSON.stringify(dragSamples)}`);

  const inside = await surface(left).evaluate(element => {
    const node = element.querySelector('[data-block-id]').firstChild;
    const range = document.createRange(); range.setStart(node, 3); range.collapse(true);
    const rect = range.getBoundingClientRect();
    return { x: rect.x + 1, y: rect.y + rect.height / 2 };
  });
  await page.evaluate(() => { window.__retiredHighlight = CSS.highlights.get('ourdocs-blocks-selection'); });
  await page.mouse.click(inside.x, inside.y);
  await frames();
  const collapsed = await surface(left).evaluate(element => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    const state = manager.entries.get(element.id).state;
    return { anchor: state.anchor, focus: state.focus,
      highlighted: CSS.highlights.has('ourdocs-blocks-selection'),
      caret: !element.parentElement.querySelector('[data-blocks-caret]').hidden,
      native: window.getSelection()?.toString(),
      context: [manager.context.selectionStart, manager.context.selectionEnd],
    };
  });
  check(collapsed.anchor === 3 && collapsed.focus === 3, `click inside a selection collapses the logical range: ${JSON.stringify(collapsed)}`);
  check(collapsed.caret && !collapsed.highlighted && !collapsed.native, `collapsed selection shows only a caret: ${JSON.stringify(collapsed)}`);
  check(await page.evaluate(() => window.__retiredHighlight.size === 0), 'retired highlight ranges are cleared before unregistering so Safari invalidates old painted fragments');
  await page.keyboard.insertText('X');
  await eventually(async () => await text(left) === 'PoiXnter selection crosses blocks', 'typing after collapsing inserts at the clicked position without replacing the old selection');

  await replace(left, 'Hello');
  await synced();
  await page.getByRole('button', { name: 'Pause sync', exact: true }).click();
  await frames();
  await select(left, 5);
  await page.keyboard.type(' Alice');
  await select(right, 5);
  await page.keyboard.insertText(' Bob');
  await frames();
  check(await text(left) === 'Hello Alice' && await text(right) === 'Hello Bob', 'paused replicas edit independently');
  await page.getByRole('button', { name: 'Resume sync', exact: true }).click();
  await frames();
  await synced();
  await frames();
  check((await text(left)).includes(' Alice') && (await text(left)).includes(' Bob'), 'concurrent insertions both survive');
  await surface(left).evaluate(element => element.focus({ preventScroll: true }));
  await page.keyboard.press('Control+z');
  await synced();
  await frames();
  check(await text(left) === 'Hello Bob', 'one undo removes the local typing run and preserves the remote insertion');
  await page.keyboard.press('Control+Shift+z');
  await synced();
  await frames();
  check((await text(left)).includes(' Alice'), 'one redo restores the local typing run');

  await replace(left, 'Hello');
  await synced();
  await select(left, 0);
  if (engine === 'chromium' && !forcePolyfill) {
  const cdp = await context.newCDPSession(page);
  await cdp.send('Input.imeSetComposition', { text: 'ni', selectionStart: 2, selectionEnd: 2 });
  await eventually(() => page.evaluate(() => document[Symbol.for('ourdocs.blocks.input.v1')].composing), 'native composition starts on the active EditContext');
  await frames();
  check((await text(left)).startsWith('ni'), 'composition text updates the editor');
  await cdp.send('Input.imeSetComposition', { text: '你好', selectionStart: 2, selectionEnd: 2 });
  await cdp.send('Input.insertText', { text: '你好' });
  await eventually(() => page.evaluate(() => !document[Symbol.for('ourdocs.blocks.input.v1')].composing), 'native composition commits');
  await frames();
  check(await text(left) === '你好Hello', 'Chinese IME updates are not duplicated');
  await page.keyboard.press('Control+z');
  await frames();
  check(await text(left) === 'Hello', 'the entire composition is one undo unit');
  await page.keyboard.press('Control+Shift+z');
  await frames();
  check(await text(left) === '你好Hello', 'composition redo restores final text');
  await synced();
  await page.getByRole('button', { name: 'Pause sync', exact: true }).click();
  await frames();
  await select(right, 7);
  await page.keyboard.insertText(' queued');
  await select(left, 0);
  await cdp.send('Input.imeSetComposition', { text: 'z', selectionStart: 1, selectionEnd: 1 });
  await page.getByRole('button', { name: 'Resume sync', exact: true }).evaluate(button => button.click());
  await frames();
  check(!(await text(left)).includes('queued'), 'remote updates wait while the native IME owns the input buffer');
  await cdp.send('Input.imeSetComposition', { text: '中', selectionStart: 1, selectionEnd: 1 });
  await cdp.send('Input.insertText', { text: '中' });
  await synced();
  check(await text(left) === '中你好Hello queued', 'composition completion drains remote packets without losing local or remote text');
  await page.keyboard.press('Control+z');
  await synced();
  check(await text(left) === '你好Hello queued', 'composition undo preserves the queued remote change');
  await cdp.detach();
  } else {
    await replace(left, '你好Hello queued');
  }
  await synced();

  if (forcePolyfill || engine !== 'chromium') {
    // Recorded DOM event orderings complement Chromium's real CDP IME test.
    // Synthetic events exercise the actual textarea adapter on every engine.
    await replace(left, 'Candidate heading');
    await select(left, 0);
    await chooseBlockType(left, 'heading1');
    await select(left, 10);
    await frames();
    const headingAnchor = await surface(left).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      const block = element.querySelector('[data-block-id]');
      return { inputSize: getComputedStyle(input).fontSize, textSize: getComputedStyle(block).fontSize, wrap: input.wrap };
    });
    check(headingAnchor.inputSize === headingAnchor.textSize, 'IME anchor matches the active heading font size rather than a fixed 16px input');
    check(headingAnchor.wrap === 'off', 'hidden IME buffer does not wrap its entire document into one-character rows');
    checkInputAnchor(await inputAnchor(left), 'heading candidate anchor');
    await chooseBlockType(left, 'paragraph');
    await replace(left, Array.from({ length: 18 }, (_, index) => 'Candidate row ' + index).join(String.fromCharCode(10)));
    await select(left, (await text(left)).length);
    await surface(left).locator('[data-block-id]').last().scrollIntoViewIfNeeded();
    checkInputAnchor(await inputAnchor(left), 'multiline document after scrolling');
    await select(left, 5);
    await surface(left).locator('[data-block-id]').first().scrollIntoViewIfNeeded();
    checkInputAnchor(await inputAnchor(left), 'earlier row after moving back through the same buffer');
    await replace(left, '');
    checkInputAnchor(await inputAnchor(left), 'empty paragraph');
    await page.setViewportSize({ width: 390, height: 844 });
    await replace(left, 'Keep this line');
    await select(left, 5, 9);
    const wrappedPreedit = 'nihaoshijie'.repeat(8);
    await surface(left).evaluate((element, preedit) => {
      const input = element.shadowRoot.querySelector('textarea');
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
      input.value = 'Keep ' + preedit + ' line';
      input.setSelectionRange(5, 5 + preedit.length);
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: preedit }));
    }, wrappedPreedit);
    await surface(left).locator('[data-block-id]').first().scrollIntoViewIfNeeded();
    const wrappedAnchor = await inputAnchor(left);
    checkInputAnchor(wrappedAnchor, 'selected preedit wrapping across visual lines');
    check(await surface(left).locator('[data-block-id]').first().evaluate((block, top) => top > block.getBoundingClientRect().top + 20, wrappedAnchor.anchor.top), 'wrapped preedit anchors candidates to its focused last row, not its first row');
    await surface(left).evaluate(element => element.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '你好世界' })));
    check(await text(left) === 'Keep 你好世界 line', 'candidate positioning preserves the real composition buffer');
    await page.setViewportSize({ width: 1440, height: 1000 });

    await replace(left, 'Keep this line');
    await select(left, 5, 9);
    await frames();
    check(await page.evaluate(() => [...(CSS.highlights.get('ourdocs-blocks-selection') || [])].some(range => range instanceof StaticRange)), 'ordinary selections use render-bound static ranges before IME');
    const clearedAtStart = await surface(left).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
      return !CSS.highlights.has('ourdocs-blocks-selection');
    });
    check(clearedAtStart, 'compositionstart clears the old selection synchronously before any paint');
    for (const preedit of ['n', 'ni', 'nihao', 'nihaoshijie']) {
      await surface(left).evaluate((element, preedit) => {
        const input = element.shadowRoot.querySelector('textarea');
        input.value = 'Keep ' + preedit + ' line';
        // IMEs may select the active preedit clause rather than collapse it.
        input.setSelectionRange(5, 5 + preedit.length);
        input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: preedit }));
      }, preedit);
      const paintedFrames = await page.evaluate(() => new Promise(resolve => {
        const samples = [];
        const sample = () => {
          samples.push(CSS.highlights.has('ourdocs-blocks-selection'));
          if (samples.length === 4) resolve(samples);
          else requestAnimationFrame(sample);
        };
        requestAnimationFrame(sample);
      }));
      check(paintedFrames.every(selected => !selected), `${preedit}: IME clause selection never paints as an ordinary text selection`);
      check(await highlighted('ourdocs-blocks-ime') === preedit, `${preedit}: underline stays on the IME clause without a blue selection`);
      check(await page.evaluate(() => [...(CSS.highlights.get('ourdocs-blocks-ime') || [])].every(range => range instanceof StaticRange)), `${preedit}: composition highlights cannot expand with live DOM mutations`);
    }
    await surface(left).evaluate(element => element.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '你好世界' })));
    await frames();
    check(await text(left) === 'Keep 你好世界 line', 'suppressing transient selection leaves composition commit unchanged');
    await replace(left, 'Keep this line');
    await select(left, 5);
    await surface(left).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
      input.value = 'Keep nthis line';
      input.setSelectionRange(6, 6);
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: 'n' }));
    });
    await frames();
    check(await highlighted('ourdocs-blocks-ime') === 'n', 'first pinyin letter underlines only the preedit after rendering');
    await surface(left).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      input.value = 'Keep nihaoshijiethis line';
      input.setSelectionRange(15, 15);
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: 'nihaoshijie' }));
    });
    await frames();
    check(await highlighted('ourdocs-blocks-ime') === 'nihaoshijie', 'long preedit underline remains bounded after a second render');
    await surface(left).evaluate(element => element.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '你好世界' })));
    await frames();
    check(await page.evaluate(() => !CSS.highlights.has('ourdocs-blocks-ime')), 'committing composition clears its temporary underline');
    for (const order of ['input-before-end', 'end-before-input', 'insertFromComposition', 'cancel']) {
      await replace(left, '🚀Hello world');
      await synced();
      await select(left, 1, 6); // Grapheme navigation: replace Hello, retain rocket.
      const result = await surface(left).evaluate((element, order) => {
        const input = element.shadowRoot.querySelector('textarea');
        const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
        const before = manager.context.text;
        const start = input.selectionStart, end = input.selectionEnd;
        const prefix = before.slice(0, start), suffix = before.slice(end);
        const snapshots = [];
        input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
        for (const preedit of ['n', 'ni', 'nih', 'nihao', 'nihaoshijie']) {
          input.value = prefix + preedit + suffix;
          input.setSelectionRange(start + preedit.length, start + preedit.length);
          input.dispatchEvent(new CompositionEvent('compositionupdate', { bubbles: true, composed: true, data: preedit }));
          input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: preedit }));
          snapshots.push(manager.active.state.text);
        }
        const data = order === 'cancel' ? '' : '你好世界';
        const final = order === 'cancel' ? before : prefix + data + suffix;
        const finalInput = () => {
          input.value = final;
          input.setSelectionRange(start + data.length, start + data.length);
          input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: order === 'insertFromComposition' ? 'insertFromComposition' : 'insertText', isComposing: false, data }));
        };
        if (order === 'input-before-end' || order === 'cancel') finalInput();
        input.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data }));
        if (order !== 'input-before-end' && order !== 'cancel') finalInput();
        return { snapshots, prefix, suffix, final };
      }, order);
      check(result.snapshots.every((value, index) => value === result.prefix + ['n', 'ni', 'nih', 'nihao', 'nihaoshijie'][index] + result.suffix), `${order}: long pinyin replaces preedit without accumulating`);
      check(await text(left) === result.final, `${order}: final text contains no temporary pinyin`);
      await synced();
      check(await text(right) === result.final, `${order}: replicas converge after composition`);
      if (order !== 'cancel') {
        await page.keyboard.press('Control+z');
        check(await text(left) === '🚀Hello world', `${order}: one undo restores the replaced selection`);
        await page.keyboard.press('Control+Shift+z');
        check(await text(left) === result.final, `${order}: redo restores only committed Chinese`);
      }
    }
    await replace(left, '');
    await surface(left).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      for (let index = 0; index < 2; index++) {
        input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
        input.value += 'ni';
        input.setSelectionRange(input.value.length, input.value.length);
        input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, data: 'ni', inputType: 'insertCompositionText', isComposing: true }));
        input.value = '你'.repeat(index + 1);
        input.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '你' }));
      }
    });
    check(await text(left) === '你你', 'back-to-back identical IME commits remain independent');
    await page.keyboard.insertText('你');
    check(await text(left) === '你你你', 'ordinary repeated text after IME is not swallowed');
    check(await page.evaluate(() => {
      const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
      return [...manager.entries.values()].reduce((count, entry) => count + (entry.element.shadowRoot?.querySelectorAll('textarea[data-blocks-input]').length || 0), 0) === 1;
    }), 'all editor components share one real textarea');
    await replace(left, 'Hello');
    await synced();
    await page.getByRole('button', { name: 'Pause sync', exact: true }).click();
    await select(right, 5);
    await page.keyboard.insertText(' remote');
    check(await text(right) === 'Hello remote', 'remote peer accepts insertion before composition begins');
    await select(left, 0);
    await surface(left).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
      input.value = 'zhongHello';
      input.setSelectionRange(5, 5);
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: 'zhong' }));
    });
    await page.getByRole('button', { name: 'Resume sync', exact: true }).evaluate(button => button.click());
    await frames();
    check(await text(left) === 'zhongHello', 'compatibility composition queues incoming remote updates');
    await surface(left).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      input.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '中' }));
      input.value = '中Hello';
      input.setSelectionRange(1, 1);
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertFromComposition', data: '中' }));
    });
    await synced();
    check(await text(left) === '中Hello remote', 'late commit echo preserves remote changes drained at compositionend');
    await page.keyboard.press('Control+z');
    await synced();
    check(await text(left) === 'Hello remote', 'compatibility IME undo preserves the queued remote insertion');

    await replace(left, 'aaaa');
    await synced();
    await page.getByRole('button', { name: 'Pause sync', exact: true }).click();
    await select(left, 1);
    await page.keyboard.insertText('a');
    await select(right, 2);
    await page.keyboard.insertText('B');
    await page.getByRole('button', { name: 'Resume sync', exact: true }).click();
    await synced();
    check(await text(left) === 'aaaBaa', 'identical adjacent characters preserve the real CRDT insertion position');

    await replace(right, 'Lifecycle');
    await synced();
    await select(right, 0);
    await surface(right).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
      input.value = 'niLifecycle';
      input.setSelectionRange(2, 2);
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: 'ni' }));
      input.value = '你Lifecycle';
    });
    await page.getByRole('button', { name: "Unmount Bob's editor", exact: true }).evaluate(button => button.click());
    await frames();
    check(await page.evaluate(() => {
      const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
      return !manager.composing && !manager.attached && !manager.context.host && !manager.context.input.isConnected;
    }), 'unmount during composition releases ownership and the shared input');
    await page.getByRole('button', { name: "Mount Bob's editor", exact: true }).click();
    await surface(right).waitFor();
    await synced();
    check(await text(right) === '你Lifecycle', 'unmount commits the real final buffer once');
    await select(left, 0);
    await page.keyboard.insertText('Next ');
    await synced();
    check(await text(left) === 'Next 你Lifecycle', 'shared input can move to another editor after composing owner unmounts');

    await replace(left, 'Readonly');
    await select(left, 0);
    await surface(left).evaluate(element => {
      const input = element.shadowRoot.querySelector('textarea');
      input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' }));
      input.value = 'niReadonly';
      input.setSelectionRange(2, 2);
      input.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertCompositionText', isComposing: true, data: 'ni' }));
      input.value = '你Readonly';
    });
    await left.getByRole('button', { name: 'Make read-only', exact: true }).evaluate(button => button.click());
    await frames();
    check(await text(left) === '你Readonly', 'read-only transition finishes the real composition buffer before rejecting edits');
    check(await page.evaluate(() => {
      const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
      return !manager.composing && !manager.context.host && !manager.context.input.isConnected;
    }), 'read-only transition releases composition and input attachment');
    await left.getByRole('button', { name: 'Enable editing', exact: true }).click();
    await frames();
    await replace(left, '你好Hello queued');
    await synced();
  }

  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  await frames();
  await surface(left).evaluate(element => element.focus({ preventScroll: true }));
  await page.keyboard.insertText('ignored');
  await page.keyboard.press('Backspace');
  await frames();
  check(await text(left) === '你好Hello queued' && await surface(left).getAttribute('aria-readonly') === 'true', 'read-only rejects input and exposes its state');
  await frames();
  check(await surface(left).evaluate(element => !element.editContext && !element.shadowRoot?.querySelector("textarea")), 'read-only detaches the input context');
  await surface(right).evaluate(element => element.focus({ preventScroll: true }));
  await page.keyboard.press('Control+End');
  await page.keyboard.insertText(' remote');
  await synced();
  await frames();
  check((await text(left)).endsWith(' remote'), 'read-only editors still receive collaborative changes');
  await left.getByRole('button', { name: 'Enable editing', exact: true }).click();
  await frames();

  await surface(right).evaluate(element => element.focus({ preventScroll: true }));
  await page.getByRole('button', { name: "Unmount Bob's editor", exact: true }).click();
  await frames();
  await frames();
  check(await page.locator('.blocks-surface').count() === 1, 'component unmount removes its surface');
  await frames();
  check(await page.evaluate(() => document[Symbol.for('ourdocs.blocks.input.v1')].entries.size === 1), 'unmount cleans input registration');
  await select(left, 0);
  await page.keyboard.insertText('While away. ');
  await page.getByRole('button', { name: "Mount Bob's editor", exact: true }).click();
  await frames();
  await surface(right).waitFor();
  await synced();
  await surface(right).evaluate(element => element.focus({ preventScroll: true }));
  await frames();
  check(await page.evaluate(() => { const manager = document[Symbol.for('ourdocs.blocks.input.v1')]; return manager.context === window.__editorContext && manager.entries.size === 2 && [...manager.entries.values()].filter(entry => entry.element.editContext === manager.context || manager.context.host === entry.element).length === 1; }), 'remount reuses one global EditContext and one active attachment');
  await select(right, 0, 5);
  await page.getByRole('button', { name: '中文', exact: true }).click();
  await frames();
  await frames();
  check(await page.getByRole('heading', { name: '块编辑器演示', exact: true }).isVisible(), 'playground messages use locale catalogs');
  await frames();
  check(await surface(right).getAttribute('aria-label') === 'Bob 的编辑器', 'editor accessibility labels follow the locale');
  await frames();
  check(!(await page.locator('body').textContent()).includes('editor.language'), 'no unresolved message keys appear');
  await page.getByRole('button', { name: 'English', exact: true }).click();
  await frames();
  await page.setViewportSize({ width: 390, height: 844 });
  await frames();
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'formatted and translated content remains responsive');

  const unsupported = await context.newPage();
  await unsupported.addInitScript(() => { Object.defineProperty(window, 'Highlight', { value: undefined }); });
  await unsupported.goto(baseURL);
  await unsupported.getByText('Editing requires CSS Custom Highlights', { exact: false }).first().waitFor();
  await frames();
  check(await unsupported.locator('.blocks-surface').count() === 0, 'unsupported browsers show an explicit input requirement');
  await unsupported.close();
  await frames();
  check(errors.length === 0, `no uncaught browser errors: ${errors.join(', ')}`);
  console.log(`Editor browser acceptance passed (${assertions} assertions; ${engine}${forcePolyfill ? ", forced polyfill" : ""}). Screenshots: ${output}`);
} catch (error) {
  console.error(await page.evaluate(() => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    return { active: manager?.active?.id, attached: manager?.attached?.id, focused: document.activeElement?.outerHTML.slice(0, 180), text: manager?.context?.text, selection: [manager?.context?.selectionStart, manager?.context?.selectionEnd], entries: [...(manager?.entries.values() || [])].map(entry => ({ id: entry.id, text: entry.state.text, anchor: entry.state.anchor, focus: entry.state.focus, input: !!entry.element?.shadowRoot?.querySelector('textarea') })) };
  }));
  console.error(errors);
  throw error;
} finally {
  await context.close();
  await browser.close();
}
