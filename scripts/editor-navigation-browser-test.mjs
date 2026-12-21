import { chooseBlockType } from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import { chromium, webkit } from 'playwright';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const browser = await ({ chromium, webkit }[engine]).launch({
  headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
await context.addInitScript(() => {
  Object.defineProperty(navigator, 'platform', { value: 'MacIntel' });
  const userAgentData = navigator.userAgentData;
  if (!userAgentData) return;
  // Chromium returns a fresh object on each access to the native getter.
  Object.defineProperty(userAgentData, 'platform', { value: 'macOS' });
  Object.defineProperty(navigator, 'userAgentData', { value: userAgentData });
});
if (process.env.OURDOCS_EDITOR_POLYFILL === '1') {
  await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
}
const page = await context.newPage();
const errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const surface = left.locator('.blocks-surface');
const frames = () => page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
const state = () => surface.evaluate(element => {
  const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
  return { anchor: entry.state.anchor, focus: entry.state.focus, leaves: entry.state.leaves };
});
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
async function press(key) { await page.keyboard.press(key); await frames(); }
async function softBackspace() {
  const handled = await surface.evaluate(element => {
    const target = element.shadowRoot?.querySelector('textarea') ?? element;
    return !target.dispatchEvent(new InputEvent('beforeinput', {
      inputType: 'deleteContentBackward',
      bubbles: true,
      cancelable: true,
      composed: true,
    }));
  });
  await frames();
  check(handled, 'beforeinput handles Backspace without a hardware key event');
}
async function select(offset) {
  await surface.evaluate(element => element.focus({ preventScroll: true }));
  await press('ControlOrMeta+Home');
  for (let i = 0; i < offset; i++) await page.keyboard.press('ArrowRight');
  await frames();
}
async function kind(command) {
  await chooseBlockType(left,command);
  await frames();
}
async function replace(value) {
  await surface.evaluate(element => element.focus({ preventScroll: true }));
  await press('ControlOrMeta+a');
  await page.keyboard.insertText(value);
  await page.waitForFunction(({ id, value }) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id);
    return entry.state.text === value && [...entry.element.querySelectorAll('[data-block-id]')].map(block => block.textContent).join('\n') === value;
  }, { id: await surface.getAttribute('id'), value });
  await select(0); await kind('paragraph');
}
const caret = () => surface.evaluate(element => {
  const rect = element.parentElement.querySelector('[data-blocks-caret]').getBoundingClientRect();
  const input = element.shadowRoot?.querySelector('textarea');
  return { left: rect.left, top: rect.top, bottom: rect.bottom, height: rect.height, inputHeight: input?.getBoundingClientRect().height };
});
async function at(offset, message, anchor = offset) {
  const current = await state();
  check(current.anchor === anchor && current.focus === offset, `${message}: ${JSON.stringify(current)}`);
}
async function pasteInline(html, text) {
  await surface.evaluate(element => element.focus({ preventScroll: true }));
  await press('ControlOrMeta+a');
  await surface.evaluate((element, html) => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', html);
    element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  }, html);
  await page.waitForFunction(({ id, text }) => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id);
    return entry.state.text === text && entry.element.querySelector('code');
  }, { id: await surface.getAttribute('id'), text });
  await frames();
}

