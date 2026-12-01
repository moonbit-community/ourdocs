import {selectWholeTable,revealTableControls} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium, webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
page.setDefaultTimeout(15000);
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const block=id=>surface.locator('[data-table-id='+JSON.stringify(id)+']');
const columnSelectors=id=>block(id).locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] > [data-table-axis=column]');
const tableSelectors=id=>axes(id).locator('[data-table-axis]').or(columnSelectors(id));
const grid=id=>block(id).locator(':scope > .blocks-table-scroller > .blocks-table-grid > table');
const axes=id=>block(id).locator(':scope > [data-table-axis-controls]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function paste(html){await surface.evaluate((el,html)=>{const data=new DataTransfer();data.setData('text/html',html);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},html);await frames();}
async function converge(){await page.waitForFunction(()=>{const trees=[...document.querySelectorAll('.panel-footer pre')];return trees.length===2&&trees[0].textContent===trees[1].textContent;});}
async function drag(id,target,after){
 const tools=await selectWholeTable(block(id)),grip=tools.locator('[data-block-drag]');await grip.hover();const rect=await grip.boundingBox();
 await page.mouse.move(rect.x+rect.width/2,rect.y+rect.height/2);await page.mouse.down();const to=await target.boundingBox();
 await page.mouse.move(to.x+Math.min(40,to.width/2),after?to.y+to.height-2:to.y+2,{steps:8});await page.locator('.editor-drop-indicator').waitFor();await frames();
 const destination=await page.locator('.editor-drop-indicator').getAttribute('data-drop-target');
 await page.mouse.up();await frames();await converge();return destination;
}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await paste('<table><tr><th>Outer</th><th>Target</th></tr><tr><td>Left</td><td>Right</td></tr></table><table><tr><th>Inner</th><th>Second</th></tr><tr><td>Third</td><td>Last</td></tr></table><p>After tables</p>');
 const [outer,inner]=await surface.locator('[data-table-id]').evaluateAll(nodes=>nodes.map(node=>node.dataset.tableId));
 const target=grid(outer).locator('tbody > tr').first().locator(':scope > th').last().locator(':scope > .blocks-table-cell-content > p');
 const targetId=await target.getAttribute('data-block-id');check(await drag(inner,target,false)===targetId,'table drop targets a child block inside the destination cell');
 check(await block(inner).evaluate(el=>el.parentElement.closest('[data-table-id]')?.dataset.tableId)===outer,'dragging a complete table into a cell preserves a native nested table');
 check(await grid(outer).locator(':scope > colgroup > col').count()===2&&await axes(outer).locator('[data-table-axis=row]').count()===2,'outer axes exclude nested rows and columns');
 check(await axes(inner).locator('[data-table-axis=row]').count()===2,'nested table owns independent axis controls');
 const outerCell=grid(outer).locator(':scope > tbody > tr').last().locator(':scope > td').first();
 const opacity=locator=>locator.evaluateAll(nodes=>nodes.map(node=>Number(getComputedStyle(node).opacity)));
 await outerCell.hover();await page.waitForTimeout(260);
 check((await opacity(tableSelectors(outer))).every(value=>value===1),'outer cell hover reveals its own axes');
 await grid(inner).locator('[data-block-id]').last().hover();await page.waitForTimeout(30);await outerCell.hover();await page.waitForTimeout(180);
 check((await opacity(tableSelectors(outer))).every(value=>value===1),'returning to the active table cancels a pending nested hover');
 check((await opacity(tableSelectors(inner))).every(value=>value===0),'outer cell hover does not reveal nested table axes');
 // Insertion-dot pseudo-elements still fade under reduced motion. Wait for the
 // rendered state so a busy runner cannot sample the middle of that transition.
 await page.waitForFunction(id=>{
  const table=[...document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-id]')].find(node=>node.dataset.tableId===id);
  const points=table?.querySelectorAll(':scope > [data-table-axis-controls] > [data-table-insert]');
  return points?.length>0&&[...points].every(node=>getComputedStyle(node,'::before').opacity==='0');
 },inner);
 check(await axes(inner).locator('[data-table-insert]').evaluateAll(nodes=>nodes.every(node=>getComputedStyle(node,'::before').opacity==='0')),'outer hover does not reveal nested insertion points');
 await grid(inner).locator('[data-block-id]').last().hover();await page.waitForTimeout(260);
 check((await opacity(tableSelectors(inner))).every(value=>value===1),'inner hover reveals its own axes');
 check((await opacity(tableSelectors(outer))).every(value=>value===0),'inner hover does not reveal outer table axes');
 await outerCell.hover();await page.waitForTimeout(260);
 check((await opacity(tableSelectors(inner))).every(value=>value===0),'leaving a nested table hides its axes when hovering an outer cell');

 await grid(inner).locator('[data-block-id]').first().click();await page.keyboard.press('Home');await page.keyboard.press('Tab');
 await page.waitForFunction(id=>{const el=document.querySelector('[data-editor-panel="editor.left"] .blocks-surface'),entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id),leaf=entry.state.leaves.find(leaf=>leaf.text==='Second');return entry.state.focus===leaf.start;},inner);
 await page.keyboard.insertText('!');await page.waitForFunction(()=>[...document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]')].some(node=>node.textContent==='!Second'));await converge();
 check((await grid(inner).locator(':scope > tbody > tr').first().locator(':scope > th').last().textContent())==='!Second','Tab follows the inner cell order');
 await grid(outer).locator(':scope > tbody > tr').last().locator('[data-block-id]').first().hover();await page.waitForFunction(id=>[...document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-id]')].find(node=>node.dataset.tableId===id)?.hasAttribute('data-table-hover'),outer);await columnSelectors(outer).first().click();await panel.locator('[data-grid-toolbar]').waitFor();
 check(await surface.locator('[data-cell-selected]').count()===2,'outer column selection excludes inner cells');
 await page.keyboard.press('Escape');await grid(inner).locator('[data-block-id]').first().hover();await page.waitForFunction(id=>[...document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-id]')].find(node=>node.dataset.tableId===id)?.hasAttribute('data-table-hover'),inner);await columnSelectors(inner).first().click({position:{x:20,y:10}});await panel.locator('[data-grid-toolbar]').waitFor();
 check(await surface.locator('[data-cell-selected]').count()===2,'inner column selection does not select its parent cell');
 const innerIds=await surface.locator('[data-cell-selected]').evaluateAll(nodes=>nodes.map(node=>node.closest('[data-table-id]').dataset.tableId));
 check(innerIds.every(id=>id===inner),'selection paint stays in its structural table');
 await page.keyboard.press('Escape');const first=grid(inner).locator('[data-block-id]').first();await first.click();await page.keyboard.press('Home');await paste('<table><tr><td>Deep</td></tr></table>');await converge();
 check(await surface.locator('[data-table-id]').count()===3,'HTML paste into a cell supports another nested level');
 await page.keyboard.press('ControlOrMeta+z');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-id]').length===2);await converge();check(await surface.locator('[data-table-id]').count()===2,'nested table paste undoes in one step');
 await mkdir('.preview/nested-tables',{recursive:true});await page.screenshot({path:'.preview/nested-tables/'+engine+(process.env.OURDOCS_EDITOR_POLYFILL==='1'?'-fallback':'')+'.png',fullPage:true});
 await drag(inner,surface.locator(':scope > p').last(),false);check(await block(inner).evaluate(el=>el.parentElement.closest('[data-table-id]')===null),'the nested table can be dragged back into document scope');
 await page.keyboard.press('ControlOrMeta+z');await page.waitForFunction(({inner,outer})=>[...document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-id]')].find(node=>node.dataset.tableId===inner)?.parentElement.closest('[data-table-id]')?.dataset.tableId===outer,{inner,outer});await converge();check(await block(inner).evaluate(el=>el.parentElement.closest('[data-table-id]')?.dataset.tableId)===outer,'dragging out undoes with the complete nested content');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Nested tables passed ('+assertions+' assertions).');
}finally{await context.close();await browser.close();}
