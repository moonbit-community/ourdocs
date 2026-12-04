import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {revealTableControls} from './editor-test-actions.mjs';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const sizes=()=>surface.locator('.blocks-table-scroller').evaluateAll(nodes=>nodes.map(el=>{const table=el.querySelector(':scope > .blocks-table-grid > table'),style=getComputedStyle(el);return{actual:el.scrollWidth,client:el.clientWidth,expected:Math.max(el.clientWidth,parseFloat(getComputedStyle(table).width)+parseFloat(style.paddingLeft)+parseFloat(style.paddingRight)),vertical:el.scrollHeight-el.clientHeight,overflowY:style.overflowY};}));
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<p>Before</p><table><colgroup><col data-ourdocs-column-width="160"><col data-ourdocs-column-width="160"><col data-ourdocs-fill-column="true"></colgroup><tr><th>One</th><th>Two</th><th>Three</th></tr><tr><td></td><td></td><td><p>Before inner</p><table><colgroup><col data-ourdocs-column-width="160"><col data-ourdocs-fill-column="true"></colgroup><tr><td>Inner</td><td></td></tr><tr><td></td><td></td></tr></table><p>After inner</p></td></tr><tr><td></td><td></td><td></td></tr></table><p>After</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 await surface.locator('[data-table-content]').nth(1).waitFor();
 check(await surface.locator('.blocks-table-scroller').evaluateAll(nodes=>nodes.every(el=>{const box=el.getBoundingClientRect(),content=el.parentElement.getBoundingClientRect(),style=getComputedStyle(el);return Math.abs(box.left-content.left)<.1&&Math.abs(box.right-content.right)<.1&&parseFloat(style.paddingLeft)===0&&parseFloat(style.paddingRight)===0;})),'the header strip keeps the original grid viewport width');
 check(await surface.locator('[data-table-axis]').evaluateAll(nodes=>nodes.every(el=>{
  const style=getComputedStyle(el);
  return !style.positionAnchor||['auto','none','normal'].includes(style.positionAnchor);
 })),'axis controls require no CSS anchors');
 for(const width of [1440,1401,1280,1000])for(const zoom of [1,1.1,1.25,1.5]){
  await page.setViewportSize({width,height:1100});await page.evaluate(zoom=>document.documentElement.style.zoom=zoom,zoom);await frames();
  await surface.locator('[data-table-cell]').first().hover();await page.waitForTimeout(130);
  const metrics=await sizes();check(metrics.every(item=>Math.abs(item.actual-item.expected)<=1&&item.vertical<=1&&item.overflowY==='hidden'),'table content alone determines scroll bounds at '+width+'px, zoom '+zoom+': '+JSON.stringify(metrics));
 }
 await page.evaluate(()=>document.documentElement.style.zoom=1);await page.setViewportSize({width:1440,height:1100});await frames();
 const before=await sizes();
 const isolated=await surface.locator('.blocks-table-scroller').evaluateAll(nodes=>nodes.map(el=>{const layer=el.parentElement.querySelector(':scope > [data-table-axis-controls]'),button=layer.querySelector('[data-table-insert]'),original=button.style.cssText;button.style.left='5000px';button.style.top='5000px';const actual={x:el.scrollWidth,y:el.scrollHeight,h:el.clientHeight};button.style.cssText=original;return actual;}));
 check(isolated.every((item,i)=>item.x===before[i].actual&&item.y<=item.h+1),'stale offscreen control coordinates never enlarge scroll bounds');
 await page.setViewportSize({width:900,height:900});await frames();const narrow=await sizes();check(narrow.some(item=>item.expected>item.client+1&&item.actual>item.client+1),'tables wider than their cells retain real horizontal scrolling');
 const scrolling=surface.locator('.blocks-table-scroller').last();await scrolling.evaluate(el=>el.scrollLeft=60);await frames();
 await scrolling.locator('[data-table-cell]').first().evaluate(el=>el.focus({preventScroll:true}));
 const column=await scrolling.evaluate(scroller=>{
  const strip=scroller.querySelector('[data-table-column-selectors]'),selector=strip.querySelector('[data-table-axis]');
  const insert=strip.querySelector('[data-table-insert][data-insert-first=false][data-insert-after=false]');
  const resize=strip.querySelector('[data-resize-column]');
  const track=scroller.querySelector('[data-table-column-tracks] > span');
  const initial=track.getBoundingClientRect().left;
  // No scroll event or animation frame can run before these measurements.
  scroller.scrollLeft+=30;
  const expected=track.getBoundingClientRect(),actual=selector.getBoundingClientRect();
  const insertBox=insert.getBoundingClientRect(),resizeBox=resize.getBoundingClientRect();
  return {
   moved:Math.abs(initial-expected.left)>20,
   aligned:Math.abs(actual.left-expected.left)<.1&&Math.abs(actual.width-expected.width)<.1,
   insert:Math.abs(insertBox.left+insertBox.width/2-expected.right)<.1,
   resize:Math.abs(resizeBox.left+5-expected.right)<.1,
  };
 });
 check(column.moved&&column.aligned&&column.insert&&column.resize,'column selectors, insert dots, and resize handles follow the grid before a scroll event can run');
 const clipped=await scrolling.evaluate(scroller=>{
  const block=scroller.parentElement,view=scroller.getBoundingClientRect(),strip=scroller.querySelector('[data-table-column-selectors]');
  const bounds=strip.getBoundingClientRect(),y=bounds.top+bounds.height/2;
  return strip.closest('.blocks-table-scroller')===scroller&&
   [view.left-2,view.right+2].every(x=>!document.elementsFromPoint(x,y).some(node=>node.dataset?.tableAxis==='column'&&node.dataset.tableOwner===block.dataset.tableId));
 });
 check(clipped,'the native scrollport clips column selector backgrounds and hit areas at both edges');
 const corner=await scrolling.evaluate(el=>{const button=el.parentElement.querySelector(':scope > [data-table-axis-controls] > [data-table-axis=table]'),rect=button.getBoundingClientRect(),layer=button.parentElement.getBoundingClientRect();return{left:rect.left,viewport:el.getBoundingClientRect().left,layer:layer.left};});
 check(Math.abs(corner.layer-corner.viewport)<.1&&Math.abs(corner.left-corner.viewport+23)<.1,'horizontal scrolling preserves the whole-table selector in the viewport gutter');
 await scrolling.evaluate(el=>el.scrollLeft=el.scrollWidth-el.clientWidth);await frames();const view=await scrolling.boundingBox(),grid=await scrolling.locator(':scope > .blocks-table-grid').boundingBox();await page.mouse.move(view.x+view.width-30,grid.y+20);await page.waitForTimeout(200);
 const terminal=scrolling.locator(':scope > .blocks-table-grid > [data-table-column-selectors] [data-table-insert=column][data-insert-after=true]');await terminal.hover();
 check(await terminal.evaluate(el=>{const box=el.getBoundingClientRect(),icon=getComputedStyle(el,'::after'),iconRight=box.left+box.width/2+parseFloat(icon.marginLeft)+parseFloat(icon.width)/2,layer=el.closest('.blocks-table-scroller').getBoundingClientRect(),hit=document.elementFromPoint(box.x+box.width/2,box.y+box.height/2);return hit?.closest('[data-table-insert]')===el&&iconRight<=layer.right+.1&&box.right<=layer.right+.1;}),'the final insertion button keeps its complete visual reserve and pointer target');

 await surface.focus();
 await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(element => {
  const paragraphs = Array.from({ length: 22 }, (_, index) => `<p>Paragraph ${index + 1}</p>`).join('');
  const columns = '<col data-ourdocs-column-width="160">'.repeat(8);
  const row = '<tr>' + Array.from({ length: 8 }, (_, index) => `<td>Cell ${index + 1}</td>`).join('') + '</tr>';
  const data = new DataTransfer();
  data.setData('text/html', paragraphs + '<table><colgroup>' + columns + '</colgroup>' + row.repeat(3) + '</table>' + paragraphs);
  element.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
 });
 await surface.locator('[data-table-cell]').last().waitFor();
 await panel.evaluate(element => {
  element.dataset.editorScrollport = '';
  Object.assign(element.style, { height: '560px', overflow: 'auto', borderRightWidth: '24px' });
  element.scrollIntoView({ block: 'start' });
 });
 const wide = surface.locator(':scope > [data-table-id]').first();
 await wide.evaluate(element => element.scrollIntoView({ block: 'center' }));
 await frames();
 const paneWidth = await panel.evaluate(element => element.scrollWidth);
 const tableCorner = wide.locator(':scope > [data-table-axis-controls] > [data-table-axis=table]');
 await revealTableControls(tableCorner);
 await tableCorner.click();
 const gridToolbar = panel.locator('[data-grid-toolbar]');
 await gridToolbar.waitFor();
 const geometry = await panel.evaluate(element => {
  const viewportRight = element.getBoundingClientRect().left + element.clientLeft + element.clientWidth;
  return {
   scrollTop: element.scrollTop,
   scrollWidth: element.scrollWidth,
   viewportRight,
   toolbarRight: element.querySelector('[data-grid-toolbar]').getBoundingClientRect().right,
   anchorRight: element.querySelector('.editor-grid-anchor').getBoundingClientRect().right,
  };
 });
 check(geometry.scrollWidth === paneWidth && geometry.toolbarRight <= geometry.viewportRight - 7 &&
  geometry.anchorRight <= geometry.viewportRight + .5, 'a wide selection adds no horizontal document overflow: ' + JSON.stringify({ geometry, paneWidth }));

 await panel.evaluate(element => {
  element.style.height = '95px';
  const table = element.querySelector('[data-table-content]').getBoundingClientRect();
  element.scrollTop += table.top - Math.max(0, element.getBoundingClientRect().top) + 24;
 });
 for (let step = 0; step < 2; step++) {
  await frames();
  const gap = await panel.evaluate(element => element.querySelector('.editor-grid-anchor').getBoundingClientRect().top -
   element.querySelector('[data-grid-toolbar]').getBoundingClientRect().bottom);
  check(Math.abs(gap - 8) <= 1, 'a tall table selection keeps the toolbar anchored when neither side fits: ' + gap);
  if (step === 0) await panel.evaluate(element => { element.scrollTop += 12; });
 }
 await panel.evaluate((element, scrollTop) => {
  element.style.height = '560px';
  element.scrollTop = scrollTop;
 }, geometry.scrollTop);
 await frames();

 const more = gridToolbar.locator('[data-grid-action=more]');
 await more.click();
 const gridMenu = panel.locator('[data-table-selection] [data-menu-component]');
 await gridMenu.waitFor();
 check(await gridMenu.evaluate(menu => {
  const box = menu.getBoundingClientRect();
  return menu.dataset.positioning === 'viewport' && box.left >= 7 && box.right <= innerWidth - 7 &&
   box.top >= 7 && box.bottom <= innerHeight - 7;
 }), 'the table actions menu fits inside the viewport');
 for (const edge of ['top', 'bottom']) {
  await panel.evaluate((element, edge) => {
   const pane = element.getBoundingClientRect();
   const table = element.querySelector('[data-table-content]').getBoundingClientRect();
   const top = Math.max(0, pane.top + element.clientTop);
   const bottom = Math.min(innerHeight, pane.top + element.clientTop + element.clientHeight);
   element.scrollTop += edge === 'top' ? table.bottom - top + 16 : table.top - bottom - 16;
  }, edge);
  await gridToolbar.waitFor({ state: 'hidden' });
  await gridMenu.waitFor({ state: 'hidden' });
  check(await wide.locator('[data-cell-selected]').count() === 24, 'scrolling past the ' + edge + ' keeps all table cells selected');
  await panel.evaluate((element, scrollTop) => { element.scrollTop = scrollTop; }, geometry.scrollTop);
  await gridToolbar.waitFor();
  await gridMenu.waitFor();
 }
 await page.keyboard.press('Escape');
 await gridMenu.waitFor({ state: 'hidden' });
 await page.keyboard.press('Escape');
 await gridToolbar.waitFor({ state: 'hidden' });

 const wideScroller = wide.locator('.blocks-table-scroller');
 await wideScroller.evaluate(element => { element.scrollLeft = element.scrollWidth - element.clientWidth; });
 const endCell = wide.locator('tr').first().locator('td').last();
 await endCell.focus();
 await endCell.press('Enter');
 await gridToolbar.waitFor();
 await wideScroller.evaluate(element => { element.scrollLeft = 0; });
 await gridToolbar.waitFor({ state: 'hidden' });
 check(await endCell.getAttribute('data-cell-selected') !== null, 'scrolling a selected cell out horizontally keeps it selected');
 await wideScroller.evaluate(element => { element.scrollLeft = element.scrollWidth - element.clientWidth; });
 await gridToolbar.waitFor();
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table overflow passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
