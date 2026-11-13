import assert from 'node:assert/strict';
import {chromium} from 'playwright';
const browser=await chromium.launch({headless:true});let assertions=0;
const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 for(const reducedMotion of ['no-preference','reduce']){
  const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion});const page=await context.newPage();
  try{
   await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');await surface.waitFor();
   await surface.locator('[data-block-id]').nth(1).hover();const handle=panel.locator('[data-drag-handle]');await handle.waitFor();await page.waitForTimeout(280);
   await handle.hover();await page.mouse.move(5,5);await panel.locator('[data-presence=retiring]').waitFor();
   await page.waitForTimeout(reducedMotion==='reduce'?30:170);
   const retiring=await handle.evaluate(el=>({opacity:Number(getComputedStyle(el).opacity),disabled:el.disabled}));
   check(retiring.opacity<1&&retiring.opacity>0&&retiring.disabled,'handle remains present during its non-interactive fade out: '+JSON.stringify({reducedMotion,retiring}));
   check(await panel.locator('[data-block-rail]').count()===1,'retiring presence never duplicates the handle');
   await panel.locator('[data-block-rail]').waitFor({state:'detached'});
   await surface.locator('[data-block-id]').nth(1).hover();await handle.waitFor();
   check(await handle.evaluate(el=>el.closest('[data-block-rail]').dataset.motion)==='enter','a fully absent handle uses entrance feedback');
   const firstTarget=await handle.evaluate(el=>{window.__persistentHandle=el;return el.getBoundingClientRect().toJSON();});
   const row=await surface.locator('[data-block-id]').nth(1).boundingBox(),following=await surface.locator('[data-block-id]').nth(2).boundingBox();
   await page.mouse.move(row.x+40,(row.y+row.height+following.y)/2);await page.waitForTimeout(450);
   check(await handle.count()===1&&await handle.evaluate(el=>el===window.__persistentHandle&&el.closest('[data-block-rail]').dataset.presence==='shown'),'crossing an inter-block gap keeps the visible handle and its motion origin');
   await surface.locator('[data-block-id]').nth(3).hover();
   await page.waitForFunction(()=>{const handle=document.querySelector('[data-editor-panel="editor.left"] [data-drag-handle]'),block=document.querySelectorAll('[data-editor-panel="editor.left"] [data-block-id]')[3];return handle?.closest('[data-block-rail]').dataset.blockRail===block?.dataset.blockId;});
   check(await handle.evaluate(el=>el===window.__persistentHandle),'moving to another block retains the same handle node');
   check(await handle.evaluate(el=>el.getAnimations().every(animation=>!['editor-handle-reveal','editor-surface-reveal'].includes(animation.animationName))&&getComputedStyle(el).translate==='0px'&&getComputedStyle(el).opacity==='1'),'target changes cancel entrance feedback and only translate the rail');
   if(reducedMotion==='no-preference')check(await handle.evaluate(el=>el.parentElement.getAnimations().some(animation=>animation.playState==='running')),'block changes slide the persistent handle');
   else check(await handle.evaluate(el=>el.parentElement.getAnimations().length===0),'reduced motion changes targets without spatial sliding');
   await page.waitForTimeout(280);
   const lastTarget=await handle.boundingBox();check(Math.abs(lastTarget.y-firstTarget.top)>20,'handle finishes at the new block');
   const peer=page.locator('[data-editor-panel="editor.right"]');await peer.locator('[data-block-id]').nth(1).hover();await page.waitForTimeout(80);
   check(await page.locator('[data-block-rail]').count()===1,'switching editors retains only one global handle');
   check(await peer.locator('[data-drag-handle]').evaluate(el=>el.closest('[data-block-rail]').dataset.motion==='move'&&el.getAnimations().every(animation=>!['editor-handle-reveal','editor-surface-reveal'].includes(animation.animationName))),'editor handoff does not replay entrance feedback');
   await surface.locator('[data-block-id]').nth(3).hover();await handle.waitFor();await page.waitForTimeout(280);
   const motion=await handle.evaluate(el=>({animation:getComputedStyle(el).animationName,duration:getComputedStyle(el).animationDuration,parentTransform:getComputedStyle(el.parentElement).transform}));
   check(motion.animation==='none','the moved handle stays out of the entrance animation');
   check(motion.parentTransform==='none','handle geometry anchor remains untransformed');
   await handle.click();const menu=panel.locator('[data-command-menu]');await menu.waitFor();await page.waitForTimeout(280);
   const result=await menu.evaluate(el=>({animation:getComputedStyle(el).animationName,transform:getComputedStyle(el).transform,opacity:Number(getComputedStyle(el).opacity)}));
   check(result.animation==='editor-surface-reveal'&&result.opacity===1&&result.transform==='none','menu reveal completes without transforming its submenu containing block');
   const before=await menu.boundingBox();await menu.locator('[data-command-id=turn]').hover();const submenu=menu.locator('[data-menu-depth="1"]');await submenu.waitFor();await page.waitForTimeout(280);
   const after=await menu.boundingBox(),sub=await submenu.boundingBox();check(Math.abs(before.x-after.x)<1&&Math.abs(before.y-after.y)<1&&sub.x>=before.x,'submenu motion preserves the parent placement');
  }finally{await context.close();}
 }
 console.log(`Editor motion passed (${assertions} assertions).`);
}finally{await browser.close();}
