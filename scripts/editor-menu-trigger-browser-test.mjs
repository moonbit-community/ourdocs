import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_ANCHOR_FALLBACK==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(fallback)await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),menu=panel.locator('[data-command-menu]'),handle=panel.locator('[data-drag-handle]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function select(index){await surface.evaluate((el,index)=>{el.focus({preventScroll:true});const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id),at=entry.state.leaves[index].start;entry.callback(JSON.stringify({kind:'select',anchor:at,focus:at,start:0,end:0,text:''}));},index);await surface.locator('[data-block-id]').nth(index).hover();await handle.waitFor();await frames();}
async function anchorCheck(label){await frames();const h=await handle.boundingBox(),m=await menu.boundingBox();check(Math.abs(m.x-h.x)<1.1&&Math.abs(m.y-(h.y+h.height+6))<1.1,label+': '+JSON.stringify({h,m,styles:await menu.evaluate(el=>({native:el.dataset.positioning,style:el.getAttribute('style'),top:getComputedStyle(el).top,anchor:getComputedStyle(el).positionAnchor,trigger:document.querySelector('[data-menu-trigger]')?.getAttribute('style')}))}));}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await select(1);await handle.waitFor();
 await handle.hover();await page.waitForTimeout(250);check(await menu.count()===0,'hover does not open the menu immediately');
 await page.mouse.move(5,5);await page.waitForTimeout(450);check(await menu.count()===0,'leaving the trigger cancels pending hover opening');
 await select(1);await handle.hover();await menu.waitFor();await anchorCheck('hover menu anchors to its handle');
 check(await surface.evaluate(el=>el===document.activeElement),'hover opening preserves the text input focus');
 const lockedTarget=await menu.getAttribute('data-menu-target'),lockedPosition=await menu.boundingBox();
 await surface.locator('[data-block-id]').last().hover();await page.waitForTimeout(450);
 check(await menu.getAttribute('data-menu-target')===lockedTarget&&await handle.getAttribute('data-menu-target')===lockedTarget,'an open menu locks its trigger against other block hover');
 const peer=page.locator('[data-editor-panel="editor.right"]');await peer.locator('[data-block-id]').last().hover();await page.waitForTimeout(450);
 check(await menu.getAttribute('data-menu-target')===lockedTarget&&await page.locator('[data-block-rail]').count()===1,'trigger lock also prevents hover transfer to another editor');
 check(Math.abs((await menu.boundingBox()).y-lockedPosition.y)<1,'hovering other targets leaves the open menu placement stable');

 await menu.getByRole('menuitem',{name:'Duplicate block',exact:true}).hover();await page.waitForTimeout(250);check(await menu.isVisible(),'moving into the menu keeps it open');
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});
 await select(1);await handle.hover();await menu.waitFor();
 const beforeTyping=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text);
 await page.keyboard.type('x');await menu.waitFor({state:'hidden'});await frames();
 check(await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.text.length)===beforeTyping.length+1,'typing closes a hover preview without swallowing editor input');
 await select(1);await handle.click();await menu.waitFor();await anchorCheck('click opens at the same trigger anchor');
 check(await menu.evaluate(el=>el===document.activeElement),'click opening focuses the command menu');
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});
 await select(1);await handle.hover();await handle.dispatchEvent('pointercancel');await page.waitForTimeout(450);check(await menu.count()===0,'pointer cancellation cancels a delayed open');
 await select(1);const box=await handle.boundingBox();await page.mouse.move(box.x+box.width/2,box.y+box.height/2);await page.mouse.down();await page.mouse.move(box.x+80,box.y+70,{steps:5});await page.waitForTimeout(250);
 check(await menu.count()===0,'dragging a handle cannot trigger delayed menu opening');await page.keyboard.press('Escape');await page.mouse.up();
 await select(1);const selectionTarget=await handle.getAttribute('data-menu-target');
 await page.keyboard.press('ControlOrMeta+a');await panel.getByRole('toolbar').waitFor();
 await surface.locator('[data-block-id]').last().hover();await page.waitForTimeout(160);
 check(await handle.getAttribute('data-menu-target')===selectionTarget,'a selection toolbar locks the existing handle target');
 await peer.locator('[data-block-id]').last().hover();await page.waitForTimeout(160);
 check(await page.locator('[data-block-rail]').count()===1&&await handle.getAttribute('data-menu-target')===selectionTarget,'selection hover lock spans peer editors');
 await handle.hover();await page.waitForTimeout(500);check(await menu.count()===0,'a selection toolbar also suppresses delayed handle menu opening');
 await page.keyboard.press('ArrowRight');await panel.getByRole('toolbar').waitFor({state:'hidden'});
 await surface.locator('[data-block-id]').last().hover();await page.waitForTimeout(130);check(await handle.getAttribute('data-menu-target')!==selectionTarget,'closing the toolbar restores handle hover');
 await page.mouse.move(5,5);await panel.locator('[data-block-rail]').waitFor({state:'detached'});
 await surface.click();await page.keyboard.press('ControlOrMeta+a');await panel.getByRole('toolbar').waitFor();
 await surface.locator('[data-block-id]').first().hover();await page.waitForTimeout(160);check(await page.locator('[data-block-rail]').count()===0,'selection hover cannot create a previously absent handle');
 await page.keyboard.press('ArrowRight');await panel.getByRole('toolbar').waitFor({state:'hidden'});
 await page.setViewportSize({width:1440,height:650});await select(1);await handle.click();await menu.waitFor();await frames();
 const constrainedHandle=await handle.boundingBox(),constrainedMenu=await menu.boundingBox();
 check(Math.abs(constrainedMenu.x-constrainedHandle.x)<1.1,'a menu that fits neither above nor below retains its trigger horizontal anchor instead of moving to the page corner: '+JSON.stringify({constrainedHandle,constrainedMenu}));
 check(constrainedMenu.y>=7&&constrainedMenu.y+constrainedMenu.height<=643,'constrained menu placement remains within the viewport');
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});await page.setViewportSize({width:1440,height:1000});
 await select(1);await handle.hover();await panel.getByRole('button',{name:'Make read-only',exact:true}).click();await page.waitForTimeout(450);check(await menu.count()===0,'read-only changes retire pending trigger opens');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Menu triggers passed (${assertions} assertions; ${engine}${fallback?'; fallback':''}).`);
}finally{await context.close();await browser.close();}
