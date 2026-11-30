import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const sizes=()=>surface.locator('.blocks-table-scroller').evaluateAll(nodes=>nodes.map(el=>{const table=el.querySelector(':scope > .blocks-table-grid > table'),style=getComputedStyle(el);return{actual:el.scrollWidth,client:el.clientWidth,expected:Math.max(el.clientWidth,parseFloat(getComputedStyle(table).width)+parseFloat(style.paddingLeft)+parseFloat(style.paddingRight)),vertical:el.scrollHeight-el.clientHeight,overflowY:style.overflowY};}));
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<p>Before</p><table><colgroup><col data-ourdocs-column-width="160"><col data-ourdocs-column-width="160"><col data-ourdocs-fill-column="true"></colgroup><tr><th>One</th><th>Two</th><th>Three</th></tr><tr><td></td><td></td><td><p>Before inner</p><table><colgroup><col data-ourdocs-column-width="160"><col data-ourdocs-fill-column="true"></colgroup><tr><td>Inner</td><td></td></tr><tr><td></td><td></td></tr></table><p>After inner</p></td></tr><tr><td></td><td></td><td></td></tr></table><p>After</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 await surface.locator('[data-table-content]').nth(1).waitFor();
 check(await surface.locator('.blocks-table-scroller').evaluateAll(nodes=>nodes.every(el=>{const box=el.getBoundingClientRect(),content=el.parentElement.getBoundingClientRect(),style=getComputedStyle(el);return Math.abs(box.left-content.left)<.1&&Math.abs(box.right-content.right)<.1&&parseFloat(style.paddingLeft)===0&&parseFloat(style.paddingRight)===0;})),'scroll viewports contain content only, without chrome padding or negative margins');
 check(await surface.locator('[data-table-axis]').evaluateAll(nodes=>nodes.every(el=>el.style.left===''&&el.style.top===''&&getComputedStyle(el).positionAnchor!=='none'&&getComputedStyle(el).positionTryFallbacks==='none')),'axis controls use native anchors without pixel positioning or placement fallbacks');
 for(const width of [1440,1401,1280,1000])for(const zoom of [1,1.1,1.25,1.5]){
  await page.setViewportSize({width,height:1100});await page.evaluate(zoom=>document.documentElement.style.zoom=zoom,zoom);await frames();
  await surface.locator('[data-table-cell]').first().hover();await page.waitForTimeout(130);
  const metrics=await sizes();check(metrics.every(item=>Math.abs(item.actual-item.expected)<=1&&item.vertical<=1&&item.overflowY==='hidden'),'table content alone determines scroll bounds at '+width+'px, zoom '+zoom+': '+JSON.stringify(metrics));
 }
 await page.evaluate(()=>document.documentElement.style.zoom=1);await page.setViewportSize({width:1440,height:1100});await frames();
 const before=await sizes();
 const isolated=await surface.locator('.blocks-table-scroller').evaluateAll(nodes=>nodes.map(el=>{const layer=el.parentElement.querySelector(':scope > [data-table-axis-controls]'),button=layer.querySelector('[data-table-insert]'),original=button.style.cssText;button.style.left='5000px';button.style.top='5000px';const actual={x:el.scrollWidth,y:el.scrollHeight,h:el.clientHeight};button.style.cssText=original;return actual;}));
 check(isolated.every((item,i)=>item.x===before[i].actual&&item.y<=item.h+1),'stale offscreen control coordinates never enlarge scroll bounds');
 await page.setViewportSize({width:900,height:900});await frames();const narrow=await sizes();check(narrow.some(item=>item.expected>item.client+1&&item.actual>item.client+1),'tables wider than their cells retain real horizontal scrolling');
 const scrolling=surface.locator('.blocks-table-scroller').last();await scrolling.evaluate(el=>el.scrollLeft=60);await frames();
 await scrolling.locator('[data-table-cell-select]').first().evaluate(el=>el.focus({preventScroll:true}));
 const column=await scrolling.evaluate(el=>{const block=el.parentElement,track=el.querySelector('[data-table-column-anchors] > span').getBoundingClientRect(),button=block.querySelector(':scope > [data-table-axis-controls] > [data-table-column-selectors] > [data-table-axis=column]').getBoundingClientRect();return{track:track.toJSON(),button:button.toJSON()};});
 check(Math.abs(column.track.left-column.button.left)<.1&&Math.abs(column.track.width-column.button.width)<.1,'column controls track the scrolling grid through native anchors');
 const clipped=await scrolling.evaluate(el=>{const block=el.parentElement,view=el.getBoundingClientRect(),layer=block.querySelector(':scope > [data-table-axis-controls] > [data-table-column-selectors]'),clip=layer.getBoundingClientRect(),y=clip.top+clip.height/2;return{aligned:Math.abs(clip.left-view.left)<.1&&Math.abs(clip.right-view.right)<.1,outside:[view.left-2,view.right+2].every(x=>!document.elementsFromPoint(x,y).some(node=>node.dataset?.tableAxis==='column'&&node.dataset.tableOwner===block.dataset.tableId))};});
 check(clipped.aligned&&clipped.outside,'column selector backgrounds and hit areas stop exactly at both viewport edges');
 const corner=await scrolling.evaluate(el=>{const button=el.parentElement.querySelector(':scope > [data-table-axis-controls] > [data-table-axis=table]'),rect=button.getBoundingClientRect(),layer=button.parentElement.getBoundingClientRect();return{left:rect.left,viewport:el.getBoundingClientRect().left,layer:layer.left};});
 check(corner.left>=corner.layer&&Math.abs(corner.left-corner.viewport+23)<.1,'horizontal scrolling preserves the whole-table selector in the viewport gutter');
 await scrolling.evaluate(el=>el.scrollLeft=el.scrollWidth-el.clientWidth);await frames();const view=await scrolling.boundingBox();await page.mouse.move(view.x+view.width-30,view.y+20);await page.waitForTimeout(200);
 const terminal=scrolling.locator('..').locator(':scope > [data-table-axis-controls] > [data-table-insert=column][data-insert-after=true]');await terminal.hover();
 check(await terminal.evaluate(el=>{const box=el.getBoundingClientRect(),button=el.querySelector('.blocks-table-insert-icon').getBoundingClientRect(),layer=el.parentElement.getBoundingClientRect(),hit=document.elementFromPoint(box.x+box.width/2,box.y+box.height/2);return hit?.closest('[data-table-insert]')===el&&button.right<=layer.right+.1;}),'the final insertion button keeps its complete visual reserve and pointer target');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table overflow passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
