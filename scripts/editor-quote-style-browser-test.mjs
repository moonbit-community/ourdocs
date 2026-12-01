import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {mkdir} from 'node:fs/promises';
import {resolve} from 'node:path';
import {pngPixelSamples,testPng} from './image-test-fixtures.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
const page=await context.newPage(),panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const output=resolve(`.preview/editor-quote-style-${engine}`);await mkdir(output,{recursive:true});
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const highlighted='<span style="background-color:#fff895">Highlighted words</span> <span style="color:#d83931">Red words</span> 😀';
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate((el,html)=>{const transfer=new DataTransfer();transfer.setData('text/html',html);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:transfer,bubbles:true,cancelable:true}));},`<p>${highlighted}</p><ol><li>Ordinary list</li></ol><blockquote><p>${highlighted}</p><ol><li>Quoted number<ul><li>Quoted bullet 😀</li></ul></li></ol><blockquote><p>Nested quote</p><ul><li>Nested quote bullet</li></ul></blockquote></blockquote>`);
 await frames();await page.getByRole('heading',{name:'Blocks playground',exact:true}).click();await frames();
 const normal=surface.locator(':scope > p'),quoted=surface.locator(':scope > blockquote > p'),nested=surface.locator('blockquote blockquote p');
 check(await normal.evaluate(el=>getComputedStyle(el).opacity)==='1','ordinary prose retains full opacity');
 const quote=surface.locator(':scope > blockquote');
 check(await quoted.evaluate(el=>getComputedStyle(el).opacity)==='1','quoted leaves keep their own full opacity');
 check(await nested.evaluate(el=>getComputedStyle(el).opacity)==='1'&&await quote.locator('blockquote').evaluateAll(elements=>elements.every(el=>getComputedStyle(el).opacity==='1')),'nested quotes do not multiply parent opacity');
 check(await quote.locator('li').count()===3&&await quote.locator('li').evaluateAll(elements=>elements.every(el=>getComputedStyle(el).opacity==='1'&&getComputedStyle(el.firstElementChild).opacity==='1')),'ordered, bulleted and nested list markers share the quote container compositing');
 check(await quoted.textContent().then(text=>text.includes('😀')),'emoji is part of the composited quoted content');
 // Style fixtures use the image block's real wrapper without an attachment service.
 await surface.evaluate((el,url)=>{for(const [name,parent] of [['plain',el],['quoted',el.querySelector('blockquote')],['nested',el.querySelector('blockquote blockquote')]]){const block=document.createElement('div');block.className='blocks-image';block.dataset.quoteMedia=name;block.style.cssText='width:120px;aspect-ratio:5 / 2;';const img=document.createElement('img');img.src=url;img.width=120;img.height=48;block.append(img);parent.append(block);}},'data:image/png;base64,'+testPng(120,48).toString('base64'));
 await surface.locator('[data-quote-media] img').evaluateAll(images=>Promise.all(images.map(img=>img.decode())));
 for(const theme of ['light','dark']){
  await panel.locator('[data-editor-ui]').evaluate((el,theme)=>el.dataset.theme=theme,theme);await frames();
  const before=await normal.locator('[data-background-color]').evaluate(el=>getComputedStyle(el).backgroundColor),after=await quoted.locator('[data-background-color]').evaluate(el=>getComputedStyle(el).backgroundColor);
  check(before===after,'stored highlight color remains identical before compositing in '+theme);
  const normalColor=await normal.locator('[data-text-color]').evaluate(el=>getComputedStyle(el).color),quoteColor=await quoted.locator('[data-text-color]').evaluate(el=>getComputedStyle(el).color);
  check(normalColor===quoteColor,'explicit foreground palette is preserved before compositing in '+theme);
  async function pixels(locator){const box=await locator.boundingBox();return pngPixelSamples(await page.screenshot({clip:{x:box.x+1,y:box.y+1,width:2,height:2}}))[0];}
  const plain=await pixels(normal.locator('[data-background-color]')),muted=await pixels(quoted.locator('[data-background-color]'));
  const opacity = theme === 'light' ? .68 : .88;
  check(await quote.evaluate(el => Number(getComputedStyle(el).opacity)) === opacity,
   'the quote applies the opacity for ' + theme + ' mode to the complete container');
  const background = await surface.evaluate(el => getComputedStyle(el.closest('.blocks-editor')).backgroundColor);
  const paper = background.match(/\d+/g).slice(0, 3).map(Number);
  const composite = (channel, index) => Math.round(channel * opacity + paper[index] * (1 - opacity));
  const expected = plain.map(composite);
  check(muted.every((channel,index)=>Math.abs(channel-expected[index])<=2),'rendered highlight pixels use opacity compositing in '+theme+': '+JSON.stringify({plain,muted,expected}));
  const source=pngPixelSamples(await surface.locator('[data-quote-media="plain"] img').screenshot());
  for(const location of ['quoted','nested']){
   const rendered=pngPixelSamples(await surface.locator(`[data-quote-media="${location}"] img`).screenshot());
   check(rendered.every((sample,i)=>sample.every((channel,j)=>Math.abs(channel-composite(source[i][j], j))<=2)),location+' image pixels share exactly one quote fade in '+theme);
  }
  await page.screenshot({path:resolve(output,`quotes-${theme}.png`)});
 }
 await panel.locator('[data-editor-ui]').evaluate(el=>el.dataset.theme='light');
 await page.setViewportSize({width:390,height:844});await frames();
 check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'quoted lists and images fit narrow viewports');
 await page.screenshot({path:resolve(output,'quotes-mobile.png'),fullPage:true});
 check(await surface.locator('blockquote').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).filter==='none')),'quote styling introduces no subtree filter');
 console.log(`Quote styling passed (${assertions} assertions; ${engine}). Evidence: ${output}`);
}finally{await context.close();await browser.close();}
