import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {mkdir} from 'node:fs/promises';
import {resolve} from 'node:path';
import {pngPixelSamples} from './image-test-fixtures.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
const page=await context.newPage(),panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const output=resolve(`.preview/editor-quote-style-${engine}`);await mkdir(output,{recursive:true});
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const highlighted='<span style="background-color:#fff895">Highlighted words</span> <span style="color:#d83931">Red words</span>';
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate((el,html)=>{const transfer=new DataTransfer();transfer.setData('text/html',html);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:transfer,bubbles:true,cancelable:true}));},`<p>${highlighted}</p><blockquote><p>${highlighted}</p><blockquote><p>Nested quote</p></blockquote></blockquote>`);
 await frames();await page.getByRole('heading',{name:'Blocks playground',exact:true}).click();await frames();
 const normal=surface.locator(':scope > p'),quoted=surface.locator(':scope > blockquote > p'),nested=surface.locator('blockquote blockquote p');
 check(await normal.evaluate(el=>getComputedStyle(el).opacity)==='1','ordinary prose retains full opacity');
 check(await quoted.evaluate(el=>getComputedStyle(el).opacity)==='0.68','quoted text and its marks share one opacity');
 check(await nested.evaluate(el=>getComputedStyle(el).opacity)==='0.68'&&await surface.locator('blockquote').evaluateAll(elements=>elements.every(el=>getComputedStyle(el).opacity==='1')),'nested quotes soften once rather than multiplying parent opacity');
 for(const theme of ['light','dark']){
  await panel.locator('[data-editor-ui]').evaluate((el,theme)=>el.dataset.theme=theme,theme);await frames();
  const before=await normal.locator('[data-background-color]').evaluate(el=>getComputedStyle(el).backgroundColor),after=await quoted.locator('[data-background-color]').evaluate(el=>getComputedStyle(el).backgroundColor);
  check(before===after,'stored highlight color remains identical before compositing in '+theme);
  const normalColor=await normal.locator('[data-text-color]').evaluate(el=>getComputedStyle(el).color),quoteColor=await quoted.locator('[data-text-color]').evaluate(el=>getComputedStyle(el).color);
  check(normalColor===quoteColor,'explicit foreground palette is preserved before compositing in '+theme);
  async function pixels(locator){const box=await locator.boundingBox();return pngPixelSamples(await page.screenshot({clip:{x:box.x+1,y:box.y+1,width:2,height:2}}))[0];}
  const plain=await pixels(normal.locator('[data-background-color]')),muted=await pixels(quoted.locator('[data-background-color]'));
  const paper=theme==='light'?[255,255,255]:[31,35,41],expected=plain.map((channel,index)=>Math.round(channel*.68+paper[index]*.32));
  check(muted.every((channel,index)=>Math.abs(channel-expected[index])<=2),'rendered highlight pixels use opacity compositing in '+theme+': '+JSON.stringify({plain,muted,expected}));
  await page.screenshot({path:resolve(output,`quotes-${theme}.png`)});
 }
 check(await surface.locator('blockquote').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).filter==='none')),'quote styling introduces no subtree filter');
 console.log(`Quote styling passed (${assertions} assertions; ${engine}). Evidence: ${output}`);
}finally{await context.close();await browser.close();}
