import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),cells=surface.locator('[data-table-cell]');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>{const m=document[Symbol.for('ourdocs.blocks.input.v1')],e=m.entries.get(el.id);return{text:e.state.text,anchor:e.state.anchor,focus:e.state.focus,locks:e.inputLocks.size,attached:m.attached===e,active:m.active===e,editable:el.contentEditable,focused:document.activeElement===el,caret:el.parentElement.querySelector('[data-blocks-caret]').hidden};});
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await cells.last().waitFor();await cells.first().locator('p').click();await page.keyboard.insertText('Before');await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] [data-table-cell] p')?.textContent==='Before');await frames();
 let completed=0;
 for(const axis of ['column','row'])for(const action of ['commit','escape','blur']){
  await cells.first().locator('p').click();await page.keyboard.press('End');await frames();const before=await state(),box=await cells.nth(3).boundingBox();
  const x=axis==='column'?box.x+box.width-1:box.x+box.width/2,y=axis==='column'?box.y+box.height/2:box.y+box.height-1;
  await page.mouse.move(x,y);await page.mouse.down();await frames();
  const table=cells.nth(3).locator('xpath=ancestor::*[@data-table-id][1]'),axes=table.locator('[data-table-axis]');
  check(await axes.evaluateAll(nodes=>nodes.length>0&&nodes.every(el=>getComputedStyle(el).opacity==='1'&&getComputedStyle(el).pointerEvents==='none')),'starting '+axis+' resize retains its axis selectors without allowing selection gestures');
  const tableBox=await table.boundingBox();await page.mouse.move(axis==='column'?x+31:tableBox.x+tableBox.width+35,axis==='column'?tableBox.y+tableBox.height+35:y+31,{steps:5});await page.waitForTimeout(240);
  check(await axes.evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).opacity==='1')),'leaving the table during '+axis+' resize keeps its selectors visible');
  check(await page.locator('[data-editor-panel="editor.right"] [data-table-axis]').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).opacity==='0')),'resize does not reveal selectors in another editor');
  check(await table.locator('[data-table-cell-select],[data-table-insert]').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).opacity==='0'&&getComputedStyle(el).pointerEvents==='none')),'resize keeps passive cell and insertion controls suppressed');
  const suspended=await state();check(suspended.locks===1&&!suspended.attached&&!suspended.active&&!suspended.focused&&suspended.editable==='false','resize releases platform input ownership rather than merely hiding a caret');check(suspended.caret,'a suspended input has no insertion caret');
  await page.keyboard.type('x');await page.keyboard.insertText('UNWANTED');
  await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/plain','PASTE');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));el.dispatchEvent(new InputEvent('beforeinput',{inputType:'insertParagraph',bubbles:true,cancelable:true}));});
  await frames();const during=await state();check(during.text===before.text&&during.anchor===before.anchor&&during.focus===before.focus,'typing and paste during resize preserve content and logical selection');
  if(action==='escape')await page.keyboard.press('Escape');else if(action==='blur')await page.evaluate(()=>window.dispatchEvent(new Event('blur')));
  await page.mouse.up();await frames();const after=await state();check(after.locks===0&&after.text===before.text,'ending or cancelling resize releases input without inserting buffered text');
  check(await axes.evaluateAll(nodes=>nodes.every(el=>el.dataset.hoverPinned==='false')),'ending '+axis+' resize releases selector retention after '+action);
  if(action==='blur')await cells.first().locator('p').click();else check(after.attached&&after.focused,'completion restores input ownership at the existing selection');
  completed++;await page.keyboard.press('End');await page.keyboard.insertText('!');await frames();check((await state()).text.includes('Before'+'!'.repeat(completed)),'typing resumes after the input lease is released: '+JSON.stringify({axis,action,before,after,current:await state()}));
 }
 await surface.evaluate(el=>{const manager=document[Symbol.for('ourdocs.blocks.input.v1')];window.__leaseOne=manager.suspendInput(el.id);window.__leaseTwo=manager.suspendInput(el.id);window.__leaseOne();});
 check((await state()).locks===1&&!(await state()).attached,'overlapping input leases do not restore input prematurely');await page.evaluate(()=>window.__leaseTwo());await frames();check((await state()).locks===0&&(await state()).attached,'releasing the final lease restores input once');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Input leases passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
