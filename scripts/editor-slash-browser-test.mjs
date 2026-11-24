import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {chooseBlockType} from './editor-test-actions.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
if(process.env.OURDOCS_ANCHOR_FALLBACK==='1')await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),menu=panel.locator('[data-command-menu]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function quiet(){await page.waitForTimeout(150);check(await menu.count()===0,'existing slash text does not reopen a dismissed input session');}
async function reset(text=''){
  await surface.focus();
  await page.keyboard.press('ControlOrMeta+a');
  if(text)await page.keyboard.insertText(text);
  else await page.keyboard.press('Backspace');
  await frames();
}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await chooseBlockType(panel,'paragraph');await reset();
 await page.keyboard.type('/');await menu.waitFor();check(await menu.getByRole('option').count()>1,'typing a slash opens a new input session');
 await page.keyboard.type('h2');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-command-menu] [role=option]').length===1);check(await menu.getByRole('option').count()===1,'continued local input filters the active session');
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});await quiet();
 await page.keyboard.press('Home');await page.keyboard.press('End');await quiet();
 await page.keyboard.press('ArrowLeft');await page.keyboard.press('ArrowRight');await quiet();
 const text=surface.locator('[data-block-id]').first(),box=await text.boundingBox();await page.mouse.click(box.x+25,box.y+box.height/2);await quiet();
 await page.getByRole('heading',{name:'Blocks playground',exact:true}).click();await surface.focus();await page.keyboard.press('End');await quiet();
 await page.keyboard.type('x');await quiet();check((await state()).text==='/h2x','typing after dismissal edits the literal prefix without reopening');
 await page.keyboard.press('ControlOrMeta+z');await frames();await quiet();
 await reset('/h');await menu.waitFor();await page.keyboard.press('Backspace');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-command-menu] [role=option]').length>1);check(await menu.getByRole('option').count()>1,'deleting query characters keeps the active input session');
 await page.keyboard.press('ArrowLeft');await quiet();await page.keyboard.press('ArrowRight');await quiet();
 await reset();await surface.evaluate(el=>{const transfer=new DataTransfer();transfer.setData('text/plain','/h2');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:transfer,bubbles:true,cancelable:true}));});await quiet();
 await page.keyboard.press('Home');await page.keyboard.press('End');await quiet();
 await reset('/h2');await menu.waitFor();await page.keyboard.press('Enter');await menu.waitFor({state:'hidden'});await surface.locator('h2').waitFor();check((await state()).text==='','a new slash input session still executes its selected command');
 await page.keyboard.press('ControlOrMeta+z');await frames();await quiet();check((await state()).text==='/h2','undo restores the literal trigger without activating it');
 await page.keyboard.press('ControlOrMeta+Shift+z');await frames();await surface.locator('h2').waitFor();
 await page.keyboard.type('/h');await menu.waitFor();await page.keyboard.type(' ');await menu.waitFor({state:'hidden'});check((await state()).text==='/h ','space terminates a slash input session without deleting literal text');

 const form=panel.locator('[data-link-dialog]');
 const peer=page.locator('[data-editor-panel="editor.right"] .blocks-surface');
 async function editPeer(start,end,text){
   await peer.evaluate((element,{start,end,text})=>{
     const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
     entry.callback(JSON.stringify({kind:'text',start,end,text,anchor:start,focus:start}));
   },{start,end,text});
 }
 await reset('https:');
 await page.keyboard.type('//example.com/path');await quiet();
 await reset('参考😀 ');
 await page.keyboard.type('/');await menu.waitFor();
 check((await menu.getByRole('option').allTextContents()).join(',')==='Insert link,Inline code','a mid-paragraph slash shows only available inline commands');
 await page.keyboard.type('link');await page.keyboard.press('Enter');
 await form.getByLabel('Link address',{exact:true}).waitFor();
 await page.keyboard.press('Escape');await form.waitFor({state:'hidden'});
 check((await state()).text==='参考😀 /link','cancelling preserves the trigger and original text');
 await reset('参考😀 ');
 await page.keyboard.type('/link');await menu.getByRole('option',{name:'Insert link'}).click();
 await editPeer(0,0,'Peer ');
 await surface.getByText('Peer 参考😀 /link',{exact:true}).waitFor();
 await form.getByLabel('Display text').fill('说明');
 await form.getByLabel('Link address',{exact:true}).fill('https://example.com/docs');
 await form.getByRole('button',{name:'Apply link'}).click();
 const link=surface.locator('a[href="https://example.com/docs"]');
 await link.waitFor();
 check(await link.textContent()==='说明'&&(await state()).text==='Peer 参考😀 说明','link insertion follows its captured target through a peer edit');
 await page.keyboard.press('ControlOrMeta+z');await link.waitFor({state:'detached'});
 check((await state()).text==='Peer 参考😀 /link','one undo restores the command text and preserves the peer edit');
 await page.keyboard.press('ControlOrMeta+Shift+z');await link.waitFor();
 await page.keyboard.insertText(' extra');await frames();
 check(await link.textContent()==='说明'&&(await state()).text.endsWith('说明 extra'),'following text is outside the link');

 await reset('Code ');
 await page.keyboard.type('/inline');await menu.getByRole('option',{name:'Inline code'}).click();
 const codeField=form.getByRole('textbox',{name:'Code',exact:true});
 await codeField.fill('sum(1, 2)');
 await codeField.dispatchEvent('keydown',{key:'Enter',isComposing:true});
 check(await codeField.isVisible(),'IME confirmation does not apply the inline code form');
 await codeField.press('Enter');await surface.locator('code').getByText('sum(1, 2)',{exact:true}).waitFor();
 await page.keyboard.insertText(' next');await frames();
 check(await surface.locator('code').textContent()==='sum(1, 2)'&&(await state()).text==='Code sum(1, 2) next','typing after inserted code returns to prose');
 await page.keyboard.press('ControlOrMeta+z');await frames();
 await page.keyboard.press('ControlOrMeta+z');await surface.locator('code').waitFor({state:'detached'});
 check((await state()).text==='Code /inline','inline code and its trigger replacement share one undo action');

 await reset('A ');
 await page.keyboard.press('ControlOrMeta+k');
 await form.getByLabel('Link address',{exact:true}).fill('https://example.com');
 await form.getByRole('button',{name:'Apply link'}).click();
 check(await surface.locator('a[href="https://example.com"]').textContent()==='https://example.com','caret shortcut uses the URL when display text is empty');

 await reset('Selected');
 await page.keyboard.press('Home');
 await page.keyboard.press('Shift+End');
 await page.keyboard.press('ControlOrMeta+k');
 check(await form.getByLabel('Display text').inputValue()==='Selected','the link form starts with the selected text as its label');
 await page.keyboard.press('Escape');await form.waitFor({state:'hidden'});
 await reset('Convert');
 await page.keyboard.press('Home');
 await page.keyboard.press('Shift+End');
 await panel.locator('[data-format-action=code]').click();
 check(await surface.locator('code').textContent()==='Convert','the selection toolbar converts existing text to inline code');

 await page.reload();await surface.waitFor();await chooseBlockType(panel,'paragraph');
 await reset();
 await page.keyboard.type('/bullet');await menu.locator('[data-command-id=bulleted-list]').click({timeout:5000});
 await menu.waitFor({state:'hidden'});
 await page.keyboard.type('Item /inline');await menu.locator('[data-command-id=inline-code]').click();
 await codeField.fill('value');await codeField.press('Enter');
 check(await surface.locator('li code').textContent()==='value','inline code preserves the enclosing list item');
 await chooseBlockType(panel,'paragraph');

 await page.setViewportSize({width:390,height:540});
 await reset();
 await page.keyboard.type('/');await menu.waitFor();await frames();
 const placement=()=>menu.evaluate(el=>{
   const panel=el.closest('[data-editor-panel]'),caret=panel.querySelector('[data-editor-anchor]').getBoundingClientRect(),box=el.getBoundingClientRect();
   return {mode:el.dataset.positioning,top:box.top,bottom:box.bottom,height:box.height,caretTop:caret.top,caretBottom:caret.bottom,viewport:innerHeight};
 });
 const full=await placement();
 await page.keyboard.press('h');await frames();
 await page.keyboard.press('2');await menu.getByRole('option').filter({hasText:'Heading 2'}).waitFor();await frames();
 const filtered=await placement();
 check(filtered.height<full.height,'filtering shrinks the slash menu: '+JSON.stringify({full,filtered}));
 check(filtered.top>=7&&filtered.bottom<=filtered.viewport-7&&Math.min(Math.abs(filtered.top-filtered.caretBottom-8),Math.abs(filtered.caretTop-filtered.bottom-8))<2,'filtered slash menu remains next to its caret and inside the viewport: '+JSON.stringify({full,filtered}));
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});
 await page.setViewportSize({width:1440,height:1000});
 await reset();
 await page.keyboard.type('/table');await menu.locator('[data-command-id=table]').click({timeout:5000});
 const cell=surface.locator('[data-table-cell]').first();
 await cell.locator('p').click();
 await page.keyboard.type('Cell /link');await menu.locator('[data-command-id=inline-link]').click();
 await form.getByLabel('Display text').fill('source');
 await form.getByLabel('Link address',{exact:true}).fill('https://example.com/source');
 await form.getByRole('button',{name:'Apply link'}).click();
 check(await cell.locator('a').textContent()==='source','inline insertion stays within the active table cell');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Slash input sessions passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
