import {revealTableControls} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),rail=panel.locator('[data-block-rail]'),handle=panel.locator('[data-drag-handle]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function target(id){await page.waitForFunction(id=>document.querySelector('[data-editor-panel="editor.left"] [data-block-rail]')?.dataset.blockRail===id,id);await frames();}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<p>Before</p><table><tr><th>Outer heading</th><th>Other heading</th></tr><tr><td><p>Before inner</p><table><tr><td>Inner one</td><td>Inner two</td></tr><tr><td>Inner three</td><td>Inner four</td></tr></table><p>After inner</p></td><td>Other cell</td></tr></table><p>After</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 await surface.locator('[data-table-content]').nth(1).waitFor();await frames();
 for(const table of await surface.locator('[data-table-id]').all()){
  const id=await table.getAttribute('data-table-id'),controls=table.locator(':scope > [data-table-axis-controls]'),cell=table.locator(':scope > .blocks-table-scroller > .blocks-table-grid > table [data-block-id]').first();
  await page.mouse.move(5,5);await cell.hover();await page.waitForTimeout(220);
  const columnChrome=table.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors]');
  check(await controls.locator('[data-table-insert]').or(columnChrome.locator('[data-table-insert]')).evaluateAll(nodes=>nodes.every(el=>{const box=el.getBoundingClientRect(),icon=getComputedStyle(el,'::after');return box.width===15&&box.height===15&&icon.width==='20px'&&icon.height==='20px'&&icon.pointerEvents==='none'&&el.children.length===0;})),'all insertion points share a fifteen-pixel hit target and twenty-pixel visual button');
  for(const axis of ['column','row']){
   const selector=axis==='column'?table.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] [data-table-axis=column]').first():controls.locator('[data-table-axis=row]').last();const box=await selector.boundingBox();const point={x:box.x+Math.min(40,box.width/2),y:box.y+box.height*.75};
   await page.mouse.move(point.x,point.y);await page.waitForTimeout(150);
   check(await page.evaluate(({x,y,id})=>document.elementFromPoint(x,y)?.closest('[data-table-axis]')?.dataset.tableOwner===id,{...point,id}),axis+' hover hits the actual selector for its own table');
   check(await panel.locator('[data-block-rail='+JSON.stringify(id)+']').count()===0,axis+' selector hover never creates an independent table block handle');
  }
  const corner=table.locator(':scope > [data-table-axis-controls] > [data-table-axis=table]');await corner.click();await panel.locator('[data-grid-toolbar]').waitFor();
  check(await surface.getAttribute('data-grid-axis')==='table','corner click selects its complete table without a separate block handle');await page.keyboard.press('Escape');await frames();
  for(const axis of await table.evaluate(el=>el.parentElement.closest('[data-table-id]')?[]:['column','row'])){
   await table.locator(':scope > .blocks-table-scroller').evaluate(el=>el.scrollLeft=0);await frames();
   await cell.hover();await page.waitForTimeout(220);
   const insert=(axis==='column'?columnChrome:controls).locator('[data-table-insert='+axis+'][data-insert-first=true]');await insert.hover();await page.waitForTimeout(160);
   const geometry=await insert.evaluate((el,axis)=>{const table=el.closest('[data-table-id]'),corner=table.querySelector(':scope > [data-table-axis-controls] > [data-table-axis=table]').getBoundingClientRect(),icon=getComputedStyle(el,'::after'),target=el.getBoundingClientRect(),button={left:target.left+target.width/2+parseFloat(icon.marginLeft)-parseFloat(icon.width)/2,top:target.top+target.height/2+parseFloat(icon.marginTop)-parseFloat(icon.height)/2},grid=table.querySelector('table').getBoundingClientRect();return{gap:axis==='column'?button.left-corner.right:button.top-corner.bottom,center:axis==='column'?target.left+parseFloat(getComputedStyle(el,'::before').left):(target.top+target.bottom)/2,boundary:axis==='column'?grid.left:grid.top,width:target.width,height:target.height};},axis);
   check(geometry.gap>=.9&&Math.abs(geometry.center-geometry.boundary)<(axis==='column'?2:.1)&&geometry.width===15&&geometry.height===15,'first '+axis+' insertion bubble clears the corner and keeps the dot aligned to its boundary');
  }
 }
 const table=surface.locator(':scope > [data-table-id]'),id=await table.getAttribute('data-table-id'),column=table.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] [data-table-axis=column]').first();
 await revealTableControls(column);
 const box=await column.boundingBox(),probe=surface.locator(':scope > p').first(),probeId=await probe.getAttribute('data-block-id'),point={x:box.x+box.width*.75,y:box.y+box.height/2};
 // Overlapping content must own its real browser hit, even if a table zone's
 // unclipped rectangle contains those same screen coordinates.
 const original=await probe.evaluate((el,{x,y})=>{const original=el.style.cssText;el.style.cssText='position:fixed;left:'+(x-30)+'px;top:'+(y-10)+'px;width:60px;height:20px;z-index:200;background:white;margin:0';return original;},point);
 await page.mouse.move(5,5);await page.mouse.move(point.x,point.y);await page.waitForTimeout(160);
 check(await page.evaluate(({x,y,id})=>document.elementFromPoint(x,y)?.closest('[data-block-id]')?.dataset.blockId===id,{...point,id:probeId}),'covered table gutter actually hits overlaid document content');
 check(await rail.getAttribute('data-block-rail')===probeId,'covered table zones do not override the actual content hit');
 await probe.evaluate((el,original)=>el.style.cssText=original,original);await frames();
 await table.locator('[data-block-id]').last().hover();await page.waitForTimeout(220);await column.hover();await page.waitForTimeout(150);check(await panel.locator('[data-block-rail='+JSON.stringify(id)+']').count()===0,'uncovered column selector stays interactive without reviving the old table block handle');
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<p>Before</p><blockquote><table><tr><th></th><th></th></tr><tr><td></td><td></td></tr><tr><td></td><td></td></tr></table><p>Quoted text</p></blockquote><p>After</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 const quote=surface.locator('blockquote'),quotedTable=quote.locator('[data-table-id]');await quotedTable.waitFor();
 const quoteId=await quote.getAttribute('data-quote-id'),tableId=await quotedTable.getAttribute('data-table-id'),rows=quotedTable.locator(':scope > [data-table-axis-controls] > [data-table-axis=row]');
 await page.mouse.move(5,5);await page.waitForTimeout(300);
 const quoteBox=await quote.boundingBox(),lastRow=await quotedTable.locator('tr').last().boundingBox();
 await page.mouse.move(quoteBox.x+1,lastRow.y+lastRow.height*.7);await target(quoteId);
 check(await page.evaluate(({x,y})=>document.elementFromPoint(x,y)?.hasAttribute('data-block-hover-zone')&&document.elementFromPoint(x,y)?.classList.contains('blocks-quote-hover-zone'),{x:quoteBox.x+1,y:lastRow.y+lastRow.height*.7}),'quote rule wins the passive table zone while row controls are hidden');
 check(await rail.getAttribute('data-block-rail')===quoteId&&await quotedTable.getAttribute('data-table-hover')===null,'quote rule activates its own block handle without waking table controls');
 const decoration=quote.locator(':scope > [data-block-hover-zone]');await decoration.evaluate(el=>el.style.pointerEvents='none');
 await page.mouse.move(5,5);await page.waitForTimeout(300);await quote.dispatchEvent('pointermove',{bubbles:true,clientX:quoteBox.x+.5,clientY:lastRow.y+lastRow.height*.6});await target(quoteId);
 check(await rail.getAttribute('data-block-rail')===quoteId,'direct quote-border hits never fall through to a descendant cell text block');
 await decoration.evaluate(el=>el.style.pointerEvents='');
 for(let index=0;index<3;index++){
  await page.mouse.move(5,5);await quotedTable.locator('[data-block-id]').nth(index*2+1).hover();await page.waitForTimeout(220);
  const button=rows.nth(index),box=await button.boundingBox(),point={x:box.x+box.width*.75,y:box.y+box.height*.75};await page.mouse.move(point.x,point.y);await page.waitForTimeout(150);
  check(await page.evaluate(({x,y,id})=>document.elementFromPoint(x,y)?.closest('[data-table-axis=row]')?.dataset.tableOwner===id,{...point,id:tableId}),'visible row '+index+' is hit above overlapping quote decoration');
  await page.mouse.click(point.x,point.y);await panel.locator('[data-grid-toolbar]').waitFor();await frames();
  check(await surface.getAttribute('data-grid-axis')==='row'&&await surface.locator('[data-cell-selected]').count()===2,'overlapping quoted row '+index+' remains clickable');await page.keyboard.press('Escape');await frames();
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table handle hits passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
