import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {mkdir} from 'node:fs/promises';
import {resolve} from 'node:path';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_ANCHOR_FALLBACK==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(fallback)await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const tree=()=>panel.locator('.panel-footer pre').textContent().then(JSON.parse);
const output=resolve(`.preview/editor-quote-handle-${engine}${fallback?'-fallback':''}`);await mkdir(output,{recursive:true});
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function settle(){await page.waitForFunction(()=>{const surfaces=[...document.querySelectorAll('.blocks-surface')];return surfaces.length===2&&surfaces[0].innerText===surfaces[1].innerText;});await frames();}
async function fixture(){await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');await surface.evaluate(el=>{const d=new DataTransfer();d.setData('text/html','<p>Before</p><blockquote><p>Quoted text</p><blockquote><p>Nested child</p></blockquote><p>Last child</p></blockquote><p>After</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:d,bubbles:true,cancelable:true}));});await settle();}
async function hoverContainer(quote){await quote.scrollIntoViewIfNeeded();const box=await quote.boundingBox();await page.mouse.move(5,5);await panel.locator('[data-block-rail]').waitFor({state:'detached'});await page.mouse.move(box.x+2,box.y+10);const id=await quote.getAttribute('data-quote-id');await panel.locator(`[data-block-rail=${JSON.stringify(id)}]`).waitFor();await frames();return id;}
try{
 for(const width of [1440,390]){
  await page.setViewportSize({width,height:1000});await fixture();
  const quote=surface.locator(':scope > blockquote'),id=await quote.getAttribute('data-quote-id'),child=quote.locator(':scope > p').first(),childId=await child.getAttribute('data-block-id');
  await child.hover();await panel.locator(`[data-block-rail=${JSON.stringify(childId)}]`).waitFor();await frames();
  const childRail=await panel.locator('[data-block-rail]').boundingBox();
  check(await panel.locator('[data-drag-handle]').getAttribute('data-block-type')==='paragraph','quoted child shows its own paragraph identity');
  await hoverContainer(quote);const outerRail=await panel.locator('[data-block-rail]').boundingBox();
  check(await panel.locator('[data-drag-handle]').getAttribute('data-block-type')==='quote','outer decoration exposes the quote container identity');
  check(outerRail.x<childRail.x&&Math.abs(outerRail.y-childRail.y)<1.1,'child and container handles occupy distinct nested gutters');
  check(await panel.locator('[data-block-rail]').count()===1,'only one active hierarchy handle is shown');
  await panel.locator('[data-drag-handle]').click();await panel.locator('[data-command-menu]').waitFor();
  check(await panel.locator('[data-command-id=turn]').count()===0&&await panel.locator('[data-command-id=unwrap]').count()===1,'container menu replaces type conversion with move contents out');
  await child.hover();await frames();check(await panel.locator('[data-drag-handle]').getAttribute('data-menu-target')===id,'open menu keeps the entire container as its owner');
  await page.keyboard.press('Escape');await panel.locator('[data-command-menu]').waitFor({state:'hidden'});await frames();await page.mouse.move(5,5);await panel.locator('[data-block-rail]').waitFor({state:'detached'});
  await child.click();await page.mouse.move(5,5);await page.waitForTimeout(450);check(await panel.locator('[data-block-rail]').count()===0,'caret focus does not create a persistent handle');
  const before=await tree();await hoverContainer(quote);await panel.locator('[data-drag-handle]').click();await panel.locator('[data-command-id=unwrap]').click();await settle();
  check(await surface.locator(':scope > p').allTextContents().then(values=>values.includes('Quoted text')&&values.includes('Last child'))&&await surface.locator('blockquote').count()===1,'move contents out preserves nested containers and all direct content');
  await page.keyboard.press('ControlOrMeta+z');await settle();check(JSON.stringify(await tree())===JSON.stringify(before),'container unwrap is one undo item');
  await hoverContainer(quote);const from=await panel.locator('[data-drag-handle]').boundingBox(),target=await surface.locator(':scope > p').last().boundingBox();
  await page.mouse.move(from.x+from.width/2,from.y+from.height/2);await page.mouse.down();await page.mouse.move(target.x+50,target.y+target.height-2,{steps:12});await page.locator('.editor-drop-indicator').waitFor();await page.mouse.up();await settle();
  check(await surface.evaluate(el=>el.querySelector(':scope > blockquote')===el.querySelector(':scope > [data-block-id]:last-of-type')?.nextElementSibling),'outer handle moves the entire container after the final paragraph');
  check(await quote.getAttribute('data-quote-id')===id&&await quote.locator('[data-block-id]').count()===3,'whole-container drag preserves its identity and all descendants');
  await page.keyboard.press('ControlOrMeta+z');await settle();check(JSON.stringify(await tree())===JSON.stringify(before),'whole-container movement undoes atomically');
  await hoverContainer(quote);await page.screenshot({path:resolve(output,`quote-${width}.png`),fullPage:true});
 }
 for(const inTable of [false,true]){
  await page.setViewportSize({width:1440,height:1000});await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.click();await page.keyboard.press('ControlOrMeta+a');
  await surface.evaluate((el,inTable)=>{const data=new DataTransfer(),quote='<blockquote><ul><li>First item<ul><li>Nested item</li></ul></li><li>Last item</li></ul></blockquote>';data.setData('text/html',inTable?'<table><tr><td>'+quote+'</td><td>Next cell</td></tr></table>':quote);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},inTable);await settle();
  for(const item of await surface.locator('li > [data-block-id]').all()){
   await item.hover();const id=await item.getAttribute('data-block-id');await panel.locator('[data-block-rail='+JSON.stringify(id)+']').waitFor();
   const grip=await panel.locator('[data-drag-handle]').boundingBox();await page.mouse.move(grip.x+grip.width-8,grip.y+grip.height/2);await page.waitForTimeout(100);
   check(await panel.locator('[data-block-rail]').getAttribute('data-block-rail')===id,'list item handle retains its identity over quote decoration '+(inTable?'inside a table':'inside a quote'));
   const box=await item.boundingBox();await page.mouse.move(box.x-12,box.y+box.height/2);await page.waitForTimeout(160);
   check(await panel.locator('[data-block-rail]').getAttribute('data-block-rail')===id,'the native list marker retains its item handle '+(inTable?'inside a table':'inside a quote'));
  }
  const quote=surface.locator('blockquote').first();await hoverContainer(quote);check(await panel.locator('[data-drag-handle]').getAttribute('data-block-type')==='quote','the quote border remains independently reachable beside list markers');
 }
 check(errors.length===0,'no browser exceptions: '+errors.join('; '));console.log(`Quoted block handles passed (${assertions} assertions; ${engine}${fallback?'; fallback':''}).`);
}finally{await context.close();await browser.close();}
