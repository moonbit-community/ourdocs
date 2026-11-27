import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1'||engine==='webkit';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),left=page.locator('[data-editor-panel="editor.left"]'),surface=left.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('/code');await left.locator('[data-command-id=code-block]').click();await left.locator('.blocks-code-block').waitFor();
 const cdp=compatibility?null:await context.newCDPSession(page);
 for(const original of ['', 'let a = 1']){
  await surface.focus();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText(original);await frames();
  await surface.evaluate(el=>window.__trailingBefore=el.querySelector('[data-trailing-area]'));
  const before=await left.evaluate(el=>({bottom:el.querySelector('.blocks-surface').getBoundingClientRect().bottom,height:el.querySelector('.blocks-surface').getBoundingClientRect().height,code:el.querySelector('.blocks-code-block').getBoundingClientRect().height}));
  if(cdp)await cdp.send('Input.imeSetComposition',{text:'j',selectionStart:1,selectionEnd:1});
  else await surface.evaluate(el=>{const input=el.shadowRoot.querySelector('textarea'),before=input.value;input.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true,composed:true,data:''}));input.value=before+'j';input.setSelectionRange(input.value.length,input.value.length);input.dispatchEvent(new InputEvent('input',{bubbles:true,composed:true,inputType:'insertCompositionText',isComposing:true,data:'j'}));});
  await page.waitForFunction(()=>[...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()].some(entry=>entry.state.composing));await frames();
  const during=await left.evaluate(el=>({bottom:el.querySelector('.blocks-surface').getBoundingClientRect().bottom,height:el.querySelector('.blocks-surface').getBoundingClientRect().height,code:el.querySelector('.blocks-code-block').getBoundingClientRect().height,same:el.querySelector('[data-trailing-area]')===window.__trailingBefore,area:!!el.querySelector('[data-trailing-area]')}));
  check(during.area&&during.same,'composition retains the same trailing whitespace node');
  check(Math.abs(during.bottom-before.bottom)<=1&&Math.abs(during.height-before.height)<=1&&Math.abs(during.code-before.code)<=1,'starting composition does not collapse code whitespace or move the document bottom: '+JSON.stringify({before,during}));
  if(cdp)await cdp.send('Input.insertText',{text:'就'});else await surface.evaluate(el=>el.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,composed:true,data:'就'})));
  await frames();check(await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text.endsWith('就')),'candidate confirmation still commits source');
  check(Math.abs(await surface.evaluate(el=>el.getBoundingClientRect().bottom)-before.bottom)<=1,'composition completion preserves the whitespace layout');
 }
 if(compatibility){
  const result=await surface.evaluate(el=>{
   const manager=document[Symbol.for('ourdocs.blocks.input.v1')];
   const input=el.shadowRoot.querySelector('textarea'),entry=manager.entries.get(el.id);
   const before=entry.state.text;
   input.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true,composed:true}));
   input.dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,composed:true,data:'候選'}));
   const confirm=new KeyboardEvent('keydown',{key:'Enter',keyCode:229,bubbles:true,composed:true,cancelable:true});
   input.dispatchEvent(confirm);
   const confirmed=entry.state.text;
   input.dispatchEvent(new InputEvent('beforeinput',{inputType:'insertLineBreak',isComposing:true,bubbles:true,composed:true,cancelable:true}));
   return {before,confirmed,after:entry.state.text,cancelled:confirm.defaultPrevented};
  });
  check(result.confirmed===result.before+'候選'&&!result.cancelled,'IME confirmation after compositionend commits the candidate without inserting a newline');
  check(result.after===result.confirmed,'beforeinput marked as composing does not insert a newline');
  await page.keyboard.press('Enter');
  check(await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text)===result.after+'\n','ordinary Enter following IME confirmation still inserts one newline');

  await page.keyboard.insertText('Z');
  const cancellation = await surface.evaluate(element => {
    const entry = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
    const input = element.shadowRoot.querySelector('textarea');
    const before = entry.state.text;
    input.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, composed: true }));
    input.value += 'j';
    input.setSelectionRange(input.value.length, input.value.length);
    input.dispatchEvent(new InputEvent('input', { inputType: 'insertCompositionText', data: 'j', isComposing: true, bubbles: true, composed: true }));
    const preedit = entry.state.text;
    input.dispatchEvent(new CompositionEvent('compositionend', { data: '', bubbles: true, composed: true }));
    const backspace = new KeyboardEvent('keydown', { key: 'Backspace', keyCode: 229, bubbles: true, composed: true, cancelable: true });
    input.dispatchEvent(backspace);
    return { before, preedit, after: entry.state.text, focus: entry.state.focus, prevented: backspace.defaultPrevented };
  });
  check(cancellation.preedit === cancellation.before + 'j', 'the last IME letter is present before cancellation');
  check(cancellation.after === cancellation.before && cancellation.focus === cancellation.before.length && !cancellation.prevented, 'IME-handled Backspace cancels the preedit without deleting committed text or moving the caret');
  await page.keyboard.press('Backspace');
  check(await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text)===cancellation.before.slice(0, -1),'a separate Backspace deletes one character normally');
 }
 await cdp?.detach();console.log(`Composition layout passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
