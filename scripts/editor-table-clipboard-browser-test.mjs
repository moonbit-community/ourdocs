import {revealTableControls} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {chromium} from 'playwright';
const browser=await chromium.launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce',permissions:['clipboard-read','clipboard-write']});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),cells=surface.locator('[data-table-cell]'),toolbar=panel.locator('[data-grid-toolbar]');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
async function clear(){await page.keyboard.press('Escape');await frames();}
async function select(first,last=first){await cells.nth(first).hover();await cells.nth(first).locator('[data-table-cell-select]').click();await toolbar.waitFor();if(last!==first)await cells.nth(last).locator('p').first().click({modifiers:['Shift']});await frames();}
async function read(kind='table'){
 const deadline=Date.now()+30_000;
 while(Date.now()<deadline){
  const result=await page.evaluate(async()=>{
   try{
    const result={};for(const item of await navigator.clipboard.read())for(const type of item.types)result[type]=await(await item.getType(type)).text();return result;
   }catch(error){
    // Native copy can replace the OS clipboard between read() and getType().
    // Reacquire that snapshot within the existing bounded wait; surface other errors.
    if(error.name==='InvalidStateError')return null;throw error;
   }
  });
  if(result){
   const html=result['text/html']||'',rows=(html.match(/<tr>/g)||[]).length;
   const matches=kind==='row'?rows===1&&(html.match(/<th/g)||[]).length===3:kind==='column'?rows===3:kind==='fill'?html.includes('data-ourdocs-fill-column="true"'):html.includes('<table class="ace-table">');
   if(matches)return result;
  }
  await page.waitForTimeout(25);
 }
 assert.fail('Timed out waiting for the '+kind+' clipboard snapshot');
}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await cells.last().waitFor();
 await cells.first().locator('p').click();await page.keyboard.press('ControlOrMeta+b');await page.keyboard.insertText('Alpha');await page.keyboard.press('Tab');await page.keyboard.insertText('Beta');await frames();
 await select(0,1);await toolbar.getByRole('button',{name:'Copy',exact:true}).click();let clipboard=await read();
 await page.locator('[data-toast-id="clipboard:copy"][data-toast-tone="success"]').getByText('Copied',{exact:true}).waitFor();
 check(clipboard['text/html'].includes('<table class="ace-table">')&&clipboard['text/html'].includes('<strong>'),'copy button exports rich HTML with the editable Feishu table marker');check(clipboard['text/plain']==='Alpha\tBeta','plain clipboard retains useful TSV fallback');
 await clear();await select(3,4);const paste=toolbar.getByRole('button',{name:'Paste',exact:true});await paste.waitFor();await paste.click();
 await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-cell]')[3]?.textContent==='Alpha');check(await cells.nth(4).textContent()==='Beta','matching rectangle pastes cell by cell');check(await cells.nth(3).locator('strong').count()===1,'matched paste preserves formatting');
 await clear();await surface.focus();await page.keyboard.press('ControlOrMeta+z');await frames();check(await cells.nth(3).textContent()===''&&await cells.nth(4).textContent()==='','paste is one undo step');
 await select(6);await frames();check(await toolbar.getByRole('button',{name:'Paste',exact:true}).count()===0,'mismatched layouts do not offer paste');const before=await panel.locator('.panel-footer pre').textContent();await page.keyboard.press('ControlOrMeta+v');await frames();check(await panel.locator('.panel-footer pre').textContent()===before,'mismatched shortcut paste changes no content');
 await clear();await select(6,7);await page.keyboard.press('ControlOrMeta+v');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-cell]')[6]?.textContent==='Alpha');check(await cells.nth(7).textContent()==='Beta','keyboard paste uses the same matching layout command');
 await clear();await cells.last().hover();await page.waitForTimeout(180);await surface.locator('[data-table-axis=row]').first().click();await page.waitForFunction(()=>{const root=document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');return root?.dataset.gridAxis==='row'&&root.querySelectorAll('[data-cell-selected]').length===3;});await page.keyboard.press('ControlOrMeta+c');clipboard=await read('row');check((clipboard['text/html'].match(/<tr>/g)||[]).length===1&&(clipboard['text/html'].match(/<th/g)||[]).length===3,'row shortcut copy exports its complete row as a table');
 await clear();await revealTableControls(surface.locator('[data-table-axis=column]').first());await surface.locator('[data-table-axis=column]').first().click();await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-surface')?.dataset.gridAxis==='column');await toolbar.getByRole('button',{name:'Copy',exact:true}).click();clipboard=await read('column');check((clipboard['text/html'].match(/<tr>/g)||[]).length===3,'column copy exports a three-row one-column table');
 await clear();await surface.locator(':scope > p').last().click();await page.keyboard.press('ControlOrMeta+v');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-content]').length===2);check(await surface.locator('[data-table-content]').last().locator('col').count()===1,'pasting grid selection into prose inserts a native table');check(await surface.locator('[data-table-content]').last().locator('col[data-fill-column]').count()===0,'pasted table has no automatic remaining-width column');
 await page.keyboard.press('ControlOrMeta+z');await frames();check(await surface.locator('[data-table-content]').count()===1,'inserted pasted table undoes in one step');
 await select(0,1);const native=await toolbar.evaluate(el=>{const data=new DataTransfer();el.dispatchEvent(new ClipboardEvent('copy',{clipboardData:data,bubbles:true,cancelable:true}));return{html:data.getData('text/html'),internal:data.getData('application/x-ourdocs-fragment+json')};});check(native.html.includes('<table class="ace-table">')&&native.internal.includes('Table'),'native copy event uses the same structured fragment');
 await clear();await surface.evaluate(el=>{el.focus({preventScroll:true});const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id),leaf=entry.state.leaves.find(leaf=>leaf.text==='Alpha');entry.callback(JSON.stringify({kind:'select',start:0,end:0,text:'',anchor:leaf.start,focus:leaf.start+leaf.text.length}));});const textToolbar=panel.locator('[data-floating-panel=selection] .editor-selection-toolbar');await textToolbar.waitFor();
 const commonOrder=el=>[...el.querySelectorAll('button')].map(button=>button.dataset.clipboardAction||button.dataset.formatAction).filter(action=>['copy','paste','bold','italic','underline','code','apply-color','colors'].includes(action));
 const textOrder=await textToolbar.evaluate(commonOrder);await clear();await select(0,1);const gridOrder=await toolbar.evaluate(commonOrder),shared=textOrder.filter(action=>gridOrder.includes(action));check(JSON.stringify(shared)===JSON.stringify(gridOrder.filter(action=>textOrder.includes(action))),'text and grid toolbars share the same common button ordering');
 await clear();await revealTableControls(surface.locator('[data-table-axis=column]').last());await surface.locator('[data-table-axis=column]').last().click();await toolbar.getByRole('button',{name:'Copy',exact:true}).click();
 clipboard=await read('fill');const sourceHTML=clipboard['text/html'];
 await clear();await surface.locator(':scope > p').last().click();await surface.evaluate((el,html)=>{const data=new DataTransfer();data.setData('text/html',html);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},sourceHTML);
 await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-content]').length===2);check(await surface.locator('[data-table-content]').last().locator('col[data-fill-column]').count()===1,'HTML-only table paste preserves an explicitly filled source column');
 await page.keyboard.press('ControlOrMeta+z');await frames();
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table clipboard passed ('+assertions+' assertions).');
}finally{await context.close();await browser.close();}
