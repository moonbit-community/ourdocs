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
 for(const command of ['heading1','heading2','heading3','heading4']){
  await surface.click();await chooseBlockType(panel,'paragraph');await surface.focus();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('Before\nKeep 中文😀');await frames();
  await page.keyboard.press('ControlOrMeta+End');await chooseBlockType(panel,command);await frames();
  const original=await state(),leaf=original.leaves.at(-1);
  await surface.evaluate((el,start)=>{el.focus();document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor:start,focus:start,start:0,end:0,text:''}));},leaf.start);
  await page.keyboard.press('Backspace');await frames();const converted=await state();
  check(converted.leaves.length===original.leaves.length&&converted.leaves.at(-1).id===leaf.id,'first Backspace preserves '+command+' block identity');
  check(converted.leaves.at(-1).text==='Keep 中文😀'&&converted.leaves.at(-1).language===''&&await surface.locator(`[data-block-id="${leaf.id}"]`).evaluate(el=>el.tagName)==='P','first Backspace converts '+command+' to prose without deleting source');
  await page.keyboard.press('Backspace');await frames();check((await state()).leaves.length===original.leaves.length-1,'second Backspace joins the ordinary paragraph');
  await page.keyboard.press('ControlOrMeta+z');await frames();check((await state()).leaves.at(-1).id===leaf.id,'undo restores paragraph identity');
  await page.keyboard.press('ControlOrMeta+z');await frames();check(await surface.locator(`[data-block-id=${JSON.stringify(leaf.id)}]`).evaluate((el,command)=>el.tagName.toLowerCase()===command.replace('heading','h'),command),'undo restores '+command+' type');
 }
 await surface.focus();
 await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(element => {
  const clipboardData = new DataTransfer();
  clipboardData.setData('text/html', '<p>Before</p><p><br></p><h2>Keep this heading</h2><p><br></p><p>After</p>');
  element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
 });
 const heading = surface.locator('h2[data-block-id]').filter({ hasText: 'Keep this heading' });
 await heading.waitFor();
 const original = await state();
 const headingId = await heading.getAttribute('data-block-id');
 const headingIndex = original.leaves.findIndex(leaf => leaf.id === headingId);
 const emptyBefore = original.leaves[headingIndex - 1];
 const emptyAfter = original.leaves[headingIndex + 1];
 check(emptyBefore.text === '' && emptyAfter.text === '', 'empty paragraphs surround the heading');
 const blockIds = state => state.leaves.map(leaf => leaf.id);
 await heading.click();
 await page.keyboard.press('Home');
 await page.keyboard.press('Backspace');
 await frames();
 const beforeRemoved = await state();
 assert.deepEqual(blockIds(beforeRemoved), blockIds(original).filter(id => id !== emptyBefore.id));
 check(beforeRemoved.anchor === beforeRemoved.focus && beforeRemoved.focus === beforeRemoved.leaves[headingIndex - 1].start && await heading.count() === 1,
  'Backspace removes the preceding blank and leaves the caret at the formatted heading start');
 await page.keyboard.press('End');
 await page.keyboard.press('ArrowRight');
 await page.keyboard.press('Backspace');
 await frames();
 const afterRemoved = await state();
 const keptHeading = afterRemoved.leaves[headingIndex - 1];
 assert.deepEqual(blockIds(afterRemoved), blockIds(beforeRemoved).filter(id => id !== emptyAfter.id));
 check(afterRemoved.anchor === afterRemoved.focus && afterRemoved.focus === keptHeading.start + keptHeading.text.length && await heading.count() === 1,
  'Backspace in a following empty paragraph removes it and returns to the heading end');
 await page.keyboard.press('ControlOrMeta+z');
 await page.keyboard.press('ControlOrMeta+z');
 await frames();
 assert.deepEqual(blockIds(await state()), blockIds(original));

 await surface.focus();
 await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(element => {
  const clipboardData = new DataTransfer();
  clipboardData.setData('text/html', '<p>Before list</p><p><br></p><ul><li><strong>Keep this item</strong></li></ul>');
  element.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
 });
 const item = surface.locator('li [data-block-id]').filter({ hasText: 'Keep this item' });
 await item.waitFor();
 const listBefore = await state();
 const itemId = await item.getAttribute('data-block-id');
 const itemStart = listBefore.leaves.find(leaf => leaf.id === itemId).start;
 await item.click();
 await page.keyboard.press('Home');
 await page.keyboard.press('Backspace');
 await frames();
 assert.deepEqual(blockIds(await state()), blockIds(listBefore));
 const exitedItem = surface.locator('p[data-block-id=' + JSON.stringify(itemId) + ']');
 check(await exitedItem.locator('strong').textContent() === 'Keep this item' && (await state()).focus === itemStart,
  'Backspace exits the list before deleting the blank above and keeps the caret and inline formatting');
 await page.keyboard.press('ControlOrMeta+z');
 await item.waitFor();
 assert.deepEqual(blockIds(await state()), blockIds(listBefore));

 await surface.focus();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('Keep code');
 await chooseBlockType(panel,'code-block');await frames();
 const code=surface.locator('.blocks-code-block'),selected=surface.locator('.blocks-code-container[data-block-selected]');
 await page.keyboard.press('Home');await page.keyboard.press('Backspace');await frames();
 check(await code.textContent()==='Keep code'&&(await state()).focus===0,'Backspace at the beginning preserves a populated first code block');
 await page.keyboard.press('ControlOrMeta+a');await page.keyboard.press('Backspace');await frames();
 check(await code.textContent()==='','deleting source leaves an editable empty code block');
 await page.keyboard.press('Backspace');await selected.waitFor();
 check(await code.count()===1,'the first Backspace selects empty code');
 await page.keyboard.press('Escape');await selected.waitFor({state:'hidden'});
 await page.keyboard.press('Backspace');await selected.waitFor();
 await page.keyboard.press('Backspace');await code.waitFor({state:'detached'});
 await page.keyboard.press('ControlOrMeta+z');await code.waitFor();
 check(await code.textContent()===''&&await selected.count()===0,'one undo restores the empty code block');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Block-start Backspace passed (${assertions} assertions${process.env.OURDOCS_EDITOR_POLYFILL==='1'?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
