import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';
import {chooseBlockType,openBlockActions} from './editor-test-actions.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(fallback)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),peer=page.locator('[data-editor-panel="editor.right"]'),surface=panel.locator('.blocks-surface'),tasks=surface.locator('[data-todo-content]'),boxes=surface.locator('[data-todo-checkbox]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function converge(){await page.waitForFunction(()=>{const panels=[...document.querySelectorAll('.panel-footer pre')];return panels.length===2&&panels[0].textContent===panels[1].textContent;});await frames();}
async function fresh(){await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4507');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.press('Backspace');await converge();await chooseBlockType(panel,'paragraph');await converge();}
async function paste(html){await surface.evaluate((el,html)=>{const data=new DataTransfer();data.setData('text/html',html);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},html);await converge();}
async function caret(block,offset=0){await surface.evaluate((el,{block,offset})=>{el.focus({preventScroll:true});const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id),leaf=entry.state.leaves.find(value=>value.id===block);entry.callback(JSON.stringify({kind:'select',start:0,end:0,text:'',anchor:leaf.start+offset,focus:leaf.start+offset}));},{block,offset});await frames();}
try{
 await fresh();await page.keyboard.insertText('/todo');await panel.locator('[data-command-id=todo-list]').click();await boxes.waitFor();await page.keyboard.insertText('Ship the release');await converge();
 check(await tasks.count()===1&&await tasks.first().evaluate(el=>el.parentElement.matches('li')&&el.parentElement.parentElement.matches('ul[data-list-family=todo]')),'slash creates a semantic task list item');
 const first=await tasks.first().getAttribute('data-block-id'),before=await state();await boxes.first().check();await page.waitForFunction(()=>[...document.querySelectorAll('[data-editor-panel] [data-todo-content]')].every(el=>el.dataset.todoChecked==='true'));await converge();
 check(await boxes.first().isChecked()&&await peer.locator('[data-todo-checkbox]').first().isChecked(),'native checkbox completion syncs to another writer');
 check((await state()).anchor===before.anchor&&(await state()).focus===before.focus,'checking a task preserves the logical text selection');
 check(await tasks.first().getAttribute('data-block-id')===first&&await tasks.first().textContent()==='Ship the release','checking preserves block identity and text');
 await boxes.first().focus();await page.keyboard.press('Space');await page.waitForFunction(()=>[...document.querySelectorAll('[data-editor-panel] [data-todo-content]')].every(el=>el.dataset.todoChecked==='false'));await converge();check(!(await boxes.first().isChecked()),'Space uses native checkbox behavior without typing into the editor');
 await caret(first,16);await page.keyboard.press('ControlOrMeta+z');await converge();check(await boxes.first().isChecked(),'completion has independent undo history');
 await page.keyboard.press('End');await page.keyboard.press('Enter');await page.keyboard.insertText('Next task');await converge();
 check(await tasks.count()===2&&!(await boxes.last().isChecked())&&await boxes.first().isChecked(),'Enter continues with an unchecked task');
 await page.keyboard.press('Tab');await converge();check(await tasks.last().getAttribute('data-list-depth')==='1','Tab uses shared list nesting');
 await page.keyboard.press('Shift+Tab');await converge();check(await tasks.last().getAttribute('data-list-depth')==='0','Shift+Tab outdents through the same list command');
 await page.keyboard.press('End');await page.keyboard.press('Enter');await page.keyboard.press('Enter');await converge();check(await boxes.count()===2&&await surface.locator(':scope > p').count()===1,'Enter on an empty task exits to a paragraph');
 await caret(first,0);await page.keyboard.press('Backspace');await converge();check(await boxes.count()===1&&await surface.locator('p[data-block-id='+JSON.stringify(first)+']').textContent()==='Ship the release','Backspace at task start removes only its list type');
 await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();check(await boxes.first().isChecked(),'undo restores completion when the marker returns');
 for(const [prefix,checked] of [['- [ ] ',false],['- [x] ',true]]){
  await fresh();await surface.pressSequentially(prefix+'Markdown task');await converge();check(await boxes.count()===1&&(await boxes.first().isChecked())===checked&&await tasks.first().textContent()==='Markdown task','typed '+prefix+' converts through the reversible Markdown rule');
 }
 for(const literal of ['[] ','[ ] ','[x] ','* [ ] ','+ [x] ']){await fresh();await surface.pressSequentially(literal);await converge();check(await boxes.count()===0,'unsupported '+literal+' never becomes a task');}
 for(const interruption of ['caret','blur','fast-blur','history']){
  await fresh();await surface.pressSequentially('- [');
  if(interruption==='caret'){await page.keyboard.press('ArrowLeft');await page.keyboard.press('ArrowRight');}
  else if(interruption==='blur'){await page.getByRole('button',{name:'Pause sync',exact:true}).focus();await surface.focus();}
  else if(interruption==='fast-blur'){await surface.evaluate(el=>{[...document.querySelectorAll('button')].find(button=>button.textContent==='Pause sync').focus();el.focus();});}
  else{await page.keyboard.press('ControlOrMeta+z');await page.keyboard.press('ControlOrMeta+Shift+z');}
  await surface.pressSequentially('x] ');await converge();check(await boxes.count()===0,'interrupted '+interruption+' input does not revive a task shortcut');
 }
 await fresh();await paste('<ul><li data-ourdocs-todo="true" data-checked="false"><input type="checkbox" disabled>Parent<ul><li data-ourdocs-todo="true" data-checked="true"><input type="checkbox" checked disabled>Child</li></ul></li><li data-ourdocs-todo="true" data-checked="true"><input type="checkbox" checked disabled>Done</li></ul>');
 check(await boxes.count()===3&&!(await boxes.first().isChecked())&&await boxes.nth(1).isChecked()&&await boxes.last().isChecked(),'HTML paste preserves mixed completion and nested list structure');
 check(await tasks.nth(1).getAttribute('data-list-depth')==='1'&&await tasks.nth(1).evaluate(el=>!!el.parentElement.parentElement.closest('li')),'task children reuse nested native lists');
 check(await surface.locator('ul[data-list-family=todo]').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).listStyleType==='none')),'nested tasks show only checkboxes without inherited bullet markers');
 check(await surface.locator('ul[data-list-family=todo]').evaluateAll(nodes=>nodes.every(el=>el.getAttribute('role')==='list')),'marker-free task lists preserve Safari accessibility semantics');
 const parent=await tasks.first().getAttribute('data-block-id');await caret(parent);await surface.press('ControlOrMeta+a');
 const copied=await surface.evaluate(el=>{const data=new DataTransfer();el.dispatchEvent(new ClipboardEvent('copy',{clipboardData:data,bubbles:true,cancelable:true}));return{html:data.getData('text/html'),internal:data.getData('application/x-ourdocs-fragment+json')};});
 check(copied.html.includes('data-ourdocs-todo="true"')&&copied.html.includes('disabled checked')&&copied.internal.includes('Todo'),'clipboard exports completion as structured task items');
 await paste(copied.html);check(await boxes.count()===3&&await boxes.nth(1).isChecked(),'HTML-only clipboard roundtrip retains completion');
 await caret((await tasks.first().getAttribute('data-block-id')));await chooseBlockType(panel,'numbered-list');await converge();check(await tasks.count()===2,'conversion menu shares task and other list item kinds');
 await chooseBlockType(panel,'todo-list');await converge();check(await tasks.count()===3,'conversion back to task uses the shared type action');
 await page.getByRole('button',{name:'Make read-only',exact:true}).first().click();await converge();check(await boxes.count()===0&&await surface.locator('.blocks-todo-indicator').count()===await tasks.count(),'read-only shows task completion without editable checkboxes');
 await page.getByRole('button',{name:'Enable editing',exact:true}).first().click();await converge();check(await boxes.evaluateAll(nodes=>nodes.every(el=>!el.disabled)),'leaving read-only restores checkboxes');
 await fresh();await paste('<ul><li><input type="checkbox" checked>Parent task<ul><li><input type="checkbox">Child task</li></ul></li><li><input type="checkbox">Next task</li></ul><p>After tasks</p>');
 check(await surface.locator(':scope > ul[data-list-family=todo]').count()===1,'completed and incomplete siblings remain one task list');
 const taskParent=await tasks.first().getAttribute('data-block-id'),childId=await tasks.nth(1).getAttribute('data-block-id');
 await tasks.first().hover();await page.waitForFunction(id=>document.querySelector('[data-editor-panel="editor.left"] [data-block-rail]')?.dataset.blockRail===id,taskParent);
 const grip=await panel.locator('[data-drag-handle]').boundingBox(),outside=await surface.locator(':scope > p').last().boundingBox();
 await page.mouse.move(grip.x+grip.width/2,grip.y+grip.height/2);await page.mouse.down();await page.mouse.move(outside.x+35,outside.y+outside.height-2,{steps:8});
 const drop=page.locator('.editor-drop-indicator:not([hidden])');await drop.waitFor();check(await drop.getAttribute('data-list-item')!==null,'task drag uses the shared list drop indicator');
 await page.mouse.up();await converge();check(await tasks.last().getAttribute('data-block-id')===childId&&await tasks.nth(1).getAttribute('data-block-id')===taskParent,'drag moves the complete task subtree');
 check(await boxes.nth(1).isChecked()&&!(await boxes.last().isChecked()),'task subtree dragging preserves each completion state');
 await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();check(await tasks.first().getAttribute('data-block-id')===taskParent,'task movement undoes in one step');
 const label=tasks.first().locator('..').locator(':scope > .blocks-todo-control');const target=await label.boundingBox();check(target.width>=24&&target.height>=24,'task marker has a usable native pointer target');
 await surface.evaluate(el=>el.dataset.theme='dark');await boxes.first().focus();check(await boxes.first().evaluate(el=>getComputedStyle(el).outlineStyle!=='none'),'keyboard task focus remains visible in the dark theme');
 await surface.evaluate(el=>delete el.dataset.theme);
 await mkdir('.preview/todos',{recursive:true});await page.screenshot({path:'.preview/todos/list-'+engine+(fallback?'-fallback':'')+'.png',fullPage:true});
 await fresh();await paste('<table><tr><td><ul><li><input type="checkbox" checked>Cell task</li></ul></td></tr></table>');
 check(await surface.locator('[data-table-cell] [data-todo-checkbox]').isChecked(),'tasks use the same editing root inside table cells');await boxes.first().uncheck();await page.waitForFunction(()=>[...document.querySelectorAll('[data-editor-panel] [data-todo-content]')].every(el=>el.dataset.todoChecked==='false'));await converge();check(!(await peer.locator('[data-table-cell] [data-todo-checkbox]').isChecked()),'task completion inside a cell synchronizes');
 await mkdir('.preview/todos',{recursive:true});await page.screenshot({path:'.preview/todos/'+engine+(fallback?'-fallback':'')+'.png',fullPage:true});
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Todo list acceptance passed ('+assertions+' assertions; '+engine+(fallback?'; compatibility':'')+').');
}finally{await context.close();await browser.close();}
