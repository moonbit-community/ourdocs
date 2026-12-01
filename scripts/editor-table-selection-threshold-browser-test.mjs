import {revealTableControls} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),cells=surface.locator('[data-table-cell]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function clear(){await page.keyboard.press('Escape');await frames();}
async function selected(count,message){await frames();check(await surface.locator('[data-cell-selected]').count()===count,message);}
async function begin(locator){const axis=await locator.getAttribute('data-table-axis');if(axis){await revealTableControls(locator);if(axis==='row'){const column=locator.locator('../..').locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] > [data-table-axis=column]').last();await column.hover();await page.waitForTimeout(280);}}const box=await locator.boundingBox();await page.mouse.move(box.x+box.width/2,box.y+box.height*(axis==='row'?.7:.5));await page.mouse.down();await frames();}
async function move(x,y){await page.mouse.move(x,y,{steps:2});await frames();}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await cells.last().waitFor();
 await cells.first().hover();await begin(cells.first().locator('[data-table-cell-select]'));await selected(1,'initial press selects one cell immediately');
 let source=await cells.first().boundingBox(),middle=await cells.nth(4).boundingBox(),lower=await cells.nth(8).boundingBox();
 await move(middle.x+middle.width*.25,middle.y+middle.height*.25);await selected(1,'entering the near quadrant of the next cell does not expand either axis');
 await move(middle.x+middle.width*.75,middle.y+middle.height*.25);await selected(2,'passing the column midpoint expands only horizontally');
 await move(middle.x+middle.width*.75,middle.y+middle.height*.75);await selected(4,'passing both midpoints expands the rectangular selection');
 await move(source.x+source.width*.75,middle.y+middle.height*.75);await selected(4,'returning before the previous column midpoint does not flicker the selection');
 await move(source.x+source.width*.25,middle.y+middle.height*.75);await selected(2,'crossing the previous column midpoint contracts the selection');
 await move(source.x+source.width*.25,source.y+source.height*.25);await selected(1,'returning past the previous row midpoint contracts vertically');
 await page.mouse.up();await clear();
 await cells.last().hover();await begin(cells.last().locator('[data-table-cell-select]'));
 await move(middle.x+middle.width*.75,middle.y+middle.height*.75);await selected(1,'reverse dragging waits beyond the new cell midpoint');
 await move(middle.x+middle.width*.25,middle.y+middle.height*.25);await selected(4,'reverse dragging crosses both new midpoints');await page.mouse.up();await clear();
 const columnHandles=surface.locator('[data-table-axis=column]');await begin(columnHandles.first());
 const column=await columnHandles.nth(1).boundingBox();await move(column.x+2,column.y+column.height/2);await selected(3,'column drag ignores entry before the next selector midpoint');
 await move(column.x+column.width*.75,column.y+column.height/2);await selected(6,'column drag includes the next column beyond its midpoint');await page.mouse.up();await clear();
 await begin(columnHandles.last());await move(column.x+column.width-2,column.y+column.height/2);await selected(3,'reverse column drag waits for the midpoint');
 await move(column.x+column.width*.25,column.y+column.height/2);await selected(6,'reverse column drag includes a column after its midpoint');await page.mouse.up();await clear();
 const rowHandles=surface.locator('[data-table-axis=row]');await begin(rowHandles.first());
 const row=await rowHandles.nth(1).boundingBox();await move(row.x+row.width/2,row.y+2);await selected(3,'row drag ignores entry before the next selector midpoint');
 await move(row.x+row.width/2,row.y+row.height*.75);await selected(6,'row drag includes the next row beyond its midpoint');await page.mouse.up();await clear();
 await begin(rowHandles.last());await move(row.x+row.width/2,row.y+row.height-2);await selected(3,'reverse row drag waits for the midpoint');
 await move(row.x+row.width/2,row.y+row.height*.25);await selected(6,'reverse row drag includes a row after its midpoint');await page.mouse.up();await clear();
 await cells.first().locator('p').click();await page.keyboard.insertText('Copy threshold');await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();
 // Text wrapping can grow rows; fill thresholds use the geometry after editing.
 source=await cells.first().boundingBox();middle=await cells.nth(4).boundingBox();
 const handle=panel.locator('[data-grid-fill]');await begin(handle);
 await move(middle.x+middle.width*.25,middle.y+middle.height*.25);
 let preview=await page.locator('.blocks-table-fill-preview').boundingBox();check(Math.abs(preview.width-source.width)<1&&Math.abs(preview.height-source.height)<1,'fill preview retains only its source before both target midpoints');
 await page.mouse.up();await frames();check(await cells.nth(4).textContent()==='','releasing before the midpoint does not copy into the next cell');
 await begin(handle);await move(middle.x+middle.width*.75,middle.y+middle.height*.75);
 preview=await page.locator('.blocks-table-fill-preview').boundingBox();check(Math.abs(preview.width-(middle.x+middle.width-source.x))<1&&Math.abs(preview.height-(middle.y+middle.height-source.y))<1,'fill preview expands beyond both target midpoints');
 await page.mouse.up();await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-cell]')[4]?.textContent==='Copy threshold');check(true,'releasing beyond midpoint commits the same preview rectangle');
 await clear();await cells.last().locator('p').click();await page.keyboard.insertText('Reverse copy');await cells.last().hover();await cells.last().locator('[data-table-cell-select]').click();await begin(handle);
 lower=await cells.nth(8).boundingBox();middle=await cells.nth(4).boundingBox();
 await move(middle.x+middle.width*.75,middle.y+middle.height*.75);preview=await page.locator('.blocks-table-fill-preview').boundingBox();check(Math.abs(preview.width-lower.width)<1&&Math.abs(preview.height-lower.height)<1,'reverse fill waits before crossing the new cell midpoint');
 await move(middle.x+middle.width*.25,middle.y+middle.height*.25);await page.mouse.up();await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-cell]')[4]?.textContent==='Reverse copy');check(true,'reverse fill copies after crossing both midpoints');
 await clear();await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();await cells.nth(4).locator('p').click({modifiers:['Shift'],position:{x:2,y:4}});await selected(4,'Shift click remains immediate regardless of the clicked half');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table selection thresholds passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
