import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1000,height:1000},reducedMotion:'reduce'});
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
await context.addInitScript(()=>{window.__wrappedCopy=[];Object.defineProperty(navigator.clipboard,'writeText',{configurable:true,value:async text=>window.__wrappedCopy.push(text)});});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const left=page.locator('[data-editor-panel="editor.left"]'),right=page.locator('[data-editor-panel="editor.right"]'),surface=left.locator('.blocks-surface'),code=left.locator('.blocks-code-block');
const settings=left.locator('[data-code-settings]'),menu=left.locator('.blocks-code-settings-menu');
const toggle=menu.getByRole('menuitemcheckbox',{name:'Word wrap',exact:true});
const numbers=menu.getByRole('menuitemcheckbox',{name:'Show line numbers',exact:true});
const brackets=menu.getByRole('menuitemcheckbox',{name:'Match brackets',exact:true});
const gutter=left.locator('.blocks-code-gutter');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
async function select(anchor, focus = anchor) {
  await surface.evaluate((el, { anchor, focus }) => {
    el.focus({ preventScroll: true });
    document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id)
      .callback(JSON.stringify({ kind: 'select', anchor, focus, start: 0, end: 0, text: '' }));
  }, { anchor, focus });
  await frames();
}
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};

async function checkHeightLimit() {
  await page.setViewportSize({ width: 1200, height: 1000 });
  await page.reload();
  await surface.waitFor();
  if (await page.getByRole('button', { name: 'English', exact: true }).count()) {
    await page.getByRole('button', { name: 'English', exact: true }).click();
  }
  await surface.click();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText('/code');
  await left.locator('[data-command-id="code-block"]').click();

  const block = left.locator('.blocks-code-container');
  const body = block.locator('.blocks-code-body');
  const grip = block.getByRole('separator', { name: 'Resize code block' });
  const limit = menu.getByRole('menuitemcheckbox', { name: 'Limit maximum height' });
  const heightRatio = 480 / 800;
  const height = async () => (await block.boundingBox()).height;
  const checkRatio = async message => {
    const { width, height } = await block.boundingBox();
    check(Math.abs(height - width * heightRatio) <= 1, message + ' (' + width + '×' + height + ')');
  };
  const pasteSource = async source => {
    await surface.evaluate((el, text) => {
      const data = new DataTransfer();
      data.setData('text/plain', text);
      el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
    }, source);
    await page.waitForFunction(expected => document.querySelector('[data-editor-panel="editor.left"] .blocks-code-block')?.textContent === expected, source);
  };
  const dragHeight = async delta => {
    await grip.scrollIntoViewIfNeeded();
    const edge = await grip.boundingBox();
    const x = edge.x + edge.width / 2, y = edge.y + edge.height / 2;
    await page.mouse.move(x, y);
    await page.mouse.down();
    await page.mouse.move(x, y + delta, { steps: 4 });
    await page.mouse.up();
    await frames();
  };
  await code.waitFor();
  const shortSource = 'let answer = 42';
  await select(0);
  await pasteSource(shortSource);
  await settings.click();
  check(await limit.getAttribute('aria-checked') === 'false', 'maximum height starts disabled');
  await limit.click();
  await grip.waitFor();
  const peerGrip = right.getByRole('separator', { name: 'Resize code block' });
  await peerGrip.waitFor();
  check(await limit.getAttribute('aria-checked') === 'true', 'the menu reports the enabled height limit');
  const short = await block.boundingBox();
  check(short.height < short.width * heightRatio, 'short code grows to its natural height');
  await menu.press('Escape');
  await menu.waitFor({ state: 'hidden' });
  await dragHeight(64);
  check(Math.abs(await height() - (short.height + 64)) <= 1, 'dragging the bottom edge expands a short code block');
  const customHeight = await block.locator('.blocks-code-frame').evaluate(el =>
    el.style.getPropertyValue('--blocks-code-height'));
  check(customHeight !== '', 'peers share the committed height of short code');
  await page.waitForFunction(expected =>
    document.querySelector('[data-editor-panel="editor.right"] .blocks-code-frame')
      ?.style.getPropertyValue('--blocks-code-height') === expected,
  customHeight);
  check(await body.evaluate(el => {
    const grip = el.nextElementSibling.getBoundingClientRect();
    return el.scrollHeight === el.clientHeight && Math.abs(el.getBoundingClientRect().bottom - grip.top) < 1;
  }), 'the expanded viewport fills the block without adding scroll to short code');
  await dragHeight(-24);
  check(Math.abs(await height() - (short.height + 40)) <= 1, 'the expanded short block can also shrink');
  await grip.dblclick();
  await frames();
  check(Math.abs(await height() - short.height) <= 1, 'double-click restores the natural height of short code');

  const source = Array.from({ length: 80 }, (_, index) => 'let value_' + index + ' = ' + '42 + '.repeat(36) + '0').join('\n');
  await select(0, shortSource.length);
  await pasteSource(source);
  await checkRatio('long code is capped at an 800:480 width-to-height ratio');
  check(await body.evaluate(el => el.scrollHeight > el.clientHeight && el.scrollWidth > el.clientWidth),
    'limited code uses a single viewport for both scroll axes');
  check(await peerGrip.isVisible(), 'the height limit is shared by both editors');

  await select(0);
  await page.keyboard.press('ControlOrMeta+End');
  await page.waitForFunction(() => {
    const root = document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');
    const state = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(root.id).state;
    return state.focus === state.text.length && root.querySelector('.blocks-code-body').scrollTop > 0;
  });
  check(await body.evaluate(el => el.scrollTop > 0), 'keyboard navigation scrolls the code caret into view');
  await body.scrollIntoViewIfNeeded();
  await body.evaluate(el => { el.scrollTop = 160; el.scrollLeft = 90; });
  await page.waitForFunction(() => {
    const viewport = document.querySelector('[data-editor-panel="editor.left"] .blocks-code-body');
    const top = viewport.getBoundingClientRect().top;
    return Array.from(viewport.querySelectorAll('.blocks-code-gutter span'))
      .some(number => number.getBoundingClientRect().top >= top);
  });
  const gutterLayout = await block.evaluate(el => {
    const viewport = el.querySelector('.blocks-code-body');
    const gutter = viewport.querySelector('.blocks-code-gutter');
    const line = [...gutter.children].find(number => number.getBoundingClientRect().top >= viewport.getBoundingClientRect().top);
    return {
      line: Number(line?.textContent),
      gutterInset: gutter.getBoundingClientRect().left - viewport.getBoundingClientRect().left - viewport.clientLeft,
      scrollLeft: viewport.scrollLeft,
      scrollTop: viewport.scrollTop,
    };
  });
  check(gutterLayout.line > 1 && Math.abs(gutterLayout.gutterInset) < 1,
    'line numbers scroll with the source and stay pinned horizontally: ' + JSON.stringify(gutterLayout));
  await left.locator('[data-blocks-caret]').waitFor({ state: 'hidden', timeout: 5000 });
  check(await left.locator('[data-blocks-caret]').isHidden(), 'manual scrolling clips the code caret');

  const defaultHeight = await height();
  await dragHeight(-72);
  check(Math.abs(await height() - (defaultHeight - 72)) <= 1, 'dragging the bottom edge changes the maximum height');
  await page.setViewportSize({ width: 1080, height: 1000 });
  await frames();
  check(Math.abs(await height() - (defaultHeight - 72)) <= 1, 'a custom height is retained when block width changes');
  await grip.dblclick();
  await frames();
  await checkRatio('double-click restores the current width-based maximum');

  const restoredHeight = await height();
  await grip.press('ArrowUp');
  await frames();
  check(Math.abs(await height() - (restoredHeight - 8)) <= 1, 'the focused edge supports keyboard resizing');
  await grip.press('Enter');
  await frames();
  await checkRatio('Enter resets the maximum');

  await settings.click();
  await toggle.click();
  await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] .blocks-code-block')?.dataset.wordWrap === 'true');
  check(await body.evaluate(el => el.scrollHeight > el.clientHeight && el.scrollWidth <= el.clientWidth + 1),
    'word wrapping works with the height limit');
  await limit.click();
  await grip.waitFor({ state: 'detached' });
  await peerGrip.waitFor({ state: 'detached' });
  check(await height() > restoredHeight + 100 && await code.textContent() === source,
    'turning the limit off expands the block and preserves the source');
}

