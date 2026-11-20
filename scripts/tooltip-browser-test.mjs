import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {resolve} from 'node:path';
import {chromium, webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await {chromium,webkit}[engine].launch({headless:true});
const context=await browser.newContext({viewport:{width:1100,height:850},reducedMotion:'reduce'});
if(process.env.OURDOCS_ANCHOR_FALLBACK==='1')await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
if(process.env.OURDOCS_TOOLTIP_NO_POPOVER==='1')await context.addInitScript(()=>{delete HTMLElement.prototype.popover;});
const page=await context.newPage(),errors=[];
page.on('pageerror',error=>errors.push(error.message));
let assertions=0;
const check=(value,message)=>{assert.ok(value,message);assertions++;};
const luminance=color=>{const [r,g,b]=color.match(/\d+(?:\.\d+)?/g).slice(0,3).map(Number).map(value=>{const c=value/255;return c<=.04045?c/12.92:((c+.055)/1.055)**2.4;});return .2126*r+.7152*g+.0722*b;};
const contrast=(a,b)=>(Math.max(luminance(a),luminance(b))+.05)/(Math.min(luminance(a),luminance(b))+.05);
async function checkTheme(theme,background,foreground){
  const actual=await visible().evaluate(el=>{const css=getComputedStyle(el);return {background:css.backgroundColor,foreground:css.color,overlay:css.getPropertyValue('--ui-overlay-background').trim(),shadow:css.boxShadow};});
  check(actual.background===background&&actual.foreground===foreground,theme+' tooltip uses its independent inverse palette: '+JSON.stringify(actual));
  check(contrast(actual.background,actual.foreground)>=4.5,theme+' tooltip text contrast meets 4.5:1');
  check(actual.shadow!=='none'&&!actual.shadow.includes('0px 0px 0px 1px'),theme+' tooltip has a light shadow without the menu outline');
}
const output=resolve('.preview/tooltips-'+engine+(process.env.OURDOCS_ANCHOR_FALLBACK==='1'?'-fallback':''));
await mkdir(output,{recursive:true});
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const visible=()=>page.locator('[data-ui-tooltip]').filter({visible:true});
async function fixture(){
  await page.evaluate(()=>{
    const section=document.createElement('section');section.id='tooltip-fixture';section.style.cssText='position:fixed;z-index:200;top:80px;left:60px;width:900px;padding:24px;background:white;display:flex;gap:30px;align-items:center;';
    section.innerHTML='<button id="tip-one" aria-label="First action" data-tooltip="A helpful description">First</button><button id="tip-two" aria-label="Second action" data-tooltip="Second action">Second</button><button id="tip-name" data-tooltip="Icon action"><svg width="18" height="18" aria-hidden="true"></svg></button><span id="author-help">Authored help</span><button id="tip-authored" aria-label="Authored action" aria-describedby="author-help" data-tooltip="Extra hint">Authored</button><button id="tip-label" aria-labelledby="author-help" data-tooltip="Other text">Labelled</button><button id="tip-nested" data-tooltip="Parent hint" aria-label="Nested action"><span id="tip-inner" data-tooltip="Child hint">Nested</span></button><button id="tip-edge" style="position:fixed;top:2px;right:2px;" data-tooltip="A longer hint near the viewport edge" aria-label="Edge action">Edge</button>';
    document.body.append(section);
  });
  await page.waitForFunction(()=>document.getElementById('tip-one')?.hasAttribute('aria-describedby'));
}
try{
  await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');
  await page.locator('.blocks-surface').first().waitFor();
  check(await page.locator('#app [title]').count()===0,'application chrome uses data-tooltip without native title attributes');
  await fixture();
  const first=page.locator('#tip-one'),second=page.locator('#tip-two'),named=page.locator('#tip-name');
  check(await first.getAttribute('aria-describedby')!==null,'supplemental description is registered before interaction');
  check(await second.getAttribute('aria-describedby')===null,'identical accessible name and tooltip do not repeat');
  check(await named.getAttribute('aria-labelledby')!==null,'icon-only triggers without a name receive a tooltip label');
  check(await page.locator('#tip-authored').getAttribute('aria-describedby')==='author-help','author-provided description wins');
  check(await page.locator('#tip-label').getAttribute('aria-labelledby')==='author-help','author-provided label wins');
  await first.hover();await page.waitForTimeout(180);
  check(await visible().count()===0,'brief pointer traversal never flashes a tooltip');
  await visible().waitFor();check(await visible().innerText()==='A helpful description','hover opens one text tooltip');
  const trigger=await first.boundingBox(),tip=await visible().boundingBox();
  check(Math.abs(tip.x+tip.width/2-trigger.x-trigger.width/2)<1.1&&Math.abs(tip.y+tip.height-trigger.y+6)<1.1,'tooltip anchors above its trigger');
  check(await first.getAttribute('title')===null,'migrated tooltip has no native title');
  check(await first.getAttribute('aria-expanded')===null&&await first.getAttribute('aria-haspopup')===null,'tooltip does not add menu state');
  await checkTheme('Light','rgb(31, 35, 41)','rgb(255, 255, 255)');
  await page.screenshot({path:resolve(output,'light.png')});
  await visible().hover();await page.waitForTimeout(250);
  check(await visible().count()===1,'pointer can enter and read tooltip content');
  await first.hover();
  await page.keyboard.press('Escape');await page.waitForTimeout(50);
  check(await visible().count()===0,'Escape dismisses without moving the pointer');
  await first.hover();await page.waitForTimeout(600);
  check(await visible().count()===0,'dismissed tooltip stays closed until the trigger loses interest');
  await page.mouse.move(10,10);await first.focus();await visible().waitFor();
  check(await first.evaluate(el=>document.activeElement===el),'tooltip never steals keyboard focus');
  await page.keyboard.press('Escape');await page.waitForTimeout(30);
  await first.evaluate(el=>el.blur());await page.mouse.move(10,10);await first.hover();await visible().waitFor();
  await second.hover();await page.waitForTimeout(220);
  check(await visible().innerText()==='Second action','moving between visible hints uses a short delay');
  await second.click();await page.waitForTimeout(600);
  check(await visible().count()===0,'click dismisses and does not reopen from mouse focus');
  await page.mouse.move(10,10);await first.hover();await visible().waitFor();
  await first.evaluate(el=>{el.dataset.tooltip='Updated 中文 💡';});await frames();
  check(await visible().innerText()==='Updated 中文 💡','reactive localized text updates while visible');
  await page.evaluate(()=>document.documentElement.dataset.theme='dark');await frames();
  await checkTheme('Dark','rgb(229, 230, 232)','rgb(31, 35, 41)');
  await page.screenshot({path:resolve(output,'dark.png')});
  await page.evaluate(()=>delete document.documentElement.dataset.theme);
  await first.evaluate(el=>el.removeAttribute('data-tooltip'));await frames();
  check(await visible().count()===0&&await first.getAttribute('aria-describedby')===null,'removing tooltip text removes only owned ARIA and the visible hint');
  await named.evaluate(el=>el.append('Visible action'));await frames();
  check(await named.getAttribute('aria-labelledby')===null&&await named.getAttribute('aria-describedby')!==null,'a new visible label replaces a component-owned tooltip name');
  await page.locator('#tip-inner').hover();await visible().waitFor();
  check(await visible().innerText()==='Child hint','nearest nested tooltip owns the pointer');
  await page.locator('#tip-edge').hover();await visible().waitFor();await frames();
  const edge=await visible().boundingBox();
  check(edge.x>=7&&edge.y>=1&&edge.x+edge.width<=1093&&edge.y+edge.height<=843,'edge tooltip flips and stays inside the viewport');
  await page.mouse.move(10,10);await page.evaluate(()=>document.getElementById('tooltip-fixture').remove());await frames();
  check(await page.locator('[data-ui-tooltip]').evaluateAll(nodes=>nodes.every(node=>!node.textContent.includes('helpful description')&&!node.textContent.includes('Child hint'))),'removing route content disposes tooltip nodes');
  if(process.env.OURDOCS_TOOLTIP_NO_POPOVER!=='1'){
    await page.evaluate(()=>{
      const menu=document.createElement('div');menu.id='tooltip-popover';menu.setAttribute('popover','auto');menu.innerHTML='<button id="tip-in-menu" aria-label="Menu action" data-tooltip="Does not dismiss this menu">Menu action</button>';document.body.append(menu);menu.showPopover();
    });
    await page.locator('#tip-in-menu').hover();await visible().waitFor();
    check(await page.locator('#tooltip-popover').evaluate(el=>el.matches(':popover-open')),'hint popover leaves the surrounding auto menu open');
    await page.keyboard.press('Escape');await page.waitForTimeout(30);
    check(await visible().count()===0&&await page.locator('#tooltip-popover').evaluate(el=>el.matches(':popover-open')),'Escape closes the hint before its surrounding menu');
    await page.evaluate(()=>{document.getElementById('tooltip-popover').hidePopover();document.getElementById('tooltip-popover').remove();});
  }
  await page.evaluate(()=>{
    const dialog=document.createElement('dialog');dialog.id='tooltip-dialog';dialog.innerHTML='<button id="tip-modal" aria-label="Modal action" data-tooltip="Visible above the modal">Modal action</button>';document.body.append(dialog);dialog.showModal();
  });
  await page.locator('#tip-modal').hover();await visible().waitFor();await frames();
  check(await visible().evaluate(el=>el.closest('dialog')?.id)==='tooltip-dialog','dialog tooltips remain inside the modal accessibility scope');
  const modalTip=await visible().boundingBox();
  check(await page.evaluate(({x,y})=>document.elementFromPoint(x,y)?.closest('[data-ui-tooltip]')!==null,{x:modalTip.x+modalTip.width/2,y:modalTip.y+modalTip.height/2}),'tooltip paints and receives hover above the modal backdrop');
  await page.keyboard.press('Escape');await page.waitForTimeout(30);
  check(await page.locator('#tooltip-dialog').evaluate(el=>el.open),'dismissing the tooltip does not dismiss its modal');
  await page.evaluate(()=>{document.getElementById('tooltip-dialog').close();document.getElementById('tooltip-dialog').remove();});

  await page.evaluate(()=>{
    const spacer=document.createElement('div');spacer.id='tooltip-scroll-fixture';spacer.style.cssText='height:1800px;padding-top:900px';spacer.innerHTML='<button id="tip-scroll" aria-label="Scroll action" data-tooltip="Follows the document">Scroll</button>';document.body.append(spacer);
  });
  const scrolling=page.locator('#tip-scroll');await scrolling.scrollIntoViewIfNeeded();
  await page.keyboard.press('Tab');await scrolling.focus();await page.mouse.move(10,10);await visible().waitFor();const before=await visible().boundingBox();
  await page.evaluate(()=>window.scrollBy(0,80));await frames();const after=await visible().boundingBox();
  check(Math.abs(before.y-after.y-80)<1.1,'tooltip follows document scrolling without stale coordinates');
  await page.evaluate(()=>document.documentElement.classList.add('editor-resizing-table'));await frames();
  check(await visible().count()===0,'resize activity dismisses tooltips');
  await page.evaluate(()=>{document.documentElement.classList.remove('editor-resizing-table');document.getElementById('tooltip-scroll-fixture').remove();});
  await page.mouse.move(10,10);
  const editor = page.locator('[data-editor-panel="editor.left"]');
  // A body paragraph has enough room for both rail icons.
  const paragraph = editor.locator('[data-block-id="intro"]');
  await paragraph.scrollIntoViewIfNeeded();await paragraph.hover();
  const handle = editor.locator('[data-block-rail="intro"] [data-drag-handle]');
  await handle.hover();await visible().waitFor();
  const handleHint=await handle.getAttribute('data-tooltip');
  await handle.locator('.editor-rail-type').hover();await visible().waitFor();await frames();
  const handleHintId=await visible().getAttribute('id');
  check(await visible().innerText()===handleHint,'the block-type icon shows the button action hint');
  await handle.locator(':scope > .editor-glyph').hover();await frames();await page.waitForTimeout(180);
  check(await visible().count()===1&&await visible().getAttribute('id')===handleHintId&&await visible().innerText()===handleHint,'moving from type icon to drag grip retains one tooltip without changing its content or anchor');
  await visible().hover();await page.waitForTimeout(500);
  check(await handle.count()===1&&await visible().count()===1,'reading a handle tooltip retains the source through the shared hover gate');
  await page.mouse.move(10,10);await visible().waitFor({state:'hidden'});
  await page.setViewportSize({width:390,height:844});await frames();await fixture();
  await page.locator('#tip-edge').hover();await visible().waitFor();await frames();const narrow=await visible().boundingBox();
  check(narrow.x>=7&&narrow.x+narrow.width<=383,'narrow tooltip respects viewport width');
  await page.screenshot({path:resolve(output,'mobile.png')});
  check(errors.length===0,'no browser errors: '+errors.join('; '));
  console.log('Global tooltips passed ('+assertions+' assertions; '+engine+'). Evidence: '+output);
}finally{await context.close();await browser.close();}
