import assert from 'node:assert/strict';
import { mkdir, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chromium, webkit } from 'playwright';

const engine = process.env.OURDOCS_EDITOR_BROWSER || 'chromium';
const fallback = process.env.OURDOCS_ANCHOR_FALLBACK === '1';
const browser = await ({ chromium, webkit }[engine]).launch({
  headless: true,
  ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
});
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, reducedMotion: 'reduce' });
if (fallback) await context.addInitScript(() => {
  const supports = CSS.supports.bind(CSS);
  CSS.supports = (...args) => args[0] === 'anchor-name' ? false : supports(...args);
});
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
const left = page.locator('[data-editor-panel="editor.left"]');
const right = page.locator('[data-editor-panel="editor.right"]');
const surface = panel => panel.locator('.blocks-surface');
const output = resolve(`.preview/editor-floating-${engine}${fallback ? '-fallback' : ''}`);
await mkdir(output, { recursive: true });
const frames = () => page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };

async function selectBlock(panel, index, selection = true) {
  await surface(panel).locator('[data-block-id]').nth(index).scrollIntoViewIfNeeded();
  await surface(panel).evaluate((element, { index, selection }) => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id), leaf = entry.state.leaves[index];
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: leaf.start + 2, focus: leaf.start + (selection ? 16 : 2) }));
  }, { index, selection });
  await frames();
}
async function waitForRail(panel, index) {
  const rail = panel.locator('[data-block-rail]');
  await rail.waitFor();
  await page.waitForFunction(({ id, index }) => {
    const block = document.getElementById(id).querySelectorAll('[data-block-id]')[index];
    const handle = document.querySelector(`[data-editor-chrome="${id}"] [data-block-rail]`);
    return handle?.dataset.blockRail === block.dataset.blockId &&
      Math.abs(handle.getBoundingClientRect().top - block.getBoundingClientRect().top) < 1;
  }, { id: await surface(panel).getAttribute('id'), index });
}
async function measure(panel, index, scrollContainer = false, selector = '[data-floating-panel]') {
  return surface(panel).evaluate((element, { index, scrollContainer, selector }) => new Promise(resolve => {
    const chrome = document.querySelector(`[data-editor-chrome="${element.id}"]`);
    const panel = chrome.querySelector(selector), anchor = element.parentElement.querySelector('[data-editor-anchor]');
    const scroller = scrollContainer ? element.closest('.editor-panel') : window;
    const block = element.querySelectorAll('[data-block-id]')[index];
    const position = () => {
      const r = block.getBoundingClientRect(), p = panel.getBoundingClientRect();
      return { x: p.left - r.left, y: p.top - r.top, top: p.top, anchor: r.top };
    };
    const baseline = position(), samples = [];
    let writes = 0;
    const observer = new MutationObserver(records => { writes += records.length; });
    if (anchor) observer.observe(anchor, { attributes: true, attributeFilter: ['style'] });
    let count = 0;
    const tick = () => {
      samples.push(position());
      if (count++ === 24) {
        observer.disconnect();
        resolve({ error: Math.max(...samples.map(p => Math.max(Math.abs(p.x - baseline.x), Math.abs(p.y - baseline.y)))), anchorWrites: writes, samples });
      } else { scroller.scrollBy(0, count <= 12 ? 3 : -3); requestAnimationFrame(tick); }
    };
    requestAnimationFrame(tick);
  }), { index, scrollContainer, selector });
}

