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

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface.waitFor();
  await page.waitForFunction(id => document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.element === document.getElementById(id), await surface.getAttribute('id'));
  await replace('First paragraph.\nSecond paragraph.\nThird paragraph.');
  const paragraphs = (await state()).leaves;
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
  check(errors.length === 0, `no browser exceptions: ${errors.join(', ')}`);
  console.log(`Editor navigation passed (${assertions} assertions; ${engine}${process.env.OURDOCS_EDITOR_POLYFILL === '1' ? ', compatibility' : ''}).`);
} catch (error) {
  console.error('Navigation fixture', await state(), await surface.innerHTML());
  throw error;
} finally { await context.close(); await browser.close(); }
