import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const geometry=()=>surface.evaluate(el=>{const block=el.querySelector(':scope > [data-table-id]'),grid=block.querySelector('table'),box=grid.getBoundingClientRect(),bounds=block.getBoundingClientRect(),column=block.querySelector(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] > [data-table-axis=column]').getBoundingClientRect(),scroller=block.querySelector(':scope > .blocks-table-scroller').getBoundingClientRect(),nested=grid.querySelector('[data-table-id]'),inner=nested.querySelector('table').getBoundingClientRect(),innerBox=nested.getBoundingClientRect();return{top:box.top-block.previousElementSibling.getBoundingClientRect().bottom,bottom:block.nextElementSibling.getBoundingClientRect().top-box.bottom,height:bounds.height,gridHeight:box.height,gridTop:box.top,gridBottom:box.bottom,controlVisible:column.top>=scroller.top&&column.bottom<box.top,column:column.toJSON(),scroller:scroller.toJSON(),nestedTop:inner.top-innerBox.top,nestedBottom:innerBox.bottom-inner.bottom,nestedBefore:inner.top-nested.previousElementSibling.getBoundingClientRect().bottom,nestedAfter:nested.nextElementSibling.getBoundingClientRect().top-inner.bottom,surfaceHeight:el.getBoundingClientRect().height};});
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<p>Earlier paragraph</p><p>Before the table</p><table><tr><th>Header</th><th>Notes</th></tr><tr><td><p>Before inner</p><table><tr><td>Nested content</td></tr></table><p>After inner</p></td><td>Details</td></tr></table><p>After the table</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 await surface.locator('[data-table-content]').nth(1).waitFor();await page.mouse.move(5,5);await page.waitForTimeout(300);await frames();
 const before=await geometry();const paragraphGap=await surface.locator(':scope > p').nth(1).evaluate(el=>el.getBoundingClientRect().top-el.previousElementSibling.getBoundingClientRect().bottom);
 check(Math.abs(before.top-before.bottom)<.1,'visible table borders have equal prose spacing while controls are hidden: '+JSON.stringify(before));
 check(Math.abs(before.top-paragraphGap)<.1,'table spacing uses the same gap as neighboring paragraphs without extra chrome reserve');
 check(Math.abs(before.height-before.gridHeight)<.1,'table block flow height equals its visible grid height');
 check(Math.abs(before.nestedTop)<.1&&Math.abs(before.nestedBottom)<.1,'nested tables add no control reserve to cell content spacing');
 check(Math.abs(before.nestedBefore-paragraphGap)<.1&&Math.abs(before.nestedAfter-paragraphGap)<.1,'nested table sibling gaps match document paragraphs');
 check(before.column.width===0,'the inactive column strip has no layout boxes');
 const block=surface.locator(':scope > [data-table-id]'),cell=block.locator(':scope > .blocks-table-scroller > .blocks-table-grid > table > tbody > tr').first().locator(':scope > th').first();
 await cell.hover();await page.waitForTimeout(260);const after=await geometry();
 check(after.controlVisible,'the active column strip stays inside the native scrollport: '+JSON.stringify(after));
 check(before.gridTop===after.gridTop&&before.gridBottom===after.gridBottom&&before.surfaceHeight===after.surfaceHeight,'revealing table controls does not change document geometry');
 const selector=block.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] > [data-table-axis=column]').first();
 await selector.click();await panel.locator('[data-grid-toolbar]').waitFor();check(await surface.locator('[data-cell-selected]').count()===2,'axis selectors stay clickable after spacing compensation');
 await page.keyboard.press('Escape');await page.mouse.move(5,5);await frames();
 await mkdir('.preview/table-spacing',{recursive:true});await page.screenshot({path:'.preview/table-spacing/'+engine+'-desktop.png',fullPage:true});
 await page.setViewportSize({width:900,height:900});await frames();const narrow=await geometry();
 check(Math.abs(narrow.top-narrow.bottom)<.1&&Math.abs(narrow.nestedTop)<.1&&Math.abs(narrow.nestedBottom)<.1,'table spacing stays symmetric in a narrower editor');
 await page.screenshot({path:'.preview/table-spacing/'+engine+'-narrow.png',fullPage:true});
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table spacing passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