try {
  await page.goto(process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
  await surface(left).waitFor();
  await page.waitForFunction(() => [...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()].every(entry => entry.element));
  await surface(left).evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const text = Array.from({ length: 35 }, (_, i) => `Paragraph ${i}: Words for scrolling a selection toolbar through a long document.`).join('\n');
    entry.callback(JSON.stringify({ kind: 'text', start: 0, end: entry.state.text.length, text, anchor: 0, focus: 0 }));
  });
  await selectBlock(left, 12);
  // Direction assertions require room on both sides of the selected line.
  await surface(left).evaluate(element=>{const rect=document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);scrollBy(0,rect.top-innerHeight*.45);});
  const toolbar = left.locator('[data-floating-panel="selection"]'); await toolbar.waitFor(); await frames();
  check(await toolbar.getAttribute('data-positioning') === (fallback ? 'fallback' : 'anchor'), 'the expected CSS-anchor or compatibility path is active');
  const initialPlacement = await toolbar.evaluate(panel => {
    const owner = document.getElementById(panel.closest('[data-editor-chrome]').dataset.editorChrome);
    const selection = document[Symbol.for('ourdocs.blocks.input.v1')].geometry(owner.id);
    const box = panel.getBoundingClientRect();
    return { selectionTop: selection.top, panelBottom: box.bottom, panelHeight: box.height };
  });
  check(initialPlacement.selectionTop > initialPlacement.panelHeight + 16 && initialPlacement.panelBottom <= initialPlacement.selectionTop - 7, 'selection toolbar prefers above the selection when space permits');
  await surface(left).evaluate(element=>{const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id),{anchor,focus}=entry.state;entry.callback(JSON.stringify({kind:'select',anchor:focus,focus:anchor,start:0,end:0,text:''}));});
  await frames();
  await left.locator('[data-floating-panel=selection][data-selection-direction=backward]').waitFor();await frames();
  const reversePlacement=await toolbar.evaluate(panel=>{const owner=document.getElementById(panel.closest('[data-editor-chrome]').dataset.editorChrome),rect=document[Symbol.for('ourdocs.blocks.input.v1')].geometry(owner.id);const box=panel.getBoundingClientRect();return {bottom:rect.bottom,top:box.top,right:box.right,expectedRight:Math.max(box.width+8,Math.min(rect.right,innerWidth-8))};});
  check(reversePlacement.top>=reversePlacement.bottom+7,'backward selection prefers the toolbar below the selection');
  check(Math.abs(reversePlacement.right-reversePlacement.expectedRight)<=1,'backward selection aligns the toolbar to the selection right edge with viewport clamping: '+JSON.stringify(reversePlacement));
  await selectBlock(left,12);await frames();
  const pageScroll = await measure(left, 12);
  check(pageScroll.error <= 1, `selection toolbar follows every scroll frame: ${JSON.stringify(pageScroll)}`);
  check(pageScroll.anchorWrites === 0, 'scrolling leaves the content anchor coordinates unchanged');
  await page.screenshot({ path: resolve(output, 'selection-scroll.png') });
  const toolbarBeforeColors=await toolbar.boundingBox();
  await left.getByRole('button',{name:'Text and background color',exact:true}).click();
  const colors=left.locator('[data-color-dialog]');await colors.waitFor();await frames();
  const toolbarAfterColors=await toolbar.boundingBox(),colorsBox=await colors.boundingBox();
  check(Math.abs(toolbarBeforeColors.y-toolbarAfterColors.y)<=1&&Math.abs(toolbarBeforeColors.x-toolbarAfterColors.x)<=1,'opening colors never repositions its selection toolbar');
  check(colorsBox.y>=toolbarAfterColors.y+toolbarAfterColors.height+5||colorsBox.y+colorsBox.height<=toolbarAfterColors.y-5,'the color panel sits outside the toolbar');
  if(!fallback){
    const nativeColors=await colors.evaluate(panel=>({position:getComputedStyle(panel).position,anchor:getComputedStyle(panel).positionAnchor,left:panel.style.left,top:panel.style.top}));
    check(nativeColors.position==='fixed'&&nativeColors.anchor==='--editor-color-trigger'&&!nativeColors.left&&!nativeColors.top,'CSS Anchor owns color placement without JavaScript coordinates');
  }
  const colorScroll=await measure(left,12,false,'[data-color-dialog]');
  check(colorScroll.error<=1,'the independently anchored color panel follows page scrolling: '+JSON.stringify(colorScroll));
  check(colorScroll.anchorWrites===0,'color panel scrolling never rewrites selection anchor coordinates');
  await page.screenshot({path:resolve(output,'colors-scroll.png')});
  await page.keyboard.press('Escape');await colors.waitFor({state:'hidden'});
  await selectBlock(left,12,false);
  await surface(left).locator('[data-block-id]').nth(12).hover();
  await waitForRail(left, 12);
  const railScroll = await measure(left, 12, false, '[data-block-rail]');
  check(railScroll.error <= 1, `block controls follow every scroll frame: ${JSON.stringify(railScroll)}`);

  await selectBlock(left,12);await page.keyboard.press('ControlOrMeta+k');
  await left.getByRole('dialog').waitFor(); await frames();
  const linkScroll = await measure(left, 12);
  check(linkScroll.error <= 1, `link form follows its selection while the input owns focus: ${JSON.stringify(linkScroll)}`);
  // Force the state-before-render interval that remote delivery can expose.
  const pendingPlacement = await surface(left).evaluate(element => {
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    const entry = manager.entries.get(element.id);
    const input = document.querySelector(`[data-editor-chrome="${element.id}"] [data-link-dialog] input`);
    entry.callback(JSON.stringify({ kind: 'text', start: 0, end: 0, text: 'Prefix ', anchor: entry.state.anchor + 7, focus: entry.state.focus + 7 }));
    const geometryPending = manager.geometry(element.id) === null;
    document[Symbol.for('ourdocs.chrome.position.v1')].get(element.id).place();
    return { geometryPending, visibility: getComputedStyle(input).visibility };
  });
  check(pendingPlacement.geometryPending, 'the regression places a form before its updated document has rendered');
  check(pendingPlacement.visibility === 'visible', 'a positioned link form stays visible while replacement geometry is pending');
  await frames();
  check(await left.getByRole('textbox', { name: 'Link address', exact: true }).evaluate(input => input === document.activeElement), 'rendering the updated document preserves native link-input focus');
  await left.getByRole('textbox', { name: 'Link address', exact: true }).fill('https://example.com/scroll');
  await left.getByRole('button', { name: 'Apply link', exact: true }).click();
  check(await surface(left).locator('a[href="https://example.com/scroll"]').textContent() === 'ragraph 12: Wo', 'scrolling the link form retains the captured text selection');

  await selectBlock(left, 12, false);
  await page.evaluate(() => scrollBy(0, 200)); await frames();
  await page.keyboard.press('Alt+F10');
  const menu = left.locator('[data-command-menu]'); await menu.waitFor(); await frames();
  const initialScroll = await page.evaluate(() => scrollY);
  await page.keyboard.press('End'); await frames();
  check(await page.evaluate(() => scrollY) === initialScroll, 'menu keyboard navigation scrolls only the option list');
  check(await menu.getAttribute('aria-activedescendant') === await menu.locator('[data-active="true"]').getAttribute('id'), 'menu navigation keeps its active option accessible');
  for(const key of ['ArrowDown','ArrowDown','ArrowUp','Home','ArrowDown','ArrowUp']){await page.keyboard.press(key);await frames();}
  check(await page.evaluate(()=>scrollY)===initialScroll,'Up and Down are consumed without scrolling the page');
  await page.keyboard.press('Home');await page.keyboard.press('ArrowRight');await frames();
  const childMenu=menu.locator('[data-menu-depth="1"]'),childList=childMenu.locator('.ui-menu-items');
  await childList.evaluate(el=>el.style.maxHeight='100px');await frames();
  await page.keyboard.press('End');await frames();
  check(await page.evaluate(()=>scrollY)===initialScroll,'submenu End scrolls only its own list');
  check(await childList.evaluate(el=>el.scrollTop>0),'overflowing submenu reveals its active item by scrolling internally');
  for(const key of ['ArrowDown','ArrowUp','ArrowUp']){await page.keyboard.press(key);await frames();}
  check(await page.evaluate(()=>scrollY)===initialScroll,'submenu arrow navigation preserves page scroll');
  await page.keyboard.press('ArrowLeft');await page.keyboard.press('Home');await frames();
  const menuScroll = await measure(left, 12);
  check(menuScroll.error <= 1, `block menu stays anchored while the document scrolls: ${JSON.stringify(menuScroll)}`);
  await page.keyboard.press('Escape');await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});

  // Exercise the document's native scroll layer, including when scroll events are absent.
  await left.evaluate(element => {
    element.setAttribute('data-editor-scrollport', '');
    element.style.height = '620px';
    element.style.overflow = 'auto';
  });
  await selectBlock(left, 6); await toolbar.waitFor(); await frames();
  await surface(left).evaluate(element=>{const rect=document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);scrollBy(0,rect.top-innerHeight*.4);});await frames();
  const layerDelta = await toolbar.evaluate(el => {
    const pane = el.closest('[data-editor-scrollport]');
    const surface = pane.querySelector('.blocks-surface');
    const measure = () => el.getBoundingClientRect().top - surface.getBoundingClientRect().top;
    const before = measure();
    const original = pane.scrollTop;
    pane.scrollTop += 16;
    const after = measure();
    const scrolled = pane.scrollTop - original;
    pane.scrollTop = original;
    return { before, after, scrolled, position: getComputedStyle(el).position };
  });
  check(layerDelta.position === 'absolute' && layerDelta.scrolled === 16 && Math.abs(layerDelta.before - layerDelta.after) < 1,
    'selection toolbar shares document motion before any scroll event is handled');
  await frames();
  const nested = await measure(left, 6, true);
  check(nested.error <= 1, `nested scrolling preserves selection alignment: ${JSON.stringify(nested)}`);
  await page.keyboard.press('Escape');await selectBlock(left,6,false);await page.keyboard.press('Alt+F10');await menu.waitFor();await frames();
  const nestedBefore={page:await page.evaluate(()=>scrollY),editor:await left.evaluate(el=>el.scrollTop)};
  for(const key of ['Home','ArrowDown','ArrowUp','ArrowRight','End','ArrowDown','ArrowUp','ArrowLeft']){await page.keyboard.press(key);await frames();}
  check(await page.evaluate(()=>scrollY)===nestedBefore.page&&await left.evaluate(el=>el.scrollTop)===nestedBefore.editor,'keyboard menu navigation preserves page and nested editor scroll offsets');
  await page.keyboard.press('Escape');await selectBlock(left,6);await toolbar.waitFor();await frames();
  const nestedToolbarBefore=await toolbar.boundingBox();
  await left.getByRole('button',{name:'Text and background color',exact:true}).click();await colors.waitFor();await frames();
  check(Math.abs((await toolbar.boundingBox()).y-nestedToolbarBefore.y)<=1,'nested color panels do not move their toolbar');
  const nestedColors=await measure(left,6,true,'[data-color-dialog]');
  check(nestedColors.error<=1,'color panels follow a nested editor scroller: '+JSON.stringify(nestedColors));
  await page.keyboard.press('Escape');await colors.waitFor({state:'hidden'});
  await selectBlock(left,6,false);
  await surface(left).locator('[data-block-id]').nth(6).hover();
  await waitForRail(left, 6);
  const nestedRail = await measure(left, 6, true, '[data-block-rail]');
  check(nestedRail.error <= 1, `nested scrolling preserves block control alignment: ${JSON.stringify(nestedRail)}`);
  await left.evaluate(element => { element.removeAttribute('data-editor-scrollport'); element.style.removeProperty('height'); element.style.removeProperty('overflow'); element.scrollTop = 0; });

  // Flipping the palette must not move the already-positioned toolbar.
  await selectBlock(left,12);
  await surface(left).evaluate(element=>{const rect=document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);scrollBy(0,rect.top-innerHeight+40);});
  await frames();const lowToolbar=await toolbar.boundingBox();
  await left.getByRole('button',{name:'Text and background color',exact:true}).click();await colors.waitFor();await frames();
  const aboveColors=await colors.boundingBox();
  check(aboveColors.y>=7&&aboveColors.y+aboveColors.height<=lowToolbar.y-5,'near the viewport bottom the palette flips above its toolbar: '+JSON.stringify({lowToolbar,aboveColors,scroll:await page.evaluate(()=>scrollY)}));
  check(Math.abs((await toolbar.boundingBox()).y-lowToolbar.y)<=1,'palette flipping leaves its toolbar at the existing selection anchor');
  await page.screenshot({path:resolve(output,'colors-flipped.png')});
  await page.keyboard.press('Escape');await colors.waitFor({state:'hidden'});

  await page.setViewportSize({ width: 390, height: 844 });
  await selectBlock(left, 13); await toolbar.waitFor(); await frames();
  const narrow = await toolbar.boundingBox();
  check(Math.abs(narrow.x) < 1 && Math.abs(narrow.width - 390) < 1 && Math.abs(narrow.y + narrow.height - 844) < 1, 'the toolbar docks across the narrow viewport');
  check(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'the selection anchor introduces no horizontal overflow');
  await page.screenshot({ path: resolve(output, 'narrow-toolbar.png') });
  await surface(left).evaluate(element => {
    const rect = document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);
    scrollBy(0, rect.top - 12);
  });
  await frames();
  const flipped = await toolbar.boundingBox();
  check(Math.abs(flipped.y - narrow.y) < 1, 'the viewport-docked toolbar stays at the bottom during document scrolling');
  await left.getByRole('button',{name:'Text and background color',exact:true}).click();await colors.waitFor();await frames();
  const narrowColors=await colors.boundingBox(),unchangedToolbar=await toolbar.boundingBox();
  check(Math.abs(unchangedToolbar.y-flipped.y)<=1,'a viewport-edge color panel preserves the toolbar position');
  check(narrowColors.x>=7&&narrowColors.x+narrowColors.width<=383&&narrowColors.y>=7&&narrowColors.y+narrowColors.height<=837,'the independent color panel stays within the narrow viewport');
  check(narrowColors.y>=unchangedToolbar.y+unchangedToolbar.height+5||narrowColors.y+narrowColors.height<=unchangedToolbar.y-5,'viewport fallback never places the palette over its toolbar: '+JSON.stringify({narrowColors,unchangedToolbar,style:await colors.evaluate(el=>({top:getComputedStyle(el).top,bottom:getComputedStyle(el).bottom,fallbacks:getComputedStyle(el).positionTryFallbacks,anchor:getComputedStyle(el).positionAnchor}))}));
  await page.screenshot({path:resolve(output,'narrow-colors.png')});
  await page.keyboard.press('Escape');await colors.waitFor({state:'hidden'});

  await left.getByRole('button', { name: 'Make read-only', exact: true }).click();
  await page.waitForFunction(id=>document.getElementById(id).getAttribute('aria-readonly')==='true',await surface(left).getAttribute('id'));
  await frames();
  await page.waitForFunction(() => !document.querySelector('[data-editor-anchor]'));
  check(await page.locator('[data-editor-anchor]').count() === 0, 'read-only mode retires the selection anchor');
  check(await surface(left).locator('[style*="anchor-name"]').count() === 0, 'read-only mode restores block anchor styles: '+JSON.stringify(await surface(left).locator('[style*="anchor-name"]').evaluateAll(elements=>elements.map(el=>({id:el.dataset.blockId,style:el.getAttribute('style')})))));
  await left.getByRole('button', { name: 'Enable editing', exact: true }).click();

  await page.setViewportSize({ width: 1440, height: 900 });
  await selectBlock(right, 12); await right.getByRole('toolbar').waitFor(); await frames();
  check(await page.locator('[data-editor-anchor]').count() === 1, 'switching editors retires the previous selection anchor');
  const peerAnchor = await right.locator('[data-floating-panel="selection"]').evaluate(element => getComputedStyle(element).getPropertyValue('position-anchor'));
  if (!fallback) check(peerAnchor.includes(await surface(right).getAttribute('id')), 'multiple editors use distinct CSS anchor names');
  await page.getByRole('button', { name: "Unmount Bob's editor", exact: true }).click();
  await page.waitForFunction(() => !document.querySelector('[data-editor-anchor]'));
  check(await page.locator('[data-editor-anchor]').count() === 0, 'unmount disposes selection anchors and positioning subscriptions');
  check(errors.length === 0, `no browser exceptions: ${errors.join(', ')}`);
  await writeFile(resolve(output, 'scroll-metrics.json'), JSON.stringify({ pageScroll, colorScroll, railScroll, linkScroll, menuScroll, nested, nestedColors, nestedRail }, null, 2));
  console.log(`Floating editor positioning passed (${assertions} assertions; ${engine}${fallback ? ', fallback' : ', CSS anchor'}). Evidence: ${output}`);
} finally { await context.close(); await browser.close(); }
