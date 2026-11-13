import {hoverTableControls} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'no-preference'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];
page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),table=surface.locator('[data-table-id]'),cells=surface.locator('[data-table-cell]'),axis=surface.locator('[data-table-axis=column]').first();
const opacity=locator=>locator.evaluate(el=>Number(getComputedStyle(el).opacity));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');
 await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await table.waitFor();
 await page.mouse.move(5,5);await page.waitForTimeout(400);
 for(const region of ['column','row','corner']){
  const box=await surface.locator('[data-table-handle-zone='+region+']').boundingBox();
  await page.mouse.move(box.x+box.width*.75,box.y+box.height*.75);await page.waitForTimeout(300);
  check(await table.getAttribute('data-table-hover')===null&&await opacity(axis)===0,'hidden '+region+' control region never reveals row and column handles');
 }
 await page.mouse.move(5,5);await page.waitForTimeout(400);
 const box=await cells.nth(3).boundingBox();await page.mouse.move(box.x+40,box.y+20);await page.waitForTimeout(30);
 check(await table.getAttribute('data-table-hover')===null,'briefly crossing a table does not immediately reveal axis controls');
 await page.waitForTimeout(250);check(await opacity(axis)===1,'settling over a table reveals its controls smoothly');
 for(const region of ['column','row']){
  const selector=surface.locator('[data-table-axis='+region+']').last();await selector.hover();await page.waitForTimeout(300);
  check(await table.getAttribute('data-table-hover')!==null&&await opacity(axis)===1,'visible '+region+' handles retain their table chrome on hover');
 }
 const edgeX=box.x+box.width-1,edgeY=box.y+box.height/2;
 await page.mouse.move(edgeX,edgeY);await page.waitForTimeout(40);
 check(await page.locator('.blocks-table-boundary-guide[data-visible=true]').count()===0,'resize feedback waits before appearing');
 await page.waitForTimeout(320);const guide=page.locator('.blocks-table-boundary-guide[data-visible=true]');
 check(await guide.count()===1&&await opacity(guide)===1,'settled border hover reveals one resize guide');
 await page.mouse.move(box.x+40,box.y+20);await page.waitForTimeout(40);
 check(await page.locator('.blocks-table-boundary-guide').evaluateAll(nodes=>nodes.some(el=>{const v=Number(getComputedStyle(el).opacity);return v>0&&v<1;})),'leaving a border fades its guide rather than removing it abruptly');
 await page.waitForTimeout(180);await page.mouse.move(edgeX,edgeY);await page.waitForTimeout(30);await page.mouse.move(box.x+40,box.y+20);await page.waitForTimeout(240);
 check(await page.locator('.blocks-table-boundary-guide[data-visible=true]').count()===0,'passing over a border never flashes delayed feedback afterward');
 await page.mouse.down();await page.mouse.move(box.x+43,box.y+20);await page.waitForTimeout(240);
 check(await opacity(axis)===1&&await table.getAttribute('data-table-hover')!==null,'empty-cell pointer capture keeps axis presence stable');
 check(await opacity(cells.nth(3).locator('[data-table-cell-select]'))===1,'pressing inside a cell preserves its existing selector');
 await page.mouse.up();check(await panel.locator('[data-grid-toolbar]').count()===0,'a small empty-cell gesture creates no grid selection');
 await hoverTableControls(table);await page.waitForTimeout(240);
 await axis.evaluate(el=>{window.__axisOpacity=[];const sample=()=>{window.__axisOpacity.push(Number(getComputedStyle(el).opacity));window.__axisOpacityFrame=requestAnimationFrame(sample);};sample();});
 await panel.locator('[data-drag-handle][data-block-type=table]').click();await panel.locator('[data-command-menu]').waitFor();await page.waitForTimeout(300);
 const openingSamples=await page.evaluate(()=>{cancelAnimationFrame(window.__axisOpacityFrame);return window.__axisOpacity;});
 check(openingSamples.length>3&&openingSamples.every(value=>value===1),'opening a table menu never hides or fades its retained axis controls for a frame');
 await page.keyboard.press('Escape');await page.mouse.move(5,5);await page.waitForTimeout(450);
 for(const zone of ['column','row','corner']){
  const box=await surface.locator('[data-table-handle-zone='+zone+']').boundingBox();await page.mouse.move(box.x+box.width/2,box.y+box.height/2);
  await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] [data-drag-handle]')?.dataset.blockType==='table');
  check(await panel.locator('[data-drag-handle]').getAttribute('data-block-type')==='table',zone+' selector region activates the whole table handle');
 }
 for(const position of [{x:2,y:15},{x:35,y:15}]){
  await cells.nth(3).hover({position});await page.waitForTimeout(160);
  check(await panel.locator('[data-drag-handle]').getAttribute('data-block-type')==='paragraph','cell interior retains its child handle even near the table left edge');
 }
 await hoverTableControls(table);await page.waitForTimeout(240);
 await axis.evaluate(el=>{window.__axisOpacity=[];const sample=()=>{window.__axisOpacity.push(Number(getComputedStyle(el).opacity));window.__axisOpacityFrame=requestAnimationFrame(sample);};sample();});
 await panel.locator('[data-drag-handle][data-block-type=table]').hover();await page.waitForTimeout(650);check(await panel.locator('[data-command-menu]').count()===0,'table handle hover leaves its block menu closed');await panel.locator('[data-drag-handle][data-block-type=table]').click();await panel.locator('[data-command-menu]').waitFor();await page.waitForTimeout(250);
 const previewSamples=await page.evaluate(()=>{cancelAnimationFrame(window.__axisOpacityFrame);return window.__axisOpacity;});
 check(previewSamples.length>15&&previewSamples.every(value=>value===1),'waiting over a handle and then clicking never hides its table selectors');
 await cells.nth(5).hover();await page.waitForTimeout(260);
 check(await opacity(axis)===1,'the table block menu retains its row and column controls');
 check(await page.locator('[data-editor-panel="editor.right"] [data-table-axis]').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).opacity==='0')),'table menu ownership does not expose an unrelated editor table');
 check(await opacity(cells.nth(5).locator('[data-table-cell-select]'))===0,'a block menu suppresses cell selector hover');
 const exposed=await cells.nth(5).boundingBox();await page.mouse.move(exposed.x+exposed.width-1,exposed.y+exposed.height/2);await page.waitForTimeout(340);
 check(await page.locator('.blocks-table-boundary-guide[data-visible=true]').count()===0,'a block menu suppresses resize hover through the shared lock');
 await page.keyboard.press('Escape');await page.keyboard.press('Escape');
 await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();await panel.locator('[data-grid-toolbar]').waitFor();
 await cells.nth(4).hover();await page.waitForTimeout(300);
 check(await opacity(cells.nth(4).locator('[data-table-cell-select]'))===0,'selection tools suppress other passive cell handles');
 check(await surface.locator('[data-table-axis]').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).pointerEvents!=='none')),'axis controls required to extend the active selection remain available');
 await surface.locator('[data-table-axis=column]').last().click();await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-surface')?.dataset.gridAxis==='column');await surface.locator('[data-table-axis=column]').first().click({modifiers:['Shift']});
 await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-cell-selected]').length===9);
 check(await surface.locator('[data-cell-selected]').count()===9,'the shared lock preserves explicit Shift-click selection extension');
 await page.keyboard.press('Escape');await cells.nth(4).locator('p').click();await page.keyboard.insertText('Selected text');
 await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-cell]')[4]?.textContent==='Selected text');
 await surface.evaluate(el=>{el.focus({preventScroll:true});const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id),leaf=entry.state.leaves.find(leaf=>leaf.text==='Selected text');entry.callback(JSON.stringify({kind:'select',start:0,end:0,text:'',anchor:leaf.start,focus:leaf.start+leaf.text.length}));});
 const textToolbar=panel.locator('[data-floating-panel=selection]');await textToolbar.waitFor();
 await page.mouse.move(5,5);await page.waitForTimeout(300);
 check(await surface.locator('[data-table-axis]').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).opacity==='1'&&getComputedStyle(el).pointerEvents!=='none')),'text selection keeps both row and column selectors visible and interactive');
 check(await page.locator('[data-editor-panel="editor.right"] [data-table-axis]').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).opacity==='0'&&getComputedStyle(el).pointerEvents==='none')),'text selection does not expose unrelated tables in another editor');
 check(await surface.locator('[data-table-cell-select],[data-table-insert],[data-resize-column],[data-resize-row]').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).opacity==='0'&&getComputedStyle(el).pointerEvents==='none')),'retaining axis controls does not unlock cell insertion or resize affordances');
 await textToolbar.locator('[data-format-action=colors]').click();await panel.locator('[data-color-dialog]').waitFor();await page.waitForTimeout(200);
 check(await opacity(axis)===1,'the text color palette preserves the same axis selector ownership');
 await page.keyboard.press('Escape');await surface.press('Alt+F10');await panel.locator('[data-command-menu]').waitFor();await page.waitForTimeout(200);
 check(await opacity(axis)===1,'a cell child block menu retains the same table axes');
 await page.keyboard.press('Escape');await page.keyboard.press('Escape');
 await cells.nth(4).locator('p').click();await page.keyboard.press('Home');await page.keyboard.press('Shift+End');await textToolbar.waitFor();
 await surface.locator('[data-table-axis=row]').last().click();await panel.locator('[data-grid-toolbar]').waitFor();
 await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-cell-selected]').length===3);
 check(await surface.getAttribute('data-grid-axis')==='row','a retained row selector transfers text selection to grid selection');
 await page.keyboard.press('Escape');await cells.nth(4).locator('p').click();
 await cells.nth(4).evaluate(cell=>{const el=cell.closest('.blocks-surface'),data=new DataTransfer();data.setData('text/html','<blockquote><ul><li>Nested item</li></ul></blockquote>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 const quote=cells.nth(4).locator('blockquote');await quote.waitFor();const quoteBox=await quote.boundingBox();await page.mouse.move(quoteBox.x+2,quoteBox.y+8);const quoteId=await quote.getAttribute('data-quote-id');await panel.locator('[data-block-rail='+JSON.stringify(quoteId)+'] button').click();await panel.locator('[data-command-menu]').waitFor();await page.waitForTimeout(220);
 check(await opacity(axis)===1,'a nested quote container menu retains its owning table axes');
 const lastColumn=surface.locator('[data-table-axis=column]').last();await lastColumn.click();await panel.locator('[data-command-menu]').waitFor({state:'hidden'});await panel.locator('[data-grid-toolbar]').waitFor();
 check(await surface.getAttribute('data-grid-axis')==='column','retained table-menu controls can transfer directly to a grid selection');
 const translucent=el=>{const color=getComputedStyle(el).backgroundColor,alpha=Number(color.match(/rgba\([^,]+,[^,]+,[^,]+,\s*([.\d]+)\)/)?.[1]);return alpha>=.75&&alpha<1;};
 const selectors=surface.locator('[data-table-axis]');
 check(await selectors.evaluateAll(nodes=>nodes.every(el=>{const color=getComputedStyle(el).backgroundColor,alpha=Number(color.match(/rgba\([^,]+,[^,]+,[^,]+,\s*([.\d]+)\)/)?.[1]);return alpha>0&&alpha<1;})),'default and selected row and column controls use translucent backgrounds');
 for(const theme of ['light','dark']){
  await surface.evaluate((el,theme)=>el.dataset.theme=theme,theme);await page.waitForTimeout(160);
  check(await lastColumn.evaluate(translucent)&&await axis.evaluate(translucent),theme+' selected and inactive axes preserve background transparency');
 }
 await surface.evaluate(el=>delete el.dataset.theme);await page.keyboard.press('Escape');await lastColumn.hover();await page.waitForTimeout(200);
 check(await lastColumn.evaluate(translucent),'hovered axis uses a translucent highlight without fading its label');
 await mkdir('.preview/table-hover',{recursive:true});await page.screenshot({path:'.preview/table-hover/desktop.png',fullPage:true});await page.setViewportSize({width:390,height:844});await page.screenshot({path:'.preview/table-hover/mobile.png'});
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table hover passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
