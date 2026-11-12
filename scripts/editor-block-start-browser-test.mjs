import assert from 'node:assert/strict';
import {chromium} from 'playwright';
import {chooseBlockType} from './editor-test-actions.mjs';
const browser=await chromium.launch({headless:true});
const context=await browser.newContext();
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
const frames=()=>page.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();
 for(const command of ['heading1','heading2','heading3','code-block']){
  await surface.click();await chooseBlockType(panel,'paragraph');await surface.focus();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('Before\nKeep 中文😀');await frames();
  await page.keyboard.press('ControlOrMeta+End');await chooseBlockType(panel,command);await frames();
  const original=await state(),leaf=original.leaves.at(-1);
  await surface.evaluate((el,start)=>{el.focus();document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor:start,focus:start,start:0,end:0,text:''}));},leaf.start);
  await page.keyboard.press('Backspace');await frames();const converted=await state();
  check(converted.leaves.length===original.leaves.length&&converted.leaves.at(-1).id===leaf.id,'first Backspace preserves '+command+' block identity');
  check(converted.leaves.at(-1).text==='Keep 中文😀'&&converted.leaves.at(-1).language===''&&await surface.locator(`[data-block-id="${leaf.id}"]`).evaluate(el=>el.tagName)==='P','first Backspace converts '+command+' to prose without deleting source');
  await page.keyboard.press('Backspace');await frames();check((await state()).leaves.length===original.leaves.length-1,'second Backspace joins the ordinary paragraph');
  await page.keyboard.press('ControlOrMeta+z');await frames();check((await state()).leaves.at(-1).id===leaf.id,'undo restores paragraph identity');
  await page.keyboard.press('ControlOrMeta+z');await frames();check(await surface.locator(`[data-block-id=${JSON.stringify(leaf.id)}]`).evaluate((el,command)=>command==='code-block'?el.matches('.blocks-code-block'):el.tagName.toLowerCase()===command.replace('heading','h'),command),'undo restores '+command+' type');
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Block-start Backspace passed (${assertions} assertions${process.env.OURDOCS_EDITOR_POLYFILL==='1'?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
