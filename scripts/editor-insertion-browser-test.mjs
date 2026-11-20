import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function menu(id){await surface.locator(`[data-block-id=${JSON.stringify(id)}]`).hover();await panel.locator(`[data-block-rail=${JSON.stringify(id)}] [data-menu-trigger]`).click();await panel.locator('[data-command-menu]').waitFor();await frames();}
async function undo(expected){await surface.focus();await page.keyboard.press('ControlOrMeta+z');await frames();check(JSON.stringify((await state()).leaves)===JSON.stringify(expected),'undo restores original blocks and identities');}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('Before\nTarget\nAfter');await frames();
 const original=(await state()).leaves,reference=original[1].id;
 const blockMenu=panel.locator('[data-command-menu]');
 await menu(reference);
 check((await blockMenu.locator('.ui-menu-heading').textContent())==='Text','a filled text block has the Text menu heading');
 const dropTip=blockMenu.locator('[data-tip-active="true"]');
 await dropTip.waitFor();
 check((await dropTip.textContent()).includes('Drop a block onto an empty text block to replace it.'),'the tip appears in a filled text block menu');
 await page.keyboard.press('Escape');await blockMenu.waitFor({state:'hidden'});
 for(const after of [false,true]){
  const parent=after?'insert':'insert-before';
  await menu(reference);await panel.locator(`[data-command-id=${parent}]`).click();await panel.locator('[data-command-menu]').waitFor({state:'hidden'});await frames();
  let current=await state(),index=after?2:1;
  check(current.leaves.length===4&&current.leaves[index].text===''&&current.leaves[index].language===''&&!current.leaves[index].is_atom,'clicking '+parent+' directly inserts a paragraph');
  check(await surface.locator(`[data-block-id=${JSON.stringify(current.leaves[index].id)}]`).evaluate(el=>el.tagName)==='P','default insertion is paragraph regardless of reference type');
  if(after){
   await menu(current.leaves[index].id);
   await dropTip.waitFor();
   check((await dropTip.textContent()).includes('Drop a block onto an empty text block to replace it.'),'the tip also appears in an empty text block menu');
   await page.keyboard.press('Escape');await blockMenu.waitFor({state:'hidden'});
  }
  await undo(original);
  for(const type of ['heading2','heading3','heading4','bulleted-list','numbered-list','code-block','quote','divider']){
   await menu(reference);await panel.locator(`[data-command-id=${parent}]`).hover();await panel.locator('[data-menu-depth="1"]').waitFor();
   check(await panel.locator('[data-menu-depth="1"] > .ui-menu-items').evaluate(el=>el.scrollHeight<=el.clientHeight+1),'insertion types use the available viewport instead of an independent smaller scroll limit');
   const trigger=await panel.locator(`[data-command-id=${parent}]`).boundingBox(),child=await panel.locator('[data-menu-depth="1"]').boundingBox();
   check(Math.abs(child.y-Math.max(8,Math.min(trigger.y,1000-child.height-8)))<=1.1,'insertion submenu anchors to its own parent');
   await panel.locator(`[data-command-id="${parent}:${type}"]`).click();await panel.locator('[data-command-menu]').waitFor({state:'hidden'});await frames();current=await state();
   const inserted=current.leaves[index],element=surface.locator(`[data-block-id=${JSON.stringify(inserted.id)}]`);
   check(current.leaves.length===4&&JSON.stringify(current.leaves[after?1:2])===JSON.stringify({...original[1],start:current.leaves[after?1:2].start}),type+' insertion preserves source identity and text');
   const valid=await element.evaluate((el,type)=>type==='quote'?!!el.closest('blockquote'):type==='code-block'?el.matches('.blocks-code-block'):type==='divider'?el.matches('[data-block-atomic=divider]'):type.endsWith('-list')?el.parentElement.matches('li')&&el.parentElement.parentElement.tagName===(type==='bulleted-list'?'UL':'OL'):el.tagName===type.replace('heading','H'),type);
   check(valid,`${parent} inserts the requested ${type}`);check(current.anchor===current.focus&&current.focus===inserted.start,'new block owns the caret');await undo(original);
  }
 }
 for(const height of [650,360]){
  await page.setViewportSize({width:1440,height});await menu(reference);await panel.locator('[data-command-id=insert-before]').hover();const submenu=panel.locator('[data-menu-depth="1"]');await submenu.waitFor();await frames();
  const root=panel.locator('[data-command-menu]');
  check(await root.evaluate(el=>getComputedStyle(el).maxHeight)===await submenu.evaluate(el=>getComputedStyle(el).maxHeight),'root and child panels share a viewport height limit at '+height+'px');
  for(const candidate of [root,submenu]){
   const box=await candidate.boundingBox();check(box.y>=7&&box.y+box.height<=height-7,'every menu panel remains inside the constrained viewport');
  }
  if(height===360)check(await submenu.locator(':scope > .ui-menu-items').evaluate(el=>el.scrollHeight>el.clientHeight),'short viewports scroll the item list only when its content exceeds available height');
  await submenu.locator('[data-command-id="insert-before:divider"]').scrollIntoViewIfNeeded();await frames();
  check(await submenu.locator('[data-command-id="insert-before:divider"]').isVisible(),'the final submenu item stays reachable in constrained viewports');
  await page.keyboard.press('Escape');await page.keyboard.press('Escape');await panel.locator('[data-command-menu]').waitFor({state:'hidden'});
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Typed insertion passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
