import assert from 'node:assert/strict';
import {chromium} from 'playwright';
const compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1',browser=await chromium.launch({headless:true}),context=await browser.newContext();
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),left=page.locator('[data-editor-panel="editor.left"]'),right=page.locator('[data-editor-panel="editor.right"]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function activation(panel){return panel.locator('.blocks-surface').evaluate(el=>{const m=document[Symbol.for('ourdocs.blocks.input.v1')],selection=document.getSelection();return {native:!!el.editContext,editable:el.isContentEditable,root:!!selection?.anchorNode&&el.contains(selection.anchorNode),collapsed:selection?.isCollapsed,focus:document.activeElement===el,attached:m.attached?.element===el,shadowInput:el.shadowRoot?.activeElement?.tagName,readonly:el.getAttribute('aria-readonly')};});}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await left.locator('.blocks-surface').waitFor();
 for(const panel of [left,right,left]){
  const surface=panel.locator('.blocks-surface');await surface.click();await page.keyboard.press('ControlOrMeta+Home');await frames();
  const before=await activation(panel);check(before.focus&&before.attached,'editor focus keeps its input attached');
  check(compatibility?before.shadowInput==='TEXTAREA':before.native&&before.editable&&before.root&&before.collapsed,'native input has a real editable DOM root while fallback keeps its textarea: '+JSON.stringify(before));
  await page.keyboard.press('ControlOrMeta+a');await frames();const selected=await activation(panel);
  check(compatibility||selected.editable&&selected.root&&selected.collapsed,'custom range selection retains a collapsed native editing root for IME activation');
  await page.keyboard.press('ArrowRight');await page.keyboard.press('ArrowLeft');await frames();
  const moved=await activation(panel);check(compatibility||moved.root&&moved.collapsed,'logical caret movement does not clear native input eligibility');
 }
 await left.getByRole('button',{name:'Make read-only',exact:true}).click();
 await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-surface')?.getAttribute('aria-readonly')==='true');await frames();
 const readonly=await activation(left);check(!readonly.editable&&!readonly.native,'read-only detaches native input and removes editable eligibility');
 await left.getByRole('button',{name:'Enable editing',exact:true}).click();await left.locator('.blocks-surface').click();await frames();
 const editable=await activation(left);check(compatibility?editable.shadowInput==='TEXTAREA':editable.editable&&editable.native&&editable.root,'returning from read-only restores the correct input host');
 await right.locator('.blocks-surface').click();await frames();await page.getByRole('button',{name:"Unmount Bob's editor",exact:true}).click();await frames();
 await left.locator('.blocks-surface').click();await frames();const survivor=await activation(left);check(survivor.focus&&survivor.attached&&(compatibility||survivor.editable&&survivor.root),'disposing an editor releases native input for the surviving host');
 console.log(`IME activation passed (${assertions} assertions${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
