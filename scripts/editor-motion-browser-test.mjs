import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_ANCHOR_FALLBACK==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true});let assertions=0;
const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 for(const reducedMotion of ['no-preference','reduce']){
  const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion});const page=await context.newPage();
  if(fallback)await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
  try{
   await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');await surface.waitFor();
   await surface.locator('[data-block-id]').nth(1).hover();const handle=panel.locator('[data-drag-handle]');await handle.waitFor();await page.waitForTimeout(280);
   await handle.hover();
   await handle.evaluate(button => {
    window.__retiringHandle = null;
    function recordFade(event) {
     const rail = button.closest('[data-block-rail]');
     if (event.target !== button || event.propertyName !== 'opacity' ||
         rail?.dataset.presence !== 'retiring') return;
     button.removeEventListener('transitionrun', recordFade);
     window.__retiringHandle = {
      disabled: button.disabled,
      rails: document.querySelector('[data-editor-panel="editor.left"]')
       .querySelectorAll('[data-block-rail]').length,
     };
    }
    button.addEventListener('transitionrun', recordFade);
   });
   await page.mouse.move(5,5);
   await page.waitForFunction(() => window.__retiringHandle);
   const retiring = await page.evaluate(() => window.__retiringHandle);
   check(retiring.disabled, 'the opacity transition starts on a non-interactive retiring handle');
   check(retiring.rails === 1, 'retiring presence never duplicates the handle');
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
   if(reducedMotion==='no-preference')check(await handle.evaluate(el=>{const animations=el.parentElement.getAnimations();return animations.some(animation=>animation instanceof CSSTransition&&animation.transitionProperty==='top')&&animations.every(animation=>animation instanceof CSSTransition);}), 'block changes use native CSS position transitions rather than scripted animations');
   else check(await handle.evaluate(el=>el.parentElement.getAnimations().length===0),'reduced motion changes targets without spatial sliding');
   await page.waitForTimeout(280);
   const lastTarget=await handle.boundingBox();check(Math.abs(lastTarget.y-firstTarget.top)>20,'handle finishes at the new block');
   const peer=page.locator('[data-editor-panel="editor.right"]');await peer.locator('[data-block-id]').nth(1).hover();await page.waitForTimeout(140);
   check(await page.locator('[data-block-rail]').count()===1,'switching editors retains only one global handle');
   check(await peer.locator('[data-drag-handle]').evaluate(el=>el.closest('[data-block-rail]').dataset.motion==='move'&&el.getAnimations().every(animation=>!['editor-handle-reveal','editor-surface-reveal'].includes(animation.animationName))),'editor handoff does not replay entrance feedback');
   await surface.locator('[data-block-id]').nth(3).hover();await handle.waitFor();await page.waitForTimeout(280);
   const motion=await handle.evaluate(el=>({animation:getComputedStyle(el).animationName,duration:getComputedStyle(el).animationDuration,parentTransform:getComputedStyle(el.parentElement).transform}));
   check(motion.animation==='none','the moved handle stays out of the entrance animation');
   check(motion.parentTransform==='none','handle geometry anchor remains untransformed');
   if (reducedMotion === 'no-preference') {
    await panel.evaluate(el => {
     el.addEventListener('animationstart', function recordMenuReveal(event) {
      if (!event.target.matches('[data-command-menu]')) return;
      el.removeEventListener('animationstart', recordMenuReveal);
      const animation = event.target.getAnimations().find(animation => animation.animationName === event.animationName);
      window.__menuRevealFrames = animation?.effect.getKeyframes() ?? [];
     });
    });
   }
   await handle.click();const menu=panel.locator('[data-command-menu][data-positioning]');await menu.waitFor();
   if (reducedMotion === 'no-preference') {
    await page.waitForFunction(() => window.__menuRevealFrames !== undefined);
    const frames = await page.evaluate(() => window.__menuRevealFrames);
    check(frames.length >= 2 && Number(frames[0].opacity) < 1 && Number(frames.at(-1).opacity) === 1,
     'opening a menu fades it in with a CSS animation');
    check(frames.every(frame => ['transform', 'translate', 'rotate', 'scale'].every(property =>
     frame[property] === undefined || frame[property] === 'none')), 'menu reveal keyframes preserve submenu positioning');
   }
   const result = await menu.evaluate(async el => {
    await Promise.allSettled(el.getAnimations().map(animation => animation.finished));
    const style = getComputedStyle(el);
    return { animation: style.animationName, opacity: Number(style.opacity), transform: style.transform, translate: style.translate };
   });
   if (reducedMotion === 'reduce') {
    check(result.animation === 'none', 'reduced motion opens the menu without animation');
   }
   check(result.opacity === 1 && result.transform === 'none' && result.translate === 'none',
    'the revealed menu is fully opaque and preserves its submenu containing block');
   const before=await menu.boundingBox();await menu.locator('[data-command-id=turn]').hover();const submenu=menu.locator('[data-menu-depth="1"]');await submenu.waitFor();await page.waitForTimeout(280);
   const after=await menu.boundingBox(),sub=await submenu.boundingBox();check(Math.abs(before.x-after.x)<1&&Math.abs(before.y-after.y)<1&&sub.x>=before.x,'submenu motion preserves the parent placement');
   await page.keyboard.press('Escape');await page.keyboard.press('Escape');
   await surface.click();await page.keyboard.press('ControlOrMeta+a');
   await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html',Array.from({length:16},(_,i)=>`<p>Motion destination ${i}</p>`).join(''));el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});
   const firstDestination = surface.getByText('Motion destination 0', { exact: true });
   await surface.getByText('Motion destination 15', { exact: true }).waitFor();
   // Let the locator scroll and hit-test the new block before measuring the sweep.
   await firstDestination.hover();
   const firstId = await firstDestination.getAttribute('data-block-id');
   await page.waitForFunction(id =>
    document.querySelector('[data-editor-panel="editor.left"] [data-block-rail]')?.dataset.blockRail === id,
   firstId);
   await handle.evaluate(el => Promise.allSettled([
    ...el.getAnimations(), ...el.parentElement.getAnimations(),
   ].map(animation => animation.finished)));
   const targets=await surface.locator('[data-block-id]').evaluateAll(elements=>elements.map(el=>({id:el.dataset.blockId,x:el.getBoundingClientRect().left+80,y:el.getBoundingClientRect().top+8})));
   await handle.evaluate(el=>{window.__motionChanges=[];window.__motionObserver=new MutationObserver(changes=>{for(const change of changes)if(change.attributeName==='data-block-rail')window.__motionChanges.push(el.closest('[data-block-rail]').dataset.blockRail);});window.__motionObserver.observe(el.closest('[data-block-rail]'),{attributes:true});});
   for(const target of targets.slice(1))await page.mouse.move(target.x,target.y);
   await page.waitForTimeout(300);
   const changes=await page.evaluate(()=>{window.__motionObserver.disconnect();return window.__motionChanges;});
   check(changes.length===1&&changes[0]===targets.at(-1).id,'a rapid sweep commits only its final destination rather than stopping at crossed blocks: '+JSON.stringify(changes));
   check(await handle.evaluate(el=>el.closest('[data-block-rail]').dataset.motion==='move'&&getComputedStyle(el).opacity==='1'),'rapid sweeps preserve visible presence without entrance feedback');
   if(reducedMotion==='no-preference'){
    await page.evaluate(()=>{window.__motionSamples=[];const tick=()=>{const rail=document.querySelector('[data-editor-panel="editor.left"] [data-block-rail]');window.__motionSamples.push(rail.getBoundingClientRect().top);window.__motionFrame=requestAnimationFrame(tick);};window.__motionFrame=requestAnimationFrame(tick);});
    for(const index of [10,5,0]){const target=targets[index];await page.mouse.move(target.x,target.y);await page.waitForTimeout(80);}
    await page.waitForTimeout(240);
    const samples=await page.evaluate(()=>{cancelAnimationFrame(window.__motionFrame);return window.__motionSamples;});
    check(samples.every((value,i)=>i===0||value<=samples[i-1]+1),'retargeting an upward flight never jumps backward to an intermediate anchor');
    check(Math.abs(samples.at(-1)-(targets[0].y-8))<1,'an interrupted flight finishes at the latest destination');
    await handle.evaluate(el=>{el.parentElement.animate=()=>{throw new Error('Handle movement must use CSS transitions');};});
    for(let round=0;round<4;round++){
     const indices=round%2?[8,5,2,0]:[2,5,8,10];
     await page.evaluate(()=>{window.__repeatedFlight=[];const tick=()=>{const rail=document.querySelector('[data-editor-panel="editor.left"] [data-block-rail]');window.__repeatedFlight.push({id:rail.dataset.blockRail,y:rail.getBoundingClientRect().top,target:document.querySelector(`[data-editor-panel="editor.left"] [data-block-id="${CSS.escape(rail.dataset.blockRail)}"]`).getBoundingClientRect().top});window.__repeatedFrame=requestAnimationFrame(tick);};window.__repeatedFrame=requestAnimationFrame(tick);});
     for(const index of indices){const target=targets[index];await page.mouse.move(target.x,target.y);await page.waitForTimeout(85);}
     await page.waitForTimeout(230);
     const flight=await page.evaluate(()=>{cancelAnimationFrame(window.__repeatedFrame);return window.__repeatedFlight;});
     const direction=round%2?-1:1;
     check(flight.every((sample,i)=>i===0||(sample.y-flight[i-1].y)*direction>=-.75),'repeated interrupted flights stay monotonic without an end bounce, round '+round);
     check(Math.abs(flight.at(-1).y-(targets[indices.at(-1)].y-8))<1,'repeated flights settle exactly at their latest anchor, round '+round);
     check(await handle.evaluate(el=>el.parentElement.getAnimations().length===0&&getComputedStyle(el.parentElement).translate==='none'),'settled flights retain no motion objects or translation offsets, round '+round);
    }
   }
  }finally{await context.close();}
 }
 console.log(`Editor motion passed (${assertions} assertions; ${engine}${fallback?'; fallback':''}).`);
}finally{await browser.close();}
