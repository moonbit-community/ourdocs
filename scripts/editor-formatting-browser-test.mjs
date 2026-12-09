import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit } from 'playwright';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const compatibility = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const browser = await ({ chromium, webkit }[engine]).launch({ headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
if (compatibility) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const right = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const output = resolve(`.preview/editor-formatting-${engine}${compatibility ? '-fallback' : ''}`);
await mkdir(output, { recursive: true });
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const equal = (actual, expected, message) => { assert.deepEqual(actual, expected, message); assertions++; };
const frames = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));
const tree = panel => panel.locator('.panel-footer pre').textContent().then(JSON.parse);
const state = () => surface(left).evaluate(el => document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
async function ready() {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await page.waitForFunction(() => {
    const entries = document[Symbol.for('ourdocs.blocks.input.v1')]?.entries;
    return entries?.size === 2 && [...entries.values()].every(entry => entry.element);
  });
}
async function select(anchor, focus = anchor) {
  await surface(left).click({ position: { x: 8, y: 8 } });
  await surface(left).evaluate((el, [anchor, focus]) => {
    el.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor, focus }));
  }, [anchor, focus]);
  await frames();
}
async function reset(text = 'Alpha 中文😀\nBeta') {
  await ready();
  await surface(left).evaluate((el, text) => {
    el.focus();
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);
    entry.callback(JSON.stringify({ kind: 'text', start: 0, end: entry.state.text.length, text, anchor: 0, focus: 0 }));
  }, text);
  await select(0, 5);
}
async function palette() {
  await left.locator('[data-floating-panel="selection"][data-positioning]').waitFor({state:'visible'});
  await frames();
  await page.waitForFunction(id=>{
    const element=document.getElementById(id),rect=document[Symbol.for('ourdocs.blocks.input.v1')].geometry(id);
    if(element.closest('[data-editor-ui]').querySelector('[data-floating-panel=selection][data-positioning=docked]'))return true;
    const anchor=element.parentElement.querySelector('[data-editor-anchor]')?.getBoundingClientRect();
    return rect&&anchor&&Math.abs(anchor.left-rect.left)<=1&&Math.abs(anchor.top-rect.top)<=1&&Math.abs(anchor.bottom-rect.bottom)<=1;
  },await surface(left).getAttribute('id'));
  const toolbar=left.getByRole('toolbar');
  const before=await toolbar.boundingBox(),selected=await state();
  await left.getByRole('button', { name: 'Text and background color', exact: true }).click();
  const dialog = left.getByRole('dialog', { name: 'Text and background color', exact: true });
  await dialog.waitFor();await frames();
  const after=await toolbar.boundingBox();
  check(Math.abs(before.x-after.x)<=1&&Math.abs(before.y-after.y)<=1&&Math.abs(before.height-after.height)<=1,'opening colors leaves the toolbar at its original position: '+JSON.stringify({before,after}));
  equal([(await state()).anchor,(await state()).focus],[selected.anchor,selected.focus],'opening colors preserves the logical selection');
  check(await surface(left).evaluate(el=>{
    const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);
    const ranges=[...(CSS.highlights.get('ourdocs-blocks-selection')||[])];
    return entry.state.anchor===entry.state.focus||ranges.some(range=>range.startContainer.isConnected&&range.endContainer.isConnected&&el.contains(range.startContainer)&&el.contains(range.endContainer));
  }),'selected text stays visibly highlighted while a color swatch owns focus');
  return dialog;
}
async function color(label) {
  const dialog = await palette();
  await dialog.getByRole('radio', { name: label, exact: true }).click();
  await dialog.waitFor({ state: 'hidden' });
  await frames();
}
async function converge() {
  await frames();
  const snapshot = await page.waitForFunction(() => {
    const trees = [...document.querySelectorAll('.panel-footer pre')];
    const entries = [...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()];
    if (trees.length !== 2 || entries.length !== 2 || entries[0].state.text !== entries[1].state.text || trees[0].textContent !== trees[1].textContent) return false;
    const lines = blocks => blocks.flatMap(block => block[0] === 'Quote' ? lines(block[2]) : [block[3].map(run => run.text).join('')]);
    if (lines(JSON.parse(trees[0].textContent).blocks).join('\n') !== entries[0].state.text) return false;
    return trees.map(tree => JSON.parse(tree.textContent));
  });
  const [a, b] = await snapshot.jsonValue();
  equal(a, b, 'replicas retain the same formatting');
}
async function transfer(kind, data = {}) {
  return surface(left).evaluate((el, { kind, data }) => {
    const clipboard = new DataTransfer();
    for (const [type, value] of Object.entries(data)) clipboard.setData(type, value);
    const event = new Event(kind, { bubbles: true, cancelable: true });
    Object.defineProperty(event, 'clipboardData', { value: clipboard });
    el.dispatchEvent(event);
    return Object.fromEntries([...clipboard.types].map(type => [type, clipboard.getData(type)]));
  }, { kind, data });
}
const firstMarks = async () => (await tree(left)).blocks[0][3][0].marks;

