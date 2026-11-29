import {hoverTableControls,revealTableControls,openTableActions} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {chromium, webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];
page.on('pageerror',error=>errors.push(error.message));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),table=surface.locator('[data-table-content]'),cells=table.locator('[data-table-cell]'),rows=table.locator('tr');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
async function converge(){await page.waitForFunction(()=>{const trees=[...document.querySelectorAll('.panel-footer pre')];return trees.length===2&&trees[0].textContent===trees[1].textContent;});await frames();}
async function undo(){await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();}
async function drag(x,y,dx,dy){await page.mouse.move(x,y);await page.mouse.down();await page.mouse.move(x+dx,y+dy,{steps:6});await page.mouse.up();await converge();}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');
 await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await table.waitFor();await converge();
 for(const index of [3,6]){
  const box=await cells.nth(index).boundingBox();
  await drag(box.x+box.width-1,box.y+box.height/2,40,0);
  check(await table.locator('col').first().evaluate(el=>el.style.width)==='160px','any lower-row border resizes its preceding column');
  await undo();check(await table.locator('col').first().evaluate(el=>el.style.width)==='120px','border resize is one undo action');
 }
 let box=await cells.nth(7).boundingBox();
 await drag(box.x+box.width/2,box.y+box.height-1,0,70);
 check(await rows.nth(2).evaluate(el=>el.style.height)==='115px','a lower border in any column sets the preceding row minimum');
 check(Math.abs((await rows.nth(2).boundingBox()).height-115)<1,'explicit row height expands the visible row');
 await cells.nth(6).locator('p').click();await page.keyboard.insertText('First line\nSecond line\nThird line\nFourth line\nFifth line\nSixth line');await converge();
 check((await rows.nth(2).boundingBox()).height>115,'content grows beyond the row minimum without clipping');
 await undo();box=await cells.nth(7).boundingBox();
 await page.mouse.dblclick(box.x+box.width/2,box.y+box.height-1);await converge();
 check(await rows.nth(2).evaluate(el=>el.style.height)==='45px','double-clicking a row border clears its minimum');
 await undo();check(await rows.nth(2).evaluate(el=>el.style.height)==='115px','clearing row height is undoable');
 await revealTableControls(surface.locator('[data-table-axis=row]').nth(2));await surface.locator('[data-table-axis=row]').nth(2).dblclick();await converge();
 check(await rows.nth(2).evaluate(el=>el.style.height)==='45px','double-clicking the row selector clears its height');
 await undo();await revealTableControls(surface.locator('[data-table-axis=row]').nth(2));await surface.locator('[data-table-axis=row]').nth(2).click();await panel.locator('[data-grid-action=more]').click();await panel.locator('[data-menu-item=reset-size]').click();await converge();
 check(await rows.nth(2).evaluate(el=>el.style.height)==='45px','row More exposes clear row height');
 await page.keyboard.press('Escape');box=await cells.nth(6).boundingBox();await drag(box.x+box.width-1,box.y+box.height/2,35,0);
 box=await cells.nth(6).boundingBox();await page.mouse.dblclick(box.x+box.width-1,box.y+box.height/2);await converge();
 check(await table.locator('col').first().evaluate(el=>el.style.width)==='120px','double-clicking a column border restores default width');
 await revealTableControls(surface.locator('[data-table-axis=column]').first());await surface.locator('[data-table-axis=column]').first().dblclick();await converge();
 check(await table.locator('col').first().getAttribute('data-fill-column')==='true','double-clicking a column selector transfers remaining-width fill');
 const columnSelectors = surface.locator('[data-table-axis=column]');
 const fillArrows = surface.locator('.blocks-table-column-fill-arrows');
 check(await fillArrows.count() === 1 &&
   await columnSelectors.first().getAttribute('aria-description') === 'Uses remaining width',
 'only the fill column displays its new width status');
 check(await fillArrows.evaluate(arrows => {
   const selector = arrows.parentElement.getBoundingClientRect();
   const [left, right] = Array.from(arrows.children, arrow => arrow.getBoundingClientRect());
   return arrows.textContent === '←→' &&
     left.left - selector.left < 12 && selector.right - right.right < 12;
 }), 'the arrows point outward from the edges of the column selector');
 await page.keyboard.press('Escape');box=await cells.nth(6).boundingBox();const fillWidth=box.width;
 await drag(box.x+box.width-1,box.y+box.height/2,25,0);
 check(await table.locator('col[data-fill-column]').count()===0,'resizing a fill column makes its chosen width explicit');
 check(await fillArrows.count() === 0 &&
   await columnSelectors.first().getAttribute('aria-description') === null,
 'setting a fixed width clears the visual and accessible fill status');
 check(Math.abs(parseFloat(await table.locator('col').first().evaluate(el=>el.style.width))-fillWidth-25)<2,'fill column can resize from a lower border');
 box=await cells.nth(4).boundingBox();await drag(box.x+box.width/2,box.y+box.height-1,0,50);
 const corner = surface.locator('[data-table-axis=table]');
 await revealTableControls(corner);
 await corner.click();
 await panel.locator('[data-grid-action=more]').click();
 await panel.locator('[data-menu-item=table-reset-row-heights]').click();
 await converge();
 check(await rows.evaluateAll(nodes => nodes.every(el => el.style.height === '45px')), 'whole-table selection More clears every row minimum');
 await undo();
 check(await rows.nth(1).evaluate(el => el.style.height) !== '45px', 'reset from the whole-table selection menu is undoable');
 await page.keyboard.press('Escape');
 await openTableActions(surface.locator('[data-table-id]'));await panel.locator('[data-menu-item=table-reset-row-heights]').click();await converge();
 check(await rows.evaluateAll(nodes=>nodes.every(el=>el.style.height==='45px')),'table menu clears every row minimum');
 await undo();check(await rows.nth(1).evaluate(el=>el.style.height)!=='45px','clearing all row heights is one undo action');
 await page.keyboard.press('Escape');await panel.locator('[data-grid-toolbar]').waitFor({state:'hidden'});await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();await cells.nth(4).locator('p').click({modifiers:['Shift']});await panel.locator('[data-grid-action=merge]').click();await converge();await page.keyboard.press('Escape');
 const merged=cells.first(),mergedBox=await merged.boundingBox();
 await page.mouse.move(mergedBox.x+mergedBox.width/2,mergedBox.y+mergedBox.height/2);await frames();
 check(await surface.getAttribute('data-grid-resize-axis')==='','a merged cell has no resize hit target along hidden internal borders');
 await drag(mergedBox.x+mergedBox.width-1,mergedBox.y+mergedBox.height*.7,20,0);
 check(parseFloat(await table.locator('col').nth(1).evaluate(el=>el.style.width))===140,'a merged outer border resizes its final spanned column');
 await undo();const oldHeight=await rows.nth(1).evaluate(el=>el.style.height);
 box=await merged.boundingBox();await page.mouse.move(box.x+box.width/2,box.y+box.height-1);await page.mouse.down();await page.mouse.move(box.x+box.width/2,box.y+box.height+50);await page.evaluate(()=>window.dispatchEvent(new Event('blur')));await page.mouse.up();await converge();
 check(await rows.nth(1).evaluate(el=>el.style.height)===oldHeight,'interrupted row resize restores its stored minimum');
 box=await merged.boundingBox();await page.mouse.move(box.x+box.width/2,box.y+box.height-1);await page.mouse.down();await page.mouse.move(box.x+box.width/2,box.y+box.height+50);await page.keyboard.press('Escape');await page.mouse.up();await converge();
 check(await rows.nth(1).evaluate(el=>el.style.height)===oldHeight,'Escape cancels row resize without committing changes');
 check(errors.length===0,'no browser errors: '+errors.join('; '));
 console.log('Table sizing passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
