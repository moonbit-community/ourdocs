import {hoverTableControls,revealTableControls,selectWholeTable,openTableActions} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
if(fallback)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),peer=page.locator('[data-editor-panel="editor.right"]'),surface=panel.locator('.blocks-surface');
const table=surface.locator('[data-table-content]'),cells=table.locator('[data-table-cell]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;function check(value,message){assert.ok(value,message);assertions++;}
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
const gripStyle = button => button.locator('.blocks-drag-grip-icon').evaluate(icon => {
 const svg = icon.querySelector('svg');
 const style = getComputedStyle(svg);
 return {drawing: svg.outerHTML, color: style.color, width: style.width, height: style.height};
});
const gripInsets = (button, sectionWidth = null) => button.evaluate((el, sectionWidth) => {
 const box = el.getBoundingClientRect();
 const icon = el.querySelector('.blocks-drag-grip-icon svg').getBoundingClientRect();
 const width = sectionWidth ?? box.width;
 return [width, icon.left - box.left, box.left + width - icon.right];
}, sectionWidth);
async function checkDropPlaceholder(axis){
 const placeholder=page.locator('[data-table-drop-placeholder]:not([hidden])');await placeholder.waitFor();
 const actual=await placeholder.evaluate(el=>{const css=getComputedStyle(el),box=el.getBoundingClientRect();return{opacity:css.opacity,visibility:css.visibility,width:box.width,height:box.height,passive:el.hasAttribute('data-hover-affordance')};});
 check(actual.opacity==='1'&&actual.visibility==='visible'&&!actual.passive&&(axis==='row'?actual.height===2&&actual.width>100:actual.width===2&&actual.height>50),axis+' drop placeholder remains visibly painted while hover controls are suppressed');
}

async function converge(){await page.waitForFunction(()=>{const trees=[...document.querySelectorAll('.panel-footer pre')];return trees.length===2&&trees[0].textContent===trees[1].textContent;});await frames();}
async function axis(kind,index,action){
 const target=surface.locator(`[data-table-axis=${kind}]`).nth(index);await revealTableControls(target);const key=await target.getAttribute('data-table-target');await target.click();await page.waitForFunction(({kind,key})=>{const root=document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');return root.dataset.gridAxis===kind&&root.dataset.gridTarget===key;},{kind,key});
 const toolbar=panel.locator('[data-grid-toolbar]');await toolbar.waitFor();
 if(action){
  const button=toolbar.locator('[data-grid-action="'+action+'"],[data-format-action="'+action.replace(/^format:/,'')+'"]');
  if(await button.count())await button.click();
  else{await toolbar.locator(action.startsWith('align-')||action.startsWith('vertical-')?'[data-format-action=alignment]':'[data-grid-action=more]').click();const menu=panel.locator('[data-menu-component]');await menu.waitFor();await menu.locator(`[data-menu-item=${action}]`).click();await menu.waitFor({state:'hidden'});}
  await converge();
 }
 return toolbar;
}
async function clearGrid(){for(let i=0;i<2&&await panel.locator('[data-table-selection]').count();i++){await page.keyboard.press('Escape');await frames();}}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/table');await panel.locator('[data-command-id=table]').click();await table.waitFor();await converge();
 check(await table.locator('tr').count()===3&&await cells.count()===9,'table insertion creates exactly three rows and three columns');
 check(await table.getAttribute('data-table-alignment')==='center','newly inserted tables default to centered block alignment');
 check(await table.locator('tr').first().locator('th[scope=col]').count()===3,'the first row is a semantic column header');
 check(await table.locator('col[data-fill-column]').count()===1&&await table.locator('col').last().getAttribute('data-fill-column')==='true','only the last column absorbs remaining width');
 const widths=await table.locator('tr').first().locator('th,td').evaluateAll(nodes=>nodes.map(el=>el.getBoundingClientRect().width));
 check(widths[0]===120&&widths[1]===120&&widths[2]>120,'fixed columns retain widths while the final column fills the editor');
 for(const index of [0,1,2]){
  await axis('column',index,'fill');await clearGrid();
  check(await surface.locator('.blocks-table-scroller').evaluate(el=>el.scrollWidth===el.clientWidth),'a fill column at any position does not create spurious horizontal scrolling');
 }
 await cells.first().locator('p').click();
 await page.keyboard.insertText('Name');await page.keyboard.press('Tab');await page.keyboard.insertText('Notes');await page.keyboard.press('Tab');await page.keyboard.insertText('Status');await converge();
 check(JSON.stringify(await table.locator('tr').first().locator('[data-block-id]').allTextContents())===JSON.stringify(['Name','Notes','Status']),'typing and Tab navigation stay in the intended cells');
 await page.keyboard.press('Shift+Tab');await page.keyboard.press('Enter');await page.keyboard.insertText('More detail');await converge();check(await cells.nth(1).locator('p').count()===2,'Enter creates an independent paragraph inside the same cell');
 const paragraph=cells.nth(0).locator('p').first();await paragraph.click({position:{x:1,y:8}});await page.keyboard.press('Home');const original=(await state()).text;await page.keyboard.press('Backspace');await converge();check((await state()).text===original&&await cells.count()===9,'Backspace at the first position neither exits nor destroys a cell');
 const notes=cells.nth(1).locator('p').first();
 await notes.click({position:{x:1,y:8}});await page.keyboard.press('Home');
 const notesStart=(await state()).focus;
 await page.keyboard.press('Backspace');await frames();
 check((await state()).focus===notesStart&&(await state()).text===original,'Backspace at the start of a populated cell keeps its caret and text');
 await page.keyboard.press('Shift+Tab');await frames();
 check((await state()).focus===(await state()).leaves[0].start,'Shift+Tab goes to the previous cell even when the current cell has text');
 await cells.nth(3).locator('p').click();await page.keyboard.press('Backspace');await frames();
 const statusLeaf=(await state()).leaves.find(leaf=>leaf.text==='Status');
 check((await state()).focus===statusLeaf.start+statusLeaf.text.length&&(await state()).text===original,'Backspace in a blank cell moves to the previous row’s last cell without modifying either cell');
 await axis('column',1);check(await surface.locator('[data-cell-selected]').count()===3,'a column selector highlights the complete column');check(await panel.locator('[data-drag-handle]').isVisible()===false,'grid selection hides the global block handle');await page.keyboard.press('Backspace');await converge();check(await table.locator('tr').first().locator('[data-block-id]').allTextContents().then(values=>values[0]==='Name'&&values.at(-1)==='Status'),'clearing a selected column preserves other columns');check(await cells.nth(1).locator('p').count()===1&&await cells.nth(1).locator('p').textContent()==='','clearing cell content retains one empty paragraph');
 await clearGrid();await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();check(await cells.nth(1).locator('p').count()===2,'one undo restores the cleared column and its paragraph structure');
 await axis('column',0,'after');check(await table.locator('col').nth(1).evaluate(el=>el.style.width)==='120px','inserted columns use the 120-pixel default');await clearGrid();check(await table.locator('col').count()===4&&await cells.count()===12,'insert-column menu updates the complete rectangular grid');await axis('column',1,'delete');check(await table.locator('col').count()===3&&await cells.count()===9,'delete-column removes only the chosen column');
 await axis('row',1,'after');await clearGrid();check(await table.locator('tr').count()===4&&await cells.count()===12,'insert-row menu creates complete editable cells');await axis('row',2,'delete');check(await table.locator('tr').count()===3,'delete-row targets the chosen stable row identity');
 const grip=surface.locator('[data-resize-column]').first(),box=await grip.boundingBox();await page.mouse.move(box.x+box.width/2,box.y+box.height/2);await page.mouse.down();await page.mouse.move(box.x+box.width/2+44,box.y+box.height/2,{steps:6});await page.locator('.blocks-table-resize-guide').waitFor();check(await table.locator('col').first().evaluate(el=>parseFloat(el.style.width))===164,'column drag previews width before committing');await page.mouse.up();await converge();check(await table.locator('col').first().evaluate(el=>parseFloat(el.style.width))===164,'column width commits at pointer release');await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();check(await table.locator('col').first().evaluate(el=>parseFloat(el.style.width))===120,'column resize is one undo step');
 await axis('column',0);const fillMarkup=await panel.locator('[data-grid-action=fill]').innerHTML();await panel.locator('[data-grid-action=fill]').click();await converge();check(await panel.locator('[data-grid-action=fill]').getAttribute('aria-pressed')==='true'&&await panel.locator('[data-grid-action=fill]').innerHTML()===fillMarkup,'fill mode changes highlight without changing its icon');await clearGrid();check(await table.locator('col').first().getAttribute('data-fill-column')==='true'&&await table.locator('col[data-fill-column]').count()===1,'fill mode can transfer to any column');await axis('column',0,'fill');await clearGrid();check(await table.locator('col[data-fill-column]').count()===0,'a table may have no fill column');await axis('column',2,'fill');await clearGrid();
 await axis('column',1);check(await surface.locator('[data-cell-selected]').evaluateAll(nodes=>nodes.every((el,index)=>{const css=getComputedStyle(el,'::after');return css.borderLeftWidth==='2px'&&css.borderRightWidth==='2px'&&css.borderTopWidth===(index===0?'2px':'0px')&&css.borderBottomWidth===(index===nodes.length-1?'2px':'0px');})),'column selection draws only its outer perimeter');await clearGrid();
 await axis('row',1);check(await surface.locator('[data-cell-selected]').evaluateAll(nodes=>nodes.every((el,index)=>{const css=getComputedStyle(el,'::after');return css.borderTopWidth==='2px'&&css.borderBottomWidth==='2px'&&css.borderLeftWidth===(index===0?'2px':'0px')&&css.borderRightWidth===(index===nodes.length-1?'2px':'0px');})),'row selection draws only its outer perimeter');await clearGrid();
 const block=surface.locator('[data-table-id]'),handle=block.locator(':scope > [data-table-axis-controls] > [data-table-block-handle]');
 await cells.first().locator('p').hover();
 await page.waitForFunction(() => getComputedStyle(document.querySelector('[data-editor-panel="editor.left"] [data-table-block-handle]')).opacity === '1');
 const alignedHandle = await handle.evaluate(button => {
  const corner = button.parentElement.querySelector('[data-table-axis=table]').getBoundingClientRect();
  const box = button.getBoundingClientRect();
  const editor = button.closest('.blocks-surface');
  return Math.abs(box.height-parseFloat(getComputedStyle(editor).lineHeight)) < .1 &&
    box.top === corner.top && box.width === corner.width && box.right < corner.left;
 });
 check(alignedHandle, 'the table block handle uses the paragraph line height and aligns with the selectors');
 const tableGripStyle = await gripStyle(handle);
 const tableGripInsets = await gripInsets(handle);
 assert.deepEqual(tableGripInsets, [20, 1, 1], 'the table block grip sits in a 20px slot');
 await handle.click();
 let menu=panel.locator('[data-command-menu]');await menu.waitFor();
 check(await menu.getAttribute('data-menu-target')===await block.getAttribute('data-table-id')&&await panel.locator('[data-table-selection]').count()===0,'the table handle opens block actions independently of whole-table selection');
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});
 menu=await openTableActions(block);
 const headerRow=menu.getByRole('menuitemcheckbox',{name:'Header row',exact:true}),headerColumn=menu.getByRole('menuitemcheckbox',{name:'Header column',exact:true});
 check(await headerRow.getAttribute('aria-checked')==='true'&&await headerColumn.getAttribute('aria-checked')==='false','fixed header labels expose independent switch states');
 await headerColumn.click();await menu.waitFor({state:'hidden'});await converge();menu=await openTableActions(block);check(await table.locator('th[scope=row]').count()===2&&await headerColumn.getAttribute('aria-checked')==='true','table block menu enables the first-column row headers');
 await headerRow.click();await menu.waitFor({state:'hidden'});await converge();menu=await openTableActions(block);check(await table.locator('th[scope=col]').count()===0&&await table.locator('th[scope=row]').count()===3,'header row and header column toggles are independent');
 check(await table.locator('tr').count()===3&&await cells.count()===9&&await headerRow.isVisible(),'header switches keep both the grid dimensions and menu unchanged');await page.keyboard.press('Escape');
 for(const alignment of ['center','right','left']){
  await axis('column',1,'align-'+alignment);await clearGrid();
  check(await table.locator('tr').evaluateAll((rows,value)=>rows.every(row=>getComputedStyle(row.children[1]).textAlign===value),alignment),'column text alignment applies to every cell in that column');
  check(await peer.locator('[data-table-content] tr').evaluateAll((rows,value)=>rows.every(row=>getComputedStyle(row.children[1]).textAlign===value),alignment),'column text alignment syncs to the other writer');
 }
 await axis('row',1,'align-right');await clearGrid();
 check(await table.locator('tr').nth(1).locator('td,th').evaluateAll(cells=>cells.every(cell=>getComputedStyle(cell).textAlign==='right')),'row toolbar aligns all selected cells horizontally');
 await axis('column',1);
 await panel.locator('[data-format-action=alignment]').click();await panel.locator('[data-menu-component]').waitFor();check(await panel.locator('[data-menu-item^="align-"][aria-checked=true]').count()===0,'mixed cell alignment leaves all horizontal choices unchecked');await page.keyboard.press('Escape');
 await clearGrid();await axis('row',1,'align-left');await clearGrid();await axis('column',1,'align-left');await clearGrid();
 await axis('column',2,'fill');await clearGrid();
 for(const alignment of ['center','left']){
  menu=await openTableActions(block);await menu.locator('[data-command-id=table-alignment]').hover();await menu.locator(`[data-command-id=table-align-${alignment}]`).click();await converge();
  await peer.locator(`[data-table-content][data-table-alignment=${alignment}]`).waitFor();
  const geometry=await table.evaluate(el=>{const parent=el.closest('.blocks-table-scroller'),style=getComputedStyle(parent);return{left:el.getBoundingClientRect().left,right:el.getBoundingClientRect().right,parent:parent.getBoundingClientRect().toJSON(),paddingLeft:parseFloat(style.paddingLeft),paddingRight:parseFloat(style.paddingRight)};});
  check(await table.getAttribute('data-table-alignment')===alignment&&await peer.locator('[data-table-content]').getAttribute('data-table-alignment')===alignment,'table alignment is saved and synced');
  if(alignment==='center')check(Math.abs(geometry.left-(geometry.parent.left+geometry.paddingLeft)-(geometry.parent.right-geometry.paddingRight-geometry.right))<2,'fixed-width table is centered in its available document width');
  else check(Math.abs(geometry.left-geometry.parent.left-geometry.paddingLeft)<2,'fixed-width table can return to left alignment');
 }
 await axis('column',2,'fill');await clearGrid();
 await cells.last().locator('p').click();await page.keyboard.press('Tab');await converge();check(await table.locator('tr').count()===3,'Tab at the final cell exits the table without adding a row');
 await cells.last().locator('p').click();await page.keyboard.insertText('中文 😀');await converge();await peer.locator('[data-table-cell]').last().getByText('中文 😀',{exact:true}).waitFor();check(await peer.locator('[data-table-cell]').last().locator('p').textContent()==='中文 😀','cell text and Unicode converge on the other writer');
 await page.setViewportSize({width:390,height:844});await block.scrollIntoViewIfNeeded();await frames();check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'narrow layouts scroll only the table rather than the page');
 await page.setViewportSize({width:1440,height:1100});await block.scrollIntoViewIfNeeded();await frames();
 await axis('column',1);check(await panel.locator('[data-menu-component]').count()===0,'selecting a column opens a floating toolbar without an axis menu');
 const toolbar=panel.locator('[data-grid-toolbar]'),tb=await toolbar.boundingBox(),selected=await surface.locator('[data-cell-selected]').evaluateAll(nodes=>({top:Math.min(...nodes.map(n=>n.getBoundingClientRect().top)),bottom:Math.max(...nodes.map(n=>n.getBoundingClientRect().bottom))}));
 check(tb.y+tb.height<=selected.top||tb.y>=selected.bottom,'column toolbar avoids covering its selected cells when space is available');
 await toolbar.locator('[data-grid-action=copy]').focus();const scroll=await page.evaluate(()=>scrollY);await page.keyboard.press('ArrowRight');check(await toolbar.evaluate(el=>{const buttons=[...el.querySelectorAll('button:not(:disabled)')],copy=buttons.findIndex(button=>button.dataset.clipboardAction==='copy');return document.activeElement===buttons[copy+1];}),'toolbar supports arrow-key navigation');check(await page.evaluate(()=>scrollY)===scroll,'toolbar arrow navigation does not scroll the page');await clearGrid();
 await axis('column',1);
 for(const target of [cells.last().locator('p'),surface.locator(':scope > p').last(),peer.locator('[data-block-id]').first()]){
  await target.hover();await page.waitForTimeout(450);
  check(await toolbar.isVisible()&&await page.locator('[data-drag-handle]:visible').count()===0,'grid selection pins its toolbar and suppresses block handle hover across editors');
  check(await page.locator('[data-command-menu]').count()===0,'grid selection never opens another block menu on hover');
 }
 await clearGrid();
 const sizeBefore=await table.locator('tr').evaluateAll(rows=>rows.map(row=>row.getBoundingClientRect().height));
 for(let index=0;index<3;index++){await axis('row',index);check(JSON.stringify(await table.locator('tr').evaluateAll(rows=>rows.map(row=>row.getBoundingClientRect().height)))===JSON.stringify(sizeBefore),'switching the selected row never changes row heights');const position=await toolbar.boundingBox(),row=await table.locator('tr').nth(index).boundingBox();if(position.y+position.height<row.y)check(Math.abs(row.y-position.y-position.height-8)<1,'row toolbar keeps an eight-pixel gap above its actual row');await clearGrid();}
 await axis('column',0);const beforeMore=await toolbar.boundingBox();await toolbar.locator('[data-grid-action=more]').click();await panel.locator('[data-menu-component]').waitFor();await frames();const afterMore=await toolbar.boundingBox();check(Math.abs(beforeMore.y-afterMore.y)<1&&Math.abs(beforeMore.x-afterMore.x)<1,'opening More leaves the grid toolbar in the same anchored position');await page.keyboard.press('Escape');await clearGrid();
 const firstColumnBoundary=surface.locator('[data-table-insert=column][data-insert-after=false]').nth(1);await firstColumnBoundary.hover();
 const guide=page.locator('.blocks-table-insert-guide:not([hidden])');await guide.waitFor();const gb=await guide.boundingBox(),gridBox=await table.boundingBox();check(Math.abs(gb.y-gridBox.y)<1&&Math.abs(gb.height-gridBox.height)<1,'column insertion guide matches the grid height');await firstColumnBoundary.click();await converge();check(await table.locator('col').count()===4,'boundary plus inserts a column at the intended position');
 await axis('column',1,'delete');
 const rowBoundary=surface.locator('[data-table-insert=row][data-insert-after=false]').nth(1);await rowBoundary.hover();await guide.waitFor();await rowBoundary.click();await converge();check(await table.locator('tr').count()===4,'boundary plus inserts a complete row');await axis('row',1,'delete');

 await clearGrid();
 await axis('column',0,'format:bold');check(await cells.first().locator('strong').textContent()==='Name','column toolbar applies rich formatting to the chosen column');await clearGrid();
 await axis('column',0,'colors');const palette=panel.locator('[data-grid-colors]');await palette.waitFor();await palette.getByRole('radiogroup',{name:'Text color',exact:true}).getByRole('radio',{name:'Blue text',exact:true}).click();await converge();check(await cells.first().locator('[data-text-color=blue]').count()===1,'grid color palette applies text color to selected cells');await clearGrid();
 const gridColor=await axis('column',0);
 check(await gridColor.locator('.editor-color-split .editor-color-apply').count()===1&&await gridColor.locator('.editor-color-split .editor-color-menu').count()===1,'grid toolbar reuses the text-selection color split button');
 await gridColor.locator('[data-format-action=apply-color]').click();await converge();
 check(await cells.first().locator('[data-text-color]').count()===0,'shared primary color button clears the active text color');
 await gridColor.locator('[data-format-action=colors]').click();await palette.waitFor();
 await palette.getByRole('radiogroup',{name:'Background color',exact:true}).getByRole('radio',{name:'Light yellow background',exact:true}).click();await converge();
 check(await cells.first().locator('[data-background-color=lightYellow]').count()===1,'shared palette applies cell-selection background formatting');await clearGrid();
 const rowIds=await table.locator('tr').evaluateAll(rows=>rows.map(row=>row.dataset.tableRow));await axis('row',0);const drag=toolbar.locator('[data-grid-drag]'),dragBox=await drag.boundingBox(),rowBox=await table.locator('tr').last().boundingBox();await page.mouse.move(dragBox.x+dragBox.width/2,dragBox.y+dragBox.height/2);await page.mouse.down();await page.mouse.move(rowBox.x+40,rowBox.y+rowBox.height-4,{steps:8});check(await toolbar.isVisible()===false&&await page.locator('[data-drag-preview=row] table').count()===1,'row drag replaces the toolbar with a structured shared drag preview');check(await page.locator('[data-drag-preview=row] button').count()===0,'row drag preview excludes axis controls');await checkDropPlaceholder('row');await page.mouse.up();check(await page.locator('[data-table-drop-placeholder]:not([hidden])').count()===0,'completing a row drop hides its active placeholder');await converge();check(await table.locator('tr').last().getAttribute('data-table-row')===rowIds[0],'toolbar drag handle reorders the selected row');await clearGrid();await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();check(JSON.stringify(await table.locator('tr').evaluateAll(rows=>rows.map(row=>row.dataset.tableRow)))===JSON.stringify(rowIds),'one undo restores row order');
 const columnIds=await cells.first().evaluate(el=>[...el.parentElement.children].map(cell=>cell.dataset.cellColumn));await axis('column',0);const columnDragBox=await drag.boundingBox(),lastColumnBox=await table.locator('tr').first().locator('td,th').last().boundingBox();await page.mouse.move(columnDragBox.x+columnDragBox.width/2,columnDragBox.y+columnDragBox.height/2);await page.mouse.down();await page.mouse.move(lastColumnBox.x+lastColumnBox.width-6,lastColumnBox.y+20,{steps:8});check(await toolbar.isVisible()===false&&await page.locator('[data-drag-preview=column] table').count()===1,'column drag uses the same structured preview while hiding the toolbar');await checkDropPlaceholder('column');await page.mouse.up();check(await page.locator('[data-table-drop-placeholder]:not([hidden])').count()===0,'completing a column drop hides its active placeholder');await converge();check(await table.locator('tr').first().locator('td,th').last().getAttribute('data-cell-column')===columnIds[0],'toolbar drag handle reorders the selected column');await clearGrid();await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();
 await cells.first().locator('p').hover();await page.waitForFunction(()=>{const panel=document.querySelector('[data-editor-panel="editor.left"]'),leaf=panel.querySelector('[data-table-cell] [data-block-id]');return panel.querySelector('[data-block-rail]')?.dataset.blockRail===leaf.dataset.blockId;});
 await page.waitForFunction(() => getComputedStyle(document.querySelector('[data-editor-panel="editor.left"] [data-table-block-handle]')).opacity === '1');
 check(await handle.evaluate(el => !el.hasAttribute('data-motion') && getComputedStyle(el).animationName === 'none') && await panel.locator('[data-drag-handle][data-block-type=paragraph]').isVisible(),'the fixed table handle and the moving child handle can appear together');
 assert.deepEqual(await gripStyle(panel.locator('[data-drag-handle][data-block-type=paragraph]')),
  tableGripStyle, 'the table block and cell child share the same grip drawing, size and color');
 assert.deepEqual(await gripInsets(panel.locator('[data-drag-handle][data-block-type=paragraph]'), 20),
  tableGripInsets, 'the ordinary block grip uses the same horizontal inset in its leading section');
 await panel.locator('[data-drag-handle][data-block-type=paragraph]').click();menu=panel.locator('[data-command-menu]');await menu.waitFor();const childTarget=await menu.getAttribute('data-menu-target');await cells.last().locator('p').hover();await page.waitForTimeout(450);check(await menu.getAttribute('data-menu-target')===childTarget,'child block menu retains its target while hovering other blocks');await menu.locator('[data-command-id=insert]').click();await converge();check(await cells.first().locator('p').count()===2,'shared child-block menu inserts inside the same cell');await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();
 await revealTableControls(handle);await handle.click();menu=panel.locator('[data-command-menu]');await menu.waitFor();check(await menu.locator('[data-command-id=insert-before]').count()===1&&await menu.locator('[data-command-id=insert]').count()===1,'table block menu includes the shared sibling insertion actions');await menu.locator('[data-command-id=insert-before]').click();await menu.waitFor({state:'hidden'});await panel.locator('[data-grid-toolbar]').waitFor({state:'hidden'});await converge();check(await surface.locator(':scope > p').first().evaluate(el=>el.nextElementSibling?.matches('[data-table-id]')),'shared container insertion creates a paragraph outside and before the whole table');await page.keyboard.insertText('Inserted above');await converge();check(await surface.locator(':scope > p').first().textContent()==='Inserted above','typing after Insert above remains before the table');await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();
 await cells.nth(0).locator('p').click();await page.keyboard.press('ControlOrMeta+Enter');await frames();check((await state()).focus===(await state()).leaves[1].start,'Cmd/Ctrl+Enter submits a top-level cell and enters the next column');
 await table.locator('tr').first().locator('[data-table-cell]').last().locator('p').click();await page.keyboard.press('ControlOrMeta+Enter');await converge();check(await table.locator('tr').count()===4,'Cmd/Ctrl+Enter at any row end inserts a new row below');await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();
 await axis('row',1,'vertical-bottom');await clearGrid();
 check(await table.locator('tr').nth(1).locator('td,th').evaluateAll(cells=>cells.every(cell=>getComputedStyle(cell).verticalAlign==='bottom')),'row alignment menu applies bottom alignment to its cells');
 await axis('column',0,'vertical-middle');await clearGrid();
 check(await table.locator('tr').evaluateAll(rows=>rows.every(row=>getComputedStyle(row.children[0]).verticalAlign==='middle')),'vertical alignment is stored per cell across a column');
 const aligned=await axis('column',0);await aligned.locator('.editor-alignment-split .editor-split-primary').click();await converge();check(await table.locator('tr').evaluateAll(rows=>rows.every(row=>getComputedStyle(row.children[0]).textAlign==='center')),'alignment split primary applies horizontal center without opening a menu');check(await panel.locator('[data-menu-component]').count()===0,'direct alignment action leaves its menu closed');await clearGrid();
 const sourceBlock=cells.first().locator('p').first(),sourceId=await sourceBlock.getAttribute('data-block-id');
 await sourceBlock.hover();await page.waitForFunction(id=>document.querySelector('[data-editor-panel="editor.left"] [data-block-rail]')?.dataset.blockRail===id,sourceId);
 const childHandle = panel.locator(`[data-block-rail=${JSON.stringify(sourceId)}] [data-drag-handle]`);
 const outsideParagraph = surface.locator(':scope > p[data-empty-paragraph]').last();
 await outsideParagraph.waitFor();
 await childHandle.hover();
 const sourceBounds = await sourceBlock.boundingBox();
 await page.mouse.down();
 await page.mouse.move(sourceBounds.x + sourceBounds.width / 2, sourceBounds.y + sourceBounds.height / 2);
 await sourceBlock.locator('xpath=self::*[@data-drag-source="origin"]').waitFor();
 // Start over the source so a temporary insertion slot cannot shift the target.
 await frames();
 const outside = await outsideParagraph.boundingBox();
 await page.mouse.move(outside.x + 50, outside.y + outside.height / 2);
 await outsideParagraph.and(surface.locator('[data-drop-placement="replace-empty"]')).waitFor();
 await page.mouse.up();await converge();
 check(await surface.locator(':scope > [data-block-id]').evaluateAll((nodes,id)=>nodes.some(node=>node.dataset.blockId===id),sourceId),'cell child blocks can be dragged out to the document scope');
 check(await cells.first().locator('p').count()===1&&await cells.first().locator('p').textContent()==='','moving the only child out retains an empty paragraph in its cell');
 await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();check(await cells.first().locator('p').first().getAttribute('data-block-id')===sourceId,'undo restores the child to its cell');
 await axis('column',0);await surface.locator('[data-table-axis=column]').nth(2).click({modifiers:['Shift']});await frames();
 check(await surface.locator('[data-cell-selected]').count()===9,'Shift click selects the complete contiguous column interval');
 await panel.locator('[data-format-action=alignment]').click();await panel.locator('[data-menu-item=align-right]').click();await converge();check(await cells.evaluateAll(nodes=>nodes.every(cell=>getComputedStyle(cell).textAlign==='right')),'multi-column selection formats its complete range');await clearGrid();
 const rowSelectors=surface.locator('[data-table-axis=row]');await revealTableControls(rowSelectors.first());
 // Leave the shared child handle and await its retirement before using gutter coordinates.
 await surface.locator('[data-table-axis=column]').last().hover();await panel.locator('[data-block-rail]').waitFor({state:'detached'});
 const rowEnd=await rowSelectors.last().boundingBox();await rowSelectors.first().hover();await page.mouse.down();
 await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] [data-table-axis=row]')?.getAttribute('aria-pressed')==='true');
 await page.mouse.move(rowEnd.x+rowEnd.width/2,rowEnd.y+rowEnd.height*.75,{steps:6});await page.mouse.up();await frames();check(await surface.locator('[data-cell-selected]').count()===9,'dragging row selectors creates one contiguous row selection');await clearGrid();
 const cellSelector=cells.first().locator('[data-table-cell-select]');await cells.first().hover();await cellSelector.click();await frames();check(await surface.locator('[data-cell-selected]').count()===1&&await toolbar.isVisible(),'single cell selection opens the common floating toolbar');
 await cells.nth(4).locator('p').click({modifiers:['Shift']});await frames();check(await surface.locator('[data-cell-selected]').count()===4,'Shift clicking another cell expands the original cell into a rectangle');
 await toolbar.locator('[data-format-action=alignment]').click();await panel.locator('[data-menu-item=vertical-bottom]').click();await converge();check(await surface.locator('[data-cell-selected]').evaluateAll(nodes=>nodes.every(cell=>getComputedStyle(cell).verticalAlign==='bottom')),'rectangle selection shares the alignment menu');await clearGrid();
 const cellA=await cells.first().locator('[data-table-cell-select]').boundingBox(),cellB=await cells.nth(8).boundingBox();await page.mouse.move(cellA.x+cellA.width/2,cellA.y+cellA.height/2);await page.mouse.down();await page.mouse.move(cellB.x+cellB.width*.75,cellB.y+cellB.height*.75,{steps:8});await page.mouse.up();await frames();check(await surface.locator('[data-cell-selected]').count()===9,'cell selection handle supports dragging a rectangular range');check(await toolbar.locator('[data-grid-drag]').count()===0,'cell rectangle does not expose row or column reorder actions');await clearGrid();
 await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();await cells.nth(4).locator('p').click({modifiers:['Shift']});await frames();
 await toolbar.locator('[data-grid-action=merge]').click();await converge();
 check(await cells.count()===6&&await cells.first().getAttribute('rowspan')==='2'&&await cells.first().getAttribute('colspan')==='2','rectangle merge renders a native spanning cell');
 check((await cells.first().textContent()).includes('Name')&&(await cells.first().textContent()).includes('More detail'),'merge preserves selected cell contents');
 await clearGrid();await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();await frames();check(await toolbar.locator('[data-grid-action=split]').count()===1,'selecting a merged cell exposes the shared split action');
 await toolbar.locator('[data-grid-action=split]').click();await converge();check(await cells.count()===9&&await cells.first().getAttribute('colspan')==='1','split restores the rectangular grid');check((await cells.first().textContent()).includes('Name')&&(await cells.first().textContent()).includes('More detail'),'split keeps combined content in its top-left cell');await clearGrid();
 await surface.focus();await page.keyboard.press('ControlOrMeta+z');await converge();check(await cells.count()===6,'split is one undo step');await page.keyboard.press('ControlOrMeta+z');await converge();check(await cells.count()===9,'merge is one undo step');
 for(const axisName of ['column','row']){
  const point=await surface.locator(`[data-table-insert=${axisName}][data-insert-after=true]`).evaluate((el,axis)=>{const r=el.getBoundingClientRect(),grid=el.closest('[data-table-id]').querySelector('table').getBoundingClientRect();return {edge:axis==='column'?r.right-1.5:(r.top+r.bottom)/2,expected:axis==='column'?grid.right:grid.bottom};},axisName);
  check(Math.abs(point.edge-point.expected)<2,'terminal insertion point aligns with the grid outer boundary');
 }
 const fullTools=await selectWholeTable(block),wholeGrip=fullTools.locator('[data-block-drag]');
 assert.deepEqual(await gripStyle(wholeGrip), tableGripStyle, 'the whole-table toolbar uses the table block grip');
 assert.deepEqual(await gripInsets(wholeGrip), tableGripInsets, 'the desktop toolbar grip uses the table block insets');
 const whole=await wholeGrip.boundingBox(),following=await surface.locator(':scope > p').last().boundingBox();await page.mouse.move(whole.x+whole.width/2,whole.y+whole.height/2);await page.mouse.down();await page.mouse.move(following.x+30,following.y+following.height-2,{steps:6});
 check(await page.locator('[data-drag-preview=block] table').count()===1,'whole-table drag previews its grid rather than flattened text');check(await page.locator('[data-drag-preview=block] [data-table-axis]').count()===0&&await wholeGrip.isVisible()===false,'whole-table drag hides its toolbar grip and excludes selector chrome');await page.keyboard.press('Escape');await page.mouse.up();check(await page.locator('.editor-drag-preview').count()===0,'cancelling any drag cleans up the shared preview');
 await clearGrid();
 const output=`.preview/tables-${engine}${fallback?'-fallback':''}`;await mkdir(output,{recursive:true});await page.screenshot({path:output+'/table-desktop.png',fullPage:true});await page.setViewportSize({width:390,height:844});await block.scrollIntoViewIfNeeded();
 await revealTableControls(handle);
 const narrowHandle = await handle.evaluate(button => {
  const box = button.getBoundingClientRect();
  const column = button.closest('[data-table-id]').querySelector(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] [data-table-axis=column]').getBoundingClientRect();
  const editor = button.closest('.blocks-surface');
  const hit = document.elementFromPoint(box.left+box.width/2,box.top+1);
  return { height: box.height, top: box.top, x: box.x, gap: column.top-box.bottom,
   lineHeight: parseFloat(getComputedStyle(editor).lineHeight), hit: hit?.closest('[data-table-block-handle]') === button, hitTarget: hit?.nodeName };
 });
 check(Math.abs(narrowHandle.height-narrowHandle.lineHeight) < .1 &&
  Math.abs(narrowHandle.gap-3) < .1 && narrowHandle.hit,
 'the narrow table handle fits above the selectors and remains clickable at its upper edge: '+JSON.stringify(narrowHandle));
 await page.screenshot({path:output+'/table-mobile.png'});
 check(errors.length===0,'no browser exceptions: '+errors.join('; '));console.log(`Table editing passed (${assertions} assertions; ${engine}${fallback?'; compatibility':''}).`);
}catch(error){console.error('Table state',await state().catch(()=>null));console.error('Peer last cell',await peer.locator('[data-table-cell]').last().evaluate(el=>el.outerHTML).catch(()=>null));throw error;}finally{await context.close();await browser.close();}
