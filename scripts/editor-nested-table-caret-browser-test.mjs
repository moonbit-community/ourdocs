import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {pngPixelSamples} from './image-test-fixtures.mjs';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),caret=panel.locator('[data-blocks-caret]');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const focused=()=>surface.evaluate(el=>{const state=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state;return state.leaves.find(leaf=>state.focus<=leaf.start+leaf.text.length)?.id;});
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<table><colgroup><col data-ourdocs-column-width="80"><col data-ourdocs-fill-column="true"></colgroup><tr><th>Outer</th><th>Heading</th></tr><tr><td>Neighbor</td><td><p>Before inner</p><table><colgroup><col data-ourdocs-column-width="80"><col data-ourdocs-fill-column="true"></colgroup><tr><td></td><td>Inner text</td></tr><tr><td></td><td></td></tr></table><p>After inner</p></td></tr></table><p>After outer</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 const outer=surface.locator(':scope > [data-table-id]'),inner=surface.locator('[data-table-id]').nth(1),cells=inner.locator('[data-table-cell]');await cells.last().waitFor();
 const original=await panel.locator('.panel-footer pre').textContent();
 for(let index=0;index<4;index++){
  const leaf=cells.nth(index).locator('[data-block-id]').first(),id=await leaf.getAttribute('data-block-id');
  await leaf.click({position:{x:5,y:12}});await frames();
  check(await focused()===id,'click enters nested cell '+index);
  const samples=pngPixelSamples(await caret.screenshot());
  check(samples.filter(pixel=>pixel.every((channel,c)=>Math.abs(channel-[36,91,219][c])<=2)).length>=2,'nested cell '+index+' paints a visible blue caret above its table: '+JSON.stringify(samples));
  const before=await leaf.textContent(),token='Cell'+index;await page.keyboard.insertText(token);await page.waitForFunction(({id,token})=>[...document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]')].find(node=>node.dataset.blockId===id)?.textContent.includes(token),{id,token});
  check((await leaf.textContent()).includes(token),'typing stays in nested cell '+index);
  await page.keyboard.press('ControlOrMeta+z');await page.waitForFunction(({id,text})=>[...document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]')].find(node=>node.dataset.blockId===id)?.textContent===text,{id,text:before});
 }
 await outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > table > tbody > tr').first().locator('[data-block-id]').first().hover();await page.waitForTimeout(220);await outer.locator(':scope > [data-table-axis-controls] > [data-table-axis=row]').last().click();await panel.locator('[data-grid-toolbar]').waitFor();
 await cells.last().locator('p').click();await frames();check(await panel.locator('[data-grid-toolbar]').count()===0,'clicking a nested cell dismisses the parent grid selection');
 check(pngPixelSamples(await caret.screenshot()).filter(pixel=>pixel[2]>200&&pixel[0]<60).length>=2,'nested caret remains visible after a parent grid selection');
 check(await panel.locator('.panel-footer pre').textContent()===original,'click and undo verification preserve all document contents');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Nested table caret passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
