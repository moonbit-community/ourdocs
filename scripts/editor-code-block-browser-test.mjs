import assert from 'node:assert/strict';
import { chromium, webkit } from 'playwright';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { languageCatalog } from './code-language-catalog.mjs';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const browser = await ({ chromium, webkit }[engine]).launch({ headless: true, ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
if (process.env.OURDOCS_EDITOR_POLYFILL === '1') await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage(); const errors = []; page.on('pageerror', e => errors.push(e.message));
await context.addInitScript(() => {window.__copiedCode=[];Object.defineProperty(navigator.clipboard,'writeText',{value:async text=>window.__copiedCode.push(text),configurable:true});});
const output=resolve('.preview/editor-code-'+engine+(process.env.OURDOCS_EDITOR_POLYFILL==='1'?'-fallback':''));await mkdir(output,{recursive:true});
const panel = page.locator('[data-editor-panel="editor.left"]'); const surface = panel.locator('.blocks-surface'); let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const frames = () => page.evaluate(() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))));
const state = () => surface.evaluate(el => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
const stats = () => surface.evaluate(el => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).syntax.stats());
async function settle() { await frames(); await page.waitForTimeout(80); }
async function reset(value) { await surface.click(); await page.keyboard.press('ControlOrMeta+a'); await page.keyboard.insertText(value); await settle(); }
async function waitSyntax() { await page.waitForFunction(id=>{const s=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id).syntax.stats();return s.length>0&&s.every(x=>!x.pending&&!x.error&&x.full===1);},await surface.getAttribute('id')); }
async function select(anchor,focus=anchor){await surface.evaluate((el,{anchor,focus})=>{el.focus({preventScroll:true});document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor,focus,start:0,end:0,text:''}));},{anchor,focus});await frames();}
async function converge(){await page.waitForFunction(()=>{const entries=[...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()];return entries.length===2&&JSON.stringify(entries[0].state.leaves)===JSON.stringify(entries[1].state.leaves);});}
async function insertBelowCode(fromMenu = false) {
  for(let attempt=0;attempt<4&&await panel.locator('[data-command-menu]').count();attempt++){await surface.press('Escape');await frames();}
  const before = await state();
  const index = before.leaves.findIndex(leaf => leaf.language);
  const original = before.leaves[index];
  const code = surface.locator(`[data-block-id=${JSON.stringify(original.id)}]`);
  const header = surface.locator('.blocks-code-container').filter({ has: page.locator(`[data-block-id=${JSON.stringify(original.id)}]`) }).locator('.blocks-code-controls');
  const handle = panel.locator(`[data-block-rail=${JSON.stringify(original.id)}] [data-drag-handle]`);
  await panel.locator('[data-command-menu]').waitFor({ state: 'detached' });
  // A new pointer move is needed if the menu closed while the pointer was already over the header.
  await page.mouse.move(5, 5);
  await header.hover();
  await handle.waitFor();
  await frames();
  const a = await handle.boundingBox(), b = await header.boundingBox();
  check(Math.abs(a.y + a.height / 2 - b.y - b.height / 2) < 1 && a.x + a.width <= b.x,
    `the code block handle sits in the gutter aligned with the language/copy row: ${JSON.stringify({a,b})}`);
  await code.hover();await handle.click();
  await panel.getByRole('menuitem', { name: 'Insert block below', exact: true }).click();
  if (page.viewportSize().width <= 600) {
    await panel.locator('[data-menu-current="true"][data-menu-depth="1"] [data-command-id="insert:paragraph"]').click();
  }
  await settle(); await converge();
  const inserted = await state();
  check(await surface.locator('.blocks-code-block').count() === 1,
    'inserting below code preserves the code block rather than converting it to prose (issue #2)');
  assert.deepEqual(inserted.leaves[index], original, 'code identity, language and exact source survive insertion'); assertions++;
  check(inserted.leaves.length === before.leaves.length + 1 &&
    inserted.leaves[index + 1].language === '' && inserted.leaves[index + 1].text === '',
    'the block menu creates one empty paragraph immediately after the code block');
  check(inserted.anchor === inserted.focus && inserted.focus === inserted.leaves[index + 1].start,
    'the new paragraph owns the collapsed caret');
  assert.deepEqual(inserted.leaves.slice(index + 2).map(leaf => [leaf.id, leaf.language, leaf.text]),
    before.leaves.slice(index + 1).map(leaf => [leaf.id, leaf.language, leaf.text]),
    'following blocks keep their identities, kinds and text'); assertions++;
  await page.keyboard.insertText('Below code'); await settle(); await converge();
  const typed = await state();
  check(typed.leaves[index].text === original.text && typed.leaves[index + 1].text === 'Below code',
    'typing after inserting below edits the new paragraph without changing code');
  await page.screenshot({ path: resolve(output, `insert-${fromMenu ? 'menu' : 'plus'}-${page.viewportSize().width}.png`), fullPage: true });
  await page.keyboard.press('ControlOrMeta+z'); await settle();
  await page.keyboard.press('ControlOrMeta+z'); await settle(); await converge();
  assert.deepEqual((await state()).leaves, before.leaves, 'one structural undo removes only the inserted paragraph'); assertions++;
  await page.keyboard.press('ControlOrMeta+Shift+z'); await settle(); await converge();
  assert.deepEqual((await state()).leaves, inserted.leaves, 'redo restores the same paragraph and unchanged code'); assertions++;
  await page.keyboard.press('ControlOrMeta+z'); await settle(); await converge();
  assert.deepEqual((await state()).leaves, before.leaves, 'undo after redo restores the original neighboring blocks'); assertions++;
}
async function checkCrossBlockSelection() {
  await page.setViewportSize({ width: 1440, height: 1000 });
  await page.reload();
  await surface.waitFor();
  await select(0, (await state()).text.length);
  const source = 'fn main {\n  println(42)\n}';
  await surface.evaluate((element, source) => {
    const clipboard = new DataTransfer();
    clipboard.setData('text/html', '<p>Before paragraph</p><pre><code class="language-moonbit">' +
      source + '</code></pre><p><strong>After paragraph</strong></p>');
    const event = new Event('paste', { bubbles: true, cancelable: true });
    Object.defineProperty(event, 'clipboardData', { value: clipboard });
    element.dispatchEvent(event);
  }, source);
  const content = surface.locator('[data-block-id]');
  await content.nth(2).waitFor();
  await converge();
  const [before, code, after] = (await state()).leaves;
  assert.equal(code.text, source);
  const position = (index, offset) => content.nth(index).evaluate((element, offset) => {
    const node = document.createTreeWalker(element, NodeFilter.SHOW_TEXT).nextNode();
    const range = new Range();
    range.setStart(node, offset);
    range.collapse(true);
    const rect = range.getBoundingClientRect();
    return { x: rect.left + 0.2, y: rect.top + rect.height / 2 };
  }, offset);
  const start = await position(0, 3);
  const middle = await position(1, 4);
  const inside = await position(1, 6);
  const end = await position(2, 2);
  const selected = surface.locator('.blocks-code-container[data-block-selected]');
  const move = p => page.mouse.move(p.x, p.y, { steps: 4 });
  await move(start);
  await page.mouse.down();
  await move(middle);
  await page.mouse.up();
  await frames();
  check((await state()).anchor === before.start + 3 &&
    (await state()).focus === code.start + source.length && await selected.count() === 1,
    'dragging from prose into code selects the complete code block');
  const painted = await page.evaluate(() => [...CSS.highlights.get('ourdocs-blocks-selection')].map(value => {
    const range = new Range();
    range.setStart(value.startContainer, value.startOffset);
    range.setEnd(value.endContainer, value.endOffset);
    return range.toString();
  }));
  check(painted.length === 1 && painted[0] === 'ore paragraph',
    'only the selected prose characters receive text selection paint');
  const copied = await surface.evaluate(element => {
    const clipboard = new DataTransfer();
    const event = new Event('copy', { bubbles: true, cancelable: true });
    Object.defineProperty(event, 'clipboardData', { value: clipboard });
    element.dispatchEvent(event);
    return clipboard.getData('text/html');
  });
  check(copied.includes('<pre><code class="language-moonbit">' + source + '</code></pre>'),
    'copy preserves the complete fenced code source');

  await move(middle);
  await page.mouse.down();
  await move(start);
  await frames();
  check((await state()).anchor === code.start + source.length &&
    (await state()).focus === before.start + 3 && await selected.count() === 1,
    'dragging backwards out of code selects its entire container');
  await move(inside);
  await frames();
  check((await state()).anchor === code.start + 4 && (await state()).focus === code.start + 6 &&
    await selected.count() === 0, 'returning inside the code restores the original character anchor');
  await move(end);
  await page.mouse.up();
  check((await state()).anchor === code.start && (await state()).focus === after.start + 2 &&
    await selected.count() === 1, 'dragging down out of code selects from the block start');
  await page.keyboard.press('Backspace');
  await converge();
  check(await surface.locator('.blocks-code-block').count() === 0 &&
    await surface.locator('strong').textContent() === 'ter paragraph',
    'deleting the selected block keeps the unselected rich-text suffix');
  await page.keyboard.press('ControlOrMeta+z');
  await converge();
  check(await surface.locator('.blocks-code-block').textContent() === source, 'one undo restores the whole code block');

  await select(before.start + before.text.length);
  await page.keyboard.press('Shift+ArrowRight');
  await frames();
  check(await selected.count() === 1, 'keyboard selection immediately expands on entering a code block');
  await page.keyboard.press('Shift+ArrowLeft');
  await frames();
  check(await selected.count() === 0 && (await state()).anchor === (await state()).focus,
    'the opposite arrow deselects the whole block in one step');
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501'); await surface.waitFor();
  await reset('/code'); await page.waitForFunction(id=>{const e=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id);return e.state.text==='/code'&&e.state.anchor===5&&e.state.focus===5;},await surface.getAttribute('id'));
  await panel.locator('[data-command-id="code-block"]').click();
  await page.waitForFunction(id=>{const e=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id);return e.state.leaves.length===1&&e.state.leaves[0].language==='moonbit'&&e.state.text==='';},await surface.getAttribute('id'));await frames();
  await page.keyboard.press('ControlOrMeta+a');
  await frames();
  check(await panel.locator('.blocks-code-container[data-block-selected]').count() === 1,
    'select all in empty code selects the code block');
  await page.keyboard.press('ControlOrMeta+a');
  await frames();
  check(!(await state()).selectedCode, 'repeating select all leaves the empty code block selection');
  await insertBelowCode();
  await page.keyboard.insertText('fn main {\n  println("中文😀")\n}\n'); await settle();
  await waitSyntax();await converge();
  const initial = await stats(); const first = await state();
  check(await panel.locator('.blocks-code-block').count() === 1, 'slash menu creates a native code block');
  check(first.leaves[0].language === 'moonbit', 'code block stores its selected language');
  check(first.leaves[0].text.includes('\n  println'), 'code block preserves embedded LF and indentation');
  check(initial.some(s => s.full === 1 && s.incremental >= 0), 'visible code keeps exactly one initial full syntax parse');
  const palette = theme => panel.locator('.blocks-code-block').evaluate((code, theme) => {
    document.documentElement.dataset.theme = theme;
    const id = code.closest('.blocks-surface').id;
    const body = code.closest('.blocks-code-body');
    const header = code.closest('.blocks-code-container').querySelector('.blocks-code-controls');
    const tokens = Array.from({ length: 7 }, (_, i) => getComputedStyle(code, `::highlight(syntax-${id}-${i + 1})`).color);
    const selection = getComputedStyle(code, '::highlight(ourdocs-blocks-selection)');
    const background = getComputedStyle(body).backgroundColor;
    const text = getComputedStyle(code).color;
    const luminance = color => {
      const channels = color.match(/\d+/g).slice(0, 3).map(value => Number(value) / 255);
      const [r, g, b] = channels.map(value => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4);
      return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    };
    const contrast = (a, b) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
    return {
      background, header: getComputedStyle(header).backgroundColor, keyword: tokens[2],
      minimum: Math.min(...[...tokens, text].map(color => contrast(luminance(color), luminance(background)))),
      selection: contrast(luminance(selection.color), luminance(selection.backgroundColor)),
    };
  }, theme);
  const dark = await palette('dark');
  const light = await palette('light');
  check(dark.background === 'rgb(34, 34, 34)' && dark.keyword === 'rgb(255, 123, 114)', 'dark mode uses the dark code surface and syntax palette');
  check(light.background === 'rgb(246, 248, 250)' && light.keyword === 'rgb(207, 34, 46)', 'light mode uses the light code surface and syntax palette');
  check([dark, light].every(theme => theme.header === theme.background && theme.minimum >= 4.5 && theme.selection >= 4.5),
    'source, syntax and selection are legible against their theme surfaces');
  assert.deepEqual(await stats(), initial, 'switching appearance preserves the existing parser and revision'); assertions++;
  const scroll = await surface.evaluate(async (surface) => {
    const code = surface.querySelector('.blocks-code-block');
    const gutter = code.parentElement.querySelector('.blocks-code-gutter');
    const spacer = document.createElement('div');
    spacer.style.height = '1600px';
    spacer.setAttribute('aria-hidden', 'true');
    document.body.prepend(spacer);
    const scrollFrom = window.scrollY;
    const raf = () => new Promise(requestAnimationFrame);
    const move = async (margin) => {
      window.scrollBy(0, code.getBoundingClientRect().top - innerHeight - margin);
      await raf(); await raf();
      return {
        outside: code.getBoundingClientRect().top > innerHeight,
        numbers: gutter.childElementCount,
        highlighted: [...CSS.highlights].some(([name, ranges]) => name.startsWith('syntax-' + surface.id + '-') &&
          [...ranges].some(range => range.startContainer === code.firstChild)),
      };
    };
    try {
      const approaching = await move(60);
      const returning = await move(-60);
      return { approaching, returning };
    } finally {
      spacer.remove();
      window.scrollTo(0, scrollFrom);
    }
  });
  check(scroll.approaching.outside && scroll.approaching.numbers === 4 && scroll.approaching.highlighted,
    'a short code block keeps its numbers and precomputed colors outside the viewport: ' + JSON.stringify(scroll));
  check(!scroll.returning.outside && scroll.returning.numbers === 4 && scroll.returning.highlighted,
    'rolling back onto the code block does not briefly drop its numbers or colors');
  await frames();
  check(await panel.locator('[data-code-language-select]').count() === 1, 'code block exposes a language selector');
  const language = panel.locator('[data-code-language-select]');
  const languages = panel.getByRole('listbox', {name:'Code language'});
  const search = panel.getByRole('combobox', {name:'Search languages'});
  const header = panel.locator('.blocks-code-controls');
  const actions = header.locator('[data-code-language-select], [data-copy-code], [data-code-settings]');
  const visible = () => actions.evaluateAll(buttons => buttons.every(button => getComputedStyle(button).opacity === '1'));
  await page.mouse.move(2, 2);
  check(await actions.evaluateAll(buttons => buttons.every(button => getComputedStyle(button).opacity === '0')),
    'code actions are hidden when the pointer is outside the block');
  const idleHeader = await header.boundingBox();
  const codeBody = panel.locator('.blocks-code-block');
  await page.emulateMedia({ reducedMotion: 'no-preference' });
  await language.evaluate(button => {
    window.codeActionFades = [];
    button.addEventListener('transitionend', event => {
      if (event.target !== button || event.propertyName !== 'opacity') return;
      window.codeActionFades.push([getComputedStyle(button).opacity, event.elapsedTime]);
    });
  });
  await codeBody.hover();
  await page.waitForFunction(() => window.codeActionFades.length >= 1);
  check(await visible(), 'the hover fade reveals every header action');
  assert.deepEqual(await header.boundingBox(), idleHeader, 'revealing the code actions preserves the header layout');
  assertions++;
  await page.mouse.move(2, 2);
  await page.waitForFunction(() => window.codeActionFades.length >= 2);
  const [[shown, durationIn], [hidden, durationOut]] = await page.evaluate(() => window.codeActionFades);
  check(shown === '1' && hidden === '0' && durationIn > durationOut && durationOut > 0,
    'code actions fade in and fade out, with a quicker exit');
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await codeBody.hover();
  check(await visible() && await language.evaluate(button => getComputedStyle(button).transitionDuration === '0s'),
    'reduced motion reveals code actions immediately');
  await language.click();
  await languages.waitFor();
  check(await languages.evaluate(list => {
    const overlay = list.closest('.ui-overlay-panel');
    return overlay?.matches(':popover-open') && getComputedStyle(overlay).borderTopWidth === '0px';
  }), 'the language menu uses the shared overlay edge in the top layer');
  await languages.getByRole('option', { name: 'Zig', exact: true }).waitFor();
  await page.mouse.move(2, 2);
  check(await visible(), 'the language menu keeps its trigger and neighboring actions visible');
  await page.evaluate(() => { document.body.style.paddingBottom = '100vh'; });
  const scrollBeforeLanguage = await page.evaluate(() => scrollY);
  await page.mouse.wheel(0, 220);
  await frames();
  check(await page.evaluate(() => scrollY) === scrollBeforeLanguage, 'the code language menu holds background scrolling');
  await page.evaluate(() => { document.body.style.removeProperty('padding-bottom'); });
  check(await search.evaluate(async field => {
    // Reduced-motion mode still allows the shared text field's border transition.
    await Promise.all(field.getAnimations().map(animation => animation.finished));
    const style = getComputedStyle(field);
    const rgb = getComputedStyle(document.documentElement).getPropertyValue('--ui-field-focus-edge').trim()
      .slice(1).match(/../g).map(channel => parseInt(channel, 16)).join(', ');
    return field === document.activeElement && style.outlineColor === 'rgba(0, 0, 0, 0)' &&
      style.borderBottomColor === `rgb(${rgb})` && style.borderBottomWidth === '1px' && style.boxShadow === 'none';
  }), 'the focused language search uses a single neutral bottom border');
  assert.deepEqual(await languages.getByRole('option').evaluateAll(options =>
    options.map(option => [option.dataset.value, option.textContent])),
    languageCatalog.map(({ id, label }) => [id, label]), 'language selector shows the whole catalog with stable IDs');
  assertions++;
  await search.fill('tf');
  await page.waitForFunction(() => {
    const menu = document.querySelector('[data-select-open]');
    const options = menu?.querySelectorAll('[role=option]');
    return options?.length < 10 && options[0]?.dataset.value === 'terraform' &&
      menu.querySelector('[role=option][data-active]')?.dataset.value === 'terraform';
  });
  check(await languages.getByRole('option', { name: 'Terraform / HCL', exact: true }).isVisible(), 'language search recognizes aliases');
  await search.fill('not-a-real-language');
  await panel.getByText('No matching languages', { exact: true }).waitFor();
  await search.press('Escape');
  await frames();
  check(await panel.locator('.ui-select-option').count() < languageCatalog.length,
    'closing the picker releases its option nodes');
  check(await language.evaluate(button => button.matches(':focus-visible')) && await visible(),
    'keyboard focus reveals the header actions without pointer hover');

  await header.locator('[data-code-settings]').click();
  const settings = panel.locator('.blocks-code-settings-menu');
  await settings.waitFor();
  check(await settings.getAttribute('data-positioning') === 'viewport', 'code display settings open in the viewport layer');
  await page.keyboard.press('Escape');
  await settings.waitFor({ state: 'hidden' });

  check(await panel.locator('[data-copy-code]').count() === 1, 'code block exposes a copy action');
  await panel.locator('[data-copy-code]').click();await page.waitForFunction(()=>window.__copiedCode.length>0);
  check(await page.evaluate(()=>window.__copiedCode.at(-1))===first.text,'copy action copies exact source without controls');
  await insertBelowCode();
  check((await stats())[0].full === initial[0].full && (await stats())[0].incremental === initial[0].incremental,
    'inserting and undoing a paragraph below code preserves the current tokenization');
  await select(first.focus);
  const before = first.leaves[0].text; await page.keyboard.type('x'); await settle(); const after = await stats();
  check(after.some(s => s.engine === 'pierre' && s.incremental >= 1), 'editing an open code block reuses the Pierre tokenizer');
  check((await state()).leaves[0].text.includes('x'), 'incremental edit retains the domain source');
  await page.keyboard.press('Tab'); await settle();
  check((await state()).leaves[0].text.includes('  '), 'Tab inserts code indentation without changing block type');
  await page.keyboard.press('Shift+Tab'); await settle();
  check((await state()).leaves.length===1&&(await state()).leaves[0].language==='moonbit', 'Shift+Tab keeps the code in one typed block');
  await page.keyboard.press('ControlOrMeta+Enter'); await settle();
  check((await state()).leaves.length >= 2, 'Cmd/Ctrl+Enter exits to a following block');
  const documentWithCode = await state();
  const codeLeaf = documentWithCode.leaves[0];
  await select(codeLeaf.start + 1);
  const modifier = process.platform === 'darwin' ? 'Meta' : 'Control';
  await page.keyboard.down(modifier);
  await page.keyboard.down('a');
  const selectedCode = await state();
  check(selectedCode.anchor === codeLeaf.start && selectedCode.focus === codeLeaf.start + codeLeaf.text.length,
    'select all inside code selects only the source, including its trailing newline');
  await page.keyboard.down('a');
  check((await state()).focus === selectedCode.focus, 'holding the shortcut keeps the code selection');
  await page.keyboard.up('a');
  await page.keyboard.up(modifier);
  await page.keyboard.press('ControlOrMeta+a');
  const selectedDocument = await state();
  check(selectedDocument.anchor === 0 && selectedDocument.focus === documentWithCode.text.length,
    'pressing select all again expands to the whole document');
  await select(documentWithCode.leaves.at(-1).start);
  await insertBelowCode(true);
  await select((await state()).leaves.at(-1).start);
  // Real keys activate the compatibility textarea before entering the slash query.
  await page.keyboard.type('/h2');
  await panel.locator('[data-command-menu]').waitFor();
  await insertBelowCode();
  await page.keyboard.press('Escape');
  await select((await state()).leaves.at(-1).start, (await state()).text.length);
  await page.keyboard.press('Backspace'); await settle();
  await surface.locator('[data-block-id]').last().hover();
  const lastId=await surface.locator('[data-block-id]').last().getAttribute('data-block-id');
  await panel.locator(`[data-block-rail=${JSON.stringify(lastId)}]`).getByRole('button', { name: 'Block actions', exact: true }).click();
  await panel.locator('[data-command-menu]').waitFor();
  await insertBelowCode();
  const filename = panel.getByRole('textbox', { name: 'File name', exact: true });
  check(await filename.inputValue() === '' && await filename.getAttribute('placeholder') === null,
    'new code blocks show a blank filename field');
  await filename.fill('example.mbt');
  check(await filename.evaluate(field => {
    const style = getComputedStyle(field);
    return field === document.activeElement && style.outlineColor === 'rgba(0, 0, 0, 0)' &&
      style.backgroundColor !== 'rgba(0, 0, 0, 0)' && style.boxShadow.includes('0px -1px 0px 0px inset');
  }), 'the focused filename uses a single inset bottom marker');
  const beforeFilenameSelection = await state();
  await filename.press('ControlOrMeta+a');
  const filenameSelection = await filename.evaluate(input => [input.selectionStart, input.selectionEnd]);
  check(filenameSelection[0] === 0 && filenameSelection[1] === 'example.mbt'.length &&
    (await state()).anchor === beforeFilenameSelection.anchor && (await state()).focus === beforeFilenameSelection.focus,
  'select all in the filename field selects the filename text');
  await filename.press('Enter');
  await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.right"] [data-code-filename]')?.value==='example.mbt');
  check(await filename.inputValue()==='example.mbt', 'a filename is committed separately from source');
  await language.press('Enter');
  await search.fill('javascript');
  await page.waitForFunction(() => document.querySelector('[data-select-open] [role=option][data-active]')?.dataset.value === 'javascript');
  await search.press('Enter'); await settle();
  check((await state()).leaves[0].language === 'javascript' && await filename.inputValue() === 'example.mbt' &&
    await panel.locator('[data-code-file-icon=moonbit]').count() === 1,
    'the filename icon takes priority over the syntax language');
  await surface.focus(); await page.keyboard.press('ControlOrMeta+z'); await settle();
  check((await state()).leaves[0].language === 'moonbit', 'language change is undoable');
  const showFileIcon = async (name, icon) => {
    await filename.fill(name);
    await filename.press('Enter');
    const glyph = panel.locator('[data-code-file-icon=' + icon + ']');
    await glyph.waitFor();
    return glyph;
  };
  const jsIcon = await showFileIcon('examples/Example.JS', 'javascript');
  check(await jsIcon.evaluate(icon => icon.getAttribute('aria-hidden') === 'true' &&
    getComputedStyle(icon).backgroundImage.startsWith('url("data:image/svg+xml;base64,')),
    'an uppercase filename extension loads a bundled Material icon');
  await showFileIcon('package.json', 'nodejs');
  await showFileIcon('Dockerfile', 'docker');
  await showFileIcon('no-known-extension', 'moonbit');
  const moonbitIcon = await showFileIcon('example.mbt', 'moonbit');
  const moonbitFileIcon = await readFile(new URL('../editor/browser/assets/moonbit-vscode-file.png', import.meta.url));
  const moonbitBackground = 'url("data:image/png;base64,' + moonbitFileIcon.toString('base64') + '")';
  check(await moonbitIcon.evaluate(icon => {
    const root = document.documentElement;
    const theme = root.getAttribute('data-theme');
    try {
      root.dataset.theme = 'light';
      const light = getComputedStyle(icon).backgroundImage;
      root.dataset.theme = 'dark';
      return icon.getAttribute('aria-hidden') === 'true' &&
        light === getComputedStyle(icon).backgroundImage ? light : '';
    } finally {
      if (theme === null) root.removeAttribute('data-theme');
      else root.dataset.theme = theme;
    }
  }) === moonbitBackground, 'MoonBit source files use the extension file icon in both themes');
  check(true, 'exact filenames take precedence and unknown filenames fall back to the code language');
  await select(0);const beforeNavigation=(await stats())[0].incremental;await page.keyboard.press('ArrowRight');await frames();
  check((await stats())[0].incremental===beforeNavigation,'selection-only navigation does not reparse code');
  await select(0);await page.keyboard.type('// rapid input abcdefghijklmnopqrstuvwxyz');await waitSyntax();await converge();
  check((await state()).leaves[0].text.startsWith('// rapid input abcdefghijklmnopqrstuvwxyz'),'rapid input retains every character');
  check((await stats())[0].full===1&&(await stats())[0].incremental>beforeNavigation,'rapid updates retain the original tokenizer');
  await select(0);await panel.getByRole('button',{name:'Make read-only',exact:true}).click();
  await page.waitForFunction(id=>document.getElementById(id).getAttribute('aria-readonly')==='true',await surface.getAttribute('id'));await frames();
  check(await panel.locator('[data-code-language-select]').count()===0&&await panel.locator('.blocks-code-language').textContent()==='MoonBit','read-only shows the language without an editor control');
  const readOnlySource=(await state()).leaves[0].text;await panel.locator('[data-copy-code]').click();
  check(await page.evaluate(()=>window.__copiedCode.at(-1))===readOnlySource,'read-only code remains copyable');
  await panel.getByRole('button',{name:'Enable editing',exact:true}).click();
  await page.waitForFunction(id=>document.getElementById(id).getAttribute('aria-readonly')==='false',await surface.getAttribute('id'));await frames();
  await page.getByRole('button',{name:'中文',exact:true}).click();await frames();
  const localizedPicker = panel.getByRole('button', { name: '代码语言', exact: true });
  check(await localizedPicker.count() === 1 && await panel.getByRole('button', { name: '复制代码', exact: true }).count() === 1,
    'code controls follow locale catalogs');
  await localizedPicker.press('Enter');
  const localizedSearch = panel.getByRole('combobox', { name: '搜索语言', exact: true });
  check(await localizedSearch.isVisible(), 'language search follows the locale catalog');
  await localizedSearch.press('Escape');
  await page.getByRole('button',{name:'English',exact:true}).click();await frames();
  const rightId=await page.locator('[data-editor-panel="editor.right"] .blocks-surface').getAttribute('id');
  await page.evaluate(id=>window.__retiredCodeHighlights=[...CSS.highlights].filter(([name])=>name.startsWith('syntax-'+id+'-')).map(([,value])=>value),rightId);
  await page.getByRole('button',{name:"Unmount Bob's editor",exact:true}).click();
  await page.waitForFunction(id=>!document[Symbol.for('ourdocs.blocks.input.v1')].entries.has(id),rightId);await frames();
  check(await page.evaluate(id=>![...CSS.highlights.keys()].some(name=>name.startsWith('syntax-'+id+'-'))&&window.__retiredCodeHighlights.every(value=>value.size===0),rightId),'unmount retires syntax registrations and clears retained highlight objects');
  await page.getByRole('button',{name:"Mount Bob's editor",exact:true}).click();
  await converge();
  check(await page.locator('[data-editor-panel="editor.right"] .blocks-code-block').textContent()===(await state()).leaves[0].text,'remount restores the shared code source');
  await page.screenshot({path:resolve(output,'desktop.png'),fullPage:true});
  await page.setViewportSize({width:390,height:844});await frames();
  check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'code controls fit a narrow viewport');
  await insertBelowCode();
  await page.screenshot({path:resolve(output,'narrow.png'),fullPage:true});
  const finalStats=await stats();
  await checkCrossBlockSelection();
  // The unsupported-browser scenario is independent. Release both live
  // editors and their workers before allocating its separate browser context.
  await context.close();
  const unsupported=await browser.newContext();
  await unsupported.addInitScript(()=>Object.defineProperty(CSS,'highlights',{value:undefined,configurable:true}));
  const unsupportedPage=await unsupported.newPage();unsupportedPage.on('pageerror',e=>errors.push(e.message));
  await unsupportedPage.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');
  await unsupportedPage.locator('.blocks-unsupported').first().waitFor();
  await unsupportedPage.getByRole('button',{name:"Unmount Bob's editor",exact:true}).click();
  await unsupportedPage.waitForFunction(()=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.size===1);
  check(true,'unsupported Highlight API still allows safe component disposal');
  await unsupported.close();
  await writeFile(resolve(output,'result.json'),JSON.stringify({engine,assertions,stats:finalStats,errors},null,2));
  check(errors.length === 0, `no uncaught browser errors: ${errors.join(', ')}`);
  console.log(`Code block acceptance passed (${assertions} assertions; ${engine}${process.env.OURDOCS_EDITOR_POLYFILL === '1' ? ', forced polyfill' : ''}).`);
} catch(error) {
  console.error('Code failure', error);
  console.error('Code diagnostic', await state().catch(()=>null), await stats().catch(()=>null), errors);
  await page.screenshot({path:resolve(output,'failure.png'),fullPage:true}).catch(capture=>console.error('Failure screenshot unavailable:',capture.message));
  throw error;
} finally { await browser.close(); }
