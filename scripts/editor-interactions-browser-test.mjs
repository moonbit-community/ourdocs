import assert from 'node:assert/strict';
import {openBlockActions} from './editor-test-actions.mjs';
import { chromium, firefox, webkit } from 'playwright';
import { mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,firefox,webkit}[engine]).launch({headless:true,...(engine==='chromium'&&process.env.PLAYWRIGHT_CHANNEL?{channel:process.env.PLAYWRIGHT_CHANNEL}:{}),...(process.env.PLAYWRIGHT_EXECUTABLE_PATH?{executablePath:process.env.PLAYWRIGHT_EXECUTABLE_PATH}:{})});
const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const left=page.locator('[data-editor-panel="editor.left"]'),right=page.locator('[data-editor-panel="editor.right"]');
const surface=panel=>panel.locator('.blocks-surface');
const target=process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501';
const output=resolve('.preview/editor-interactions-'+engine+(process.env.OURDOCS_EDITOR_POLYFILL==='1'?'-fallback':''));await mkdir(output,{recursive:true});
let assertions=0;const check=(v,msg)=>{assert.ok(v,msg);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))));
async function replace(panel,text){await surface(panel).click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText(text);await page.waitForFunction(({id,text})=>document.getElementById(id)?.textContent===text,{id:await surface(panel).getAttribute('id'),text});await frames();}
async function select(panel,start,end=start){await surface(panel).evaluate(el=>el.focus());await page.keyboard.press('ControlOrMeta+Home');for(let i=0;i<start;i++)await page.keyboard.press('ArrowRight');for(let i=start;i<end;i++)await page.keyboard.press('Shift+ArrowRight');await frames();}
async function synced(expected) {
 assert.equal(typeof expected, 'string', 'replica synchronization needs an expected document');
 await page.waitForFunction(expected => {
  const surfaces = [...document.querySelectorAll('.blocks-surface')];
  const bridge = document[Symbol.for('ourdocs.blocks.input.v1')];
  const projection = surface => [...surface.querySelectorAll('[data-block-id]')]
   .map(block => [block.dataset.blockId, block.tagName, block.innerHTML]);
  return surfaces.length === 2 && surfaces.every(surface =>
   bridge?.entries.get(surface.id)?.state.text === expected &&
   [...surface.querySelectorAll('[data-block-id]')].map(block => block.textContent).join(String.fromCharCode(10)) === expected
  ) && JSON.stringify(projection(surfaces[0])) === JSON.stringify(projection(surfaces[1]));
 }, expected);
}
async function menu(panel){await panel.locator('[data-command-menu]').waitFor();}
async function blockMenu(panel){const id=await surface(panel).locator('[data-block-id]').first().getAttribute('data-block-id');await openBlockActions(panel,id);}
try{
 await page.goto(target);await surface(left).waitFor();
 check(await left.locator('.format-toolbar,.link-form').count()===0,'no permanent formatting bar or link form');
 await replace(left, 'Last paragraph.');
 await page.keyboard.press('ControlOrMeta+End');
 await page.keyboard.press('Enter');
 const trailing = surface(left).locator('[data-block-id]').last();
 await page.waitForFunction(() => [...document.querySelectorAll('[data-editor-panel="editor.left"] .blocks-surface [data-block-id]')].at(-1)?.textContent === '');
 await frames();
 const emptyGeometry = await trailing.evaluate(block => {
   const rect = element => element.getBoundingClientRect().toJSON();
   return { block: rect(block), caret: rect(block.closest('.blocks-editor').querySelector('[data-blocks-caret]')) };
 });
 check(Math.abs(emptyGeometry.caret.left - emptyGeometry.block.left) < 1.1 &&
   emptyGeometry.caret.top >= emptyGeometry.block.top - 1 && emptyGeometry.caret.bottom <= emptyGeometry.block.bottom + 1,
   `trailing empty paragraph keeps its caret on its own line: ${JSON.stringify(emptyGeometry)}`);
 await trailing.hover();
 const trailingId = await trailing.getAttribute('data-block-id');
 const rail = left.locator(`[data-block-rail=${JSON.stringify(trailingId)}]`);
 await rail.waitFor();
 await frames();
 const railBox = await rail.boundingBox();
 check(Math.abs(railBox.y - emptyGeometry.block.top) < 1.1, 'empty-block controls align with the actual last line');
 await page.mouse.move(emptyGeometry.block.left - 3, emptyGeometry.block.top + 5);
 await frames();
 check(await rail.count() === 1, 'moving through the block gutter keeps its controls reachable');
 await page.mouse.move(emptyGeometry.block.left + 40, emptyGeometry.block.bottom + 35);
 await frames();
 await rail.waitFor({state:'detached'});check(await rail.count()===0,'focused empty paragraph does not retain its handle away from hover');
 await trailing.hover(); await rail.waitFor();
 await page.mouse.move(emptyGeometry.block.left - 3, emptyGeometry.block.bottom + 35);
 await frames();
 await rail.waitFor({state:'detached'});check(await rail.count()===0,'leaving the gutter hides a handle regardless of focus');
 await replace(left,'Shared words, clearly written.');await select(left,0,12);await left.getByRole('toolbar').waitFor();const selectionBox=await left.getByRole('toolbar').boundingBox();const surfaceBox=await surface(left).boundingBox();check(selectionBox.x>=surfaceBox.x-10&&selectionBox.y>surfaceBox.y-65,'floating toolbar is anchored to the document selection');await page.screenshot({path:output+'/selection-toolbar.png',fullPage:true});
 await replace(left,'/h2');await menu(left);check(await left.getByRole('option').count()===1,'slash filters block types');
 await page.keyboard.press('Enter');await surface(left).locator('h2').waitFor();check(await surface(left).textContent()==='','slash trigger is removed on conversion');
 await page.keyboard.press('ControlOrMeta+z');await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-surface')?.textContent==='/h2');check(true,'slash conversion undoes atomically');
 await replace(left,'/missing');await menu(left);check(await left.getByText('No matching blocks',{exact:true}).isVisible(),'empty slash results are explained');await page.keyboard.press('Escape');await left.locator('[data-command-menu]').waitFor({state:'hidden'});check(await surface(left).textContent()==='/missing','escape preserves literal slash text');
 await replace(left,'/');await menu(left);await page.keyboard.press('ArrowDown');await page.keyboard.press('Enter');await surface(left).locator('h2').waitFor();check(true,'menu keyboard selection confirms heading');
 await page.keyboard.insertText('Alpha beta');await select(left,0,5);await left.getByRole('toolbar').waitFor();
 check(await page.evaluate(()=>[...(CSS.highlights.get('ourdocs-blocks-selection')||[])].length)>0,'local selection remains Custom Highlights');
 await left.getByRole('button',{name:'Bold',exact:true}).click();await surface(left).locator('strong').waitFor();check(await surface(left).locator('strong').textContent()==='Alpha','floating toolbar preserves selection while formatting');
 await left.getByRole('button',{name:'Link address',exact:true}).click();await left.getByRole('dialog').waitFor();
 await left.getByRole('textbox',{name:'Link address',exact:true}).fill('javascript:alert(1)');await left.getByRole('button',{name:'Apply link',exact:true}).click();await left.getByRole('alert').waitFor();check(await surface(left).locator('a').count()===0,'link popover rejects unsafe URLs');
 await left.getByRole('textbox',{name:'Link address',exact:true}).fill('https://example.com/docs');await left.getByRole('button',{name:'Apply link',exact:true}).click();await surface(left).locator('a').waitFor();check(await surface(left).locator('a').textContent()==='Alpha','safe link applies to captured selection');
 await synced('Alpha beta');
 await page.keyboard.press('ControlOrMeta+k');await left.getByRole('dialog').waitFor();await left.getByRole('button',{name:'Apply link',exact:true}).click();await left.getByRole('dialog').waitFor({state:'hidden'});check(await surface(left).locator('a').getAttribute('href')==='https://example.com/docs','reapplying the current address keeps the link');
 const link=surface(left).locator('a[href="https://example.com/docs"]');
 await context.route('https://example.com/docs',route=>route.fulfill({body:'Link destination'}));
 const [destination]=await Promise.all([context.waitForEvent('page',{timeout:5000}),link.click()]);
 await destination.waitForURL('https://example.com/docs');
 check(context.pages().length===2&&page.url().startsWith(target),'click opens exactly one destination without leaving the editor');
 await destination.close();
 const linkBox=await link.boundingBox();
 await page.mouse.move(linkBox.x+linkBox.width/2,linkBox.y+linkBox.height/2);
 await page.mouse.down();await page.mouse.move(linkBox.x+linkBox.width+22,linkBox.y+linkBox.height/2,{steps:6});await page.mouse.up();
 const selectedLink=left.getByRole('toolbar').getByRole('button',{name:'Link address',exact:true});
 await selectedLink.waitFor();
 check(context.pages().length===1&&await selectedLink.getAttribute('aria-pressed')==='true','dragging across linked and unlinked text selects without navigating and activates Link');
 await select(left,6,9);await selectedLink.waitFor();check(await selectedLink.getAttribute('aria-pressed')==='false','a selection outside the link leaves Link inactive');
 await page.keyboard.press('Escape');await page.mouse.move(5,5);
 const underline = await link.evaluate(el => getComputedStyle(el).textDecorationThickness);
 await link.hover();
 check(await link.evaluate(el => getComputedStyle(el).textDecorationThickness) === underline,
   'hover keeps the link underline thickness unchanged');
 const preview=left.locator('[data-link-preview]');await preview.waitFor();
 await preview.getByRole('button',{name:'Edit link',exact:true}).click();
 const address=left.getByRole('textbox',{name:'Link address',exact:true});await address.waitFor();
 check(await address.inputValue()==='https://example.com/docs','the hover panel edits the hovered link instead of the previous text selection');
 await left.getByRole('button',{name:'Apply link',exact:true}).click();await left.getByRole('dialog').waitFor({state:'hidden'});
 await blockMenu(left);await left.getByRole('menuitem',{name:'Duplicate block',exact:true}).click();await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]').length===2);check(await surface(left).locator('h2 strong').count()===2&&await surface(left).locator('h2 a').count()===2,'duplicate preserves heading, marks and links');await synced(['Alpha beta','Alpha beta'].join(String.fromCharCode(10)));
 const originalId=await surface(left).locator('[data-block-id]').first().getAttribute('data-block-id');const duplicateId=await surface(left).locator('[data-block-id]').last().getAttribute('data-block-id');
 await blockMenu(left);await left.getByRole('menuitem',{name:'Delete block',exact:true}).click();await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]').length===1);check(await surface(left).locator('[data-block-id]').getAttribute('data-block-id')===duplicateId&&duplicateId!==originalId,'delete removes its own identity rather than merging the neighbor');await synced('Alpha beta');
 await blockMenu(left);await left.getByRole('menuitem',{name:'Insert block below',exact:true}).click();await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]').length===2);check(await surface(left).locator('p').count()===1,'block menu inserts a new paragraph below the target');
 await replace(left,'Alpha beta');await synced('Alpha beta');
 await page.getByRole('button',{name:'Pause sync',exact:true}).click();
 await select(left,0,5);await left.getByRole('toolbar').waitFor();await page.keyboard.press('ControlOrMeta+k');await left.getByRole('dialog').waitFor();check(await left.getByRole('textbox',{name:'Link address',exact:true}).evaluate(el=>el===document.activeElement),'link shortcut focuses the isolated form');
 // Keep transport paused so stale equal DOMs cannot satisfy the delivery check.
 await surface(right).evaluate(el=>{const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);entry.callback(JSON.stringify({kind:'text',start:0,end:0,text:'Remote ',anchor:7,focus:7}));});
 await page.waitForFunction(() => [...document.querySelectorAll('.blocks-surface')].map(surface =>
  document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(surface.id).state.text
  ).join('|') === 'Alpha beta|Remote Alpha beta');
 check(await surface(left).textContent()==='Alpha beta','remote insertion remains undelivered while the link form is open');
 // Programmatic activation delivers packets without moving focus out of the form.
 await page.waitForFunction(() => {
  const deliver = [...document.querySelectorAll('button')].find(button => button.textContent === 'Deliver pending changes');
  return deliver && !deliver.disabled;
 });
 await page.getByRole('button',{name:'Deliver pending changes',exact:true}).evaluate(button=>button.click());
 await synced('Remote Alpha beta');
 check(await left.getByRole('textbox',{name:'Link address',exact:true}).evaluate(el=>el===document.activeElement),'delivering remote edits preserves link-form focus');
 await left.getByRole('textbox',{name:'Link address',exact:true}).fill('https://example.com/relative');await left.getByRole('button',{name:'Apply link',exact:true}).click();await surface(left).locator('a[href="https://example.com/relative"]').waitFor();await frames();check(await surface(left).locator('a[href="https://example.com/relative"]').textContent()==='Alpha',`link form resolves the relative selection after delivered remote edits: ${await surface(left).innerHTML()}`);
 await page.getByRole('button',{name:'Resume sync',exact:true}).click();await synced('Remote Alpha beta');
 await select(left,9);await page.keyboard.press('ControlOrMeta+k');await left.getByRole('dialog').waitFor();await left.getByRole('textbox',{name:'Link address',exact:true}).fill('https://example.com/edited');await left.getByRole('button',{name:'Apply link',exact:true}).click();await surface(left).locator('a[href="https://example.com/edited"]').waitFor();await frames();check(await surface(left).locator('a[href="https://example.com/edited"]').textContent()==='Alpha',`a collapsed caret inside a link edits its complete text range: ${await surface(left).innerHTML()}`);
 await select(left,12);await page.keyboard.insertText(' tail');
 await synced('Remote Alpha tail beta');
 check(await surface(left).locator('a[href="https://example.com/edited"]').textContent() === 'Alpha',
   'typing at the end of a link adds plain text outside the link');
 await select(left,0);await left.getByRole('toolbar').waitFor({state:'hidden'});check(true,'collapsed selection hides floating toolbar');
 await page.keyboard.press('Alt+F10');await menu(left);await page.keyboard.press('Escape');await left.locator('[data-command-menu]').waitFor({state:'hidden'});check(true,'block operations are keyboard accessible and dismissible');
 await page.getByRole('button',{name:'中文',exact:true}).click();await replace(left,'/标题 2');
 // Spaces end slash search intentionally; use the compact localized query.
 await replace(left,'/二级');await menu(left);await page.keyboard.press('Enter');await surface(left).locator('h2').waitFor();check(true,'localized slash filtering and keyboard confirmation agree');
 await page.getByRole('button',{name:'English',exact:true}).click();await replace(left,'/h');await menu(left);
 await page.screenshot({path:output+'/desktop.png',fullPage:true});
 await page.setViewportSize({width:390,height:844});await frames();await surface(left).scrollIntoViewIfNeeded();await frames();const box=await left.locator('[data-command-menu]').boundingBox();check(box.x>=0&&box.x+box.width<=390,'floating menu clamps to a narrow viewport');await page.screenshot({path:output+'/mobile.png'});
 await page.keyboard.press('Escape');await replace(left,'/h');await menu(left);
 // Compatibility/native composition must take priority over menu navigation.
 if(engine==='chromium'&&process.env.OURDOCS_EDITOR_POLYFILL!=='1'){
  const cdp=await context.newCDPSession(page);await cdp.send('Input.imeSetComposition',{text:'zhong',selectionStart:5,selectionEnd:5});await left.locator('[data-command-menu]').waitFor({state:'hidden'});await cdp.send('Input.insertText',{text:'中文'});await cdp.detach();
 }else{
  await surface(left).evaluate(el=>{const input=el.shadowRoot.querySelector('textarea');input.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true,composed:true,data:''}));});await left.locator('[data-command-menu]').waitFor({state:'hidden'});await surface(left).evaluate(el=>{const input=el.shadowRoot.querySelector('textarea');input.dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,composed:true,data:''}));});
 }
 check(true,'composition hides menus and retains editor ownership');
 await page.setViewportSize({width:1440,height:1000});await left.getByRole('button',{name:'Make read-only',exact:true}).click();await left.locator('[data-floating-panel]').waitFor({state:'hidden'});await left.locator('[data-block-rail]').waitFor({state:'hidden'});check(await left.locator('[data-floating-panel],[data-block-rail]').count()===0&&await surface(left).getAttribute('aria-expanded')===null,'read-only editor suppresses editing chrome and menu accessibility state');
 check(errors.length===0,`no browser exceptions: ${errors.join(', ')}`);
 console.log(`Editor interactions passed (${assertions} assertions; ${engine}). Evidence: ${output}`);
}catch(error){console.error(await page.locator('body').innerText());console.error('EDITOR HTML',await surface(left).innerHTML());console.error('EDITOR STATE',await surface(left).evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id)?.state));throw error;}finally{await context.close();await browser.close();}