try {
  await reset('Inline code');
  await select(0, 11);
  await left.getByRole('button', { name: 'Inline code', exact: true }).click();
  await color('Yellow background');
  const inlinePaint = await surface(left).locator('code').evaluate(code => ({
    code: getComputedStyle(code).backgroundColor,
    highlight: getComputedStyle(code.closest('[data-background-color]')).backgroundColor,
  }));
  equal(inlinePaint, { code: 'rgba(0, 0, 0, 0)', highlight: 'rgb(255, 233, 40)' }, 'explicit highlighting remains visible on inline-code runs');
  await color('Default background');
  equal(await surface(left).locator('code').evaluate(code => getComputedStyle(code).backgroundColor), 'rgb(241, 243, 247)', 'clearing the highlight restores the default inline-code background');
  await left.locator('[data-editor-ui]').evaluate(el => { el.dataset.theme = 'dark'; }); await frames();
  equal(await surface(left).locator('code').evaluate(code => ({ color: getComputedStyle(code).color, background: getComputedStyle(code).backgroundColor })), { color: 'rgb(235, 235, 235)', background: 'rgb(48, 48, 48)' }, 'ordinary inline code keeps readable theme-aware text and background in dark mode');
  await color('Light yellow background');
  equal(await surface(left).locator('code').evaluate(code => ({ code: getComputedStyle(code).backgroundColor, highlight: getComputedStyle(code.closest('[data-background-color]')).backgroundColor })), { code: 'rgba(0, 0, 0, 0)', highlight: 'rgb(81, 75, 40)' }, 'explicit inline-code highlights remain visible in dark mode');
  await reset('Alpha Beta');
  const applyColor = left.locator('.editor-color-apply');
  const split=left.locator('.editor-color-split'),colorMenu=left.locator('.editor-color-menu');
  const splitBox=await split.boundingBox(),applyBox=await applyColor.boundingBox(),menuBox=await colorMenu.boundingBox();
  check(Math.abs(splitBox.width-52)<.1&&Math.abs(applyBox.width-34)<.1&&Math.abs(menuBox.width-18)<.1,'the split control includes balanced outer padding without widening its inner gap');
  check(Math.abs(applyBox.x+applyBox.width-menuBox.x)<.1&&applyBox.height>=32&&menuBox.height>=32,'the halves meet without a gap and preserve their button height');
  const colorBox=await applyColor.locator('.editor-color-sample').boundingBox(),chevronBox=await colorMenu.locator(':scope > .editor-glyph').boundingBox();
  check(Math.abs(colorBox.x-splitBox.x-6)<.1&&Math.abs(splitBox.x+splitBox.width-chevronBox.x-chevronBox.width-6)<.1,'both ends of the split group have the same 6px inset');
  check(Math.abs(applyBox.x+applyBox.width-colorBox.x-colorBox.width-6)<.1,'the primary half also keeps its own right inset equal to its left inset');
  check(Math.abs(chevronBox.x-colorBox.x-colorBox.width-6)<.1,'the color preview and chevron keep a compact 6px internal gap');
  await applyColor.hover();await page.waitForTimeout(150);
  equal(await split.evaluate(el=>getComputedStyle(el).backgroundColor),'rgba(0, 0, 0, 0)','hovering the primary split action leaves the group unhighlighted');
  equal(await applyColor.evaluate(el=>getComputedStyle(el).backgroundColor),'rgb(240, 242, 245)','hovering the primary action highlights only that action');
  equal(await colorMenu.evaluate(el=>getComputedStyle(el).backgroundColor),'rgba(0, 0, 0, 0)','the dropdown half stays transparent during primary hover');
  check(await applyColor.evaluate(el=>{const style=getComputedStyle(el);return ['borderTopLeftRadius','borderTopRightRadius','borderBottomLeftRadius','borderBottomRightRadius'].every(property=>style[property]==='4px');}),'the primary-only hover background has complete rounded corners on both sides');
  await colorMenu.hover();await page.waitForTimeout(150);
  equal(await split.evaluate(el=>getComputedStyle(el).backgroundColor),'rgb(240, 242, 245)','hovering the dropdown highlights the complete split group');
  equal(await applyColor.evaluate(el=>getComputedStyle(el).backgroundColor),'rgba(0, 0, 0, 0)','dropdown hover paints both halves through the common group background');
  equal(await colorMenu.evaluate(el=>getComputedStyle(el,'::before').content),'none','the split control has no internal divider');
  const highlightSelection = await state();
  await applyColor.click(); await frames();
  equal(await firstMarks(), [['Background', 'lightYellow']], 'the primary split action immediately applies yellow highlight by default');
  equal(await applyColor.getAttribute('aria-label'), 'Clear background color', 'the primary action announces that it can clear the current background');
  check(await applyColor.locator('svg').count() === 1, 'the primary action retains its letter icon over the highlight preview');
  equal(await left.locator('[data-color-dialog]').count(), 0, 'the primary split action does not open the palette');
  equal([(await state()).anchor, (await state()).focus], [highlightSelection.anchor, highlightSelection.focus], 'one-click highlighting preserves the selected range');
  await applyColor.click(); await frames();
  equal(await firstMarks(), [], 'clicking the active primary action clears the background');
  equal(await applyColor.getAttribute('aria-label'), 'Apply color', 'clearing preserves the remembered color for later application');
  await page.keyboard.press('ControlOrMeta+z'); await frames();
  equal(await firstMarks(), [['Background', 'lightYellow']], 'undo restores the cleared background in one action');
  await page.keyboard.press('ControlOrMeta+Shift+z'); await frames();
  equal(await firstMarks(), [], 'redo clears the background again');
  await color('Green background');
  await select(6, 10); await applyColor.click(); await frames();
  equal((await tree(left)).blocks[0][3].at(-1).marks, [['Background', 'green']], 'the primary action remembers a chosen highlight color for another selection');
  await color('Red text');
  await select(0, 5); await applyColor.focus(); await page.keyboard.press('Space'); await frames();
  equal(await firstMarks(), [['Foreground', 'red'], ['Background', 'green']], 'keyboard activation reapplies the last chosen text color without changing the background');
  equal(await left.locator('[data-color-dialog]').count(), 0, 'keyboard activation of the primary half keeps the palette closed');
  await converge();

  await reset('Alpha Beta');
  const strike = left.getByRole('button', { name: 'Strikethrough', exact: true });
  await strike.click(); await frames();
  equal(await strike.getAttribute('aria-pressed'), 'true', 'strikethrough reports its active state');
  const struck = surface(left).locator('.blocks-strikethrough');
  equal(await struck.textContent(), 'Alpha', 'strikethrough formats only the selected text');
  equal(await struck.evaluate(el => getComputedStyle(el).textDecorationLine), 'line-through', 'strikethrough paints a line through the text');
  await converge();
  await page.keyboard.press('ControlOrMeta+Shift+x'); await frames();
  equal(await struck.count(), 0, 'the keyboard shortcut toggles strikethrough off');

  await reset();
  const before = await state();
  await left.getByRole('button', { name: 'Underline', exact: true }).click();
  equal([(await state()).anchor, (await state()).focus], [before.anchor, before.focus], 'underline preserves the selected range');
  equal(await surface(left).locator('.blocks-underline').textContent(), 'Alpha', 'underline affects only the selected text');
  equal(await left.getByRole('button', { name: 'Underline', exact: true }).getAttribute('aria-pressed'), 'true', 'underline exposes its active state');
  await page.keyboard.press('ControlOrMeta+u'); await frames();
  equal(await surface(left).locator('.blocks-underline').count(), 0, 'the usual underline shortcut toggles formatting off');
  await page.keyboard.press('ControlOrMeta+u');
  await color('Red text');
  await color('Light yellow background');
  equal(await firstMarks(), ['Underline', ['Foreground', 'red'], ['Background', 'lightYellow']], 'underline text color and background coexist');
  const coloredRun = surface(left).locator('[data-text-color="red"]');
  const colorSample = applyColor.locator('.editor-color-sample');
  const colorFeedback = async () => ({
    selected: await coloredRun.evaluate(run => {
      const paint = getComputedStyle(run, '::highlight(ourdocs-blocks-selection)');
      return [paint.color, paint.backgroundColor];
    }),
    swatch: await colorSample.evaluate(sample => {
      const paint = getComputedStyle(sample);
      return [paint.color, paint.backgroundColor];
    }),
  });
  equal(await colorFeedback(), {
    selected: ['rgb(216, 57, 49)', 'rgba(77, 128, 239, 0.21)'],
    swatch: ['rgb(216, 57, 49)', 'rgb(255, 248, 149)'],
  }, 'the selection keeps the applied text color and the toolbar shows both applied colors');
  await converge();
  let dialog = await palette();
  equal(await dialog.getByRole('radiogroup', { name: 'Text color', exact: true }).getByRole('radio').count(), 8, 'the reference palette has eight text colors');
  equal(await dialog.getByRole('radiogroup', { name: 'Background color', exact: true }).getByRole('radio').count(), 16, 'the reference palette has two rows of eight background colors');
  equal(await dialog.getByRole('radiogroup', { name: 'Background color', exact: true }).locator('[data-color-value]').evaluateAll(nodes => nodes.map(node => node.dataset.colorValue)), ['default', 'lightGray', 'lightRed', 'lightOrange', 'lightYellow', 'lightGreen', 'lightBlue', 'lightPurple', 'gray', 'darkGray', 'red', 'orange', 'yellow', 'green', 'blue', 'purple'], 'background choices carry stable semantic identities');
  equal(await dialog.getByRole('radio', { name: 'Red text', exact: true }).getAttribute('aria-checked'), 'true', 'the current text color is checked');
  equal(await dialog.getByRole('radio', { name: 'Light yellow background', exact: true }).getAttribute('aria-checked'), 'true', 'the current background is checked');
  check(await dialog.evaluate(el => el.contains(document.activeElement)), 'opening the palette transfers keyboard focus to a swatch');
  await page.screenshot({ path: resolve(output, 'desktop.png'), fullPage: true });
  await dialog.getByRole('radio', { name: 'Red text', exact: true }).click();
  equal(await firstMarks(), ['Underline', ['Foreground', 'red'], ['Background', 'lightYellow']], 'reselecting a color keeps it applied');
  await color('Default text');
  equal(await firstMarks(), ['Underline', ['Background', 'lightYellow']], 'resetting text color preserves underline and background');
  await page.keyboard.press('ControlOrMeta+z'); await frames();
  check((await firstMarks()).some(mark => Array.isArray(mark) && mark[0] === 'Foreground'), 'undo restores a cleared text color');
  await page.keyboard.press('ControlOrMeta+Shift+z'); await frames();
  equal(await firstMarks(), ['Underline', ['Background', 'lightYellow']], 'redo clears only the text color again');
  await color('Default background');
  equal(await firstMarks(), ['Underline'], 'background has its own reset');
  await color('Yellow background');
  equal(await firstMarks(), ['Underline', ['Background', 'yellow']], 'the second background row provides a strong lemon-yellow highlight');
  await left.locator('.editor-color-apply').click(); await frames();
  equal(await firstMarks(), ['Underline'], 'the primary action clears a chosen strong highlight while preserving underline');
  await left.locator('.editor-color-apply').click(); await frames();
  equal(await firstMarks(), ['Underline', ['Background', 'yellow']], 'the primary action can reapply the remembered strong highlight');
  await color('Blue text');
  dialog = await palette();
  await dialog.getByRole('button', { name: 'Restore default', exact: true }).focus();
  await page.keyboard.press('Enter'); await dialog.waitFor({ state: 'hidden' }); await frames();
  equal(await firstMarks(), ['Underline'], 'restore default clears both color attributes and retains other formatting');
  await page.keyboard.press('ControlOrMeta+z'); await frames();
  equal(await firstMarks(), ['Underline', ['Foreground', 'blue'], ['Background', 'yellow']], 'restoring default is one undo step');
  await page.keyboard.press('ControlOrMeta+Shift+z'); await frames();
  await select(0, 10);
  equal(await left.getByRole('button', { name: 'Underline', exact: true }).getAttribute('aria-pressed'), 'false', 'mixed underline selections are not reported as fully underlined');
  await color('Blue text');
  await select(0, 5); await color('Red text'); await select(0, 10);
  dialog = await palette();
  equal(await dialog.getByRole('radiogroup', { name: 'Text color', exact: true }).locator('[aria-checked="true"]').count(), 0, 'mixed text colors do not incorrectly select the default swatch');
  await page.keyboard.press('Escape');

  await reset();
  await select(14, 0);
  await left.getByRole('button', { name: 'Underline', exact: true }).click();
  await strike.click();
  await color('Blue text'); await color('Green background');
  equal([(await state()).anchor, (await state()).focus], [14, 0], 'reversed cross-block selections survive color selection');
  check(await surface(left).locator('.blocks-underline').count() === 2, 'formatting spans both selected blocks');
  await converge();
  const copied = await transfer('copy');
  check(copied['text/html'].includes('<s><u>') && copied['text/html'].includes('color:#245bdb') && copied['text/html'].includes('background-color:#62d256'), 'HTML copy exports all four formats');
  await reset('Replace');
  await select(0, 7); await transfer('paste', { 'text/html': copied['text/html'] }); await frames();
  equal(await firstMarks(), ['Underline', 'Strikethrough', ['Foreground', 'blue'], ['Background', 'green']], 'HTML-only clipboard round trips all formatting');
  await converge();
  await reset('Replace'); await select(0, 7); await transfer('paste', copied); await frames();
  equal(await firstMarks(), ['Underline', 'Strikethrough', ['Foreground', 'blue'], ['Background', 'green']], 'internal clipboard round trips all formatting');

  await reset('Alpha');
  dialog = await palette();
  await surface(right).evaluate(el => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);
    entry.callback(JSON.stringify({ kind: 'text', start: 0, end: 0, text: 'Remote ', anchor: 7, focus: 7 }));
  });
  await converge();
  await dialog.getByRole('radio', { name: 'Purple text', exact: true }).click(); await frames();
  const runs = (await tree(left)).blocks[0][3];
  equal(runs.map(run => run.text).join(''), 'Remote Alpha', 'remote insertions are retained while the palette is open');
  equal(runs[0].marks, [], 'a remote insertion at the boundary stays outside the captured formatting range');
  equal(runs[1].marks, [['Foreground', 'purple']], 'relative selection anchors retain the original formatting target');

  await reset('Alpha');
  dialog = await palette();
  await page.keyboard.press('ArrowRight'); await page.keyboard.press('ArrowRight'); await page.keyboard.press('Enter'); await frames();
  equal(await firstMarks(), [['Foreground', 'red']], 'keyboard swatch navigation and Enter apply a color');
  dialog = await palette(); await page.keyboard.press('Escape');
  await dialog.waitFor({ state: 'hidden' });
  check(await surface(left).evaluate(el => el === document.activeElement), 'Escape returns input focus to the editor');
  await page.keyboard.insertText('Typed after palette');await frames();
  equal((await state()).text,'Typed after palette','returning from a palette reattaches the input connection for typing');
  await page.keyboard.press('ControlOrMeta+z');await frames();
  equal((await state()).text,'Alpha','typing after palette focus remains one undoable text edit');
  await select(0, 5); dialog = await palette();
  await page.getByRole('heading', { name: 'Blocks playground', exact: true }).click();
  await dialog.waitFor({ state: 'hidden' });
  await frames();
  check(await page.evaluate(()=>!(CSS.highlights.get('ourdocs-blocks-selection')?.size)),'clicking outside retires the editor selection highlight');
  equal(await firstMarks(), [['Foreground', 'red']], 'outside clicks dismiss without changing the document');

  await select(0, 5);
  await page.setViewportSize({ width: 390, height: 844 });
  dialog = await palette(); await frames();
  const box = await dialog.boundingBox();
  check(Math.abs(box.x) < 1 && Math.abs(box.width - 390) < 1 &&
    Math.abs(box.y + box.height - 844) < 1, 'the full palette opens as a bottom sheet');
  const narrowTools = await left.getByRole('toolbar').boundingBox();
  check(narrowTools.height <= 44 && Math.abs(narrowTools.x) < 1 &&
    Math.abs(narrowTools.width - 390) < 1 && Math.abs(narrowTools.y+narrowTools.height-844)<1,
  'the narrow toolbar fills the bottom edge in one compact row: ' + JSON.stringify(narrowTools));
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'formatting controls introduce no horizontal overflow');
  await page.screenshot({ path: resolve(output, 'mobile.png'), fullPage: true });
  await dialog.getByRole('radio', { name: 'Light purple background', exact: true }).click();
  await converge();
  await page.getByRole('button', { name: '中文', exact: true }).click();
  await select(0, 5);
  await left.getByRole('button', { name: '文字与背景颜色', exact: true }).click();
  const translated = left.getByRole('dialog', { name: '文字与背景颜色', exact: true });
  equal(await translated.getByRole('radio', { name: '浅紫色背景', exact: true }).getAttribute('aria-checked'), 'true', 'localized palettes preserve the current formatting');
  await translated.getByRole('radio', { name: '默认背景', exact: true }).click();
  await translated.waitFor({ state: 'hidden' }); await frames();
  equal(await firstMarks(), [['Foreground', 'red']], 'localized default action clears only the background');
  await page.getByRole('button', { name: 'English', exact: true }).click();
  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  equal(await left.locator('[data-color-dialog]').count(), 0, 'read-only mode closes editing controls');
  await page.setViewportSize({ width: 1440, height: 1000 });
  await reset('Theme preview 中文');
  await select(0, (await state()).text.length);
  await left.getByRole('button', { name: 'Underline', exact: true }).click();
  await color('Blue text'); await color('Light yellow background');
  const themedDocument = await tree(left), themedSelection = await state();
  const paint = () => surface(left).evaluate(el => ({
    text: getComputedStyle(el.querySelector('[data-text-color]')).color,
    background: getComputedStyle(el.querySelector('[data-background-color]')).backgroundColor,
  }));
  equal(await paint(), { text: 'rgb(36, 91, 219)', background: 'rgb(255, 248, 149)' }, 'semantic keys resolve to the light-theme palette');
  await left.locator('[data-editor-ui]').evaluate(el => { el.dataset.theme = 'dark'; }); await frames();
  equal(await paint(), { text: 'rgb(149, 184, 255)', background: 'rgb(81, 75, 40)' }, 'the same semantic keys resolve to dark-theme colors');
  equal(await tree(left), themedDocument, 'changing theme does not rewrite document marks');
  equal([(await state()).anchor, (await state()).focus], [themedSelection.anchor, themedSelection.focus], 'changing theme preserves the selection');
  dialog = await palette();
  const blueChoice = dialog.getByRole('radio', { name: 'Blue text', exact: true });
  equal(await blueChoice.getAttribute('aria-checked'), 'true', 'the active swatch stays selected after a theme change');
  check(await dialog.getByRole('radio').evaluateAll(nodes => nodes.every(node => node.dataset.tooltip === node.getAttribute('aria-label') && !node.hasAttribute('title'))), 'every swatch uses its localized accessible color name as the shared tooltip');
  equal(await dialog.locator('.editor-color-tip, [data-tooltip-align]').count(), 0, 'no custom tooltip is rendered when a swatch receives focus');
  await page.mouse.move(5, 5); await blueChoice.focus();
  await page.screenshot({ path: resolve(output, 'dark-theme.png'), fullPage: true });
  await page.mouse.move(5, 5); await page.keyboard.press('Escape'); await frames();
  await left.locator('[data-editor-ui]').evaluate(el => { el.dataset.theme = 'light'; }); await frames();
  equal(await paint(), { text: 'rgb(36, 91, 219)', background: 'rgb(255, 248, 149)' }, 'switching back restores light colors');
  await page.keyboard.press('ControlOrMeta+z'); await frames();
  equal(await firstMarks(), ['Underline', ['Foreground', 'blue']], 'theme changes add no undo item');
  await page.keyboard.press('ControlOrMeta+Shift+z'); await frames();
  const themedCopy = await transfer('copy');
  check(themedCopy['text/html'].includes('data-ourdocs-text-color="blue"') && themedCopy['text/html'].includes('data-ourdocs-background-color="lightYellow"'), 'HTML copy retains semantic color keys alongside portable color styles');
  await reset('Replace'); await select(0, 7);
  await transfer('paste', { 'text/html': '<span style="color:#123456;background-color:#abcdef">Custom</span>' }); await frames();
  equal(await firstMarks(), [], 'external colors outside the supported palette do not enter the model');
  await select(0, 6);
  await transfer('paste', { 'text/html': '<span data-ourdocs-text-color="blue" data-ourdocs-background-color="lightYellow" style="color:#123456;background-color:#abcdef">Semantic</span>' }); await frames();
  equal(await firstMarks(), [['Foreground', 'blue'], ['Background', 'lightYellow']], 'semantic HTML keys survive even when fallback RGB values differ from the current palette');
  await page.setViewportSize({ width: 1440, height: 1000 });
  await reset('Background colors');
  dialog = await palette();
  const samples = await dialog.getByRole('radiogroup', { name: 'Background color', exact: true }).getByRole('radio').evaluateAll(nodes => nodes.map(node => ({ color: getComputedStyle(node.querySelector('.editor-background-swatch')).backgroundColor, label: node.getAttribute('aria-label') })));
  await page.keyboard.press('Escape');
  await select(0, (await state()).text.length);
  const swatchText = item => `<span style="background-color:${item.color === 'default' ? '#ffffff' : item.color}">${item.label} · 中文高亮</span>`;
  await transfer('paste', { 'text/html': '<p>Background colors · 背景色对照</p>' + samples.slice(0, 8).map((sample, index) => `<p>${swatchText(sample)}　${swatchText(samples[index + 8])}</p>`).join('') });
  await converge();
  await page.getByRole('heading', { name: 'Blocks playground', exact: true }).click(); await frames();
  await page.screenshot({ path: resolve(output, 'background-colors.png'), fullPage: true });

  const touch = await browser.newContext({ viewport: { width: 320, height: 460 }, hasTouch: true, isMobile: true, reducedMotion: 'reduce' });
  try {
    const phone = await touch.newPage();
    phone.on('pageerror', error => errors.push(error.message));
    await phone.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
    const panel = phone.locator('[data-editor-panel="editor.left"]'), editor = surface(panel);
    await phone.waitForFunction(() => document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.size === 2);
    await editor.evaluate(el => {
      el.focus({ preventScroll: true });
      const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);
      entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: 0, focus: 5 }));
    });
    const tools = panel.getByRole('toolbar'), color = tools.getByRole('button', { name: 'Text and background color', exact: true });
    await color.waitFor();
    const buttons = await tools.getByRole('button').evaluateAll(nodes => nodes.map(node => node.getBoundingClientRect().toJSON()));
    check(buttons.every(box => box.width >= 44 && box.height >= 44) && new Set(buttons.map(box => box.y)).size > 1, 'touch tools wrap without shrinking their hit areas');
    check(await tools.locator('.editor-color-apply').isHidden(), 'touch has one color action');
    await phone.evaluate(() => {
      Object.defineProperty(visualViewport, 'height', { configurable: true, value: innerHeight - 120 });
      visualViewport.dispatchEvent(new Event('resize'));
    });
    await tools.evaluate(toolbar => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    const dock = await tools.boundingBox();
    check(Math.abs(dock.y+dock.height-340)<1, 'the toolbar follows the visual viewport above the soft keyboard');
    await phone.evaluate(() => {
      delete visualViewport.height;
      visualViewport.dispatchEvent(new Event('resize'));
    });
    await color.tap();
    const picker = panel.getByRole('dialog', { name: 'Text and background color', exact: true });
    await picker.waitFor();
    const box = await picker.boundingBox();
    check(Math.abs(box.x) < 1 && Math.abs(box.width - 320) < 1 && box.y >= 0 &&
      Math.abs(box.y + box.height - 460) < 1, 'touch palette docks within the short viewport: ' + JSON.stringify(box));
    const textColors = picker.getByRole('radiogroup', { name: 'Text color', exact: true }).getByRole('radio');
    await textColors.first().press('ArrowDown');
    check(await textColors.nth(4).evaluate(el => el === document.activeElement), 'keyboard advances by one touch palette row');
    await picker.getByRole('radio', { name: 'Red text', exact: true }).tap();
    await editor.locator('[data-text-color=red]').first().waitFor();
    await picker.waitFor({ state: 'hidden' });
    await color.tap();
    await picker.getByRole('radio', { name: 'Light yellow background', exact: true }).tap();
    await picker.waitFor({ state: 'hidden' });
    const touchSample = color.locator('.editor-split-touch-icon .editor-color-sample');
    await touchSample.waitFor();
    equal(await touchSample.evaluate(sample => {
      const paint = getComputedStyle(sample);
      return [paint.color, paint.backgroundColor];
    }), ['rgb(216, 57, 49)', 'rgb(255, 248, 149)'], 'the touch color button shows the applied text and background colors');
  } finally { await touch.close(); }

  equal(errors, [], 'no uncaught browser exceptions');
  console.log(`Inline formatting passed (${assertions} assertions; ${engine}${compatibility ? ', compatibility' : ', native'}). Evidence: ${output}`);
} finally { await context.close(); await browser.close(); }
