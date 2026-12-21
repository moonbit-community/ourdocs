import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1'||engine==='webkit';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1000,height:900},reducedMotion:'reduce'});
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function select(a,b){await surface.evaluate((el,{a,b})=>{el.focus({preventScroll:true});document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor:a,focus:b,start:0,end:0,text:''}));},{a,b});await frames();}
async function expected(at){return surface.evaluate((el,at)=>{const state=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state,leaf=state.leaves.find(leaf=>at<=leaf.start+leaf.text.length),block=[...el.querySelectorAll('[data-block-id]')].find(block=>block.dataset.blockId===leaf.id),walker=document.createTreeWalker(block,NodeFilter.SHOW_TEXT);let node,last,remaining=at-leaf.start;while(node=walker.nextNode()){last=node;if(remaining<=node.length)break;remaining-=node.length;}const range=document.createRange();range.setStart(node||last,node?remaining:last.length);range.collapse(true);const rect=range.getClientRects()[0];return {left:rect.left,top:rect.top,height:rect.height};},at);}
async function actual(){return surface.evaluate(el=>{const manager=document[Symbol.for('ourdocs.blocks.input.v1')],input=el.shadowRoot?.querySelector('textarea');if(input){const r=input.getBoundingClientRect();return {left:r.left,top:r.top,height:r.height,offset:manager.context.caretOffset,line:manager.context.caretLine};}return window.__imeBounds.at(-1);});}
async function matches(at,label){await frames();const a=await actual(),e=await expected(at);check(a&&(!('width'in a)||a.width<=1.1)&&Math.abs(a.left-e.left)<1.2&&Math.abs(a.top-e.top)<1.2&&Math.abs(a.height-e.height)<1.2,label+': '+JSON.stringify({actual:a,expected:e}));}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('Before\nFirst words in a paragraph that keeps going long enough to wrap across several visual rows. '.repeat(2));await frames();
 if(!compatibility)await surface.evaluate(el=>{const ctx=document[Symbol.for('ourdocs.blocks.input.v1')].context,update=ctx.updateSelectionBounds.bind(ctx);window.__imeBounds=[];ctx.updateSelectionBounds=rect=>{window.__imeBounds.push({left:rect.left,top:rect.top,height:rect.height,width:rect.width});update(rect);};});
 const start=7;
 for(const [a,b]of [[start,start+8],[start+8,start],[start+2,start+12],[start+12,start+2],[start,start+75],[start+75,start]]){
  await select(a,b);await matches(Math.min(a,b),'replacement selection uses the same insertion geometry in both directions');
  const cdp=compatibility?null:await context.newCDPSession(page);
  if(cdp)await cdp.send('Input.imeSetComposition',{text:'nihao',selectionStart:0,selectionEnd:5});
  else await surface.evaluate(el=>{const input=el.shadowRoot.querySelector('textarea'),lo=input.selectionStart,hi=input.selectionEnd,before=input.value;input.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true,composed:true,data:''}));input.value=before.slice(0,lo)+'nihao'+before.slice(hi);input.setSelectionRange(lo,lo+5);input.dispatchEvent(new InputEvent('input',{bubbles:true,composed:true,inputType:'insertCompositionText',isComposing:true,data:'nihao'}));});
  await frames();await matches(Math.min(a,b)+5,'preedit geometry follows its focused end rather than the old selected range');
  if(cdp){await cdp.send('Input.insertText',{text:'你好'});await cdp.detach();}else await surface.evaluate(el=>el.shadowRoot.querySelector('textarea').dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,composed:true,data:'你好'})));
  await frames();await page.keyboard.press('ControlOrMeta+z');await frames();
 }
 if (compatibility) {
  const line = 'Text on a line in a scrolling editor.';
  const lines = Array.from({ length: 240 }, () => line);
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.insertText(lines.join('\n'));
  const offset = 190 * (line.length + 1) - 3;
  await panel.evaluate(pane => {
   pane.dataset.editorScrollport = '';
   Object.assign(pane.style, { height: '420px', overflow: 'auto' });
   pane.scrollIntoView({ block: 'center' });
  });
  await select(offset, offset);
  const caret = await expected(offset);
  await panel.evaluate((pane, top) => { pane.scrollTop += top - pane.getBoundingClientRect().top - 260; }, caret.top);
  await matches(offset, 'textarea follows the insertion point inside a scrolled editor');
  const before = await actual();
  const atScroll = await panel.evaluate(pane => {
   const input = pane.querySelector('.blocks-surface').shadowRoot.querySelector('textarea');
   const before = input.getBoundingClientRect().top;
   pane.scrollTop += 72;
   return { before, after: input.getBoundingClientRect().top, viewportPosition: parseFloat(input.style.top), viewportHeight: innerHeight };
  });
  check(atScroll.before >= 0 && atScroll.before < atScroll.viewportHeight &&
    Math.abs(atScroll.before - atScroll.after) < 1.2 && Math.abs(atScroll.after - atScroll.viewportPosition) < 1.2,
   'the scroller cannot drag the native input out of the viewport before the next frame: ' + JSON.stringify(atScroll));
  await matches(offset, 'textarea stays aligned after scrolling without changing the selection');
  const after = await actual();
  check(Math.abs(before.top - after.top - 72) < 1.2, 'textarea moves by the same distance as the document');
  const scrollTop = await panel.evaluate(pane => pane.scrollTop);
  check(scrollTop > 5000, 'the insertion is deep in a long document');
  await page.keyboard.type('x');
  await matches(offset + 1, 'typing in a long scrolled document keeps the native input at the caret');
  check(await panel.evaluate(pane => pane.scrollTop) === scrollTop, 'typing at a visible caret preserves scroll position');
  await page.keyboard.press('Enter');
  await matches(offset + 2, 'textarea follows the insertion point onto the new paragraph');
  check(await panel.evaluate(pane => pane.scrollTop) === scrollTop, 'inserting a visible paragraph preserves scroll position');
 }
 console.log(`IME geometry passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
