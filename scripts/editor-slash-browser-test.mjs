import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {chooseBlockType} from './editor-test-actions.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
if(process.env.OURDOCS_ANCHOR_FALLBACK==='1')await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),menu=panel.locator('[data-command-menu]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function quiet(){await page.waitForTimeout(150);check(await menu.count()===0,'existing slash text does not reopen a dismissed input session');}
async function reset(text=''){await surface.focus();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText(text);await frames();}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await chooseBlockType(panel,'paragraph');await reset();
 await page.keyboard.type('/');await menu.waitFor();check(await menu.getByRole('option').count()>1,'typing a slash opens a new input session');
 await page.keyboard.type('h2');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-command-menu] [role=option]').length===1);check(await menu.getByRole('option').count()===1,'continued local input filters the active session');
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});await quiet();
 await page.keyboard.press('Home');await page.keyboard.press('End');await quiet();
 await page.keyboard.press('ArrowLeft');await page.keyboard.press('ArrowRight');await quiet();
 const text=surface.locator('[data-block-id]').first(),box=await text.boundingBox();await page.mouse.click(box.x+25,box.y+box.height/2);await quiet();
 await page.getByRole('heading',{name:'Blocks playground',exact:true}).click();await surface.focus();await page.keyboard.press('End');await quiet();
 await page.keyboard.type('x');await quiet();check((await state()).text==='/h2x','typing after dismissal edits the literal prefix without reopening');
 await page.keyboard.press('ControlOrMeta+z');await frames();await quiet();
 await reset('/h');await menu.waitFor();await page.keyboard.press('Backspace');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-command-menu] [role=option]').length>1);check(await menu.getByRole('option').count()>1,'deleting query characters keeps the active input session');
 await page.keyboard.press('ArrowLeft');await quiet();await page.keyboard.press('ArrowRight');await quiet();
 await reset();await surface.evaluate(el=>{const transfer=new DataTransfer();transfer.setData('text/plain','/h2');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:transfer,bubbles:true,cancelable:true}));});await quiet();
 await page.keyboard.press('Home');await page.keyboard.press('End');await quiet();
 await reset('/h2');await menu.waitFor();await page.keyboard.press('Enter');await menu.waitFor({state:'hidden'});await surface.locator('h2').waitFor();check((await state()).text==='','a new slash input session still executes its selected command');
 await page.keyboard.press('ControlOrMeta+z');await frames();await quiet();check((await state()).text==='/h2','undo restores the literal trigger without activating it');
 await page.keyboard.press('ControlOrMeta+Shift+z');await frames();await surface.locator('h2').waitFor();
 await page.keyboard.type('/h');await menu.waitFor();await page.keyboard.type(' ');await menu.waitFor({state:'hidden'});check((await state()).text==='/h ','space terminates a slash input session without deleting literal text');
 await page.setViewportSize({width:390,height:540});
 await reset();
 await page.keyboard.type('/');await menu.waitFor();await frames();
 const placement=()=>menu.evaluate(el=>{
   const panel=el.closest('[data-editor-panel]'),caret=panel.querySelector('[data-editor-anchor]').getBoundingClientRect(),box=el.getBoundingClientRect();
   return {mode:el.dataset.positioning,top:box.top,bottom:box.bottom,height:box.height,caretTop:caret.top,caretBottom:caret.bottom,viewport:innerHeight};
 });
 const full=await placement();
 await page.keyboard.press('h');await frames();
 await page.keyboard.press('2');await menu.getByRole('option').filter({hasText:'Heading 2'}).waitFor();await frames();
 const filtered=await placement();
 check(filtered.height<full.height,'filtering shrinks the slash menu: '+JSON.stringify({full,filtered}));
 check(filtered.top>=7&&filtered.bottom<=filtered.viewport-7&&Math.min(Math.abs(filtered.top-filtered.caretBottom-8),Math.abs(filtered.caretTop-filtered.bottom-8))<2,'filtered slash menu remains next to its caret and inside the viewport: '+JSON.stringify({full,filtered}));
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Slash input sessions passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
