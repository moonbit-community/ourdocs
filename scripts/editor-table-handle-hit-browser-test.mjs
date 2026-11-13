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
  for(const axis of ['column','row']){
   const selector=axis==='column'?controls.locator('[data-table-axis=column]').first():controls.locator('[data-table-axis=row]').last();const box=await selector.boundingBox();const point={x:box.x+Math.min(40,box.width/2),y:box.y+box.height*.75};
   await page.mouse.move(point.x,point.y);await target(id);
   check(await page.evaluate(({x,y,id})=>document.elementFromPoint(x,y)?.closest('[data-table-axis]')?.dataset.tableOwner===id,{...point,id}),axis+' hover hits the actual selector for its own table');
   check(await rail.getAttribute('data-block-rail')===id,axis+' selector hover activates its table block handle');
  }
  const corner=await controls.locator('[data-table-handle-zone=corner]').boundingBox();await page.mouse.move(corner.x+corner.width/2,corner.y+corner.height/2);await target(id);check(await handle.getAttribute('data-block-type')==='table','corner hover activates the table block handle');
 }
 const table=surface.locator(':scope > [data-table-id]'),id=await table.getAttribute('data-table-id'),column=table.locator(':scope > [data-table-axis-controls] > [data-table-axis=column]').first();
 const box=await column.boundingBox(),probe=surface.locator(':scope > p').first(),probeId=await probe.getAttribute('data-block-id'),point={x:box.x+box.width*.75,y:box.y+box.height/2};
 // Overlapping content must own its real browser hit, even if a table zone's
 // unclipped rectangle contains those same screen coordinates.
 const original=await probe.evaluate((el,{x,y})=>{const original=el.style.cssText;el.style.cssText='position:fixed;left:'+(x-30)+'px;top:'+(y-10)+'px;width:60px;height:20px;z-index:200;background:white;margin:0';return original;},point);
 await page.mouse.move(5,5);await page.mouse.move(point.x,point.y);await page.waitForTimeout(160);
 check(await page.evaluate(({x,y,id})=>document.elementFromPoint(x,y)?.closest('[data-block-id]')?.dataset.blockId===id,{...point,id:probeId}),'covered table gutter actually hits overlaid document content');
 check(await rail.getAttribute('data-block-rail')===probeId,'covered table zones do not override the actual content hit');
 await probe.evaluate((el,original)=>el.style.cssText=original,original);await frames();
 await column.hover();await target(id);check(await rail.getAttribute('data-block-rail')===id,'uncovered column selector still activates its own table');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table handle hits passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
