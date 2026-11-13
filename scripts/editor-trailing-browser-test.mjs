import assert from 'node:assert/strict';
import { mkdir, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit, firefox } from 'playwright';
import { chooseBlockType } from './editor-test-actions.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const compatibility = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await ({ chromium, webkit, firefox }[engine]).launch({
  headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 1100 }, reducedMotion: 'reduce', hasTouch: true });
if (compatibility) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
const panel = page.locator('[data-editor-panel="editor.left"]');
const surface = panel.locator('.blocks-surface');
const target = process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501';
const output = resolve('.preview/editor-trailing-' + engine + (compatibility ? '-fallback' : ''));
await mkdir(output, { recursive: true });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const equal = (actual, expected, message) => { assert.deepEqual(actual, expected, message); assertions++; };
const frames = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));
const state = () => surface.evaluate(el => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
const layout = () => surface.evaluate(el => {
  const rect = el.getBoundingClientRect(), styles = getComputedStyle(el);
  const line = el.querySelector('[data-trailing-area]') || el.lastElementChild;
  return { height: rect.height, lineTop: line.getBoundingClientRect().top - rect.top,
    padding: styles.padding, outline: styles.outlineStyle };
});
const tree = () => panel.locator('.panel-footer pre').textContent().then(JSON.parse);
async function converge() {
  await page.waitForFunction(() => {
    const entries = [...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()];
    return entries.length === 2 && JSON.stringify(entries[0].state.leaves) === JSON.stringify(entries[1].state.leaves);
  });
  await frames();
}
async function select(anchor, focus = anchor) {
  await surface.evaluate((el, { anchor, focus }) => {
    el.focus({ preventScroll: true });
    document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({ kind: 'select', anchor, focus, start: 0, end: 0, text: '' }));
  }, { anchor, focus });
  await frames();
}
async function reset(text = '') {
  await surface.focus(); await frames(); await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.press('Backspace');
  // Selection deletion retains a container's final paragraph. Unwrap it before
  // starting the next independent fixture.
  while (await surface.locator('blockquote').count()) {
    await select(0); await page.keyboard.press('Backspace'); await frames();
  }
  await chooseBlockType(panel, 'paragraph');
  if (text) await page.keyboard.type(text);
  await converge();
}
async function blankPoint(far = false) {
  await surface.scrollIntoViewIfNeeded(); await frames();
  return surface.evaluate((el, far) => {
    const rect = el.getBoundingClientRect(), styles = getComputedStyle(el);
    const area = el.querySelector('[data-trailing-area]');
    let end = area?.getBoundingClientRect().top;
    if (end === undefined) {
      let last = [...el.querySelectorAll('[data-block-id]')].at(-1);
      while (last.parentElement !== el) last = last.parentElement;
      end = last.getBoundingClientRect().bottom;
    }
    return { x: rect.left + parseFloat(styles.paddingLeft) + 40,
      y: Math.min(rect.bottom - 8, end + (far ? 150 : 20)) };
  }, far);
}
async function append(far = false, touch = false) {
  const hit = await blankPoint(far);
  if (touch) await page.touchscreen.tap(hit.x, hit.y);
  else await page.mouse.click(hit.x, hit.y);
  await converge();
}
async function paste(html) {
  await surface.evaluate((el, html) => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', html);
    clipboardData.setData('text/plain', 'Content');
    el.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  }, html);
  await converge();
}
try {
  await page.goto(target); await surface.waitFor();
  await page.waitForFunction(() => {
    const entries = document[Symbol.for('ourdocs.blocks.input.v1')]?.entries;
    return entries?.size === 2 && [...entries.values()].every(entry => entry.element);
  });
  await frames();
  // Reveal content-height changes that the playground's minimum height masks.
  await surface.evaluate(el => { el.style.minHeight = '0'; });
  await reset('Last paragraph 中文😀');
  equal((await layout()).outline, 'none', 'the focused editor has no surrounding outline');
  const originalLayout = await layout();
  const before = await state();
  check(await surface.locator('[data-trailing-area]').count() === 1, 'a virtual trailing line exists without adding a document block');
  const hintStyle=await surface.locator('[data-trailing-area]').evaluate(el=>{const s=getComputedStyle(el,'::before');return{fontSize:s.fontSize,color:s.color,lineHeight:s.lineHeight};});check(hintStyle.fontSize==='14px'&&hintStyle.lineHeight==='21px','continue-writing hint shares the compact paragraph-placeholder typography');
  const hit = await blankPoint();
  await page.mouse.move(hit.x, hit.y); await frames();
  equal((await state()).leaves, before.leaves, 'hover does not mutate the document');
  check(await surface.getAttribute('data-trailing-hover') !== null, 'the writing hint appears when hovering below the content');
  await page.screenshot({ path: resolve(output, 'desktop-hint.png'), fullPage: true });
  await append(true);
  const inserted = await state();
  const afterAppendLayout=await layout();
  check(afterAppendLayout.height>=originalLayout.height&&afterAppendLayout.lineTop>originalLayout.lineTop,'appending a paragraph adds its normal line before the unchanged writing area');
  equal(afterAppendLayout.padding,originalLayout.padding,'append preserves editor padding');
  equal(inserted.leaves[0], before.leaves[0], 'clicking below content preserves the original block');
  check(inserted.leaves.length === 2 && inserted.leaves[1].text === '' && inserted.focus === inserted.leaves[1].start && inserted.anchor === inserted.focus, 'one click appends one empty focused paragraph regardless of click height');
  equal((await tree()).blocks.at(-1), ['Text', inserted.leaves[1].id, 'Paragraph', []], 'the appended block is a top-level paragraph');
  const emptyLine=await surface.locator('[data-block-id]').last().boundingBox(),emptyLayout=await layout();
  await page.keyboard.insertText('Continue writing'); await converge();
  const filledLine=await surface.locator('[data-block-id]').last().boundingBox();
  check(Math.abs(filledLine.height-emptyLine.height)<=1,'the final empty and populated paragraphs have the same line height');
  equal(await layout(),emptyLayout,'the first text does not resize the final paragraph or replace its trailing space');

  equal((await state()).leaves.map(leaf => leaf.text), [before.text, 'Continue writing'], 'typing starts in the new paragraph');
  await page.screenshot({ path: resolve(output, 'desktop-typing.png'), fullPage: true });
  await page.keyboard.press('ControlOrMeta+z'); await converge();
  equal((await state()).leaves, inserted.leaves, 'typing undo leaves the inserted paragraph intact');
  await page.keyboard.press('ControlOrMeta+z'); await converge();
  equal((await state()).leaves, before.leaves, 'one undo removes just the appended paragraph');
  await page.keyboard.press('ControlOrMeta+Shift+z'); await converge();
  equal((await state()).leaves, inserted.leaves, 'redo restores the same appended identity');
  await append(); await append(true);
  equal((await state()).leaves, inserted.leaves, 'repeated clicks reuse an existing empty paragraph');
  await page.keyboard.press('ControlOrMeta+z'); await converge();
  equal((await state()).leaves, before.leaves, 'focusing existing prose adds no extra undo item');
  await append();
  const peerParagraph = (await state()).leaves.at(-1).id;
  const peerSurface = page.locator('[data-editor-panel="editor.right"] .blocks-surface');
  await peerSurface.focus(); await frames(); await page.keyboard.press('ControlOrMeta+End');
  await page.keyboard.insertText('Peer-authored prose'); await converge();
  await surface.focus(); await frames(); await page.keyboard.press('ControlOrMeta+z'); await converge();
  const retained = await state();
  check(retained.leaves.some(leaf => leaf.id === peerParagraph && leaf.text === 'Peer-authored prose'), 'undoing creation retains a paragraph now carrying peer-authored prose');
  equal(retained.leaves[0], before.leaves[0], 'retaining the peer paragraph preserves the original block exactly');

  const fixtures = [
    ['heading', '<h2>Heading</h2>'],
    ['list', '<ul><li>Parent<ul><li>Child</li></ul></li></ul>'],
    ['quote', '<blockquote><p>Quoted</p><blockquote><p>Nested</p></blockquote></blockquote>'],
    ['empty quote', '<blockquote><p></p></blockquote>'],
    ['code', "<pre><code class=\"language-moonbit\">fn main {\n  println(\"中文😀\")\n}\n</code></pre>"],
    ['empty code', '<pre><code class="language-moonbit"></code></pre>'],
    ['divider', '<p>Before</p><hr>'],
  ];
  for (const [name, html] of fixtures) {
    await reset(); await paste(html);
    const original = await state(), originalTree = await tree();
    const beforeLayout = await layout();
    if (name === 'code') check(original.leaves.some(leaf => leaf.language === 'moonbit' && leaf.text.includes('\n')), 'the code fixture contains actual embedded line feeds');
    await select(0, original.text.length);
    await append();
    const next = await state(), nextTree = await tree();
    const afterLayout=await layout();
    check(afterLayout.height>=beforeLayout.height&&afterLayout.lineTop>beforeLayout.lineTop,name+': appending exposes one normal paragraph before the writing space');
    equal(afterLayout.padding,beforeLayout.padding,name+': appending preserves editor padding');
    equal(next.leaves.slice(0, original.leaves.length), original.leaves, name + ': original content and identities survive a selected-range click');
    check(next.leaves.length === original.leaves.length + 1 && next.leaves.at(-1).text === '' && next.focus === next.leaves.at(-1).start, name + ': click appends exactly one focused paragraph');
    equal(nextTree.blocks.slice(0, -1), originalTree.blocks, name + ': original container structure is retained');
    equal(nextTree.blocks.at(-1), ['Text', next.leaves.at(-1).id, 'Paragraph', []], name + ': paragraph is outside every final container');
    await page.keyboard.press('ControlOrMeta+z'); await converge();
    equal((await state()).leaves, original.leaves, name + ': append undoes atomically');
  }

  await reset('First\nLast');
  const stable = await state();
  equal(stable.leaves.map(leaf=>leaf.text), ['First', 'Last'], 'the spacing fixture has two complete paragraphs before pointer checks');
  let blank = await blankPoint();
  await select(0);
  await page.keyboard.down('Shift'); await page.mouse.click(blank.x, blank.y); await page.keyboard.up('Shift'); await converge();
  equal((await state()).leaves, stable.leaves, 'Shift-click extends selection without appending');
  check((await state()).anchor !== (await state()).focus, 'Shift-click below content preserves range extension');
  const first = await surface.locator('[data-block-id]').first().boundingBox();
  await page.mouse.move(first.x + 4, first.y + first.height / 2); await page.mouse.down();
  await page.mouse.move(blank.x, blank.y, { steps: 8 }); await page.mouse.up(); await converge();
  equal((await state()).leaves, stable.leaves, 'dragging from content into trailing whitespace does not append');
  await page.mouse.move(blank.x, blank.y); await page.mouse.down();
  await page.mouse.move(first.x + 4, first.y + first.height / 2, { steps: 8 }); await page.mouse.up(); await converge();
  equal((await state()).leaves, stable.leaves, 'dragging from trailing whitespace into content does not append');
  await page.mouse.click(blank.x, blank.y, { button: 'right' }); await page.keyboard.press('Escape'); await converge();
  equal((await state()).leaves, stable.leaves, 'right-click does not append');
  const blocks = await surface.locator('[data-block-id]').all();
  const a = await blocks[0].boundingBox(), b = await blocks[1].boundingBox();
  await page.mouse.click(a.x + 10, (a.y + a.height + b.y) / 2); await converge();
  equal((await state()).leaves, stable.leaves, 'inter-block spacing retains caret positioning');
  await page.mouse.click(b.x + b.width - 4, b.y + b.height / 2); await converge();
  equal((await state()).leaves, stable.leaves, 'the right side of a content line does not append');
  const surfaceBox = await surface.boundingBox();
  await page.mouse.click(surfaceBox.x + 4, blank.y); await converge();
  equal((await state()).leaves, stable.leaves, 'the gutter below content is not an insertion target');
  await surface.evaluate(el => el.addEventListener('pointerdown', event => { window.__trailingPointer = event.pointerId; }, { once: true }));
  await page.mouse.move(blank.x, blank.y); await page.mouse.down();
  await surface.evaluate(el => el.dispatchEvent(new PointerEvent('pointercancel', { bubbles: true, pointerId: window.__trailingPointer })));
  await page.mouse.up(); await converge();
  equal((await state()).leaves, stable.leaves, 'canceling a trailing tap before release creates no block');
  await page.mouse.move(blank.x, blank.y); await page.mouse.down();
  await page.getByRole('button', { name: 'Pause sync', exact: true }).focus(); await page.waitForTimeout(30);
  await page.mouse.up(); await converge();
  equal((await state()).leaves, stable.leaves, 'losing editor focus before release cancels insertion');
  await panel.getByRole('button', { name: 'Make read-only', exact: true }).click(); await frames();
  check(await surface.locator('[data-trailing-area]').count() === 0, 'read-only documents have no insertion hint');
  await append();
  equal((await state()).leaves, stable.leaves, 'read-only trailing clicks do not modify content');
  await panel.getByRole('button', { name: 'Enable editing', exact: true }).click(); await frames();
  await select(stable.text.length);
  const compositionStart = await state();
  if (engine === 'chromium' && !compatibility) {
    const cdp = await context.newCDPSession(page);
    await cdp.send('Input.imeSetComposition', { text: 'zhong', selectionStart: 5, selectionEnd: 5 });
    await frames(); const composing = await state();
    check(composing.composing && await surface.locator('[data-trailing-area]').count() === 1, 'composition preserves writing space while disabling insertion');
    await append();
    equal((await state()).leaves.map(leaf => leaf.id), composing.leaves.map(leaf => leaf.id), 'clicks during native composition never append');
    await cdp.send('Input.insertText', { text: '中' }); await cdp.detach();
  } else {
    await surface.evaluate(el => el.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true, data: '' })));
    await frames();
    check((await state()).composing && await surface.locator('[data-trailing-area]').count() === 1, 'composition preserves writing space while disabling insertion');
    await append();
    equal((await state()).leaves.map(leaf => leaf.id), compositionStart.leaves.map(leaf => leaf.id), 'clicks during compatibility composition never append');
    await surface.evaluate(el => el.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, composed: true, data: '' })));
  }
  await converge();
  await reset();
  const empty = await state(); await append();
  equal((await state()).leaves, empty.leaves, 'an empty document reuses its initial paragraph');

  await reset('Touch input'); await append(false, true);
  check((await state()).leaves.length === 2 && (await state()).leaves.at(-1).text === '', 'a touch tap also appends one paragraph');
  await reset('Localized');
  await page.getByRole('button', { name: '中文', exact: true }).click(); await frames();
  check(await surface.locator('[data-trailing-area]').getAttribute('data-placeholder') === '💡 点击继续输入', 'the virtual line follows the locale catalog');
  await page.setViewportSize({ width: 390, height: 844 }); await surface.scrollIntoViewIfNeeded();
  blank = await blankPoint(); await page.mouse.move(blank.x, blank.y); await frames();
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'the virtual paragraph fits narrow screens');
  await page.screenshot({ path: resolve(output, 'narrow-hint.png'), fullPage: true });
  const narrowLayout = await layout();
  await append();
  const narrowAppended=await layout();
  check(narrowAppended.height>=narrowLayout.height&&narrowAppended.lineTop>narrowLayout.lineTop,'narrow insertion adds a normal line before the writing affordance');
  equal(narrowAppended.padding,narrowLayout.padding,'narrow insertion preserves editor padding');
  await page.keyboard.insertText('Mobile'); await converge();
  check((await state()).leaves.at(-1).text === 'Mobile', 'narrow-screen click gives the new paragraph input ownership');
  await page.screenshot({ path: resolve(output, 'narrow-typing.png'), fullPage: true });
  check(errors.length === 0, 'no uncaught browser errors: ' + errors.join(', '));
  await writeFile(resolve(output, 'result.json'), JSON.stringify({ engine, compatibility, assertions, errors }, null, 2));
  console.log('Trailing paragraph acceptance passed (' + assertions + ' assertions; ' + engine + (compatibility ? ', compatibility' : '') + ').');
} catch (error) {
  console.error('Trailing failure', error);
  console.error('Trailing diagnostic', await state().catch(() => null), await tree().catch(() => null), errors);
  await page.screenshot({ path: resolve(output, 'failure.png'), fullPage: true }).catch(capture => console.error('Failure screenshot unavailable:', capture.message));
  throw error;
} finally { await browser.close(); }
