import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const zooms=(process.env.OURDOCS_EDITOR_ZOOMS||'1,1.25,1.5').split(',').map(Number);
const browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1600,height:1100},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];
page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));

async function verify(label){
 // Only hovered, focused, and pinned tables receive geometry updates.
 const metrics=await surface.locator('[data-table-id]').evaluateAll(async nodes=>{
  const focused=document.activeElement;
  const results=[];
  for(const block of nodes){
   const table=block.querySelector(':scope > .blocks-table-scroller > .blocks-table-grid > table');
   if(!block.contains(document.activeElement)){
    table.rows[0].cells[0].querySelector(':scope > [data-table-cell-select]').focus({preventScroll:true});
   }
   await new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done)));
   const grid=table.getBoundingClientRect(),viewport=table.closest('.blocks-table-scroller').getBoundingClientRect();
   const layer=block.querySelector(':scope > [data-table-axis-controls]');
   const rows=Array.from(table.rows),tracks=[...table.parentElement.querySelector('[data-table-column-tracks]').children];
   const corner=layer.querySelector('[data-table-axis=table]').getBoundingClientRect(),scale=corner.width/20,left=Math.max(grid.left,viewport.left)-23*scale;
   const close=(a,b)=>Math.abs(a-b)<.15;
   const strip=block.querySelector(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors]');
   const columnButtons=Array.from(strip.querySelectorAll('[data-table-axis]'));
   const buttons=[...layer.querySelectorAll('[data-table-axis]'),...columnButtons];
   results.push({
    id:block.dataset.tableId,
    clip:strip.closest('.blocks-table-scroller')===table.closest('.blocks-table-scroller'),
    corner:close(corner.left,left)&&close(corner.top,grid.top-23*scale),
    rows:[...layer.querySelectorAll('[data-table-axis=row]')].every(button=>{const row=rows.find(row=>row.dataset.tableRow===button.dataset.tableTarget),expected=row.getBoundingClientRect(),actual=button.getBoundingClientRect();return close(actual.left,left)&&close(actual.top,expected.top)&&close(actual.height,expected.height);}),
    columns:columnButtons.every((button,index)=>{const actual=button.getBoundingClientRect(),expected=tracks[index].getBoundingClientRect();return close(actual.left,expected.left)&&close(actual.width,expected.width)&&close(actual.top,grid.top-23*scale);}),
    absolute:getComputedStyle(strip).position==='absolute'&&buttons.every(button=>{const style=getComputedStyle(button);return !style.positionAnchor||['auto','none','normal'].includes(style.positionAnchor);}),
   });
  }
  focused?.focus({preventScroll:true});
  return results;
 });
 check(metrics.every(value=>value.clip&&value.corner&&value.rows&&value.columns&&value.absolute),label+': controls follow their own grid and viewport: '+JSON.stringify(metrics));
}

