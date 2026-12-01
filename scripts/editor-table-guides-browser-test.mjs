import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {revealTableControls} from './editor-test-actions.mjs';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1600,height:1100},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];
page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));

async function verify(guide,label){
 const result=await guide.evaluate(guide=>{
  const host=guide.closest('[data-table-guide-layer]'),block=host?.closest('[data-table-id]'),table=block?.querySelector(':scope > .blocks-table-scroller > .blocks-table-grid > table');
  if(!host||!table)return{valid:false,reason:'guide has no structural owner'};
  const actual=guide.getBoundingClientRect(),grid=table.getBoundingClientRect(),bounds=grid,clip=host.getBoundingClientRect();
  const column=guide.dataset.guideAxis==='column',target=guide.dataset.guideTarget;
  const tracks=column?table.parentElement.querySelector('[data-table-column-tracks]').children:table.rows;
  const track=Array.from(tracks).find(node=>target===(column?node.dataset.columnTrack:node.dataset.tableRow));
  if(!track)return{valid:false,reason:'guide has no matching track'};
  const edge=track.getBoundingClientRect(),before=guide.dataset.guideEdge==='before',scale=column?actual.width/2:actual.height/2,expected=column?{left:(before?edge.left:edge.right)-scale,top:grid.top,width:2*scale,height:grid.height}:{left:grid.left,top:(before?edge.top:edge.bottom)-scale,width:grid.width,height:2*scale};
  const geometry=Object.entries(expected).every(([key,value])=>Math.abs(actual[key]-value)<.15),clipping=['left','top','width','height'].every(key=>Math.abs(clip[key]-bounds[key])<.15);
  return{valid:geometry&&clipping&&!guide.hidden&&getComputedStyle(guide).position==='absolute',actual:actual.toJSON(),expected,clip:clip.toJSON(),bounds:bounds.toJSON()};
 });
 check(result.valid,label+': guide uses its own axis and clipped viewport: '+JSON.stringify(result));
}

try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<table><colgroup><col data-ourdocs-column-width="160"><col data-ourdocs-column-width="400"><col data-ourdocs-column-width="280"></colgroup><tr><th>A</th><th>B</th><th>C</th></tr><tr><td>D</td><td><table><tr><td>Inner A</td><td>Inner B</td></tr><tr><td>Inner C</td><td>Inner D</td></tr></table></td><td>F</td></tr><tr><td>G</td><td>H</td><td>I</td></tr></table>'+Array.from({length:30},(_,index)=>'<p>Following paragraph '+index+'</p>').join(''));el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 await surface.locator('[data-table-id]').nth(1).waitFor();await page.addStyleTag({content:'.editor-columns { display:block; margin-left:400px; width:800px; } .editor-panel { width:800px; }'});
 const outer=surface.locator(':scope > [data-table-id]'),inner=outer.locator('[data-table-id]');
 for(const block of [outer,inner]){
  const scroller=block.locator(':scope > .blocks-table-scroller'),grid=block.locator(':scope > .blocks-table-scroller > .blocks-table-grid > table'),cells=grid.locator(':scope > tbody > tr > td,:scope > tbody > tr > th'),controls=block.locator(':scope > [data-table-axis-controls]');
  await page.evaluate(()=>window.scrollTo(0,0));await scroller.evaluate(el=>el.scrollLeft=0);await frames();
  for(const axis of ['column','row']){
   await cells.last().locator('[data-block-id]').last().hover();await page.waitForTimeout(220);
   const insert=(axis==='row'?controls:scroller.locator(':scope > .blocks-table-grid > [data-table-column-selectors]')).locator('[data-table-insert='+axis+'][data-insert-after=false]').nth(1);await page.mouse.move(5,5);await insert.focus();
   const guide=block.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-guide-layer] > .blocks-table-insert-guide:not([data-table-drop-placeholder]):not([hidden])');await guide.waitFor();
   await frames();
   await verify(guide,'insert '+axis);
   await page.evaluate(()=>window.scrollTo(0,100));await frames();await verify(guide,'insert '+axis+' after page scroll');
   await scroller.evaluate(el=>el.scrollLeft=35);await frames();await verify(guide,'insert '+axis+' after horizontal scroll');
   await page.evaluate(()=>window.scrollTo(0,0));await scroller.evaluate(el=>el.scrollLeft=0);await frames();
  }
  await surface.evaluate(el=>el.focus({preventScroll:true}));await page.evaluate(()=>window.scrollTo(0,0));await frames();await grid.locator(':scope > tbody > tr').last().locator('[data-block-id]').first().hover();await page.waitForTimeout(220);const resizeGrip=scroller.locator(':scope > .blocks-table-grid > [data-table-column-selectors] [data-resize-column]').first();await resizeGrip.hover();await page.waitForTimeout(220);
  const boundary=block.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-guide-layer] > .blocks-table-boundary-guide[data-visible=true]');await boundary.waitFor();await verify(boundary,'resize hover');
  await page.evaluate(()=>window.scrollTo(0,80));await frames();await verify(boundary,'resize hover after page scroll');
  await page.evaluate(()=>window.scrollTo(0,0));await frames();await resizeGrip.hover();await page.mouse.down();
  const resizing=block.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-guide-layer] > .blocks-table-resize-guide');await resizing.waitFor();await verify(resizing,'active resize');
  await page.evaluate(()=>window.scrollTo(0,80));await frames();await verify(resizing,'active resize after page scroll');await page.keyboard.press('Escape');await page.mouse.up();
 }
 await page.evaluate(()=>window.scrollTo(0,0));await frames();
 for(const axis of ['row','column']){
  const selector=outer.locator((axis==='row'?':scope > [data-table-axis-controls]':':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors]')+' [data-table-axis='+axis+']').first();await revealTableControls(selector);await outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] [data-table-axis=column]').last().hover();await page.waitForTimeout(300);await selector.click({position:axis==='row'?{x:4,y:36}:{x:60,y:10}});await panel.locator('[data-grid-toolbar]').waitFor();
  const grip=panel.locator('[data-grid-drag]'),start=await grip.boundingBox(),target=await outer.locator((axis==='row'?':scope > [data-table-axis-controls]':':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors]')+' [data-table-axis='+axis+']').last().boundingBox();await page.mouse.move(start.x+start.width/2,start.y+start.height/2);await page.mouse.down();await page.mouse.move(target.x+target.width*.75,target.y+target.height*.75,{steps:6});
  const drop=outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-guide-layer] > [data-table-drop-placeholder]:not([hidden])');await drop.waitFor();await verify(drop,'reorder '+axis);
  await page.evaluate(()=>window.scrollTo(0,20));await frames();await verify(drop,'reorder '+axis+' after page scroll within its valid destination');await page.keyboard.press('Escape');await page.mouse.up();await page.keyboard.press('Escape');await panel.locator('[data-grid-toolbar]').waitFor({state:'hidden'});await page.evaluate(()=>window.scrollTo(0,0));await frames();
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table guides passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