async function checkCaretScrolling() {
  await replace('Start');
  await left.evaluate(panel => {
    panel.dataset.editorScrollport = '';
    Object.assign(panel.style, { height: '300px', overflow: 'auto' });
    panel.scrollIntoView({ block: 'center' });
  });
  const scrollTop = () => left.evaluate(panel => panel.scrollTop);
  async function visible(message) {
    await frames();
    const rect = await surface.evaluate(element => {
      const { anchor, focus, leaves } = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
      if (anchor === focus) {
        return element.parentElement.querySelector('[data-blocks-caret]').getBoundingClientRect().toJSON();
      }
      const index = leaves.findIndex(leaf => focus <= leaf.start + leaf.text.length);
      const block = element.querySelectorAll('[data-block-id]')[index];
      const range = document.createRange();
      range.setStart(block.firstChild, focus - leaves[index].start);
      range.collapse(true);
      return range.getBoundingClientRect().toJSON();
    });
    const pane = await left.boundingBox();
    check(rect.height > 0 && rect.top >= pane.y && rect.bottom <= pane.y + pane.height,
      `${message}: ${JSON.stringify({ rect, pane })}`);
  }
  await press('End');
  const initial = await scrollTop();
  await press('Enter');
  check(await scrollTop() === initial, 'a visible insertion leaves the pane stationary');
  for (let step = 1; step <= 20; step++) {
    await page.keyboard.down('Enter');
    if (step % 5 === 0) await visible(`held Enter keeps the caret in view after ${step} repeats`);
  }
  await page.keyboard.up('Enter');
  check(await scrollTop() > initial, 'editing scrolls the document pane');
  await page.keyboard.insertText('Wrapped text '.repeat(150));
  await visible('typing follows the last visual line of a tall paragraph');
  await press('Shift+Enter');
  await visible('soft breaks reveal their empty line');
  await left.evaluate(panel => { panel.scrollTop = 0; });
  await frames();
  check(await scrollTop() === 0, 'manual scrolling can leave the caret offscreen');
  await press('Backspace');
  await visible('the next deletion brings the caret back into view');
  await press('ControlOrMeta+Home');
  await visible('keyboard navigation reveals the document start');
  await press('ControlOrMeta+Shift+End');
  const end = (await state()).focus;
  await visible('forward extension follows the focus to the end');
  await press('ArrowRight');
  await press('ControlOrMeta+Shift+Home');
  await at(0, 'backward extension keeps its anchor', end);
  await visible('backward extension follows the focus to the start');
  await press('ArrowLeft');
  await press('ControlOrMeta+End');
  await left.evaluate(panel => { panel.scrollTop = 0; });
  await press('ControlOrMeta+z');
  await visible('undo reveals the restored caret');
  await left.evaluate(panel => { panel.scrollTop = 0; });
  await press('ControlOrMeta+Shift+z');
  await visible('redo reveals the restored caret');
  await press('ArrowLeft');
  const beforeDelete = await state();
  await left.evaluate(panel => { panel.scrollTop = 0; });
  await press('Delete');
  const afterDelete = await state();
  check(afterDelete.focus === beforeDelete.focus &&
    afterDelete.leaves.at(-1).text === beforeDelete.leaves.at(-1).text.slice(0, -1),
    'forward delete edits the last line without moving the caret');
  await visible('forward delete reveals a stationary caret');

  const peer = page.locator('[data-editor-panel="editor.right"] .blocks-surface');
  await page.getByRole('button', { name: 'Pause sync' }).evaluate(button => button.click());
  await peer.evaluate(element => element.focus({ preventScroll: true }));
  await press('ControlOrMeta+Home');
  await page.keyboard.insertText('Remote edit ');
  await frames();
  await surface.evaluate(element => element.focus({ preventScroll: true }));
  await left.evaluate(panel => { panel.scrollTop = 0; });
  const beforeDelivery = (await state()).focus;
  await page.getByRole('button', { name: 'Resume sync' }).evaluate(button => button.click());
  await surface.getByText('Remote edit Start', { exact: true }).waitFor();
  await frames();
  check((await state()).focus > beforeDelivery && await scrollTop() === 0,
    'rebasing the caret after a remote edit preserves the reading position');
  await press('ArrowLeft');
  await visible('the next local arrow key reveals the rebased caret');

  await press('ControlOrMeta+End');
  const original = await left.evaluate(panel => {
    const height = panel.getBoundingClientRect().top + 96;
    const scrollHeight = panel.scrollHeight;
    Object.defineProperty(visualViewport, 'height', { value: height, configurable: true });
    visualViewport.dispatchEvent(new Event('resize'));
    return { height, scrollY, scrollHeight };
  });
  await frames();
  const lastLine = await caret();
  check(lastLine.height > 0 && lastLine.bottom <= original.height && await page.evaluate(() => scrollY) === original.scrollY,
    'a shrinking visual viewport leaves room to reveal the final line inside the document pane');
  await page.evaluate(() => {
    delete visualViewport.height;
    visualViewport.dispatchEvent(new Event('resize'));
  });
  await frames();
  check(await left.evaluate(panel => panel.scrollHeight) === original.scrollHeight,
    'hiding the keyboard releases the extra scroll space');
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface.waitFor();
  await page.waitForFunction(id => document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.element === document.getElementById(id), await surface.getAttribute('id'));
  await replace('First paragraph.\nSecond paragraph.\nThird paragraph.');
  const paragraphs = (await state()).leaves;
  const paragraphStart = paragraphs[1].start;
  const paragraphEnd = paragraphStart + paragraphs[1].text.length;
  const withinParagraph = paragraphStart + 9;
  await select(withinParagraph);
  await press('Meta+ArrowLeft'); await at(paragraphStart, 'Command Left moves to the current paragraph start');
  await press('Meta+ArrowRight'); await at(paragraphEnd, 'Command Right moves to the current paragraph end');
  await select(withinParagraph);
  await press('Meta+Shift+ArrowRight'); await at(paragraphEnd, 'Command Shift Right selects to the paragraph end', withinParagraph);
  await press('Meta+Shift+ArrowLeft'); await at(paragraphStart, 'Command Shift Left keeps the original selection anchor', withinParagraph);
  for (const modifier of ['Alt', 'Control']) {
    await select(withinParagraph);
    await press(modifier + '+ArrowLeft'); await at(paragraphStart + 7, modifier + ' Left keeps word navigation');
  }
  await select(paragraphs[2].start);
  await press('ArrowUp'); await at(paragraphs[1].start, 'Up from the third paragraph visits the second paragraph');
  await press('ArrowUp'); await at(0, 'a second Up reaches the first paragraph');
  await press('ArrowUp'); await at(0, 'Up at the first line stays at the document start');
  await press('ArrowDown'); await at(paragraphs[1].start, 'Down crosses paragraph spacing to the next line');
  await press('ArrowDown'); await at(paragraphs[2].start, 'repeated Down visits each paragraph');
  await press('Shift+ArrowUp'); await at(paragraphs[1].start, 'Shift+Up extends to the adjacent paragraph', paragraphs[2].start);
  await press('Shift+ArrowDown'); await at(paragraphs[2].start, 'Shift+Down reverses the same selection');

  await replace('abcdefghij\nab\nabcdefghij');
  const columns = (await state()).leaves;
  await select(8);
  await press('ArrowDown'); await at(columns[1].start + 2, 'a shorter line clamps the caret at its end');
  await press('ArrowDown'); await at(columns[2].start + 8, 'vertical navigation retains the preferred horizontal position');
  await press('ArrowUp'); await press('ArrowUp'); await at(8, 'the preferred column survives the return through a short line');

  await replace('Alpha\n\nGamma\n');
  const empty = (await state()).leaves;
  await select(empty[2].start);
  const textCaret = await caret();
  await press('ArrowUp'); await at(empty[1].start, 'Up visits the intervening empty paragraph');
  const emptyCaret = await caret();
  check(Math.abs(textCaret.height - emptyCaret.height) < 1.1, `empty and populated paragraph carets have equal glyph height: ${JSON.stringify({ textCaret, emptyCaret })}`);
  await press('ArrowDown'); await at(empty[2].start, 'Down leaves the empty paragraph for the next text line');
  await select(empty[3].start);
  const trailingCaret = await caret();
  check(Math.abs(textCaret.height - trailingCaret.height) < 1.1, 'a trailing empty paragraph uses the same caret height');
  if (trailingCaret.inputHeight !== undefined) check(Math.abs(trailingCaret.inputHeight - trailingCaret.height) < 1.1, 'compatibility input bounds use the visible empty-line caret height');
  await press('ArrowUp'); await at(empty[2].start, 'Up from the trailing empty paragraph visits the preceding line');

  for (const command of ['heading1', 'heading2', 'heading3']) {
    await replace('Heading\n');
    await kind(command);
    const populated = await caret();
    const end = (await state()).leaves[1].start;
    await select(end); await kind(command);
    const blank = await caret();
    check(Math.abs(populated.height - blank.height) < 1.1, `${command} empty and populated carets share glyph metrics: ${JSON.stringify({ populated, blank })}`);
  }

  // Wrapped visual rows are independent of paragraph boundaries.
  await replace('mmmmmmmmmm '.repeat(35).trim());
  const rows = await surface.evaluate(element => {
    const block = element.querySelector('[data-block-id]'), node = block.firstChild;
    const rows = [];
    for (let i = 0; i < node.length; i++) {
      const range = document.createRange(); range.setStart(node, i); range.setEnd(node, i + 1);
      const rect = range.getClientRects()[0];
      if (rect?.height && (!rows.length || Math.abs(rows.at(-1).top - rect.top) > 1)) rows.push({ start: i, top: rect.top });
    }
    return rows;
  });
  check(rows.length >= 3, 'the wrapping fixture contains several visual rows');
  const wrapped = rows[2].start + 3;
  await select(wrapped);
  const before = await caret();
  await press('ArrowUp');
  const moved = await state(), above = await caret();
  check(moved.focus >= rows[1].start && moved.focus < rows[2].start && Math.abs(above.left - before.left) < 2,
    `Up moves one wrapped row while retaining its column: ${JSON.stringify({ moved, above, before })}`);
  await press('ArrowDown'); await at(wrapped, 'Down returns to the same position on a wrapped row');
  await select(rows[2].start);
  await press('ArrowUp');
  const wrappedStart = await state();
  check(wrappedStart.focus >= rows[1].start && wrappedStart.focus < rows[2].start, 'Up at the start of a wrapped row visits the preceding row');
  await select(wrapped);
  await press('Meta+ArrowLeft'); await at(0, 'Command Left crosses wrapped rows to the start of the paragraph');
  await select(wrapped);
  await press('Meta+ArrowRight'); await at((await state()).leaves[0].text.length, 'Command Right crosses wrapped rows to the end of the paragraph');

  const longParagraph = 'mmmmmmmmmm '.repeat(18).trim();
  await replace(`First paragraph.\n${longParagraph}\nThird paragraph.`);
  const preceding = (await state()).leaves;
  const lastRow = await surface.locator('[data-block-id]').nth(1).evaluate(block => {
    const range = document.createRange(); range.selectNodeContents(block);
    return [...range.getClientRects()].filter(rect => rect.height > 0).at(-1).top;
  });
  await select(preceding[2].start); await press('ArrowUp');
  const previousCaret = await caret();
  check((await state()).focus >= preceding[1].start && (await state()).focus < preceding[2].start && Math.abs(previousCaret.top - lastRow) < 1.1,
    `Up from the third paragraph reaches the last visual row of a wrapped second paragraph: ${JSON.stringify({ previousCaret, lastRow })}`);
  await select(preceding[1].start); await kind('quote');
  await press('ControlOrMeta+a'); await press('ControlOrMeta+b');
  const styledRow = await surface.locator('blockquote [data-block-id]').last().evaluate(block => {
    const range = document.createRange(); range.selectNodeContents(block);
    return [...range.getClientRects()].filter(rect => rect.height > 0).at(-1).top;
  });
  await select(preceding[2].start); await press('ArrowUp');
  check((await state()).focus >= preceding[1].start && (await state()).focus < preceding[2].start && Math.abs((await caret()).top - styledRow) < 1.1,
    'styled text and quote indentation retain adjacent visual-row navigation');
  await replace('First\nSecond');
  const pending = await surface.evaluate(element => {
    const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id),leaf=entry.state.leaves[1],node=[...element.querySelectorAll('[data-block-id]')].find(node=>node.dataset.blockId===leaf.id);
    node.dataset.blockId='pending-render';
    const send=key=>element.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));
    try{
      entry.callback(JSON.stringify({kind:'select',anchor:leaf.start+2,focus:leaf.start+2,start:0,end:0,text:''}));
      send('End');const end=entry.state.focus;send('Home');const home=entry.state.focus;send('ArrowUp');const up=entry.state.focus;send('ArrowDown');const down=entry.state.focus;
      return {end,home,up,down,start:leaf.start,length:leaf.text.length};
    }finally{node.dataset.blockId=leaf.id;}
  });
  check(pending.end===pending.start+pending.length&&pending.home===pending.start&&pending.up===0&&pending.down===pending.start,'navigation before rendering uses logical block boundaries without measuring missing nodes');

  const inline = '<p>L<code>ab<strong>cd</strong></code>R</p>';
  const code = surface.locator('code');
  const codeText = () => code.allTextContents().then(parts => parts.join(''));
  await pasteInline(inline, 'LabcdR');
  const first = await code.first().boundingBox(), last = await code.last().boundingBox();
  const margins = await code.evaluateAll(parts => parts.map(part => {
    const style = getComputedStyle(part);
    return [style.marginInlineStart, style.marginInlineEnd].map(parseFloat);
  }));
  check(margins.length === 2 && margins[0][0] > 0 && margins[1][1] > 0 && margins[0][1] === 0 && margins[1][0] === 0,
    'inline code has spacing on both outside edges, including when formatting divides it into runs');
  await select(1);
  const beforeCode = await caret();
  await press('ArrowRight'); await at(1, 'Right enters the start of inline code at the same offset');
  const insideStart = await caret();
  check(beforeCode.left < first.x && insideStart.left > first.x, 'start carets paint on opposite sides of the code edge');
  await press('Backspace'); await at(1, 'Backspace leaves the start of inline code at the same offset');
  check((await state()).leaves[0].text === 'LabcdR' && Math.abs((await caret()).left - beforeCode.left) < 1,
    'leaving the code start moves the caret without deleting the preceding character');
  await press('ArrowRight');
  for (let offset = 2; offset <= 5; offset++) {
    await press('ArrowRight'); await at(offset, 'Right advances through code, including its internal formatting boundary');
  }
  const insideEnd = await caret();
  await press('ArrowRight'); await at(5, 'Right leaves the end of inline code at the same offset');
  const afterCode = await caret();
  check(insideEnd.left < last.x + last.width && afterCode.left > last.x + last.width, 'end carets paint on opposite sides of the code edge');
  await press('ArrowLeft'); await at(5, 'Left enters the end of inline code at the same offset');
  check(Math.abs((await caret()).left - insideEnd.left) < 1, 'Left paints the inner end caret');
  await press('ArrowRight');
  await press('Backspace'); await at(5, 'Backspace enters the end of inline code at the same offset');
  check(await codeText() === 'abcd' && Math.abs((await caret()).left - insideEnd.left) < 1, 'the first Backspace leaves the code intact');
  await press('Backspace'); await at(4, 'a second Backspace deletes the last code character');
  check(await codeText() === 'abc', 'the second Backspace removes exactly one character');

  for (const [edge, inside, expectedCode, expectedText] of [
    ['start', false, 'abcd', 'LXabcdR'],
    ['start', true, 'Xabcd', 'LXabcdR'],
    ['end', true, 'abcdX', 'LabcdXR'],
    ['end', false, 'abcd', 'LabcdXR'],
  ]) {
    await pasteInline(inline, 'LabcdR');
    const start = edge === 'start';
    const box = await (start ? code.first() : code.last()).boundingBox();
    const x = start ? box.x : box.x + box.width;
    const sign = start ? 1 : -1;
    await page.mouse.click(x + sign * (inside ? 4 : -1), box.y + box.height / 2);
    await frames();
    await at(start ? 1 : 5, `click places the caret at the ${edge} of inline code`);
    await page.keyboard.insertText('X'); await frames();
    check(await codeText() === expectedCode && (await state()).leaves[0].text === expectedText,
      `typing at the ${inside ? 'inside' : 'outside'} of the ${edge} uses the corresponding format`);
  }

  await pasteInline('<p><code>solo</code></p>', 'solo');
  await press('Home'); await at(0, 'Home reaches the outside of code at a paragraph start');
  const soloBefore = await caret();
  await press('ArrowRight'); await at(0, 'Right enters code even at the start of a paragraph');
  check((await caret()).left > soloBefore.left + 3, 'the lone code run has distinct start carets');
  await press('End'); await at(4, 'End reaches the outside of code at a paragraph end');
  const soloAfter = await caret();
  await press('Backspace'); await at(4, 'Backspace enters code even at the end of a paragraph');
  check(await codeText() === 'solo' && (await caret()).left < soloAfter.left - 3, 'the lone code run has distinct end carets');

  await pasteInline('<p>first<br><code>second</code></p>', 'first\u2028second');
  await select(6);
  const afterBreak = await caret();
  await press('ArrowRight'); await at(6, 'Right enters code immediately after a soft break');
  const insideAfterBreak = await caret();
  check(Math.min(afterBreak.bottom, insideAfterBreak.bottom) > Math.max(afterBreak.top, insideAfterBreak.top) && insideAfterBreak.left > afterBreak.left + 3,
    'both start carets after a soft break are on the new row');

  await pasteInline('<p>L<code>x</code>R</p>', 'LxR');
  await select(1);
  await press('ArrowRight'); await press('ArrowRight');
  await press('Backspace'); await at(1, 'deleting the last code character leaves the caret between its neighbors');
  check((await state()).leaves[0].text === 'LR' && await code.count() === 1 && await code.textContent() === '',
    'deleting the final character displays an empty code element without inserting a text character');
  const emptyCodeBox = await code.boundingBox();
  const emptyCodeCaret = await caret();
  check(emptyCodeBox.width >= 8 && emptyCodeBox.width < 20 && emptyCodeCaret.left > emptyCodeBox.x && emptyCodeCaret.left < emptyCodeBox.x + emptyCodeBox.width,
    'the empty code is compact and its caret is inside');
  await press('ArrowLeft'); await at(1, 'Left moves outside the empty code at the same text offset');
  check(await code.count() === 1 && (await caret()).left < emptyCodeBox.x,
    'the empty code remains visible when the caret moves to its left');
  await page.keyboard.insertText('A'); await frames();
  check((await state()).leaves[0].text === 'LAR' && await code.textContent() === '',
    'typing on the left inserts ordinary text before the empty code');
  await press('ArrowRight'); await at(2, 'Right returns to the shifted empty code');
  check((await caret()).left > (await code.boundingBox()).x, 'Right places the caret back inside the code');
  await press('ArrowRight'); await at(2, 'Right leaves on the other side');
  const shiftedCodeBox = await code.boundingBox();
  check((await caret()).left > shiftedCodeBox.x + shiftedCodeBox.width, 'the right outside caret is past the empty code');
  await press('ArrowRight'); await at(3, 'Right can move farther into the paragraph');
  check(await code.count() === 1, 'the empty code remains visible away from the caret');
  await press('ArrowLeft'); await press('ArrowLeft'); await at(2, 'Left reenters empty code from the right');
  await press('Backspace'); await at(2, 'the first Backspace selects empty inline code in place');
  check(await code.evaluate(element => getComputedStyle(element).outlineStyle === 'solid') && (await caret()).height === 0,
    'selection outlines the empty code and hides the insertion caret');
  await press('Backspace'); await at(2, 'the second Backspace removes empty inline code in place');
  check(await code.count() === 0 && (await state()).leaves[0].text === 'LAR', 'removing empty inline code leaves adjacent text intact');
  await page.keyboard.insertText('X'); await frames();
  check(await code.count() === 0 && (await state()).leaves[0].text === 'LAXR', 'typing after removing the empty element inserts ordinary text');

  await pasteInline('<p><code>x</code></p>', 'x');
  await press('End'); await press('ArrowLeft');
  await press('Backspace'); await at(0, 'empty inline code can occupy the whole paragraph');
  check(await code.count() === 1 && await code.textContent() === '', 'the only glyph can be deleted while keeping its element');
  await page.keyboard.insertText('y'); await frames();
  check(await codeText() === 'y', 'typing directly into the empty element refills it');

  await pasteInline('<p>A<code>x</code>B<code>y</code>C</p>', 'AxByC');
  await select(1);
  await press('ArrowRight'); await press('ArrowRight'); await press('Backspace');
  for (let i = 0; i < 4; i++) await press('ArrowRight');
  await press('Backspace');
  await press('Home');
  check(await code.count() === 2 && (await state()).leaves[0].text === 'ABC', 'multiple empty code elements remain after the caret moves away');
  const firstEmpty = await code.first().boundingBox();
  await page.mouse.click(firstEmpty.x + firstEmpty.width / 2, firstEmpty.y + firstEmpty.height / 2);
  await frames();
  await at(1, 'clicking a retained empty code moves the caret to its own offset');
  await page.keyboard.insertText('z'); await frames();
  check((await state()).leaves[0].text === 'AzBC' && await code.first().textContent() === 'z' &&
    await code.last().getAttribute('data-empty-inline-code') === '3', 'filling one code element preserves the other at its shifted offset');

  await pasteInline('<p>L<code>👩‍💻</code>R</p>', 'L👩‍💻R');
  await select(1);
  await press('ArrowRight');
  await softBackspace();
  check(await codeText() === '👩‍💻', 'a nonempty start stays intact on Backspace without keydown');
  await press('ArrowRight'); await press('ArrowRight');
  await press('Backspace');
  check(await code.count() === 1 && await code.textContent() === '', 'deleting one grapheme leaves an empty code element');
  await softBackspace();
  check(await code.getAttribute('data-inline-code-selected') !== null, 'Backspace without keydown selects empty inline code');
  await softBackspace();
  check(await code.count() === 0 && (await state()).leaves[0].text === 'LR',
    'Backspace without keydown removes only the selected empty code');

  await checkCaretScrolling();
  check(errors.length === 0, `no browser exceptions: ${errors.join(', ')}`);
  console.log(`Editor navigation passed (${assertions} assertions; ${engine}${process.env.OURDOCS_EDITOR_POLYFILL === '1' ? ', compatibility' : ''}).`);
} catch (error) {
  console.error('Navigation fixture', await state(), await surface.innerHTML());
  throw error;
} finally { await context.close(); await browser.close(); }
