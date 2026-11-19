import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {selectWholeTable} from './editor-test-actions.mjs';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1400},reducedMotion:'reduce'});
await context.addInitScript(()=>{
 document.addEventListener('pointerup',()=>{
  if(window.__changeParentOnRelease){
   window.__changeParentOnRelease=false;
   const line=document.querySelector('.editor-drop-indicator'),root=document.querySelector('[data-editor-panel="editor.left"] .blocks-surface'),target=[...root.querySelectorAll('[data-table-id],[data-quote-id],[data-block-id]')].find(el=>(el.dataset.tableId||el.dataset.quoteId||el.dataset.blockId)===line?.dataset.dropTarget);
   const wrapper=document.createElement('div');wrapper.dataset.testChangedParent='';target.replaceWith(wrapper);wrapper.append(target);return;
  }
  if(!window.__shiftDocumentOnRelease)return;window.__shiftDocumentOnRelease=false;
  const root=document.querySelector('[data-editor-panel="editor.left"] .blocks-surface');window.__releasePadding=root.style.paddingTop;root.style.paddingTop='400px';
 },true);
 document.addEventListener('ourdocs-block-drop',event=>window.__committedDrop=event.detail);
});
if(process.env.OURDOCS_EDITOR_POLYFILL==='1')await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
page.setDefaultTimeout(15000);
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
async function converge(){await page.waitForFunction(()=>{const nodes=[...document.querySelectorAll('.panel-footer pre')];return nodes.length===2&&nodes[0].textContent===nodes[1].textContent;});await frames();}
async function fixture(html){await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');await surface.evaluate((el,html)=>{const data=new DataTransfer();data.setData('text/html',html);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},html);await converge();}
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const innerHtml='<table><tr><td>Inner A</td><td>Inner B</td></tr><tr><td>Inner C</td><td>Inner D</td></tr></table>';
try{
 for(const kind of ['table','quote'])for(const after of [true,false])for(const offset of [10,80]){
  await fixture(kind==='table'?'<table><tr><th></th><th></th></tr>'+Array.from({length:4},()=>'<tr><td></td><td></td></tr>').join('')+'<tr><td>'+innerHtml+'</td><td></td></tr><tr><td></td><td></td></tr></table>':'<blockquote><p>Quoted introduction</p>'+innerHtml+'<p>Quoted end</p></blockquote>');
  const target=await surface.locator(kind==='table'?':scope > [data-table-id]':':scope > blockquote').getAttribute(kind==='table'?'data-table-id':'data-quote-id'),outer=surface.locator('['+(kind==='table'?'data-table-id':'data-quote-id')+'='+JSON.stringify(target)+']'),inner=outer.locator('[data-table-id]').first();
  const source=await inner.getAttribute('data-table-id'),sourceCell=await inner.evaluate(el=>el.closest('[data-table-cell]')?.dataset.tableCell),original=await panel.locator('.panel-footer pre').textContent();
  const tools=await selectWholeTable(inner),grip=tools.locator('[data-block-drag]'),from=await grip.boundingBox(),to=await outer.boundingBox();
  await page.mouse.move(from.x+from.width/2,from.y+from.height/2);await page.mouse.down();await page.mouse.move(to.x+offset,after?to.y+to.height+48:to.y-24,{steps:12});
  const line=page.locator('.editor-drop-indicator:not([hidden])');await line.waitFor();await frames();
  check(await line.getAttribute('data-drop-target')===target&&await line.getAttribute('data-drop-scope')==='container'&&await line.getAttribute('data-drop-after')===String(after),kind+' '+(after?'below':'above')+' boundary owns the exterior drop at '+offset+'px without a neighboring paragraph');
  check(await line.evaluate((el,{after,source})=>{
   const neighbor=after?el.previousElementSibling:el.nextElementSibling;
   if(!neighbor)throw Error('Missing container next to the placeholder: '+el.parentElement.outerHTML.slice(0,500));
   const r=neighbor.getBoundingClientRect(),slot=el.getBoundingClientRect();
   const dragged=el.closest('.blocks-surface').querySelector('[data-table-id='+JSON.stringify(source)+']').getBoundingClientRect();
   return neighbor.hasAttribute('data-block-container')&&Math.abs(slot.left-r.left)<.1&&Math.abs(slot.width-r.width)<.1&&
    (after?slot.top>=r.bottom:r.top>=slot.bottom)&&slot.height<dragged.height;
  },{after,source}),kind+' exterior placeholder occupies one short block alongside the complete container');
  const preview=await line.evaluate(el=>({target:el.dataset.dropTarget,after:el.dataset.dropAfter==='true',placement:el.dataset.dropPlacement,scope:el.dataset.dropScope}));
  const shiftOnRelease=kind==='table'&&after&&offset===80;
  if(shiftOnRelease)await page.evaluate(()=>window.__shiftDocumentOnRelease=true);
  await page.mouse.up();if(shiftOnRelease)await surface.evaluate(el=>el.style.paddingTop=window.__releasePadding);await converge();const moved=surface.locator(':scope > [data-table-id='+JSON.stringify(source)+']');await moved.waitFor();
  check(await page.evaluate(preview=>{const actual=window.__committedDrop;return actual?.target===preview.target&&actual.after===preview.after&&actual.placement===preview.placement&&actual.scope===preview.scope;},preview),kind+' release commits exactly the displayed structural destination'+(shiftOnRelease?' even when layout changes at release':''));
  check(await moved.locator('[data-table-cell]').allTextContents().then(values=>values.join('|')==='Inner A|Inner B|Inner C|Inner D'),kind+' boundary movement retains the complete nested table subtree');
  check(await outer.evaluate((el,{after,source})=>(after?el.nextElementSibling:el.previousElementSibling)?.dataset.tableId===source,{after,source}),kind+' puts the moved table on the requested outer side');
  if(kind==='table')check(await outer.locator('[data-table-cell='+JSON.stringify(sourceCell)+'] > .blocks-table-cell-content > p').allTextContents().then(values=>values.length===1&&values[0]==='')&&await outer.locator('[data-table-id]').count()===0,'extracting the final child leaves one empty paragraph in its original cell');
  await surface.evaluate(el=>el.focus({preventScroll:true}));await page.keyboard.press('ControlOrMeta+z');await converge();
  check(await panel.locator('.panel-footer pre').textContent()===original,kind+' exterior movement undoes in a single step with stable identities');
 }
 await fixture('<blockquote>'+innerHtml+'</blockquote>');
 const quote=surface.locator(':scope > blockquote'),inner=quote.locator('[data-table-id]'),original=await panel.locator('.panel-footer pre').textContent(),tools=await selectWholeTable(inner),grip=await tools.locator('[data-block-drag]').boundingBox(),bounds=await quote.boundingBox();
 await page.mouse.move(grip.x+grip.width/2,grip.y+grip.height/2);await page.mouse.down();await page.mouse.move(bounds.x+80,bounds.y+bounds.height+40,{steps:8});await page.locator('.editor-drop-indicator:not([hidden])').waitFor();await frames();
 await page.evaluate(()=>{window.__changeParentOnRelease=true;window.__committedDrop=null;});await page.mouse.up();
 await surface.evaluate(el=>{const wrapper=el.querySelector('[data-test-changed-parent]');wrapper.replaceWith(...wrapper.childNodes);});await converge();
 check(await panel.locator('.panel-footer pre').textContent()===original&&await page.evaluate(()=>window.__committedDrop===null),'a target changing structural parent at release cancels instead of committing to an unseen scope');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Container exit dragging passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
