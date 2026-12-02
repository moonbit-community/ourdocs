import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';
import {revealTableControls} from './editor-test-actions.mjs';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce',...(engine==='chromium'?{permissions:['clipboard-read','clipboard-write']}:{} )});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
page.setDefaultTimeout(15000);
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),toolbar=panel.locator('[data-grid-toolbar]'),menu=panel.locator('[data-menu-component]');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
async function converge(){await page.waitForFunction(()=>{const trees=[...document.querySelectorAll('.panel-footer pre')];return trees.length===2&&trees[0].textContent===trees[1].textContent;});await frames();}
async function select(table){await page.keyboard.press('Escape');const corner=table.locator(':scope > [data-table-axis-controls] > [data-table-axis=table]');await revealTableControls(corner);await corner.click();await toolbar.waitFor();await frames();}
async function more(table){await select(table);await toolbar.locator('[data-grid-action=more]').click();await menu.waitFor();}
async function fixture(before='<p>Before</p>',after='<p>After</p>'){await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');await surface.evaluate((el,{before,after})=>{const data=new DataTransfer();data.setData('text/html',before+'<table><tr><th>Header</th><th>Notes</th></tr><tr><td>Body</td><td>Detail</td></tr></table>'+after);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},{before,after});await surface.locator('[data-table-id]').waitFor();await converge();return surface.locator(':scope > [data-table-id]');}
const copyHtml=locator=>locator.evaluate(el=>{const data=new DataTransfer();el.dispatchEvent(new ClipboardEvent('copy',{clipboardData:data,bubbles:true,cancelable:true}));return data.getData('text/html');});
try{
 let table=await fixture(),id=await table.getAttribute('data-table-id');const corner=table.locator(':scope > [data-table-axis-controls] > [data-table-axis=table]');
 await revealTableControls(corner);await corner.hover();await frames();check(await panel.locator('[data-block-rail='+JSON.stringify(id)+']').count()===0,'table hover never creates a separate floating block handle');
 await corner.click();await toolbar.waitFor();await frames();
 check(await surface.getAttribute('data-grid-axis')==='table'&&await surface.locator('[data-cell-selected]').count()===4,'corner click selects the entire table');
 check(await corner.getAttribute('aria-pressed')==='true'&&await toolbar.getAttribute('aria-label')==='Table','whole-table selection exposes accessible corner and toolbar state');
 check(await toolbar.locator('[data-block-drag]').getAttribute('data-block-drag')===id&&await toolbar.locator('[data-grid-drag]').count()===0,'table toolbar grip uses the shared whole-block drag controller');
 await toolbar.locator('[data-format-action=bold]').click();await converge();check(await table.locator('strong').count()===4,'table selection shares inline formatting actions across all cells');
 await page.keyboard.press('Escape');await surface.focus();await page.keyboard.press('ControlOrMeta+z');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-content] strong').length===0);
 await more(table);
 const menuItems = await menu.locator(':scope > .ui-menu-items > [data-menu-item]').evaluateAll(items => items.map(item => item.dataset.menuItem));
 check(menuItems.join(',') === 'table-header-row,table-header-column,table-alignment,table-reset-row-heights,clear', 'More contains only whole-table selection actions');
 const headerRow = menu.locator('[data-menu-item=table-header-row]');
 check(await headerRow.getAttribute('role') === 'menuitemcheckbox' && await headerRow.getAttribute('aria-checked') === 'true', 'the menu shows the current header row state');
 await headerRow.click();
 await menu.waitFor({state:'hidden'});
 await page.waitForFunction(() => document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-content] th').length === 0);
 check(await table.locator('tr').count() === 2 && await toolbar.isVisible(), 'toggling the header row retains the table and its selection');
 await more(table);
 const headerColumn = menu.getByRole('menuitemcheckbox', {name:'Header column'});
 await headerColumn.click();
 await menu.waitFor({state:'hidden'});
 await converge();
 check(await table.locator('tr > th:first-child').count() === 2, 'the header column toggle applies to the whole selection');
 await more(table);
 await menu.locator('[data-menu-item=table-alignment]').hover();
 await menu.getByRole('menuitemradio', {name:'Align left'}).click();
 await menu.waitFor({state:'hidden'});
 await converge();
 check(await table.locator('[data-table-content]').getAttribute('data-table-alignment') === 'left', 'table alignment changes the placement of the table');
 await more(table);
 await menu.locator('[data-menu-item=clear]').click();
 await menu.waitFor({state:'hidden'});
 await converge();
 check(await table.locator('td, th').allTextContents().then(texts => texts.length === 4 && texts.every(text => !text.trim())), 'clearing empties the selected cells and preserves the grid');
 await surface.focus();
 await page.keyboard.press('ControlOrMeta+z');
 await page.waitForFunction(() => document.querySelector('[data-editor-panel="editor.left"] [data-table-content]')?.textContent.includes('Detail'));
 await select(table);const clipboard=await toolbar.evaluate(el=>{const data=new DataTransfer();el.dispatchEvent(new ClipboardEvent('copy',{clipboardData:data,bubbles:true,cancelable:true}));return{html:data.getData('text/html'),internal:data.getData('application/x-ourdocs-fragment+json')};});check((clipboard.html.match(/<tr>/g)||[]).length===2&&clipboard.internal.includes('Table'),'whole-table selection copies a native structured table fragment');
 const before=await panel.locator('.panel-footer pre').textContent(),grip=toolbar.locator('[data-block-drag]'),from=await grip.boundingBox(),last=surface.locator(':scope > p').last(),to=await last.boundingBox();
 await page.mouse.move(from.x+from.width/2,from.y+from.height/2);await page.mouse.down();await page.mouse.move(to.x+40,to.y+to.height-2,{steps:8});await page.locator('[data-drag-preview=block] table').waitFor();await page.locator('.editor-drop-indicator:not([hidden])').waitFor();
 check(await toolbar.isVisible()===false&&await page.locator('.editor-drop-indicator').isVisible(),'whole-table drag hides toolbar and uses the shared grid preview and drop indicator');await page.mouse.up();await page.waitForFunction(id=>[...document.querySelectorAll('[data-editor-panel="editor.left"] .blocks-surface > [data-table-id]')].find(el=>el.dataset.tableId===id)?.previousElementSibling?.textContent==='After',id);await converge();check(await table.getAttribute('data-table-id')===id,'toolbar drag moves the complete table with stable identity');
 await surface.focus();await page.keyboard.press('ControlOrMeta+z');await page.waitForFunction(id=>[...document.querySelectorAll('[data-editor-panel="editor.left"] .blocks-surface > [data-table-id]')].find(el=>el.dataset.tableId===id)?.nextElementSibling?.textContent==='After',id);await converge();check(await panel.locator('.panel-footer pre').textContent()===before,'whole-table movement undoes in one step');
 await select(table);await toolbar.getByRole('button',{name:'Delete table',exact:true}).click();await table.waitFor({state:'detached'});check(await surface.locator(':scope > p').allTextContents().then(texts=>texts.includes('Before')&&texts.includes('After')),'table toolbar deletion preserves neighboring blocks');
 await surface.focus();await page.keyboard.press('ControlOrMeta+z');await table.waitFor();await select(table);
 await mkdir('.preview/whole-table',{recursive:true});await page.screenshot({path:'.preview/whole-table/'+engine+'.png',fullPage:true});
 table=await fixture('','');
 await table.locator('[data-table-cell] p').first().click();
 await page.keyboard.press('ControlOrMeta+a');await toolbar.waitFor();await frames();
 check(await surface.getAttribute('data-grid-axis')==='table'&&await table.locator('[data-cell-selected]').count()===4,'select all in a single-table document selects the whole grid');
 check((await copyHtml(toolbar)).includes('<table class="ace-table">'),'single-table select all copies an editable Feishu table');
 table=await fixture('','<p>After</p>');
 for(const start of [table.locator('[data-table-cell] p').first(),surface.locator(':scope > p').last()]){
  await start.click();await page.keyboard.press('ControlOrMeta+a');await frames();
  const html=await copyHtml(surface);
  check(await table.getAttribute('data-block-selected')!==null&&html.includes('<table class="ace-table">')&&html.includes('<p>After</p>'),'select all from a table cell or body copies an editable Feishu table with the following paragraph');
 }
 await table.locator('[data-table-cell]').first().focus();
 const keyboardCorner=table.locator(':scope > [data-table-axis-controls] > [data-table-axis=table]');
 await keyboardCorner.waitFor();await keyboardCorner.press('Enter');await toolbar.waitFor();
 await toolbar.press('ControlOrMeta+a');await toolbar.waitFor({state:'hidden'});await frames();
 check((await copyHtml(surface)).includes('<p>After</p>'),'select all from the active grid toolbar expands to the mixed document');
 await page.keyboard.press('Backspace');await table.waitFor({state:'detached'});await converge();
 check(await surface.locator(':scope > p').allTextContents().then(texts=>texts.join('')===''),'deleting the full selection clears table and prose together');
 await page.keyboard.press('ControlOrMeta+z');await table.waitFor();await converge();
 check((await surface.textContent()).includes('After'),'undo restores the table and prose as one edit');
 if(engine==='chromium'&&process.env.OURDOCS_EDITOR_POLYFILL!=='1'){
  await surface.press('ControlOrMeta+a');
  const cdp=await context.newCDPSession(page);
  await cdp.send('Input.imeSetComposition',{text:'ni',selectionStart:2,selectionEnd:2});await frames();
  check(await table.count()===1,'IME preedit keeps the original table until a candidate is committed');
  await cdp.send('Input.imeSetComposition',{text:'',selectionStart:0,selectionEnd:0});await frames();
  check(await table.count()===1&&(await surface.textContent()).includes('After'),'cancelled composition keeps the full mixed document');
  await surface.press('ControlOrMeta+a');
  await cdp.send('Input.imeSetComposition',{text:'ni',selectionStart:2,selectionEnd:2});
  await cdp.send('Input.insertText',{text:'\u4f60'});await cdp.detach();
  await table.waitFor({state:'detached'});await converge();
  check(await surface.locator(':scope > p').allTextContents().then(texts=>texts.join('')==='\u4f60'),'IME replaces the full mixed selection');
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Whole table controls passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
