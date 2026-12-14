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
async function checkRailScroll(panel, index, scrollContainer = false) {
  const block = surface(panel).locator('[data-block-id]').nth(index);
  const rail = panel.locator('[data-block-rail]');
  await block.hover();
  await waitForRail(panel, index);
  const scrolled = await panel.evaluate((pane, scrollContainer) => {
    const scroller = scrollContainer ? pane : document.scrollingElement;
    const before = scroller.scrollTop;
    scroller.scrollTop += 3;
    return scroller.scrollTop - before;
  }, scrollContainer);
  check(scrolled === 3, 'a small scroll keeps the hovered block visible');
  await panel.locator('[data-block-rail][data-presence="retiring"][data-scroll-retiring]').waitFor({ state: 'attached' });
  check(await rail.locator('button').isDisabled(), 'the block handle starts fading and stops accepting clicks on scroll');
  await rail.waitFor({ state: 'detached' });
  await frames();
  check(await rail.count() === 0, 'the handle stays hidden under a stationary pointer');
  await block.hover();
  await waitForRail(panel, index);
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
  // Leave room above and below to verify the preferred placement.
  await surface(left).evaluate(element=>{const rect=document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);scrollBy(0,rect.top-innerHeight*.45);});
  const toolbar = left.locator('[data-floating-panel="selection"]'); await toolbar.waitFor(); await frames();
  check(await toolbar.getAttribute('data-positioning') === (fallback ? 'fallback' : 'anchor'), 'the expected CSS-anchor or compatibility path is active');
  const initialPlacement = await toolbar.evaluate(panel => {
    const owner = document.getElementById(panel.closest('[data-editor-chrome]').dataset.editorChrome);
    const selection = document[Symbol.for('ourdocs.blocks.input.v1')].geometry(owner.id);
    const box = panel.getBoundingClientRect();
    return { selectionTop: selection.top, x: box.left, y: box.top, panelBottom: box.bottom, panelHeight: box.height };
  });
  check(initialPlacement.selectionTop > initialPlacement.panelHeight + 16 && initialPlacement.panelBottom <= initialPlacement.selectionTop - 7, 'selection toolbar prefers above the selection when space permits');
  await surface(left).evaluate(element=>{const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id),{anchor,focus}=entry.state;entry.callback(JSON.stringify({kind:'select',anchor:focus,focus:anchor,start:0,end:0,text:''}));});
  await frames();
  const reversePlacement = await toolbar.boundingBox();
  check(Math.abs(reversePlacement.x - initialPlacement.x) <= 1 && Math.abs(reversePlacement.y - initialPlacement.y) <= 1,
    'reversing the same text selection keeps the toolbar at the same position');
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
  await checkRailScroll(left, 12);

  await selectBlock(left,12);await page.keyboard.press('ControlOrMeta+k');
  await left.getByRole('dialog').waitFor(); await frames();
  const linkAddressField=left.getByRole('textbox',{name:'Link address',exact:true});
  check(await linkAddressField.evaluate(input=>input===document.activeElement),'link dialogs focus the address field instead of display text');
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
  const menuBox = await menu.boundingBox();
  await page.mouse.move(4, 400);
  await page.mouse.wheel(0, 240);
  await page.keyboard.press('PageDown');
  await frames();
  check(await page.evaluate(() => scrollY) === initialScroll, 'wheel and Page Down leave the page stationary behind a block menu');
  check((await menu.boundingBox()).y === menuBox.y, 'the open block menu stays in its viewport position');
  await page.keyboard.press('Escape');await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});
  await page.mouse.wheel(0, -120);
  await page.waitForFunction(scroll => scrollY < scroll, initialScroll);

  // Exercise the document's native scroll layer, including when scroll events are absent.
  await left.evaluate(element => {
    element.setAttribute('data-editor-scrollport', '');
    element.style.height = '620px';
    element.style.overflow = 'auto';
  });
  await surface(left).locator('[data-block-id]').nth(6).scrollIntoViewIfNeeded();
  await surface(left).evaluate(element => {
    element.focus({ preventScroll: true });
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const block = element.querySelectorAll('[data-block-id]')[6];
    const leaf = entry.state.leaves.find(item => item.id === block.dataset.blockId);
    entry.callback(JSON.stringify({ kind: 'select', start: 0, end: 0, text: '', anchor: leaf.start, focus: leaf.start }));
  });
  await page.keyboard.type('/');
  await menu.waitFor();
  await menu.getByRole('option', { name: 'Insert link', exact: true }).click();
  const insertionDialog = left.locator('[data-link-dialog]');
  await insertionDialog.waitFor();
  await frames();
  const insertionPlacement = await insertionDialog.evaluate(panel => {
    const owner = document.getElementById(panel.closest('[data-editor-chrome]').dataset.editorChrome);
    const pane = owner.closest('[data-editor-scrollport]');
    const anchor = owner.parentElement.querySelector('[data-editor-anchor]').getBoundingClientRect();
    const bounds = pane.getBoundingClientRect();
    const style = getComputedStyle(panel);
    const box = panel.getBoundingClientRect();
    const leftEdge = bounds.left + pane.clientLeft;
    const rightEdge = leftEdge + pane.clientWidth;
    return {
      positioning: panel.dataset.positioning,
      position: style.position,
      popover: panel.hasAttribute('popover') || panel.matches(':popover-open'),
      hasOffsetParent: panel.offsetParent !== null,
      left: box.left,
      expectedLeft: Math.max(leftEdge + 8, Math.min(anchor.left, rightEdge - box.width - 8)),
    };
  });
  check(insertionPlacement.positioning === 'fallback' && insertionPlacement.position === 'absolute',
    'link dialogs inside an editor scrollport use absolute positioning');
  check(!insertionPlacement.popover && insertionPlacement.hasOffsetParent,
    'link dialogs leave the top layer before switching to absolute positioning');
  check(Math.abs(insertionPlacement.left - insertionPlacement.expectedLeft) <= 1,
    `slash-to-link transitions keep the dialog aligned to the insertion point: ${JSON.stringify(insertionPlacement)}`);
  await page.keyboard.press('Escape');
  await insertionDialog.waitFor({ state: 'hidden' });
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
  const editorBox = await left.boundingBox();
  await page.mouse.move(editorBox.x + editorBox.width - 15, 450);
  await page.mouse.wheel(0, 220);
  await frames();
  check(await left.evaluate(el => el.scrollTop) === nestedBefore.editor, 'wheel scrolling leaves the nested editor stationary behind a block menu');
  await page.keyboard.press('Escape');await selectBlock(left,6);await toolbar.waitFor();await frames();
  const nestedToolbarBefore=await toolbar.boundingBox();
  await left.getByRole('button',{name:'Text and background color',exact:true}).click();await colors.waitFor();await frames();
  check(Math.abs((await toolbar.boundingBox()).y-nestedToolbarBefore.y)<=1,'nested color panels do not move their toolbar');
  const nestedColors=await measure(left,6,true,'[data-color-dialog]');
  check(nestedColors.error<=1,'color panels follow a nested editor scroller: '+JSON.stringify(nestedColors));
  await page.keyboard.press('Escape');await colors.waitFor({state:'hidden'});
  await selectBlock(left,6,false);
  await checkRailScroll(left, 6, true);

  // Reproduce the narrow gutter next to the app's sidebar.
  const previousPadding = await surface(left).evaluate(element => {
    const previous = element.style.paddingInlineStart;
    element.style.paddingInlineStart = '16px';
    return previous;
  });
  try {
    await surface(left).locator('[data-block-id]').nth(6).hover();
    await waitForRail(left, 6);
    const handle = left.locator('[data-block-rail] .editor-rail-button');
    const hit = await handle.evaluate(button => {
      const pane = button.closest('[data-editor-scrollport]');
      const box = button.getBoundingClientRect();
      const x = box.left + 4;
      const y = box.top + box.height / 2;
      return { x, y, outside: x < pane.getBoundingClientRect().left, hit: button.contains(document.elementFromPoint(x, y)) };
    });
    check(hit.outside && hit.hit, 'the part of the block handle outside the scrollport is visible and clickable');
    await page.mouse.click(hit.x, hit.y);
    await menu.waitFor();
    await page.keyboard.press('Escape');
    await menu.waitFor({ state: 'hidden' });

    await surface(left).locator('[data-block-id]').nth(6).hover();
    await waitForRail(left, 6);
    const beforeScroll = await left.evaluate(pane => {
      const before = pane.scrollTop;
      pane.scrollTop += pane.clientHeight;
      return before;
    });
    await handle.waitFor({ state: 'hidden' });
    await left.evaluate((pane, position) => { pane.scrollTop = position; }, beforeScroll);
  } finally {
    await surface(left).evaluate((element, padding) => { element.style.paddingInlineStart = padding; }, previousPadding);
  }

  await selectBlock(left, 12);
  const selectionScroll = await surface(left).evaluate(element => {
    const pane = element.closest('[data-editor-scrollport]');
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    const { anchor, focus } = manager.entries.get(element.id).state;
    element.querySelectorAll('[data-block-id]')[12].scrollIntoView({ block: 'center' });
    return { scroll: pane.scrollTop, anchor, focus };
  });
  await toolbar.waitFor();
  for (const edge of ['top', 'bottom']) {
    await surface(left).evaluate((element, edge) => {
      const pane = element.closest('[data-editor-scrollport]');
      const box = pane.getBoundingClientRect();
      const rect = document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);
      const top = Math.max(0, box.top + pane.clientTop);
      const bottom = Math.min(innerHeight, box.top + pane.clientTop + pane.clientHeight);
      pane.scrollTop += edge === 'top' ? rect.bottom - top + 12 : rect.top - bottom - 12;
    }, edge);
    await toolbar.waitFor({ state: 'hidden' });
    check(await toolbar.count() === 1, `scrolling past the ${edge} hides the toolbar without dismissing the selection`);
    await left.evaluate((pane, scroll) => { pane.scrollTop = scroll; }, selectionScroll.scroll);
    await toolbar.waitFor();
    const restored = await surface(left).evaluate(element => {
      const { anchor, focus } = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id).state;
      return { anchor, focus };
    });
    assert.deepEqual(restored, { anchor: selectionScroll.anchor, focus: selectionScroll.focus });
  }

  // Keep the selected text in clipped content while testing its separate positioning anchor.
  const edgeFixture = await surface(left).evaluate(element => {
    const pane = element.closest('[data-editor-scrollport]');
    const block = element.querySelectorAll('[data-block-id]')[12];
    const manager = document[Symbol.for('ourdocs.blocks.input.v1')];
    const styles = [pane, element, block].map(node => node.getAttribute('style'));
    pane.style.borderRightWidth = '24px';
    element.style.overflow = 'clip';
    const edge = pane.getBoundingClientRect().left + pane.clientLeft + pane.clientWidth;
    const rect = manager.geometry(element.id);
    block.style.translate = `${edge + 14 - rect.right}px`;
    return { styles, edge };
  });
  try {
    const selectAtEdge = active => surface(left).evaluate((element, { active, anchor, focus }) => {
      const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
      entry.callback(JSON.stringify({ kind: 'select', anchor, focus: active ? focus : anchor, start: 0, end: 0, text: '' }));
    }, { active, anchor: selectionScroll.anchor, focus: selectionScroll.focus });
    await selectAtEdge(false);
    await toolbar.waitFor({ state: 'detached' });
    const originalWidth = await left.evaluate(pane => pane.scrollWidth);
    await selectAtEdge(true);
    await toolbar.waitFor();
    const atEdge = await surface(left).evaluate(element => {
      const pane = element.closest('[data-editor-scrollport]');
      const chrome = document.querySelector(`[data-editor-chrome="${element.id}"]`);
      return {
        scrollWidth: pane.scrollWidth,
        selectionRight: document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id).right,
        toolbarRight: chrome.querySelector('.editor-formatting-stack').getBoundingClientRect().right,
        anchorRight: element.parentElement.querySelector('[data-editor-anchor]').getBoundingClientRect().right,
      };
    });
    check(atEdge.selectionRight > edgeFixture.edge && atEdge.scrollWidth === originalWidth &&
      atEdge.toolbarRight <= edgeFixture.edge - 7 && atEdge.anchorRight <= edgeFixture.edge + 0.5,
      'the toolbar and its transparent anchor add no horizontal overflow: ' + JSON.stringify({ atEdge, edge: edgeFixture.edge, originalWidth }));
  } finally {
    await surface(left).evaluate((element, styles) => {
      const nodes = [element.closest('[data-editor-scrollport]'), element, element.querySelectorAll('[data-block-id]')[12]];
      nodes.forEach((node, index) => {
        if (styles[index] === null) node.removeAttribute('style');
        else node.setAttribute('style', styles[index]);
      });
    }, edgeFixture.styles);
  }
  await surface(left).evaluate(element => {
    const pane = element.closest('[data-editor-scrollport]');
    pane.style.height = '200px';
    const { entries } = document[Symbol.for('ourdocs.blocks.input.v1')];
    const entry = entries.get(element.id);
    entry.callback(JSON.stringify({
      kind: 'select', anchor: entry.state.leaves[12].start + 2,
      focus: entry.state.leaves[23].start + 16, start: 0, end: 0, text: '',
    }));
  });
  await frames();
  await surface(left).evaluate(element => {
    const pane = element.closest('[data-editor-scrollport]');
    const rect = document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);
    pane.scrollTop += rect.top - Math.max(0, pane.getBoundingClientRect().top) + 24;
  });
  const selectionGap = () => surface(left).evaluate(element => {
    const rect = document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);
    const panel = document.querySelector(`[data-editor-chrome="${element.id}"] [data-floating-panel="selection"]`);
    return rect.top - panel.getBoundingClientRect().bottom;
  });
  for (let step = 0; step < 2; step++) {
    await frames();
    const gap = await selectionGap();
    check(Math.abs(gap - 8) <= 1, 'a long selection keeps its toolbar on the same anchor when neither side fits: ' + gap);
    if (step === 0) await left.evaluate(element => { element.scrollTop += 12; });
  }
  await left.evaluate(element => { element.removeAttribute('data-editor-scrollport'); element.style.removeProperty('height'); element.style.removeProperty('overflow'); element.scrollTop = 0; });

  // Flipping the palette must not move the already-positioned toolbar.
  await selectBlock(left,12);
  await surface(left).evaluate(element=>{const rect=document[Symbol.for('ourdocs.blocks.input.v1')].geometry(element.id);scrollBy(0,rect.top-innerHeight+40);});
  await frames();const lowToolbar=await toolbar.boundingBox();
  await left.getByRole('button',{name:'Text and background color',exact:true}).click();await colors.waitFor();await frames();
  const aboveColors=await colors.boundingBox();
  check(aboveColors.y>=7&&aboveColors.y+aboveColors.height<=lowToolbar.y-5,'near the viewport bottom the palette flips above its toolbar: '+JSON.stringify({lowToolbar,aboveColors,scroll:await page.evaluate(()=>scrollY)}));
  const toolbarAfterFlip = await toolbar.boundingBox();
  check(Math.abs(toolbarAfterFlip.y - lowToolbar.y) <= 1,
    'palette flipping leaves its toolbar at the existing selection anchor: ' + JSON.stringify({ lowToolbar, toolbarAfterFlip }));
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
  check(Math.abs(narrowColors.x) < 1 && Math.abs(narrowColors.width - 390) < 1 && Math.abs(narrowColors.y + narrowColors.height - 844) < 1, 'the color palette opens as a bottom sheet');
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
  await writeFile(resolve(output, 'scroll-metrics.json'), JSON.stringify({ pageScroll, colorScroll, linkScroll, nested, nestedColors }, null, 2));
  console.log(`Floating editor positioning passed (${assertions} assertions; ${engine}${fallback ? ', fallback' : ', CSS anchor'}). Evidence: ${output}`);
} finally { await context.close(); await browser.close(); }
