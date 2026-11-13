import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {hoverTableControls} from './editor-test-actions.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),errors=[];page.on('pageerror',error=>errors.push(error.message));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
async function layout(){return surface.evaluate(el=>({height:el.getBoundingClientRect().height,scrollHeight:el.scrollHeight,top:el.getBoundingClientRect().top,scroll:scrollY,trailing:el.querySelector('[data-trailing-area]').getBoundingClientRect().height,blocks:[...el.children].filter(el=>el.matches('p,[data-table-id]')).map(el=>({id:el.dataset.blockId||el.dataset.tableId,height:el.getBoundingClientRect().height}))}));}
try{
 for(const before of [true,false]){
  await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await surface.locator('[data-table-id]').waitFor();await surface.evaluate(el=>el.style.minHeight='0');await frames();
  const original=await layout();await hoverTableControls(surface.locator('[data-table-id]'));await panel.locator('[data-drag-handle][data-block-type=table]').click();await panel.locator('[data-command-menu]').waitFor();await frames();
  const opened=await layout();check(Math.abs(original.height-opened.height)<1&&original.trailing===opened.trailing,'opening block actions changes no document layout');
  const action=panel.locator('[data-command-id='+(before?'insert-before':'insert')+']');await action.hover();await panel.locator('[data-menu-depth="1"]').waitFor();await frames();
  const expanded=await layout();check(Math.abs(original.height-expanded.height)<1&&original.trailing===expanded.trailing,'expanding insertion submenu changes no document layout');
  await action.click();await panel.locator('[data-command-menu]').waitFor({state:'hidden'});await frames();const inserted=await layout();
  check(inserted.blocks.length===original.blocks.length+1,'default insertion adds exactly one paragraph');check(inserted.trailing===72,'inserting a block preserves the complete trailing writing area');
  await page.keyboard.insertText('Inserted '+(before?'above':'below'));await frames();
  const typed=await layout();check(Math.abs(typed.height-inserted.height)<1,'typing into the inserted empty paragraph does not resize the document');
  const order=await surface.evaluate(el=>[...el.children].filter(el=>el.matches('p,[data-table-id]')).map(el=>({table:el.hasAttribute('data-table-id'),text:el.textContent})));
  const at=order.findIndex(block=>block.text==='Inserted '+(before?'above':'below')),tableAt=order.findIndex(block=>block.table);check(before?at<tableAt:at>tableAt,'the inserted block and caret stay on the requested table side');
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Insertion layout passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
