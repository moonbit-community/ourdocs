import {revealTableControls} from './editor-test-actions.mjs';
import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';
import {pngPixelSamples,testPng} from './image-test-fixtures.mjs';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
async function sample(locator){const box=await locator.boundingBox();return pngPixelSamples(await page.screenshot({clip:{x:box.x+box.width*.8,y:box.y+box.height*.8,width:2,height:2}}))[0];}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<table><tr><th>First</th><th>Second</th></tr><tr><td>Plain</td><td><table><tr><th>Nested header</th></tr><tr><td>Nested body</td></tr></table><pre>Code content</pre><p>After nested content</p></td></tr></table><p>After table</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
 const outer=surface.locator(':scope > [data-table-id]'),table=outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > table'),cells=table.locator(':scope > tbody > tr').last().locator(':scope > td');await cells.last().waitFor();
 const nested=cells.last().locator('[data-table-id]'),inner=nested.locator('td'),code=cells.last().locator('pre');
 await cells.last().locator(':scope > .blocks-table-cell-content').evaluate((el,url)=>{const image=document.createElement('div');image.className='blocks-image';image.dataset.selectionMedia='';image.style.cssText='width:120px;height:48px';const img=document.createElement('img');img.src=url;image.append(img);el.append(image);},'data:image/png;base64,'+testPng(120,48).toString('base64'));
 const media=cells.last().locator('[data-selection-media]');await media.locator('img').evaluate(img=>img.decode());
 const selector=outer.locator(':scope > [data-table-axis-controls] > [data-table-axis=row]').last();
 const axis=outer.locator(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors] > [data-table-axis=column]').last();
 const countReadsAfterOverlayChange=()=>surface.evaluate(async root=>{
  const original=Element.prototype.getBoundingClientRect;
  let reads=0;
  Element.prototype.getBoundingClientRect=function(){
   if(this.matches('[data-table-cell]')&&root.contains(this))reads++;
   return original.call(this);
  };
  const overlay=document.createElement('div');
  overlay.className='blocks-annotation-lines';
  try{
   root.parentElement.append(overlay);
   await new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done)));
   overlay.remove();
   await new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done)));
   return reads;
  }finally{
   overlay.remove();
   Element.prototype.getBoundingClientRect=original;
  }
 });
 await frames();
 check(await countReadsAfterOverlayChange()===0,'adding and removing a comment overlay does not measure idle tables');
 for(const theme of ['light','dark']){
  await surface.evaluate((el,theme)=>el.dataset.theme=theme,theme);await page.mouse.move(5,5);await frames();
  const before=await Promise.all([sample(inner),sample(code),sample(media)]);
  await revealTableControls(selector);await selector.click();await panel.locator('[data-grid-toolbar]').waitFor();await frames();
  const after=await Promise.all([sample(inner),sample(code),sample(media)]),accent=theme==='light'?[36,91,219]:[149,184,255],alpha=theme==='light'?.1:.14;
  check(after.every((pixel,i)=>pixel.every((channel,c)=>Math.abs(channel-Math.round(before[i][c]*(1-alpha)+accent[c]*alpha))<=2)),'selection layer tints nested tables code and images consistently in '+theme+': '+JSON.stringify({before,after}));
  check(await surface.locator('[data-cell-selected]').count()===2&&await inner.getAttribute('data-cell-selected')===null,'parent row selection keeps its own domain without selecting nested cells in '+theme);
  check(await inner.evaluate(el=>getComputedStyle(el).backgroundColor)===await cells.first().evaluate(el=>getComputedStyle(el).backgroundColor),'selection preserves stored child backgrounds in '+theme);
  await page.keyboard.press('Escape');await frames();check(JSON.stringify(await sample(inner))===JSON.stringify(before[0]),'dismissing selection restores nested table pixels in '+theme);
  await revealTableControls(axis);await axis.click();await panel.locator('[data-grid-toolbar]').waitFor();check(JSON.stringify(await sample(inner))===JSON.stringify(after[0]),'column selections share the same nested-content tint in '+theme);await page.keyboard.press('Escape');await frames();
 }
 await surface.evaluate(el=>delete el.dataset.theme);await revealTableControls(selector);await selector.click();await panel.locator('[data-grid-toolbar]').waitFor();
 await frames();
 check(await countReadsAfterOverlayChange()===0,'a comment overlay change does not remeasure an active grid selection');
 check(await cells.first().getAttribute('data-cell-selected')!==null,'an unrelated overlay does not clear the selected row');
 await mkdir('.preview/table-selection-paint',{recursive:true});await page.screenshot({path:'.preview/table-selection-paint/'+engine+'.png',fullPage:true});
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table selection paint passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