try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/code');await left.locator('[data-command-id=code-block]').click();await code.waitFor();
 const source='let value = "'+('long_中文_😀_'.repeat(35))+'"\n  println(value)';await page.keyboard.insertText(source);await frames();
 await select(source.indexOf('\n') - 1);
 await page.keyboard.press('ArrowRight');
 await frames();
 const sourceBox = await code.boundingBox();
 const lineEnd = await left.locator('[data-blocks-caret]').boundingBox();
 check(await code.evaluate(el => el.scrollLeft > 0) && lineEnd.x >= sourceBox.x && lineEnd.x < sourceBox.x + sourceBox.width,
   'an unwrapped line scrolls horizontally to reveal the keyboard caret');
 await page.keyboard.press('ArrowRight');
 await frames();
 const lineStart = await left.locator('[data-blocks-caret]').boundingBox();
 check(lineStart.x >= sourceBox.x && lineStart.x < sourceBox.x + sourceBox.width, 'the next line starts in view');
 await page.waitForFunction(()=>[...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()].every(entry=>entry.syntax.stats().length&&entry.syntax.stats().every(item=>!item.pending&&!item.error)));
 await settings.press('ArrowDown');await menu.waitFor();
 check(await toggle.getAttribute('aria-checked')==='false'&&await code.getAttribute('data-word-wrap')==='false','code defaults to horizontal scrolling');
 check(await numbers.getAttribute('aria-checked')==='true'&&(await gutter.locator('span').allTextContents()).join() === '1,2','line numbers are on by default and number physical lines');
 check(await brackets.getAttribute('aria-checked') === 'true', 'bracket matching is enabled by default');
 const original=await code.evaluate(el=>({height:el.getBoundingClientRect().height,width:el.clientWidth,overflow:el.scrollWidth}));check(original.overflow>original.width,'long code overflows horizontally before wrapping');
 const before=await state(),stats=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).syntax.stats());
 await menu.press('Space');await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] [data-menu-item="word-wrap"]')?.getAttribute('aria-checked')==='true');await frames();
 const wrapped=await code.evaluate(el=>({height:el.getBoundingClientRect().height,width:el.clientWidth,overflow:el.scrollWidth}));
 check(wrapped.height>original.height+40&&wrapped.overflow<=wrapped.width+1,'wrap exposes long code as visible rows without horizontal overflow');
 check((await state()).text===source&&(await state()).anchor===before.anchor&&(await state()).focus===before.focus,'wrapping preserves exact source and logical selection');
 await right.locator('.blocks-code-block[data-word-wrap="true"]').waitFor();
 check(true, 'collaborators see the saved word wrap setting');
 check(await gutter.locator('span:nth-child(2)').evaluate(el=>parseFloat(el.style.insetBlockStart)>58),'a wrapped physical line has one number and the next number follows its last visual row');
 await numbers.click();await gutter.waitFor({state:'detached'});
 await right.locator('.blocks-code-gutter').waitFor({state:'detached'});
 check(await numbers.getAttribute('aria-checked')==='false','collaborators see the saved line number setting');
 await numbers.click();await gutter.waitFor();
 await brackets.click();
 await right.locator('.blocks-code-block[data-bracket-matching="false"]').waitFor();
 check(await brackets.getAttribute('aria-checked') === 'false', 'disabling bracket matching updates the other editor');
 await menu.press('Escape');
 const open = source.indexOf('('), close = source.lastIndexOf(')');
 const matchName = 'syntax-' + await surface.getAttribute('id') + '-bracket';
 await select(open);
 check(!await page.evaluate(name => CSS.highlights.has(name), matchName), 'disabled brackets leave no matching highlight');
 await settings.press('ArrowDown');
 await brackets.click();
 await menu.press('Escape');await menu.waitFor({state:'hidden'});
 check(await settings.evaluate(button=>button===document.activeElement),'Escape returns focus to the settings button');
 const afterStats=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).syntax.stats());check(afterStats[0].full===stats[0].full&&afterStats[0].incremental===stats[0].incremental,'updating display settings does not reparse source');
 await select(open);
 await page.waitForFunction(({ name, open, close }) => {
   const ranges = [...(CSS.highlights.get(name) || [])];
   return ranges.length === 2 && ranges[0].startOffset === open && ranges[1].startOffset === close;
 }, { name: matchName, open, close });
 check(true, 'the caret paints both matching delimiters on the original text node');
 await select(open, close);
 check(!await page.evaluate(name => CSS.highlights.has(name), matchName), 'range selection clears the bracket highlight');
 await select(200);const caret=await left.locator('[data-blocks-caret]').boundingBox(),bounds=await code.boundingBox();check(caret.x>=bounds.x&&caret.x<bounds.x+bounds.width&&caret.y>bounds.y+20,'caret follows the wrapped visual row');
 await page.keyboard.press('ArrowUp');await frames();check((await state()).focus<200&&(await state()).text===source,'vertical navigation follows wrapped rows without editing code');
 await left.locator('[data-copy-code]').click();await page.waitForFunction(()=>window.__wrappedCopy.length>0);check(await page.evaluate(()=>window.__wrappedCopy.at(-1))===source,'wrapped code copies exact unmodified source');
 await settings.click();await toggle.click();await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-code-block')?.dataset.wordWrap==='false');await frames();check(Math.abs((await code.boundingBox()).height-original.height)<1,'turning wrapping off restores the original code layout');
 await menu.press('Escape');
 await left.getByRole('button',{name:'Make read-only',exact:true}).click();await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-surface')?.getAttribute('aria-readonly')==='true');
 await settings.click();await menu.waitFor();
 check(await toggle.isDisabled() && await numbers.isDisabled() && await brackets.isDisabled() && await toggle.getAttribute('aria-checked') === 'false',
   'read-only readers can inspect the saved settings');
 await page.getByRole('button',{name:'中文',exact:true}).click();await menu.waitFor({state:'hidden'});
 await settings.click();const localizedWrap=menu.getByRole('menuitemcheckbox',{name:'自动换行',exact:true});
 await localizedWrap.waitFor();
 check(await localizedWrap.getAttribute('aria-checked')==='false','wrap toggle uses the locale catalog');
 check(await menu.getByRole('menuitemcheckbox', { name: '括号匹配' }).count() === 1, 'bracket matching uses the locale catalog');
 check(await menu.getByRole('menuitemcheckbox', { name: '限制最大高度' }).count() === 1, 'height setting uses the locale catalog');
 await page.setViewportSize({width:390,height:844});await frames();check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'wrapped code controls fit a narrow screen');
 await checkHeightLimit();
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Code wrapping passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
