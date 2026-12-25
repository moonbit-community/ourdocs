import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),cells=surface.locator('[data-table-cell]'),toolbar=panel.locator('[data-grid-toolbar]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function clear(){await page.keyboard.press('Escape');await toolbar.waitFor({state:'hidden'});await frames();}
async function state(mode,count,rows,columns){
 await page.waitForFunction(({mode,count})=>{const surface=document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');return surface.dataset.gridAxis===mode&&surface.querySelectorAll('[data-cell-selected]').length===count;},{mode,count});
 const toolbarStyle=await toolbar.evaluate(element=>{
  const reference=document.createElement('div');reference.className='editor-selection-toolbar';element.parentElement.append(reference);
  const properties=['alignItems','backgroundColor','borderRadius','boxShadow','gap','padding'];
  const actual=getComputedStyle(element),expected=getComputedStyle(reference);
  const matches=properties.every(property=>actual[property]===expected[property]);reference.remove();return matches;
 });
 check(toolbarStyle,'table selection toolbar shares the text selection toolbar surface styles');
 const active = await surface.locator('[data-table-axis][aria-pressed=true]').evaluateAll(nodes =>
   nodes.map(el => ({
     axis: el.dataset.tableAxis,
     index: Number(el.getAttribute('aria-label')?.match(/\d+$/)?.[0]),
   }))
 );
 check(active.filter(v=>v.axis==='row').map(v=>v.index).join(',')===rows.join(',')&&active.filter(v=>v.axis==='column').map(v=>v.index).join(',')===columns.join(','),'coverage '+mode+' highlights the same row and column selectors as direct selection');
 check((await surface.locator('[data-table-axis=table]').getAttribute('aria-pressed')==='true')===(mode==='table'),'whole-table selector follows effective coverage');
 check(await toolbar.locator('[data-block-drag]').count()===(mode==='table'?1:0)&&await toolbar.locator('[data-grid-drag]').count()===(mode==='column'||mode==='row'?1:0),'coverage '+mode+' exposes its matching drag action');
}
async function rectangle(first,last,mode,count,rows,columns){await cells.nth(first).hover();await cells.nth(first).locator('[data-table-cell-select]').click();await cells.nth(last).locator('p').click({modifiers:['Shift']});await state(mode,count,rows,columns);}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await cells.nth(8).waitFor();await frames();
 await rectangle(0,6,'column',3,[],[1]);await clear();
 await rectangle(0,2,'row',3,[1],[]);await clear();
 await rectangle(0,8,'table',9,[1,2,3],[1,2,3]);
 await toolbar.locator('[data-grid-action=more]').click();await panel.locator('[data-menu-item=table-header-row]').waitFor();check(await panel.locator('[data-menu-item=clear]').count()===1 && await panel.locator('[data-menu-item=insert-before]').count()===0,'rectangular selection of every cell uses the whole-table selection menu');await page.keyboard.press('Escape');
 await cells.nth(4).locator('p').click({modifiers:['Shift']});await state('cells',4,[],[]);await clear();
 await rectangle(8,0,'table',9,[1,2,3],[1,2,3]);await clear();
 for(const axis of ['row','column']){
  await cells.nth(4).hover();await page.waitForTimeout(180);const selectors=surface.locator('[data-table-axis='+axis+']');await surface.locator('[data-table-axis=column]').last().hover();await page.waitForTimeout(180);await selectors.first().click({position:axis==='row'?{x:4,y:36}:{x:50,y:10}});await selectors.last().click({modifiers:['Shift']});await state('table',9,[1,2,3],[1,2,3]);await selectors.nth(1).click({modifiers:['Shift']});await state(axis,6,axis==='row'?[1,2]:[],axis==='column'?[1,2]:[]);await clear();
 }
 await cells.first().hover();const start=await cells.first().locator('[data-table-cell-select]').boundingBox(),last=await cells.last().boundingBox(),middle=await cells.nth(4).boundingBox();await page.mouse.move(start.x+6,start.y+6);await page.mouse.down();await page.mouse.move(last.x+last.width*.75,last.y+last.height*.75,{steps:6});await state('table',9,[1,2,3],[1,2,3]);await page.mouse.move(middle.x+middle.width*.25,middle.y+middle.height*.25,{steps:4});await state('cells',4,[],[]);await page.mouse.up();
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table selection kinds passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
