import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1000,height:1000},reducedMotion:'reduce'});
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
await context.addInitScript(()=>{window.__wrappedCopy=[];Object.defineProperty(navigator.clipboard,'writeText',{configurable:true,value:async text=>window.__wrappedCopy.push(text)});});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const left=page.locator('[data-editor-panel="editor.left"]'),right=page.locator('[data-editor-panel="editor.right"]'),surface=left.locator('.blocks-surface'),code=left.locator('.blocks-code-block'),toggle=left.locator('[data-code-word-wrap]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
async function select(at){await surface.evaluate((el,at)=>{el.focus({preventScroll:true});document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor:at,focus:at,start:0,end:0,text:''}));},at);await frames();}
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/code');await left.locator('[data-command-id=code-block]').click();await code.waitFor();
 const source='let value = "'+('long_中文_😀_'.repeat(35))+'"\n  println(value)';await page.keyboard.insertText(source);await frames();
 await page.waitForFunction(()=>[...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()].every(entry=>entry.syntax.stats().length&&entry.syntax.stats().every(item=>!item.pending&&!item.error)));
 check(await toggle.getAttribute('aria-pressed')==='false'&&await code.getAttribute('data-word-wrap')==='false','code defaults to horizontal scrolling');
 const original=await code.evaluate(el=>({height:el.getBoundingClientRect().height,width:el.clientWidth,overflow:el.scrollWidth}));check(original.overflow>original.width,'long code overflows horizontally before wrapping');
 const before=await state(),stats=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).syntax.stats());
 await toggle.click();await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] [data-code-word-wrap]')?.getAttribute('aria-pressed')==='true');await frames();
 const wrapped=await code.evaluate(el=>({height:el.getBoundingClientRect().height,width:el.clientWidth,overflow:el.scrollWidth}));
 check(wrapped.height>original.height+40&&wrapped.overflow<=wrapped.width+1,'wrap exposes long code as visible rows without horizontal overflow');
 check((await state()).text===source&&(await state()).anchor===before.anchor&&(await state()).focus===before.focus,'wrapping preserves exact source and logical selection');
 check(await right.locator('[data-code-word-wrap]').getAttribute('aria-pressed')==='false','wrap preference is local to this editor and does not affect the peer');
 const afterStats=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).syntax.stats());check(afterStats[0].full===stats[0].full&&afterStats[0].incremental===stats[0].incremental,'view-only wrap toggle does not reparse source');
 await select(200);const caret=await left.locator('[data-blocks-caret]').boundingBox(),bounds=await code.boundingBox();check(caret.x>=bounds.x&&caret.x<bounds.x+bounds.width&&caret.y>bounds.y+20,'caret follows the wrapped visual row');
 await page.keyboard.press('ArrowUp');await frames();check((await state()).focus<200&&(await state()).text===source,'vertical navigation follows wrapped rows without editing code');
 await left.locator('[data-copy-code]').click();await page.waitForFunction(()=>window.__wrappedCopy.length>0);check(await page.evaluate(()=>window.__wrappedCopy.at(-1))===source,'wrapped code copies exact unmodified source');
 await toggle.click();await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-code-block')?.dataset.wordWrap==='false');await frames();check(Math.abs((await code.boundingBox()).height-original.height)<1,'turning wrapping off restores the original code layout');
 await left.getByRole('button',{name:'Make read-only',exact:true}).click();await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-surface')?.getAttribute('aria-readonly')==='true');
 await toggle.click();await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-code-block')?.dataset.wordWrap==='true');check(await toggle.isEnabled(),'read-only readers can change local wrapping');
 await page.getByRole('button',{name:'中文',exact:true}).click();await frames();check(await left.getByRole('button',{name:'自动换行',exact:true}).count()===1,'wrap toggle uses the locale catalog');
 await page.setViewportSize({width:390,height:844});await frames();check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'wrapped code controls fit a narrow screen');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Code wrapping passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
