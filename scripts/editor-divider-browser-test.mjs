import assert from 'node:assert/strict';
import { chromium, webkit } from 'playwright';
import { mkdir, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { chooseBlockType } from './editor-test-actions.mjs';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await ({chromium,webkit}[engine]).launch({headless:true,...(engine==='chromium'&&process.env.PLAYWRIGHT_CHANNEL?{channel:process.env.PLAYWRIGHT_CHANNEL}:{})});
const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(fallback)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),divider=panel.locator('[data-block-atomic="divider"]');
const output=resolve('.preview/editor-divider-'+engine+(fallback?'-fallback':''));await mkdir(output,{recursive:true});
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
async function select(anchor,focus=anchor){await surface.evaluate((el,{anchor,focus})=>{el.focus({preventScroll:true});document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor,focus,start:0,end:0,text:''}));},{anchor,focus});await frames();}
async function converge(){await page.waitForFunction(()=>{const entries=[...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()];return entries.length===2&&JSON.stringify(entries[0].state.leaves)===JSON.stringify(entries[1].state.leaves);});await frames();}
async function reset(text){await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText(text);await page.waitForFunction(({id,text})=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id).state.text===text,{id:await surface.getAttribute('id'),text});await frames();}
async function expectDividers(count){await page.waitForFunction(({id,count})=>document.getElementById(id).querySelectorAll('[data-block-atomic]').length===count,{id:await surface.getAttribute('id'),count});await converge();}
async function paste(html){await surface.evaluate((el,html)=>{const clipboardData=new DataTransfer();clipboardData.setData('text/html',html);clipboardData.setData('text/plain','before\n---\nafter');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData,bubbles:true,cancelable:true}));},html);await frames();if(await panel.locator('[data-paste-options]').count()){await page.keyboard.press('Escape');await frames();}}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();
 await reset('/divider');await panel.locator('[data-command-id="divider"]').click();await expectDividers(1);
 let current=await state();check(current.leaves.length===2&&current.leaves[0].is_atom&&!current.leaves[1].is_atom,'slash command creates an atomic divider followed by prose');
 check(current.focus===2,'insertion focuses the following paragraph');
 const emptyFollower=current.leaves[1].id,initialLeaves=JSON.stringify(current.leaves);
 await page.keyboard.press('Backspace');await frames();await converge();current=await state();
 check(current.leaves.length===1&&current.leaves[0].is_atom&&current.leaves[0].id!==emptyFollower,'Backspace removes an empty following paragraph while preserving the divider');
 check(current.anchor===0&&current.focus===1&&await divider.getAttribute('data-block-selected')!==null,'the same Backspace selects the surviving divider');
 await page.keyboard.press('Backspace');await expectDividers(0);check((await state()).leaves[0].text==='','second Backspace deletes the selected divider');
 await page.keyboard.press('ControlOrMeta+z');await expectDividers(1);check((await state()).leaves.length===1,'undo restores the divider before restoring the removed empty follower');
 await page.keyboard.press('ControlOrMeta+z');await converge();check(JSON.stringify((await state()).leaves)===initialLeaves,'a second undo restores the same empty paragraph identity');

 check(await divider.getAttribute('role')==='separator'&&await divider.locator('hr').count()===1,'divider uses horizontal-rule semantics');
 check(await divider.textContent()==='','divider has no text or placeholder DOM characters');
 await page.keyboard.insertText('after 中文😀');await converge();check((await state()).leaves[1].text==='after 中文😀','typing after insertion does not alter the divider');
 await divider.click();await frames();current=await state();check(current.anchor===0&&current.focus===1,'click selects exactly the atomic block');
 check(await divider.getAttribute('data-block-selected')!==null,'atomic selection has a visible block treatment');
 check(await panel.locator('[data-blocks-caret]').evaluate(el=>el.hidden),'divider selection has no text caret');
 const copied=await surface.evaluate(el=>{const clipboardData=new DataTransfer();el.dispatchEvent(new ClipboardEvent('copy',{clipboardData,bubbles:true,cancelable:true}));return {text:clipboardData.getData('text/plain'),html:clipboardData.getData('text/html'),internal:clipboardData.getData('application/x-ourdocs-fragment+json')};});
 check(copied.text==='---'&&copied.html.includes('<hr>')&&copied.internal.includes('Divider'),'copy exports exact native divider structure and useful plain text');
 await page.keyboard.press('Backspace');await expectDividers(0);check((await state()).leaves.length===1&&(await state()).text==='after 中文😀','Backspace removes only the selected divider');
 await page.keyboard.press('ControlOrMeta+z');await expectDividers(1);check((await state()).leaves[1].text==='after 中文😀','undo restores divider with neighboring text intact');
 await select((await state()).leaves[1].start);await page.keyboard.press('Backspace');await frames();
 check(await divider.count()===1&&(await state()).anchor===0&&(await state()).focus===1,'first boundary Backspace selects the divider without deleting it');
 await page.keyboard.press('Backspace');await expectDividers(0);check((await state()).leaves[0].text==='after 中文😀','second boundary Backspace deletes only the selected divider');
 await page.keyboard.press('ControlOrMeta+z');await expectDividers(1);
 await divider.click();await page.keyboard.press('Enter');await expectDividers(1);current=await state();check(current.leaves.length===3&&current.focus===2,'Enter on a divider inserts and focuses a following paragraph');
 await page.keyboard.insertText('middle');await converge();check((await state()).leaves[1].text==='middle','new paragraph receives input');
 await chooseBlockType(panel,'divider');await expectDividers(2);check((await state()).leaves[1].text==='middle','block-menu insertion retains populated paragraph');
 await reset('---');await page.keyboard.press('Enter');await expectDividers(1);check((await state()).leaves.length===2,'typed Markdown shortcut creates a divider and following prose');
 await reset('');await paste('<p>before</p><hr><p>after</p>');await expectDividers(1);current=await state();check(current.leaves.map(l=>l.is_atom?'divider':l.text).join('|')==='before|divider|after','HTML paste keeps divider between its surrounding paragraphs');
 await select(0,current.leaves[1].start);
 const boundaryCopy=await surface.evaluate(el=>{const clipboardData=new DataTransfer();el.dispatchEvent(new ClipboardEvent('copy',{clipboardData,bubbles:true,cancelable:true}));return {text:clipboardData.getData('text/plain'),html:clipboardData.getData('text/html')};});
 check(boundaryCopy.text==='before'&&!boundaryCopy.html.includes('<hr>'),'clipboard selection ending before a divider does not include it');
 await surface.evaluate(el=>{const clipboardData=new DataTransfer();el.dispatchEvent(new ClipboardEvent('cut',{clipboardData,bubbles:true,cancelable:true}));});await expectDividers(1);check((await state()).leaves.some(leaf=>leaf.is_atom),'cut ending at the divider edge preserves the unselected rule');
 await page.keyboard.press('ControlOrMeta+z');await expectDividers(1);current=await state();

 await divider.click();await page.locator('[data-editor-panel="editor.right"] .blocks-surface').focus();await frames();check(await divider.getAttribute('data-block-selected')===null,'switching editors retires the prior atomic outline');
 await divider.click();await page.keyboard.press('ArrowRight');await frames();check((await state()).anchor===current.leaves[2].start&&(await state()).focus===current.leaves[2].start,'ArrowRight leaves a selected divider for following text');
 await page.keyboard.press('ArrowLeft');await frames();check((await state()).anchor===7&&(await state()).focus===8,'ArrowLeft selects the preceding atomic block');
 await page.keyboard.press('ArrowLeft');await frames();check((await state()).anchor===6&&(await state()).focus===6,'a second ArrowLeft leaves the divider for preceding text');
 await divider.click();await page.keyboard.press('ArrowDown');await frames();check((await state()).focus===current.leaves[2].start,'ArrowDown leaves the divider for following text');
 await divider.click();await page.keyboard.press('ArrowUp');await frames();check((await state()).focus===6,'ArrowUp leaves the divider for preceding text');
 await select(current.leaves[2].start);await page.keyboard.press('Backspace');await frames();check((await state()).anchor===current.leaves[1].start&&(await state()).focus===current.leaves[1].start+1,'boundary Backspace first selects the divider');await page.keyboard.press('Backspace');await expectDividers(0);check((await state()).leaves.map(l=>l.text).join('|')==='before|after','Backspace at the following paragraph removes the divider without merging text');
 await page.keyboard.press('ControlOrMeta+z');await expectDividers(1);current=await state();await select(current.leaves[0].text.length);await page.keyboard.press('Delete');await expectDividers(0);check((await state()).leaves.map(l=>l.text).join('|')==='before|after','Delete at preceding text removes only the divider');
 await page.keyboard.press('ControlOrMeta+z');await expectDividers(1);current=await state();await select(current.leaves[0].text.length);await page.keyboard.press('ArrowRight');await frames();current=await state();check(current.anchor===7&&current.focus===8,'horizontal navigation selects the divider atomically');
 await page.keyboard.insertText('replacement');await expectDividers(0);check((await state()).leaves.some(l=>l.text==='replacement'),'typing replaces a selected divider with prose');
 await reset('');await paste('<p>before</p><hr><p>after</p>');await expectDividers(1);
 const dividerId=await divider.getAttribute('data-block-id');await divider.hover();await panel.locator(`[data-block-rail=${JSON.stringify(dividerId)}] [data-drag-handle]`).click();await panel.locator('[data-command-id="duplicate"]').click();await expectDividers(2);check(await divider.count()===2,'block menu duplicates the divider with a fresh identity');
 await select(7,8);await page.keyboard.press('Alt+Shift+ArrowUp');await converge();check((await state()).leaves[0].is_atom,'keyboard sorting moves an atomic divider');
 const movedId=(await state()).leaves[0].id;const targetLeaf=(await state()).leaves.at(-1);
 await select(targetLeaf.start);await page.mouse.move(5,5);await panel.locator('[data-block-rail]').waitFor({state:'detached'});await surface.locator(`[data-block-id=${JSON.stringify(movedId)}]`).hover();
 await page.waitForFunction(id=>document.querySelector('[data-editor-panel="editor.left"] [data-block-rail]')?.dataset.blockRail===id,movedId);
 const handle=await panel.locator(`[data-block-rail=${JSON.stringify(movedId)}] [data-drag-handle]`).boundingBox();const target=await surface.locator(`[data-block-id=${JSON.stringify(targetLeaf.id)}]`).boundingBox();
 await page.mouse.move(handle.x+handle.width/2,handle.y+handle.height/2);await page.mouse.down();await page.mouse.move(target.x+Math.min(target.width/2,70),target.y+target.height-2,{steps:12});await page.locator('.editor-drop-indicator').waitFor();await frames();
 check(await page.locator('.editor-drag-preview hr').count()===1,'divider drag preview uses a horizontal rule');await page.mouse.up();await converge();check((await state()).leaves.at(-1).id===movedId,'pointer drop retains divider identity and moves it after text');
 await panel.getByRole('button',{name:'Make read-only',exact:true}).click();await page.waitForFunction(id=>document.getElementById(id).getAttribute('aria-readonly')==='true',await surface.getAttribute('id'));await divider.first().click();await frames();const readonly=(await state()).text;await page.keyboard.press('Backspace');await frames();check((await state()).text===readonly,'read-only permits divider selection without deletion');
 await panel.getByRole('button',{name:'Enable editing',exact:true}).click();await page.getByRole('button',{name:'中文',exact:true}).click();await frames();await divider.first().hover();await panel.getByRole('button',{name:'块操作',exact:true}).click();check(await panel.locator('[data-command-menu] > .ui-menu-heading').textContent().then(x=>x.includes('分割线')),'divider menu follows the locale catalog');await page.keyboard.press('Escape');await page.getByRole('button',{name:'English',exact:true}).click();await frames();
 await page.screenshot({path:resolve(output,'desktop.png'),fullPage:true});await page.setViewportSize({width:390,height:844});await frames();check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'divider fits a narrow viewport');await page.screenshot({path:resolve(output,'narrow.png'),fullPage:true});

 await page.setViewportSize({width:1440,height:1000});
 await reset('');
 await paste('<p>Before 中文😀</p><hr><table><tr><td>First cell</td><td>Second cell</td></tr></table>');
 await expectDividers(1);
 const paragraphEnd = 'Before 中文😀'.length;
 await divider.click();
 await page.keyboard.press('Backspace');
 await expectDividers(0);
 current = await state();
 check(current.anchor === paragraphEnd && current.focus === paragraphEnd,
   'deleting the divider before a table lands at the end of the preceding paragraph');
 await page.keyboard.insertText(' ✓');
 await converge();
 current = await state();
 check(current.leaves[0].text === 'Before 中文😀 ✓' && current.leaves[1].text === 'First cell' &&
   current.leaves[2].text === 'Second cell', 'typing after divider removal continues prose and preserves the table');

 check(errors.length===0,'no uncaught browser errors: '+errors.join(', '));await writeFile(resolve(output,'result.json'),JSON.stringify({engine,fallback,assertions,errors},null,2));console.log('Divider acceptance passed ('+assertions+' assertions; '+engine+(fallback?', compatibility':'')+').');
}catch(error){console.error('Divider diagnostic',await state().catch(()=>null),errors);await page.screenshot({path:resolve(output,'failure.png'),fullPage:true});throw error;}finally{await browser.close();}
