import assert from 'node:assert/strict';
import {chromium} from 'playwright';
const browser=await chromium.launch({headless:true});let assertions=0;
const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 for(const reducedMotion of ['no-preference','reduce']){
  const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion});const page=await context.newPage();
  try{
   await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');await surface.waitFor();
   await surface.locator('[data-block-id]').nth(1).hover();const handle=panel.locator('[data-drag-handle]');await handle.waitFor();
   await handle.hover();await page.mouse.move(5,5);await panel.locator('[data-presence=retiring]').waitFor();
   await page.waitForTimeout(reducedMotion==='reduce'?30:170);
   const retiring=await handle.evaluate(el=>({opacity:Number(getComputedStyle(el).opacity),disabled:el.disabled}));
   check(retiring.opacity<1&&retiring.opacity>0&&retiring.disabled,'handle remains present during its non-interactive fade out');
   check(await panel.locator('[data-block-rail]').count()===1,'retiring presence never duplicates the handle');
   await panel.locator('[data-block-rail]').waitFor({state:'detached'});
   await surface.locator('[data-block-id]').nth(1).hover();await handle.waitFor();
   const motion=await handle.evaluate(el=>({animation:getComputedStyle(el).animationName,duration:getComputedStyle(el).animationDuration,parentTransform:getComputedStyle(el.parentElement).transform}));
   check(motion.animation===(reducedMotion==='reduce'?'editor-surface-reveal':'editor-handle-reveal'),'handle uses the motion variant appropriate to the user preference');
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
