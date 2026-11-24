import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true});
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 for(const mode of ['native','fallback','failure']){
  const context=await browser.newContext({viewport:{width:1440,height:1000},...(mode==='native'&&engine==='chromium'?{permissions:['clipboard-read','clipboard-write']}:{})});
  if(mode==='native'&&engine==='webkit')await context.addInitScript(()=>{const write=navigator.clipboard.writeText.bind(navigator.clipboard);Object.defineProperty(navigator.clipboard,'writeText',{configurable:true,value:source=>{window.__nativeCopySource=source;return write(source);}});});
  if(mode!=='native')await context.addInitScript(mode=>{
   window.__codeFallback=[];Object.defineProperty(navigator.clipboard,'writeText',{value:async()=>{throw new DOMException('Denied','NotAllowedError');},configurable:true});
   const execute=document.execCommand.bind(document);document.execCommand=(command,...args)=>{if(command==='copy'){window.__codeFallback.push(document.activeElement?.value);return mode==='failure'?false:execute(command,...args);}return execute(command,...args);};
  },mode);
  const page=await context.newPage(),panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),button=panel.locator('[data-copy-code]');
  const toast=page.locator('[data-toast-id="clipboard:copy"]');
  try{
   await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/code');await panel.locator('[data-command-id=code-block]').click();await panel.locator('.blocks-code-block').waitFor();
   const source='fn main {\n\tprintln("中文😀")\n}\n';await page.keyboard.insertText(source);
   await page.waitForFunction(source=>document.querySelector('[data-editor-panel="editor.left"] .blocks-code-block')?.textContent===source,source);
   check(await button.locator('svg').count()===1&&await button.innerText()==='','copy code uses an icon with an accessible name');
   check(await button.getAttribute('aria-label')==='Copy code','icon retains a localized action label');
   const snapshot=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state),scroll=await page.evaluate(()=>scrollY);
   await button.click();await toast.waitFor();
   check(await toast.getAttribute('data-toast-tone')===(mode==='failure'?'error':'success'),'copy reports the clipboard outcome in the shared toast');
   if(mode==='native'&&engine==='chromium')check(await page.evaluate(()=>navigator.clipboard.readText())===source,'real clipboard contains exact code including tabs Unicode and newline');
   else if(mode==='native')check(await page.evaluate(()=>window.__nativeCopySource)===source,'native clipboard write receives exact code including tabs Unicode and newline');
   else check(await page.evaluate(()=>window.__codeFallback.at(-1))===source,'fallback copies exact source rather than control labels');
   const after=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
   check(after.text===snapshot.text&&after.anchor===snapshot.anchor&&after.focus===snapshot.focus,'copy attempts preserve document and logical selection');
   check(await page.evaluate(()=>scrollY)===scroll,'copy attempts do not move the page');
   check(await page.locator('textarea[readonly]').count()===0,'temporary fallback textarea is removed');
   if(mode==='failure')check(await toast.getByText('Copy failed. Try again or select the code and copy it.',{exact:true}).isVisible(),'copy failure is reported instead of silently ignored');
   else{
    check(await toast.getByText('Copied',{exact:true}).isVisible(),'successful copy has visible toast feedback');
    await toast.getByRole('button',{name:'Dismiss notification'}).click();await toast.waitFor({state:'detached'});
    await panel.getByRole('button',{name:'Make read-only',exact:true}).click();await button.click();await toast.getByText('Copied',{exact:true}).waitFor();
    check(await button.isEnabled(),'read-only code remains copyable');
   }
  }finally{await context.close();}
 }
 console.log(`Code copy passed (${assertions} assertions; ${engine}).`);
}finally{await browser.close();}
