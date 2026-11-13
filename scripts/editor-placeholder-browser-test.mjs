import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1000,height:1000}});
if(fallback)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const left=page.locator('[data-editor-panel="editor.left"]'),surface=left.locator('.blocks-surface');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const visibleHints=()=>surface.locator('[data-paragraph-placeholder]').evaluateAll(elements=>elements.filter(el=>getComputedStyle(el,'::before').visibility==='visible').map(el=>el.dataset.blockId));
async function focusParagraph(paragraph){await paragraph.click({position:{x:2,y:8}});await frames();}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const data=new DataTransfer();data.setData('text/html','<p></p><p>Content</p><h2></h2><blockquote><p></p><p></p></blockquote><ul><li></li></ul><pre><code></code></pre><p></p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));});await frames();
 check(await left.locator('.editor-writing-hint').count()===0,'the writing hint is not a permanent footer');
 const first=surface.locator(':scope > p').first(),last=surface.locator(':scope > p').last(),quoted=surface.locator('blockquote p').first();
 await focusParagraph(first);const before=await first.boundingBox();
 check(JSON.stringify(await visibleHints())===JSON.stringify([await first.getAttribute('data-block-id')]),'only the empty paragraph containing the caret displays a placeholder');
 check(await first.getAttribute('data-paragraph-placeholder')==='💡 Type / for blocks · Select text to format','the placeholder uses the English catalog tip with its lightbulb');
 check(await first.evaluate(el=>{const style=getComputedStyle(el,'::before');return style.position==='absolute'&&style.pointerEvents==='none'&&style.fontSize==='14px'&&parseFloat(style.fontSize)<parseFloat(getComputedStyle(el).fontSize);}), 'the smaller placeholder has no independent input or layout box');
 check(await first.evaluate(el=>{const style=getComputedStyle(el,'::before');return Math.abs(parseFloat(style.top)-el.getBoundingClientRect().height/2)<.02&&style.translate==='0px -50%';}),'the smaller placeholder is vertically centered in the full paragraph line');
 await page.keyboard.insertText('x');await frames();
 check(await first.textContent()==='x'&&await first.getAttribute('data-paragraph-placeholder')===null,'typing replaces only document text and retires its placeholder');
 check(Math.abs((await first.boundingBox()).height-before.height)<1,'the first character does not change empty paragraph height');
 await page.keyboard.press('Backspace');await frames();check((await visibleHints()).length===1,'deleting the text restores the focused paragraph hint');
 await focusParagraph(quoted);
 check(JSON.stringify(await visibleHints())===JSON.stringify([await quoted.getAttribute('data-block-id')]),'moving into a quoted paragraph transfers the single hint');
 await surface.locator('h2').click();await frames();check((await visibleHints()).length===0,'empty headings do not show the paragraph hint');
 await surface.locator('li [data-block-id]').click();await frames();check((await visibleHints()).length===0,'empty list items do not show the paragraph hint');
 await surface.locator('pre').click();await frames();check((await visibleHints()).length===0,'empty code blocks do not show the paragraph hint');
 await focusParagraph(first);await page.keyboard.down('Shift');await page.keyboard.press('ArrowRight');await page.keyboard.up('Shift');await frames();
 check((await visibleHints()).length===0,'a text range does not display a caret placeholder');
 await focusParagraph(last);await page.getByRole('heading',{name:'Blocks playground',exact:true}).click();await frames();
 check((await visibleHints()).length===0,'blur hides the hint without changing document content');
 await page.getByRole('button',{name:'中文',exact:true}).click();await frames();await focusParagraph(last);
 check(await last.getAttribute('data-paragraph-placeholder')==='💡 输入 / 添加块 · 选中文字设置格式'&&(await visibleHints()).length===1,'the focused placeholder follows the current language with its lightbulb');
 await left.getByRole('button',{name:'设为只读',exact:true}).click();await frames();check(await surface.locator('[data-paragraph-placeholder]').count()===0,'read-only paragraphs do not display editing instructions');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Empty paragraph placeholders passed (${assertions} assertions; ${engine}${fallback?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
