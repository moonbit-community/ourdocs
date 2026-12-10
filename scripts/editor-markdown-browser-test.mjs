import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {chooseBlockType} from './editor-test-actions.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await ({chromium,webkit}[engine]).launch({headless:true,...(engine==='chromium'&&process.env.PLAYWRIGHT_CHANNEL?{channel:process.env.PLAYWRIGHT_CHANNEL}:{})});
const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(fallback)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
const output=resolve('.preview/editor-markdown-'+engine+(fallback?'-fallback':''));await mkdir(output,{recursive:true});
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
async function select(anchor,focus=anchor){await surface.evaluate((el,{anchor,focus})=>{el.focus({preventScroll:true});document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor,focus,start:0,end:0,text:''}));},{anchor,focus});await frames();}
async function converge(){await page.waitForFunction(()=>{const entries=[...document[Symbol.for('ourdocs.blocks.input.v1')].entries.values()];return entries.length===2&&JSON.stringify(entries[0].state.leaves)===JSON.stringify(entries[1].state.leaves);});await frames();}
async function reset(text=''){
 await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.press('Backspace');await frames();await chooseBlockType(panel,'paragraph');
 while(await surface.locator('blockquote').count())await chooseBlockType(panel,'quote');
 if(text)await page.keyboard.insertText(text);
 await page.waitForFunction(({id,text})=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(id).state.text===text,{id:await surface.getAttribute('id'),text});await converge();
}
async function typed(text){for(const ch of text){if(ch==='\n')await page.keyboard.press('Enter');else await page.keyboard.type(ch);}await converge();}
async function undoSource(source){await page.keyboard.press('ControlOrMeta+z');await converge();check((await state()).text===source,'one Undo restores complete source '+JSON.stringify(source));await page.keyboard.press('ControlOrMeta+Shift+z');await converge();}
async function paste(text){await surface.evaluate((el,text)=>{const clipboardData=new DataTransfer();clipboardData.setData('text/plain',text);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData,bubbles:true,cancelable:true}));},text);await converge();}
async function pasteRich(html,text){await surface.evaluate((el,{html,text})=>{const clipboardData=new DataTransfer();clipboardData.setData('text/html',html);clipboardData.setData('text/plain',text);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData,bubbles:true,cancelable:true}));},{html,text});await converge();}
const tick=String.fromCharCode(96),fence=tick.repeat(3);
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();
 for(const [source,selector]of [['# ','h1'],['## ','h2'],['### ','h3'],['> ','blockquote p'],['- ','ul > li'],['1. ','ol > li']]){
  await reset();await typed(source);check(await surface.locator(selector).count()===1,'typed block prefix creates '+selector);check((await state()).text===''&&(await state()).focus===0,'block conversion removes marker and places caret');await undoSource(source);check(await surface.locator(selector).count()===1,'Redo restores '+selector);
 }
 for(const [name,language]of [
  ['', 'text'], ['moonbit', 'moonbit'], ['js', 'javascript'], ['ts', 'typescript'],
  ['py', 'python'], ['json', 'json'], ['sh', 'bash'], ['Rust', 'rust'],
  ['c++', 'cpp'], ['c#', 'csharp'], ['OCaml', 'ocaml'], ['wat', 'wat'],
  ['makefile', 'make'], ['assembly', 'asm'], ['lisp', 'commonlisp'], ['scheme', 'scheme'],
 ]){
  const source=fence+name+'\n';await reset();await typed(source);check((await state()).leaves.length===1&&(await state()).leaves[0].language===language,'fence selects '+language);await undoSource(source);await page.keyboard.insertText('**literal**');await converge();check((await state()).text==='**literal**'&&await surface.locator('strong').count()===0,'code source stays literal after '+language+' fence');
 }
 await reset();await typed(tick.repeat(2));
 check((await state()).text===tick.repeat(2)&&await surface.locator('code[data-empty-inline-code]').count()===0,'a line-start pair stays available for a fence');
 await typed(tick+'js\n');
 check((await state()).leaves[0].language==='javascript','the reserved pair completes the usual code fence');

 await reset('Before ');await typed(tick.repeat(2));
 const emptyCode=surface.locator('code[data-empty-inline-code]');
 check((await state()).text==='Before '&&(await state()).emptyInlineCodeSide==='inside'&&await emptyCode.count()===1,'two backticks in prose open empty inline code and put the caret inside');
 await undoSource('Before '+tick.repeat(2));
 check(await emptyCode.count()===1&&(await state()).emptyInlineCodeSide==='inside','Redo reopens the empty code at the caret');
 await typed('中文😀');
 check((await state()).text==='Before 中文😀'&&await surface.locator('code').textContent()==='中文😀','typing fills the empty inline code');
 for(const [source,selector,plain]of [['**bold**','strong','bold'],['__bold__','strong','bold'],['*italic*','em','italic'],['_italic_','em','italic'],[tick+'code'+tick,'code','code'],['[link](https://example.com)','a','link']]){
  await reset();await typed(source);check(await surface.locator(selector).textContent()===plain,'inline completion creates '+selector);check((await state()).focus===plain.length,'inline completion places caret after content');await undoSource(source);await page.keyboard.type('x');await converge();check((await state()).text===plain+'x'&&(await surface.locator(selector).textContent())===plain,'following input does not inherit shortcut format');
 }
 await reset('Before ');await typed('$x^2$');await converge();
 check((await state()).text==='Before x^2'&&(await state()).leaves[0].math_spans.length===1,'inline math keeps TeX in one collaborative math range');
 const editableFormula=surface.locator('.blocks-inline-math');
 await editableFormula.locator('.katex').waitFor();
 check(await editableFormula.getAttribute('data-math-rendered')!==null,'editable surface renders inline math with KaTeX');
 const editableCaret=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].geometry(el.id,document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.focus));
 const editableFormulaBox=await editableFormula.boundingBox();
 check(Math.abs(editableCaret.left-(editableFormulaBox.x+editableFormulaBox.width))<3,'caret at a trailing formula edge follows its rendered right edge');
 await select(0);
 await page.mouse.click(editableFormulaBox.x+editableFormulaBox.width+3,editableFormulaBox.y+editableFormulaBox.height/2);
 await converge();
 const clickCaret=await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].geometry(el.id,document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state.focus));
 check((await state()).focus===10&&Math.abs(clickCaret.left-(editableFormulaBox.x+editableFormulaBox.width))<3,'clicking just after a trailing formula places the caret at its rendered right edge');
 await undoSource('Before $x^2$');
 await reset('Before ');await pasteRich('<p>Before <span data-ourdocs-math="source-math-id">x^2</span> after</p>','Before x^2 after');
 const pastedFormula=surface.locator('.blocks-inline-math');
 await pastedFormula.locator('.katex').waitFor();
 check((await state()).text.endsWith('Before x^2 after')&&(await state()).leaves.at(-1).math_spans.length===1,'rich clipboard paste restores a rendered math range');
 await pastedFormula.click();
 const formulaDialog=panel.locator('[data-link-dialog]');
 const formulaSource=formulaDialog.locator('input');
 await formulaSource.waitFor();
 check(await formulaSource.inputValue()==='x^2','clicking a formula opens its source editor');
 await formulaSource.fill('x^3');
 await formulaDialog.getByRole('button',{name:'Apply formula'}).click();
 await converge();
 check((await state()).text.endsWith('Before x^3 after')&&(await state()).leaves.at(-1).math_spans.length===1,'applying the formula source preserves its inline math mark');
 await surface.locator('.blocks-inline-math .katex').waitFor();
 await page.keyboard.insertText(' after');await converge();
 await panel.getByRole('button',{name:'Make read-only',exact:true}).click();
 const formula=surface.locator('.blocks-inline-math');
 await formula.locator('.katex').waitFor();
 check(await surface.locator('.blocks-inline-math math').count()===1,'read-only view renders KaTeX with MathML');
 await formula.dblclick();await frames();
 check((await state()).anchor===15&&(await state()).focus===18,'double click selects the formula source range');
 const [afterX,afterY]=await formula.evaluate(element => {
  const text = element.nextSibling, start = text.textContent.indexOf('after'), range = document.createRange();
  range.setStart(text, start);range.setEnd(text, start + 1);
  const box = range.getBoundingClientRect();
  return [box.x + box.width / 2, box.y + box.height / 2];
 });
 await page.mouse.dblclick(afterX,afterY);await frames();
 check((await state()).anchor===19&&(await state()).focus===24,'selection after rendered math keeps source offsets');
 await panel.getByRole('button',{name:'Enable editing',exact:true}).click();await frames();
 await reset('before 中文😀 ');await typed('**word**');check((await state()).text==='before 中文😀 word'&&await surface.locator('strong').textContent()==='word','Unicode prefix preserves UTF-16 caret and marks');await undoSource('before 中文😀 **word**');
 await reset('##suffix');await select(2);await typed(' ');check(await surface.locator('h2').textContent()==='suffix'&&(await state()).focus===0,'heading conversion preserves suffix when typing at its prefix');
 await reset();
 await typed('### ');
 await page.keyboard.insertText('Keep this heading');
 await select(0);
 const headingId = (await state()).leaves[0].id;
 await typed('## ');
 const heading = surface.locator('h2[data-block-id=' + JSON.stringify(headingId) + ']');
 await heading.waitFor();
 check(await heading.textContent() === 'Keep this heading' && (await state()).focus === 0, 'a typed prefix changes the existing heading level in place');
 await undoSource('## Keep this heading');
 check(await heading.count() === 1, 'redo restores the changed heading');
 await reset();await typed('---\n');check(await surface.locator('[data-block-atomic]').count()===1,'divider uses the unified typed rule');await undoSource('---\n');
 await reset();await paste('# title **literal**');check(await surface.locator('h1,strong').count()===0&&(await state()).text==='# title **literal**','plain clipboard paste bypasses all Markdown rules');
 await reset('Before ');await paste(tick.repeat(2));check((await state()).text==='Before '+tick.repeat(2)&&await emptyCode.count()===0,'pasting the pair leaves the backticks literal');
 await reset('#');await paste(' ');check(await surface.locator('h1').count()===0&&(await state()).text==='# ','pasted trigger does not convert an existing prefix');
 await reset();await typed('![alt](https://example.com/image.png)');check((await state()).text==='![alt](https://example.com/image.png)'&&await surface.locator('a').count()===0,'unsupported image syntax retains its complete source');
 await reset();await typed(tick+'#'+tick);await page.keyboard.press('ControlOrMeta+ArrowLeft');await page.keyboard.press('End');await select(1);await typed(' ');check(await surface.locator('h1').count()===0&&await surface.locator('code').textContent()==='# ','inline-code prefix does not trigger a block rule');
 await reset('[unsafe](javascript:alert');await typed(')');check(await surface.locator('a').count()===0,'unsafe link schemes stay literal');
 await reset('\\*escaped');await typed('*');check(await surface.locator('em').count()===0,'escaped inline marker stays literal');
 await reset('select me');await select(0,9);await typed('*');check((await state()).text==='*'&&await surface.locator('em').count()===0,'selected-text replacement does not trigger a shortcut');
 await reset('**中文😀*');await select((await state()).text.length);await typed('*');check(await surface.locator('strong').textContent()==='中文😀','closing marker after CJK and emoji is offset-safe');
 await reset('##');
 if(engine==='chromium'&&!fallback){
  const cdp=await context.newCDPSession(page);await cdp.send('Input.imeSetComposition',{text:' ',selectionStart:1,selectionEnd:1});await cdp.send('Input.insertText',{text:' '});await frames();check((await state()).text==='## '&&await surface.locator('h2').count()===0,'native IME trigger text stays literal');await cdp.detach();
 }else{
  await surface.evaluate(el=>{const input=el.shadowRoot.querySelector('textarea');input.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true,composed:true,data:''}));input.value='## ';input.setSelectionRange(3,3);input.dispatchEvent(new InputEvent('input',{bubbles:true,composed:true,inputType:'insertCompositionText',isComposing:true,data:' '}));input.dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,composed:true,data:' '}));input.dispatchEvent(new InputEvent('input',{bubbles:true,composed:true,inputType:'insertFromComposition',isComposing:false,data:' '}));});await converge();check((await state()).text==='## '&&await surface.locator('h2').count()===0,'compatibility IME trigger text stays literal');
 }
 await reset('**literal*');await panel.getByRole('button',{name:'Make read-only',exact:true}).click();await page.waitForFunction(id=>document.getElementById(id).getAttribute('aria-readonly')==='true',await surface.getAttribute('id'));await surface.click();await page.keyboard.type('*');await frames();check((await state()).text==='**literal*','read-only prevents Markdown input');await panel.getByRole('button',{name:'Enable editing',exact:true}).click();await frames();
 await reset();await typed('## ');await page.keyboard.insertText('Markdown input');await page.keyboard.press('Enter');await typed('> ');await page.keyboard.insertText('Write clear thoughts.');await page.keyboard.press('Enter');await page.keyboard.press('Enter');await typed('**中文😀**');await converge();await page.screenshot({path:resolve(output,'desktop.png'),fullPage:true});await page.setViewportSize({width:390,height:844});await frames();check(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'Markdown content fits a narrow viewport');await page.screenshot({path:resolve(output,'narrow.png'),fullPage:true});
 check(errors.length===0,'no uncaught browser errors: '+errors.join(', '));await writeFile(resolve(output,'result.json'),JSON.stringify({engine,fallback,assertions,errors},null,2));console.log('Markdown acceptance passed ('+assertions+' assertions; '+engine+(fallback?', compatibility':'')+').');
}catch(error){console.error('Markdown failure',error);console.error('Markdown diagnostic',await state().catch(()=>null),errors);await page.screenshot({path:resolve(output,'failure.png'),fullPage:true}).catch(capture=>console.error('Failure screenshot unavailable:',capture.message));throw error;}finally{await browser.close();}