try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el => el.closest('[data-editor-panel]').setAttribute('data-editor-scrollport', ''));
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<table><colgroup><col data-ourdocs-column-width="160"><col data-ourdocs-column-width="520"><col data-ourdocs-column-width="185"></colgroup><tr><th></th><th></th><th></th></tr><tr><td></td><td></td><td></td></tr><tr><td></td><td><table><colgroup><col data-ourdocs-column-width="160"><col data-ourdocs-column-width="400"></colgroup><tr><td></td><td></td></tr><tr><td></td><td></td></tr></table></td><td></td></tr><tr><td></td><td></td><td></td></tr></table><p>Between tables</p><table><tr><td>Centered</td><td>Table</td></tr><tr><td>Second</td><td>Row</td></tr></table>'+Array.from({length:30},(_,i)=>'<p>Following paragraph '+i+'</p>').join(''));el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 const tables=surface.locator('[data-table-id]');await tables.nth(2).waitFor();
 const centered=surface.locator(':scope > [data-table-id]').last();
 await centered.evaluate(block=>{block.querySelector(':scope > .blocks-table-scroller > .blocks-table-grid').dataset.tableAlignment='center';block.querySelector('table').dataset.tableAlignment='center';});await frames();
 check(await surface.locator(':scope > [data-table-id] > [data-table-axis-controls] > [data-table-axis=table]').first().evaluate(el =>
  el.closest('[data-table-axis-controls]').parentElement === el.closest('[data-table-id]') &&
  !el.closest('.blocks-table-scroller')
 ), 'table controls share the document surface without entering horizontal overflow');
 await verify('initial nested and centered tables');
 const outer=surface.locator(':scope > [data-table-id]').first(),inner=outer.locator('[data-table-id]'),outerScroll=outer.locator(':scope > .blocks-table-scroller'),innerScroll=inner.locator(':scope > .blocks-table-scroller');
 const deferred = await outer.evaluate(table => {
  const supported = CSS.supports('(content-visibility: auto) and (contain-intrinsic-block-size: auto 1px) and (overflow-clip-margin: 1px)');
  const style = getComputedStyle(table);
  const rows = table.querySelectorAll(':scope > .blocks-table-scroller > .blocks-table-grid > table > tbody > tr');
  const estimated = Array.from(rows).reduce((sum, row) => sum + Number.parseFloat(row.style.height), 1);
  return {
   supported,
   outer: style.contentVisibility || 'visible',
   inner: getComputedStyle(table.querySelector('.blocks-table')).contentVisibility || 'visible',
   estimateMatches: style.containIntrinsicBlockSize === `auto ${estimated}px`,
  };
 });
 check(deferred.outer===(deferred.supported?'auto':'visible')&&deferred.inner==='visible','only top-level tables defer rendering in supported browsers');
 check(!deferred.supported||deferred.estimateMatches,'deferred table block size uses the configured row heights');
 for(const zoom of zooms){
  await outerScroll.evaluate(el=>el.scrollLeft=0);await innerScroll.evaluate(el=>el.scrollLeft=0);await frames();
  await page.evaluate(zoom=>document.documentElement.style.zoom=zoom,zoom);await frames();
  for(const horizontal of [0,60,120]){
   await outerScroll.evaluate((el,value)=>el.scrollLeft=value,horizontal);await frames();await innerScroll.evaluate((el,value)=>el.scrollLeft=value/2,horizontal);await frames();await page.waitForTimeout(100);
   for(const vertical of [0,150,250,0]){
    await page.evaluate(value=>window.scrollTo(0,value),vertical);await frames();
    await verify('zoom '+zoom+', horizontal '+horizontal+', page scroll '+vertical);
   }
  }
 }
 await page.evaluate(()=>{document.documentElement.style.zoom=1;window.scrollTo(0,150);});await outerScroll.evaluate(el=>el.scrollLeft=0);await innerScroll.evaluate(el=>el.scrollLeft=60);await frames();
 const innerBox=await innerScroll.boundingBox();await page.mouse.move(innerBox.x+40,innerBox.y+60);await page.waitForTimeout(200);
 const corner=inner.locator(':scope > [data-table-axis-controls] > [data-table-axis=table]'),cornerBox=await corner.boundingBox(),point={x:cornerBox.x+cornerBox.width/2,y:cornerBox.y+cornerBox.height/2};
 check(await page.evaluate(({x,y})=>document.elementFromPoint(x,y)?.closest('[data-table-axis]')?.dataset.tableAxis==='table',point),'the scrolled nested corner owns its actual browser hit');
 await page.mouse.click(point.x,point.y);await panel.locator('[data-grid-toolbar]').waitFor();
 check(await surface.getAttribute('data-grid-table')===await inner.getAttribute('data-table-id')&&await surface.getAttribute('data-grid-axis')==='table','the scrolled nested corner selects its own complete table');
 await verify('nested whole-table selection after scrolling');
 await page.keyboard.press('Escape');await panel.locator('[data-grid-toolbar]').waitFor({state:'hidden'});
 await outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > table > tbody > tr').last().locator('[data-block-id]').last().hover();await page.waitForTimeout(200);
 const row=outer.locator(':scope > [data-table-axis-controls] > [data-table-axis=row]').last(),rowBox=await row.boundingBox();
 await row.click({position:{x:4,y:rowBox.height/2}});await panel.locator('[data-grid-toolbar]').waitFor();
 check(await surface.getAttribute('data-grid-table')===await outer.getAttribute('data-table-id')&&await surface.locator('[data-cell-selected]').count()===3,'the scrolled outer row selector selects exactly its structural row');
 await verify('row selection after scrolling');
 await page.keyboard.press('Escape');await panel.locator('[data-grid-toolbar]').waitFor({state:'hidden'});
 await page.addStyleTag({content:'.editor-columns { display:block; margin-left:440px; width:800px; } .editor-panel { width:800px; }'});await page.evaluate(()=>window.scrollTo(0,150));await frames();
 await outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > table > tbody > tr').first().locator('[data-block-id]').first().hover();await page.waitForTimeout(250);await verify('document positioned to the right of a sidebar');
 check(await outer.locator(':scope > [data-table-axis-controls] [data-table-axis], :scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] [data-table-axis]').evaluateAll(nodes=>nodes.every(button=>getComputedStyle(button).opacity==='1')),'sidebar-offset documents retain visible selector state');
 for(const selector of [outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] [data-table-axis=column]').first(),outer.locator(':scope > [data-table-axis-controls] > [data-table-axis=row]').last()]){
  const box=await selector.boundingBox(),point={x:box.x+box.width*.75,y:box.y+box.height/2};await page.mouse.move(point.x,point.y);await frames();
  const hit=await selector.evaluate((element,point)=>{
   const target=document.elementFromPoint(point.x,point.y);
   return { matches:target?.closest('[data-table-axis]')===element, axis:element.dataset.tableAxis, target:target?.outerHTML.slice(0,260), point };
  },point);
  check(hit.matches,'selectors remain visibly hit-testable in a document offset by a sidebar: '+JSON.stringify(hit));
 }
 await outer.evaluate(block=>{window.__tableAxisNodes=[...block.querySelectorAll(':scope > [data-table-axis-controls] [data-table-axis], :scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] [data-table-axis]')].map(node=>({node,axis:node.dataset.tableAxis,id:node.dataset.tableTarget}));window.__tableRowNodes=[...block.querySelector('table').querySelectorAll('tr')].filter(node=>node.closest('[data-table-id]')===block);});
 const deleting=outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] [data-table-axis=column]').first();await deleting.click({position:{x:60,y:10}});await panel.locator('[data-grid-toolbar]').waitFor();await panel.locator('[data-grid-action=delete]').click();await panel.locator('[data-grid-toolbar]').waitFor({state:'hidden'});await frames();
 check(await outer.evaluate(block=>window.__tableAxisNodes.filter(value=>value.node.isConnected).every(value=>value.node.dataset.tableAxis===value.axis&&value.node.dataset.tableTarget===value.id)&&window.__tableRowNodes.every(node=>node.isConnected&&node.closest('[data-table-id]')===block)),'column deletion preserves surviving row and selector DOM identities');
 await verify('after deleting a leading column without refreshing');await page.evaluate(()=>window.scrollTo(0,230));await frames();await verify('after deletion followed by page scrolling');
 await surface.evaluate(el=>el.focus({preventScroll:true}));await page.keyboard.press('ControlOrMeta+z');await frames();await verify('after undoing column deletion without refreshing');
 await mkdir('.preview/table-axis-scroll',{recursive:true});await page.screenshot({path:'.preview/table-axis-scroll/'+engine+'.png',fullPage:true});
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table axis scrolling passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
