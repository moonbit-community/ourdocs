import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium } from 'playwright';

const baseURL = process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501';
const output = resolve(process.env.OURDOCS_EDITOR_SCREENSHOTS || '.preview/editor-screenshots');
const browser = await chromium.launch({ headless: true, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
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
  await surface(panel).focus();
  await page.keyboard.press('Control+Home');
  for (let i = 0; i < anchor; i++) await page.keyboard.press('ArrowRight');
  const key = focus < anchor ? 'Shift+ArrowLeft' : 'Shift+ArrowRight';
  for (let i = 0; i < Math.abs(focus - anchor); i++) await page.keyboard.press(key);
}
async function replace(panel, value) {
  await surface(panel).focus();
  await page.keyboard.press('Control+a');
  await page.keyboard.insertText(value);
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
  check(await page.locator('[contenteditable=true], textarea').count() === 0, 'input does not rely on contenteditable or hidden textareas');
  await page.evaluate(() => { window.__editorContext = document[Symbol.for('ourdocs.blocks.input.v1')].context; });
  await page.waitForFunction(() => [...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()].every(entry => entry.element));
  if (process.env.OURDOCS_EDITOR_CAPTURE === '1') await capture('desktop');
  await page.setViewportSize({ width: 390, height: 844 });
  if (process.env.OURDOCS_EDITOR_CAPTURE === '1') await capture('mobile');
  await page.setViewportSize({ width: 1440, height: 1000 });

  await replace(left, 'Alpha beta\nGamma delta');
  await synced();
  await select(left, 5, 0);
  await eventually(() => page.evaluate(() => CSS.highlights.get('ourdocs-blocks-selection')?.values().next().value?.toString() === 'Alpha'), 'backward selection uses CSS Custom Highlights');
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
  await left.getByRole('textbox', { name: 'Link address', exact: true }).fill('javascript:alert(1)');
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
  await left.getByRole('button', { name: 'Remove link', exact: true }).click();
  await frames();
  await frames();
  check(await surface(left).locator('a').count() === 0, 'link removal preserves the other marks');
  await left.getByRole('combobox', { name: 'Paragraph', exact: true }).selectOption('2');
  await frames();
  await frames();
  check(await surface(left).locator('h2').first().textContent() === 'Alpha beta', 'block type changes retain text and inline formats');
  await left.getByRole('button', { name: 'Block quote', exact: true }).click();
  await frames();
  await frames();
  check(await surface(left).locator('blockquote h2').count() === 1, 'block quotes are tree containers');
  await synced();
  await select(left, 5);
  await page.keyboard.press('Enter');
  await frames();
  check(await surface(left).locator('[data-block-id]').count() === 3, 'Enter splits a block');
  await page.keyboard.press('Backspace');
  await frames();
  check(await text(left) === 'Alpha beta\nGamma delta', 'Backspace joins blocks without losing text');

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
  const copied = await surface(left).evaluate(element => { const data = new DataTransfer(); element.dispatchEvent(new ClipboardEvent('copy', { clipboardData: data, bubbles: true, cancelable: true })); return data.getData('text/plain'); });
  await frames();
  check(copied === 'copy', 'copy exports the logical selection');
  await surface(left).evaluate(element => { const data = new DataTransfer(); data.setData('text/plain', 'one\ntwo\nthree'); element.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true })); });
  await frames();
  check(await text(left) === 'one\ntwo\nthree me', 'plain-text paste normalizes line endings and creates blocks');

  await replace(left, 'Pointer selection crosses blocks');
  await surface(left).scrollIntoViewIfNeeded();
  const endpoints = await surface(left).evaluate(element => {
    const node = element.querySelector('[data-block-id]').firstChild;
    const rect = index => { const range = document.createRange(); range.setStart(node, index); range.collapse(true); const r = range.getBoundingClientRect(); return { x: r.x, y: r.y + r.height / 2 }; };
    return [rect(0), rect(7)];
  });
  await page.mouse.move(endpoints[0].x + 1, endpoints[0].y);
  await page.mouse.down();
  await page.mouse.move(endpoints[1].x + 1, endpoints[1].y, { steps: 8 });
  await page.mouse.up();
  await eventually(() => page.evaluate(() => [...(CSS.highlights.get('ourdocs-blocks-selection') || [])].some(range => range.toString() === 'Pointer')), 'pointer hit testing creates a logical text selection');

  await replace(left, 'Hello');
  await synced();
  await page.getByRole('button', { name: 'Pause sync', exact: true }).click();
  await frames();
  await select(left, 5);
  await page.keyboard.insertText(' Alice');
  await select(right, 5);
  await page.keyboard.insertText(' Bob');
  await frames();
  check(await text(left) === 'Hello Alice' && await text(right) === 'Hello Bob', 'paused replicas edit independently');
  await page.getByRole('button', { name: 'Resume sync', exact: true }).click();
  await frames();
  await synced();
  await frames();
  check((await text(left)).includes(' Alice') && (await text(left)).includes(' Bob'), 'concurrent insertions both survive');
  await surface(left).focus();
  await page.keyboard.press('Control+z');
  await synced();
  await frames();
  check(await text(left) === 'Hello Bob', 'local undo preserves the remote insertion');
  await page.keyboard.press('Control+Shift+z');
  await synced();
  await frames();
  check((await text(left)).includes(' Alice'), 'redo restores the local change');

  await replace(left, 'Hello');
  await synced();
  await select(left, 0);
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
  await synced();

  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  await frames();
  await surface(left).focus();
  await page.keyboard.insertText('ignored');
  await page.keyboard.press('Backspace');
  await frames();
  check(await text(left) === '你好Hello queued' && await surface(left).getAttribute('aria-readonly') === 'true', 'read-only rejects input and exposes its state');
  await frames();
  check(await surface(left).evaluate(element => element.editContext === null), 'read-only detaches the input context');
  await surface(right).focus();
  await page.keyboard.press('Control+End');
  await page.keyboard.insertText(' remote');
  await synced();
  await frames();
  check((await text(left)).endsWith(' remote'), 'read-only editors still receive collaborative changes');
  await left.getByRole('button', { name: 'Enable editing', exact: true }).click();
  await frames();

  await surface(right).focus();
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
  await surface(right).focus();
  await frames();
  check(await page.evaluate(() => { const manager = document[Symbol.for('ourdocs.blocks.input.v1')]; return manager.context === window.__editorContext && manager.entries.size === 2 && [...manager.entries.values()].filter(entry => entry.element.editContext === manager.context).length === 1; }), 'remount reuses one global EditContext and one active attachment');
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
  await unsupported.addInitScript(() => { Object.defineProperty(window, 'EditContext', { value: undefined }); });
  await unsupported.goto(baseURL);
  await unsupported.getByText('Editing requires a desktop browser', { exact: false }).first().waitFor();
  await frames();
  check(await unsupported.locator('.blocks-surface').count() === 0, 'unsupported browsers show an explicit input requirement');
  await unsupported.close();
  await frames();
  check(errors.length === 0, `no uncaught browser errors: ${errors.join(', ')}`);
  console.log(`Editor browser acceptance passed (${assertions} assertions). Screenshots: ${output}`);
} finally {
  await context.close();
  await browser.close();
}
