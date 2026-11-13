import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),cells=surface.locator('[data-table-cell]'),handle=panel.locator('[data-grid-fill]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function converge(){await page.waitForFunction(()=>{const trees=[...document.querySelectorAll('.panel-footer pre')];return trees.length===2&&trees[0].textContent===trees[1].textContent;});await frames();}
async function choose(index){await cells.nth(index).hover();await cells.nth(index).locator('[data-table-cell-select]').click();await handle.waitFor();}
async function fill(index,cancel=false){const start=await handle.boundingBox(),end=await cells.nth(index).boundingBox();await page.mouse.move(start.x+start.width/2,start.y+start.height/2);await page.mouse.down();await page.mouse.move(end.x+end.width*.75,end.y+end.height*.75,{steps:8});await page.locator('.blocks-table-fill-preview').waitFor();check(await page.locator('.blocks-table-fill-preview').getAttribute('data-invalid')==='false','fill previews a valid rectangle');if(cancel)await page.keyboard.press('Escape');await page.mouse.up();if(!cancel)await page.waitForFunction(index=>{const cells=document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-cell]');return cells[index]?.textContent===cells[0]?.textContent;},index);await converge();}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await cells.nth(8).waitFor();await converge();
 await page.keyboard.press('ControlOrMeta+b');await page.keyboard.insertText('Reusable content');await page.keyboard.press('Enter');await page.keyboard.insertText('Second block');await converge();
 await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-table-cell]')[0]?.querySelectorAll('p').length===2);
 const before=await panel.locator('.panel-footer pre').textContent();
 await choose(0);const handleBox=await handle.boundingBox(),cellBox=await cells.first().boundingBox();
 check(Math.abs(handleBox.x+handleBox.width/2-cellBox.x-cellBox.width)<2&&Math.abs(handleBox.y+handleBox.height/2-cellBox.y-cellBox.height)<2,'fill handle sits at the selected cell bottom-right corner');
 await fill(4,true);check(await panel.locator('.panel-footer pre').textContent()===before,'Escape leaves content unchanged');
 await fill(4);check(await surface.locator('[data-cell-selected]').count()===4,'filled rectangle remains selected');
 for(const index of [0,1,3,4]){
  check(await cells.nth(index).locator('p').allTextContents().then(texts=>texts.join('|')==='Reusable content|Second block'),'fill copies every source block');
  check(await cells.nth(index).locator('strong').count()===2,'fill preserves text formatting');
 }
 check(await cells.nth(2).textContent()==='','cells outside the fill rectangle remain unchanged');
 await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();check(await panel.locator('.panel-footer pre').textContent()===before,'fill and destination replacement undo in one step');
 await page.keyboard.press('Escape');await choose(0);await fill(8);check(await cells.evaluateAll(nodes=>nodes.every(cell=>cell.textContent.includes('Reusable content'))),'fill copies through the whole rectangular range');
 await page.keyboard.press('Escape');await choose(0);await cells.nth(4).locator('p').first().click({modifiers:['Shift']});await panel.locator('[data-grid-action=merge]').click();await converge();
 check(await handle.count()===0,'merged selections do not expose a misleading fill handle');
 check(errors.length===0,'no browser errors: '+errors.join('; '));
 console.log('Table fill passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
