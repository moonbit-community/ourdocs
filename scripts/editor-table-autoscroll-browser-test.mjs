import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),table=surface.locator('[data-table-id]'),scroller=table.locator(':scope > .blocks-table-scroller'),cells=table.locator('[data-table-cell]');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
async function fixture(){
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<table>'+Array.from({length:35},(_,r)=>'<tr>'+Array.from({length:10},(_,c)=>'<td>'+r+':'+c+'</td>').join('')+'</tr>').join('')+'</table><p>After</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});await cells.nth(349).waitFor();await frames();
}
async function start(){await cells.first().hover();const box=await cells.first().locator('[data-table-cell-select]').boundingBox();await page.mouse.move(box.x+6,box.y+6);await page.mouse.down();await panel.locator('[data-grid-toolbar]').waitFor();}
async function stopped(){const before=await scroller.evaluate(el=>({x:el.scrollLeft,y:window.scrollY}));await page.waitForTimeout(180);const after=await scroller.evaluate(el=>({x:el.scrollLeft,y:window.scrollY}));check(Math.abs(before.x-after.x)<1&&Math.abs(before.y-after.y)<1,'ending a gesture stops continuous scrolling');}
try{
 await fixture();await start();let box=await scroller.boundingBox();const first=await cells.first().boundingBox();
 await page.mouse.move(box.x+box.width-3,first.y+first.height*.75,{steps:6});
 await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-table-scroller').scrollLeft>120);
 check(await surface.getAttribute('data-grid-focus-column')!==await cells.first().getAttribute('data-cell-column'),'horizontal edge scrolling continues expanding the selection endpoint');
 const before=await scroller.evaluate(el=>el.scrollLeft);await page.waitForTimeout(180);check(await scroller.evaluate(el=>el.scrollLeft)>before+50,'holding the pointer still at the edge keeps scrolling');
 await page.mouse.up();await stopped();await page.keyboard.press('Escape');
 await scroller.evaluate(el=>el.scrollLeft=0);await page.evaluate(()=>window.scrollTo(0,0));await frames();await start();box=await scroller.boundingBox();await page.mouse.move(box.x+box.width-3,first.y+first.height*.75,{steps:6});await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-table-scroller').scrollLeft>60);await page.keyboard.press('Escape');await page.mouse.move(box.x+box.width-2,first.y+first.height*.75);await stopped();await page.mouse.up();
 await scroller.evaluate(el=>el.scrollLeft=0);await page.evaluate(()=>window.scrollTo(0,0));await frames();await start();box=await scroller.boundingBox();
 await page.mouse.move(box.x+80,995,{steps:6});await page.waitForFunction(()=>window.scrollY>120);
 check(await surface.getAttribute('data-grid-focus-row')!==await cells.first().getAttribute('data-cell-row'),'page edge scrolling continues selecting rows below the viewport');
 await page.mouse.up();await stopped();await page.keyboard.press('Escape');
 await page.evaluate(()=>window.scrollTo(0,0));await scroller.evaluate(el=>el.scrollLeft=0);await frames();await start();await page.mouse.up();const fill=panel.locator('[data-grid-fill]');await fill.waitFor();const grip=await fill.boundingBox(),view=await scroller.boundingBox(),cell=await cells.first().boundingBox();
 await page.mouse.move(grip.x+grip.width/2,grip.y+grip.height/2);await page.mouse.down();await page.mouse.move(view.x+view.width-3,cell.y+cell.height*.75,{steps:6});await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-table-scroller').scrollLeft>120);
 check(await page.locator('.blocks-table-fill-preview').count()===1,'fill dragging shares the same edge-scroll loop');await page.keyboard.press('Escape');await page.mouse.up();await stopped();
 check(await cells.first().textContent()==='0:0'&&await cells.nth(1).textContent()==='0:1','cancelling a scrolled fill gesture keeps destination content intact');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table autoscroll passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
