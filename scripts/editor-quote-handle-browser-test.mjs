import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {mkdir} from 'node:fs/promises';
import {resolve} from 'node:path';
import {chooseBlockType} from './editor-test-actions.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_ANCHOR_FALLBACK==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000}});
if(fallback)await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const output=resolve(`.preview/editor-quote-handle-${engine}${fallback?'-fallback':''}`);await mkdir(output,{recursive:true});
async function select(index){await surface.evaluate((el,index)=>{el.focus({preventScroll:true});const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id),at=entry.state.leaves[index].start;entry.callback(JSON.stringify({kind:'select',anchor:at,focus:at,start:0,end:0,text:''}));},index);await frames();}
async function geometry(index){const id=await surface.locator('[data-block-id]').nth(index).getAttribute('data-block-id');await panel.locator(`[data-block-rail=${JSON.stringify(id)}]`).waitFor();await page.waitForTimeout(280);await frames();return panel.locator(`[data-block-rail=${JSON.stringify(id)}]`).evaluate((rail,id)=>{const block=[...document.querySelectorAll('[data-block-id]')].find(el=>el.dataset.blockId===id);return {rail:rail.getBoundingClientRect().toJSON(),block:block.getBoundingClientRect().toJSON(),quote:block.closest('blockquote').getBoundingClientRect().toJSON(),icon:rail.querySelector('[data-block-type]').dataset.blockType,anchors:[...block.closest('.blocks-surface').querySelectorAll('[data-block-id]')].map(el=>({id:el.dataset.blockId,style:el.getAttribute('style'),anchor:getComputedStyle(el).anchorName})),railStyle:rail.getAttribute('style'),top:getComputedStyle(rail).top,anchor:getComputedStyle(rail).positionAnchor};},id);}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('Before\nQuoted text\nAfter');await select(1);await chooseBlockType(panel,'quote');
 await page.keyboard.press('End');await page.keyboard.press('Enter');await page.keyboard.insertText('Second quoted line');await frames();
 for(const width of [1440,390]){
  await page.setViewportSize({width,height:1000});
  for(const index of [1,2]){
   await select(index);await page.mouse.move(5,5);await frames();const value=await geometry(index);
   check(value.rail.right<=value.quote.left-2&&Math.abs(value.rail.top-value.block.top)<1.1,'quoted handle stays outside its decoration and aligned to its own line: '+JSON.stringify(value));
   check(value.icon==='quote','quoted prose has the quote type icon');
   check(await panel.locator('.editor-rail-type').isVisible(),'type icons remain visible in the compact gutter');
   await surface.locator('[data-block-id]').nth(index).hover();await frames();const hovered=await geometry(index);check(Math.abs(hovered.rail.top-value.rail.top)<1.1&&Math.abs(hovered.rail.left-value.rail.left)<1.1,'hover and caret use the same quoted block anchor');
  }
  await page.screenshot({path:resolve(output,`quote-${width}.png`)});
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Quoted block handles passed (${assertions} assertions; ${engine}${fallback?'; fallback':''}). Evidence: ${output}`);
}finally{await context.close();await browser.close();}
