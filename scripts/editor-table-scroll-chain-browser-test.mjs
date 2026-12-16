import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true});
const page=await browser.newPage({viewport:{width:1440,height:1100},reducedMotion:'reduce'}),errors=[];page.on('pageerror',error=>errors.push(error.message));
const surface=page.locator('[data-editor-panel="editor.left"] .blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function fixture(innerWidths){
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate((el,widths)=>{const data=new DataTransfer();data.setData('text/html','<table><colgroup><col data-ourdocs-column-width="160"><col data-ourdocs-column-width="520"><col data-ourdocs-column-width="400"></colgroup><tr><td>Outer left</td><td><table><colgroup>'+widths.map(width=>'<col data-ourdocs-column-width="'+width+'">').join('')+'</colgroup><tr><td>Inner left</td><td>Inner right</td></tr></table></td><td>Outer right</td></tr></table>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},innerWidths);
 await surface.locator('[data-table-id]').nth(1).waitFor();
 if(await page.locator('[data-paste-options]').count()){await page.keyboard.press('Escape');await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));}
 const outer=surface.locator(':scope > [data-table-id] > .blocks-table-scroller'),inner=surface.locator('[data-table-id] [data-table-id] > .blocks-table-scroller');
 await outer.evaluate(el=>el.scrollLeft=0);await inner.evaluate(el=>el.scrollLeft=0);
 return{outer,inner};
}
async function wheel(inner,delta){const rect=await inner.boundingBox();await page.mouse.move(rect.x+Math.min(100,rect.width/2),rect.y+rect.height/2);await page.mouse.wheel(delta,0);await page.waitForTimeout(160);}
try{
 let {outer,inner}=await fixture([160,160]);
 check(await inner.evaluate(el=>el.scrollWidth===el.clientWidth),'the first nested table has no horizontal overflow');
 await wheel(inner,100);await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] .blocks-table-scroller').scrollLeft>20);
 check(await outer.evaluate(el=>el.scrollLeft)>20,'horizontal wheel over a non-scrollable inner table reaches its outer table');
 ({outer,inner}=await fixture([400,400]));
 await wheel(inner,100);check(await inner.evaluate(el=>el.scrollLeft)>20&&await outer.evaluate(el=>el.scrollLeft)<1,'a scrollable inner table consumes horizontal motion before its ancestor');
 await inner.evaluate(el=>el.scrollLeft=el.scrollWidth-el.clientWidth);await wheel(inner,100);
 check(await outer.evaluate(el=>el.scrollLeft)>20,'the outer table continues scrolling after its inner table reaches the right edge');
 await outer.evaluate(el=>el.scrollLeft=100);await inner.evaluate(el=>el.scrollLeft=0);await wheel(inner,-80);
 check(await outer.evaluate(el=>el.scrollLeft)<80,'left-edge scrolling propagates back to the outer table');
 check(await inner.evaluate(el=>getComputedStyle(el).overscrollBehaviorX)==='auto','scroll chaining uses native browser behavior');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table scroll chaining passed ('+assertions+' assertions; '+engine+').');
}finally{await browser.close();}
