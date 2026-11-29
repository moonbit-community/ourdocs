import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_ANCHOR_FALLBACK==='1';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(fallback)await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),rail=panel.locator('[data-block-rail]'),handle=panel.locator('[data-drag-handle]');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{
  const data=new DataTransfer();
  data.setData('text/html','<p>Outside paragraph</p><blockquote><p>Quoted child</p></blockquote><table><tr><td><p>Cell child</p></td><td>Other cell</td></tr></table><ol><li>Numbered item</li></ol><p>After table</p><h1>Heading 1</h1><h2>Heading 2</h2><h3>Heading 3</h3><h4>Heading 4</h4><pre><code>Example</code></pre><hr>');
  el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));
 });
 await surface.locator('[data-table-content]').waitFor();await frames();
 let topLevelWidth;
 for(const kind of ['outside','quote','cell']){
  const child=kind==='outside'?surface.locator(':scope > p').first():kind==='quote'?surface.locator('blockquote > p'):surface.locator('[data-table-cell] p').first();
  await page.mouse.move(5,5);await child.hover();const id=await child.getAttribute('data-block-id');await panel.locator('[data-block-rail='+JSON.stringify(id)+']').waitFor();await frames();
  const box=await handle.boundingBox(),leaf=await child.boundingBox();check(Math.abs(leaf.x-box.x-box.width-6)<.1,kind+' handle leaves exactly six pixels before its child text');
  const grip=handle.locator(':scope > .editor-glyph');
  check(await grip.locator('path').getAttribute('d')==='M9 5h.01 M15 5h.01 M9 12h.01 M15 12h.01 M9 19h.01 M15 19h.01',kind+' shared grip uses the original dotted icon');
  check(await grip.isVisible()&&await handle.locator('.editor-rail-type').isVisible(),kind+' draggable block shows the type icon and a six-dot grip');
  const type = await handle.locator('.editor-rail-type').boundingBox();
  check((await grip.boundingBox()).x < type.x, kind+' grip sits to the left of the block type icon');
  const lineAlignment = await child.evaluate((element, id) => {
    const button = document.querySelector(
      '[data-block-rail='+JSON.stringify(id)+'] [data-drag-handle]',
    );
    const text = element.getBoundingClientRect();
    const handle = button.getBoundingClientRect();
    return { top: handle.top - text.top, height: handle.height, lineHeight: parseFloat(getComputedStyle(element).lineHeight) };
  }, id);
  check(Math.abs(lineAlignment.top)<.1&&Math.abs(lineAlignment.height-lineAlignment.lineHeight)<.1,
    kind+' handle aligns with the first line: '+JSON.stringify(lineAlignment));
  if(kind==='outside')topLevelWidth=box.width;
  else check(Math.abs(box.width-topLevelWidth)<.1,kind+' handle matches the top-level handle width');
  await handle.hover();
  for(const inset of [12,8,4.5,2,.5]){
   await page.mouse.move(box.x+box.width-inset,box.y+box.height/2);await page.waitForTimeout(85);
   check(await page.evaluate(({x,y,id})=>document.elementFromPoint(x,y)?.closest('[data-drag-handle]')?.closest('[data-block-rail]')?.dataset.blockRail===id,{x:box.x+box.width-inset,y:box.y+box.height/2,id}),kind+' sample hits the real child handle at '+inset+'px from the right edge');
   check(await rail.getAttribute('data-block-rail')===id,kind+' actual handle hit owns hover even over a container gutter at '+inset+'px from the right edge');
  }
  await page.mouse.click(box.x+box.width-8,box.y+box.height/2);await panel.locator('[data-command-menu]').waitFor();
  check(await panel.locator('[data-command-menu]').getAttribute('data-menu-target')===id,kind+' right-side handle click opens its own child block menu');
  await page.keyboard.press('Escape');await panel.locator('[data-command-menu]').waitFor({state:'hidden'});
  for(const offset of [.5,1.5,2.5,3.5,4.5,5.5]){
   await page.mouse.move(box.x+box.width+offset,box.y+box.height/2);await page.waitForTimeout(85);
   check(await rail.getAttribute('data-block-rail')===id&&await rail.getAttribute('data-presence')==='shown',kind+' slow crossing retains the child handle at '+offset+'px');
  }
  const point={x:box.x+box.width+2,y:box.y+box.height/2};
  check(await page.evaluate(({x,y})=>!document.elementFromPoint(x,y)?.closest('[data-drag-handle]'),point),kind+' hover bridge does not expand the button hit target');
  await page.mouse.click(point.x,point.y);await frames();check(await panel.locator('[data-command-menu]').count()===0,kind+' clicking the gutter does not open block actions');
  await page.mouse.move(point.x,point.y);await page.mouse.down();await page.mouse.move(point.x+2,point.y+20,{steps:3});
  check(await page.locator('.editor-drag-preview').count()===0,kind+' starting in the gutter never begins a block drag');await page.mouse.up();await page.keyboard.press('Escape');await child.click();await frames();
  await page.mouse.move(5,5);await rail.waitFor({state:'detached'});await page.mouse.move(point.x,point.y);await page.waitForTimeout(150);
  check(await panel.locator('[data-block-rail='+JSON.stringify(id)+']').count()===0,kind+' a hidden child handle is never revealed by its former gutter');
 }
 const numbered = surface.locator('ol [data-list-depth]').first();
 await page.mouse.move(5,5);await numbered.hover();
 const numberedId = await numbered.getAttribute('data-block-id');
 await panel.locator('[data-block-rail='+JSON.stringify(numberedId)+']').waitFor();
 await frames();
 const numberLine = await numbered.boundingBox(), numberHandle = await handle.boundingBox();
 check(Math.abs(numberLine.y-numberHandle.y)<.1&&Math.abs(numberLine.height-numberHandle.height)<.1,
  'the numbered item and its handle share the same line box');
 await page.mouse.move(5,5);await rail.waitFor({state:'detached'});
 const quote=surface.locator('blockquote'),rect=await quote.boundingBox();await page.mouse.move(rect.x+2,rect.y+4);await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] [data-drag-handle]')?.dataset.blockType==='quote');
 check(await page.evaluate(({x,y})=>!!document.elementFromPoint(x,y)?.closest('[data-block-hover-zone]'),{x:rect.x+2,y:rect.y+4}),'quote gutter uses the browser hit-tested decoration zone');
 check(await handle.getAttribute('data-block-type')==='quote','the container gutter remains independently reachable outside the hover bridge');
 const paragraphHeight = (await surface.locator(':scope > p').first().boundingBox()).height;
 check(Math.abs((await handle.boundingBox()).height - paragraphHeight) < .1,
  'the quote handle matches the paragraph line height');
 for(const selector of ['h1','h2','h3','h4','.blocks-code-block','.blocks-divider']){
  const block = surface.locator(selector);
  const id = await block.getAttribute('data-block-id');
  await page.mouse.move(5,5);await block.hover();
  const target = panel.locator('[data-block-rail='+JSON.stringify(id)+'] [data-drag-handle]');
  await target.waitFor();await frames();
  check(Math.abs((await target.boundingBox()).height - paragraphHeight) < .1,
   selector+' handle matches the paragraph line height');
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Handle hover gap passed ('+assertions+' assertions; '+engine+(fallback?'; fallback':'')+').');
}finally{await context.close();await browser.close();}
