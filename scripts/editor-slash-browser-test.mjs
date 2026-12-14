import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';
import {chooseBlockType} from './editor-test-actions.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce',timezoneId:'UTC'});
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
if(process.env.OURDOCS_ANCHOR_FALLBACK==='1')await context.addInitScript(()=>{const supports=CSS.supports.bind(CSS);CSS.supports=(...args)=>args[0]==='anchor-name'?false:supports(...args);});
const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),menu=panel.locator('[data-command-menu]');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
const overlayStyle=element=>element.evaluate(el=>{const style=getComputedStyle(el);return{background:style.backgroundColor,color:style.color,radius:style.borderRadius,shadow:style.boxShadow,font:style.font};});
const fieldStyle=element=>element.evaluate(el=>{const style=getComputedStyle(el);return{background:style.backgroundColor,borderStyle:style.borderStyle,borderWidth:style.borderWidth,radius:style.borderRadius,height:style.height,font:style.font};});
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function quiet(){await page.waitForTimeout(150);check(await menu.count()===0,'existing slash text does not reopen a dismissed input session');}
async function reset(text=''){
  await surface.focus();
  await page.keyboard.press('ControlOrMeta+a');
  if(text)await page.keyboard.insertText(text);
  else await page.keyboard.press('Backspace');
  await frames();
}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await chooseBlockType(panel,'paragraph');await reset();
 await page.keyboard.type('/');await menu.waitFor();check(await menu.getByRole('option').count()>1,'typing a slash opens a new input session');
 const menuSurfaceStyle=await overlayStyle(menu);
 check((await menu.getAttribute('class')).includes('ui-overlay-panel'),'command menus use the shared overlay panel');
 await page.keyboard.type('h2');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-command-menu] [role=option]').length===1);check(await menu.getByRole('option').count()===1,'continued local input filters the active session');
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});await quiet();
 await page.keyboard.press('Home');await page.keyboard.press('End');await quiet();
 await page.keyboard.press('ArrowLeft');await page.keyboard.press('ArrowRight');await quiet();
 const text=surface.locator('[data-block-id]').first(),box=await text.boundingBox();await page.mouse.click(box.x+25,box.y+box.height/2);await quiet();
 await page.getByRole('heading',{name:'Blocks playground',exact:true}).click();await surface.focus();await page.keyboard.press('End');await quiet();
 await page.keyboard.type('x');await quiet();check((await state()).text==='/h2x','typing after dismissal edits the literal prefix without reopening');
 await page.keyboard.press('ControlOrMeta+z');await frames();await quiet();
 await reset('/h');await menu.waitFor();await page.keyboard.press('Backspace');await page.waitForFunction(()=>document.querySelectorAll('[data-editor-panel="editor.left"] [data-command-menu] [role=option]').length>1);check(await menu.getByRole('option').count()>1,'deleting query characters keeps the active input session');
 await page.keyboard.press('ArrowLeft');await quiet();await page.keyboard.press('ArrowRight');await quiet();
 await reset();await surface.evaluate(el=>{const transfer=new DataTransfer();transfer.setData('text/plain','/h2');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:transfer,bubbles:true,cancelable:true}));});await quiet();
 await page.keyboard.press('Home');await page.keyboard.press('End');await quiet();
 await reset('/h2');await menu.waitFor();await page.keyboard.press('Enter');await menu.waitFor({state:'hidden'});await surface.locator('h2').waitFor();check((await state()).text==='','a new slash input session still executes its selected command');
 await page.keyboard.press('ControlOrMeta+z');await frames();await quiet();check((await state()).text==='/h2','undo restores the literal trigger without activating it');
 await page.keyboard.press('ControlOrMeta+Shift+z');await frames();await surface.locator('h2').waitFor();
 await page.keyboard.type('/h');await menu.waitFor();await page.keyboard.type(' ');await menu.waitFor({state:'hidden'});check((await state()).text==='/h ','space terminates a slash input session without deleting literal text');

 const form=panel.locator('[data-link-dialog]');
 const peer=page.locator('[data-editor-panel="editor.right"] .blocks-surface');
 async function editPeer(start,end,text){
   await peer.evaluate((element,{start,end,text})=>{
     const entry=document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(element.id);
     entry.callback(JSON.stringify({kind:'text',start,end,text,anchor:start,focus:start}));
   },{start,end,text});
 }
 await reset('https:');
 await page.keyboard.type('//example.com/path');await quiet();
 await reset('参考😀 ');
 await page.keyboard.type('/');await menu.waitFor();
 check((await menu.getByRole('option').allTextContents()).join(',')==='Insert link,Inline code,Inline formula,Insert emoji,Insert date,Insert time','a mid-paragraph slash shows only available inline commands');
 await page.keyboard.type('link');await page.keyboard.press('Enter');
 await form.getByLabel('Link address',{exact:true}).waitFor();
 await page.keyboard.press('Escape');await form.waitFor({state:'hidden'});
 check((await state()).text==='参考😀 /link','cancelling preserves the trigger and original text');
 await reset('参考😀 ');
 await page.keyboard.type('/link');await menu.getByRole('option',{name:'Insert link'}).click();
 const addressField=form.getByLabel('Link address',{exact:true});
 await addressField.waitFor();
 const linkSurfaceStyle=await overlayStyle(form);
 const linkFieldStyle=await fieldStyle(addressField);
 check((await form.getAttribute('class')).includes('ui-overlay-panel')&&JSON.stringify(linkSurfaceStyle)===JSON.stringify(menuSurfaceStyle),'link forms share the command-menu surface');
 check((await addressField.getAttribute('class')).includes('ui-text-field'),'link fields use the shared TextField component');
 await editPeer(0,0,'Peer ');
 await surface.getByText('Peer 参考😀 /link',{exact:true}).waitFor();
 await form.getByLabel('Display text').fill('说明');
 await form.getByLabel('Link address',{exact:true}).fill('https://example.com/docs');
 await form.getByRole('button',{name:'Apply link'}).click();
 const link=surface.locator('a[href="https://example.com/docs"]');
 await link.waitFor();
 check(await link.textContent()==='说明'&&(await state()).text==='Peer 参考😀 说明','link insertion follows its captured target through a peer edit');
 await page.keyboard.press('ControlOrMeta+z');await link.waitFor({state:'detached'});
 check((await state()).text==='Peer 参考😀 /link','one undo restores the command text and preserves the peer edit');
 await page.keyboard.press('ControlOrMeta+Shift+z');await link.waitFor();
 await page.keyboard.insertText(' extra');await frames();
 check(await link.textContent()==='说明'&&(await state()).text.endsWith('说明 extra'),'following text is outside the link');

 await reset('Code ');
 await page.keyboard.type('/inline');await menu.getByRole('option',{name:'Inline code'}).click();
 const codeField=form.getByRole('textbox',{name:'Code',exact:true});
 await codeField.fill('sum(1, 2)');
 await codeField.dispatchEvent('keydown',{key:'Enter',isComposing:true});
 check(await codeField.isVisible(),'IME confirmation does not apply the inline code form');
 await codeField.press('Enter');await surface.locator('code').getByText('sum(1, 2)',{exact:true}).waitFor();
 await page.keyboard.insertText(' next');await frames();
 check(await surface.locator('code').textContent()==='sum(1, 2)'&&(await state()).text==='Code sum(1, 2) next','typing after inserted code returns to prose');
 await page.keyboard.press('ControlOrMeta+z');await frames();
 await page.keyboard.press('ControlOrMeta+z');await surface.locator('code').waitFor({state:'detached'});
 check((await state()).text==='Code /inline','inline code and its trigger replacement share one undo action');

 await reset('Formula ');
 await page.keyboard.type('/math');
 await menu.getByRole('option',{name:'Inline formula',exact:true}).click();
 const mathForm=panel.getByRole('dialog',{name:'Insert formula',exact:true});
 const mathSource=mathForm.getByRole('textbox',{name:'Formula source',exact:true});
 await mathSource.fill('x^2');
 await mathForm.getByRole('button',{name:'Apply formula',exact:true}).click();
 await surface.locator('.blocks-inline-math .katex').waitFor();
 const mathState=await state();
 check(mathState.text==='Formula x^2'&&mathState.leaves[0].math_spans.length===1,'the slash menu inserts and renders an inline formula');
 await page.keyboard.press('ControlOrMeta+z');await frames();
 const undoneMathState=await state();
 check(undoneMathState.text==='Formula /math'&&undoneMathState.leaves[0].math_spans.length===0,'one undo restores the formula command text');
 await page.keyboard.press('ControlOrMeta+Shift+z');
 await surface.locator('.blocks-inline-math .katex').waitFor();

 await reset();
 await page.keyboard.type('/math');
 await menu.getByRole('option',{name:'Formula block',exact:true}).click();
 const mathBlockForm=panel.getByRole('dialog',{name:'Insert formula block',exact:true});
 const mathBlockSource=mathBlockForm.getByRole('textbox',{name:'Formula source',exact:true});
 await mathBlockSource.fill('x^2');
 await page.keyboard.press('Escape');
 await mathBlockForm.waitFor({state:'hidden'});
 check((await state()).text==='/math'&&await surface.locator('.blocks-math-block').count()===0,'cancelling formula block insertion preserves its slash source');
 await reset();
 await page.keyboard.type('/math');
 await menu.getByRole('option',{name:'Formula block',exact:true}).click();
 const confirmedMathBlockForm=panel.getByRole('dialog',{name:'Insert formula block',exact:true});
 await confirmedMathBlockForm.getByRole('textbox',{name:'Formula source',exact:true}).fill('x^2');
 await confirmedMathBlockForm.getByRole('button',{name:'Insert formula',exact:true}).click();
 const mathBlock=surface.locator('.blocks-math-block');
 await mathBlock.locator('.katex').waitFor();
 const insertedMathState=await state();
 check(await mathBlock.locator('annotation[encoding="application/x-tex"]').textContent()==='x^2'&&insertedMathState.leaves[0].is_atom&&insertedMathState.leaves[1].text===''&&insertedMathState.leaves.length===2,'slash insertion replaces the trigger with the entered display formula and leaves an editable paragraph');
 await page.keyboard.press('ControlOrMeta+z');await frames();
 check((await state()).text==='/math'&&await surface.locator('.blocks-math-block').count()===0,'one undo restores the formula block slash trigger');
 await page.keyboard.press('ControlOrMeta+Shift+z');
 await surface.locator('.blocks-math-block .katex').waitFor();

 await reset('A ');
 await page.keyboard.press('ControlOrMeta+k');
 await form.getByLabel('Link address',{exact:true}).fill('https://example.com');
 await form.getByRole('button',{name:'Apply link'}).click();
 check(await surface.locator('a[href="https://example.com"]').textContent()==='https://example.com','caret shortcut uses the URL when display text is empty');

 await page.clock.setFixedTime(new Date('2026-11-24T16:30:00Z'));
 await page.evaluate(()=>{window[Symbol.for('ourdocs.timezone')]='Asia/Shanghai';});
 await reset('Due ');
 await page.keyboard.type('/date');
 await menu.getByRole('option',{name:'Insert date',exact:true}).waitFor();
 await page.keyboard.press('Enter');
 const dateForm=panel.getByRole('dialog',{name:'Insert date',exact:true});
 const dateField=dateForm.getByLabel('Date',{exact:true});
 const optionalTime=dateForm.getByLabel('Time (optional)',{exact:true});
 check(await dateField.inputValue()==='2026-11-25'&&await optionalTime.inputValue()==='', 'date defaults to today in the preferred zone and leaves time optional');
 await dateField.fill('');
 await dateForm.getByRole('button',{name:'Insert',exact:true}).click();
 check(await dateForm.isVisible()&&(await state()).text==='Due /date','a missing required date leaves the command untouched');
 await dateField.fill('2028-02-29');
 await dateForm.getByRole('button',{name:'Insert',exact:true}).click();
 await peer.getByText('Due 2028-02-29',{exact:true}).waitFor();
 check((await state()).text==='Due 2028-02-29','a date is inserted and synced as plain calendar text');
 await page.keyboard.press('ControlOrMeta+z');
 await surface.getByText('Due /date',{exact:true}).waitFor();

 await reset('Meet ');
 await page.keyboard.type('/date');
 await menu.getByRole('option',{name:'Insert date',exact:true}).click();
 await dateField.fill('2026-11-25');
 await optionalTime.fill('14:05');
 await editPeer(0,0,'Peer ');
 await surface.getByText('Peer Meet /date',{exact:true}).waitFor();
 await dateForm.getByRole('button',{name:'Insert',exact:true}).click();
 await peer.getByText('Peer Meet 2026-11-25 14:05',{exact:true}).waitFor();
 check((await state()).text==='Peer Meet 2026-11-25 14:05','date and time stay together at the captured position through a peer edit');

 await reset('At ');
 await page.keyboard.type('/time');
 await menu.getByRole('option',{name:'Insert time',exact:true}).click();
 const timeForm=panel.getByRole('dialog',{name:'Insert time',exact:true});
 const timeField=timeForm.getByLabel('Time',{exact:true});
 check(await timeField.inputValue()==='00:30'&&!(await timeForm.getByLabel('Date',{exact:true}).count()),'time uses the preferred clock and omits the date');
 await timeField.press('Escape');
 await timeForm.waitFor({state:'hidden'});
 check((await state()).text==='At /time','cancelling time insertion preserves the original command');
 await reset('At ');
 await page.keyboard.type('/time');
 await menu.getByRole('option',{name:'Insert time',exact:true}).click();
 await timeField.fill('09:15');
 await timeForm.getByRole('button',{name:'Insert',exact:true}).click();
 await surface.getByText('At 09:15',{exact:true}).waitFor();
 await page.keyboard.insertText(' local');
 check((await state()).text==='At 09:15 local','typing resumes after the inserted time');

 await page.evaluate(()=>{window[Symbol.for('ourdocs.timezone')]='Unavailable/Zone';});
 for(const [command,dialog,field,today] of [
   ['date',dateForm,dateField,'2026-11-24'],
   ['time',timeForm,timeField,'16:30'],
 ]){
   await reset();await page.keyboard.type(`/${command}`);
   await menu.locator(`[data-command-id=inline-${command}]`).click();
   await field.waitFor({timeout:5000});
   check(await field.inputValue()===today,`/${command} uses the browser time zone when the saved zone is unavailable`);
   await field.press('Escape');await dialog.waitFor({state:'hidden'});
 }
 await page.evaluate(()=>{delete window[Symbol.for('ourdocs.timezone')];});

 await reset('Ship ');
 await page.keyboard.type('/emoji');await menu.getByRole('option',{name:'Insert emoji'}).waitFor();await page.keyboard.press('Enter');
 const emoji=panel.getByRole('dialog',{name:'Insert emoji'});
 const emojiSearch=emoji.getByRole('textbox',{name:'Search emoji'});
 await emojiSearch.waitFor();
 const emojiSurfaceStyle=await overlayStyle(emoji);
 check(JSON.stringify(emojiSurfaceStyle)===JSON.stringify(menuSurfaceStyle),'emoji pickers share the command-menu surface');
 check(JSON.stringify(await fieldStyle(emojiSearch))===JSON.stringify(linkFieldStyle),'emoji and link TextFields share the same control styling');
 check((await emojiSearch.getAttribute('class')).includes('ui-text-field'),'emoji search uses the shared TextField component');
 await emoji.getByText('Smileys',{exact:true}).first().waitFor();
 check(await emojiSearch.evaluate(input=>input===document.activeElement),'the emoji picker focuses its search field');
 await emojiSearch.fill('not-in-the-catalog');
 await emoji.getByRole('status').getByText('No matching emoji.').waitFor();
 await emojiSearch.press('Enter');
 check(await emoji.isVisible()&&(await state()).text==='Ship /emoji','an empty result does not insert anything');
 await emojiSearch.fill('火箭');
 await emoji.getByRole('button',{name:/^rocket$/i}).waitFor();
 await editPeer(0,0,'Peer ');
 await surface.getByText('Peer Ship /emoji',{exact:true}).waitFor();
 await emojiSearch.dispatchEvent('keydown',{key:'Enter',isComposing:true});
 check(await emoji.isVisible(),'IME confirmation keeps the emoji picker open');
 await emojiSearch.press('Enter');
 await peer.getByText('Peer Ship 🚀',{exact:true}).waitFor();
 check((await state()).text==='Peer Ship 🚀','search and Enter insert the emoji into the captured range');
 await page.keyboard.press('ControlOrMeta+z');await surface.getByText('Peer Ship /emoji',{exact:true}).waitFor();
 await page.keyboard.press('ControlOrMeta+Shift+z');await surface.getByText('Peer Ship 🚀',{exact:true}).waitFor();
 await page.keyboard.insertText(' ready');await frames();
 check((await state()).text==='Peer Ship 🚀 ready','redo restores the emoji and following text is inserted after it');
 await reset('Author ');
 await page.keyboard.type('/emoji');await menu.getByRole('option',{name:'Insert emoji'}).click();
 await emojiSearch.fill('technologist');
 await emoji.getByRole('button',{name:/^technologist$/i}).click();
 await surface.getByText('Author 🧑‍💻',{exact:true}).waitFor({timeout:5000});
 check((await state()).text==='Author 🧑‍💻','pointer selection inserts the complete joined sequence');
 await reset('Keep ');
 await page.keyboard.type('/emoji');await menu.getByRole('option',{name:'Insert emoji'}).waitFor();await page.keyboard.press('Enter');
 await emojiSearch.waitFor();await emojiSearch.press('Escape');await emoji.waitFor({state:'hidden'});
 check((await state()).text==='Keep /emoji','Escape keeps the original emoji command text');

 await reset('12');await page.keyboard.type(':30');await frames();
 check(!(await emoji.count()),'time separators do not start an emoji session');
 await reset('Ship ');
 await page.keyboard.type(':');await emoji.waitFor();
 const browseLeft=(await emoji.boundingBox()).x;
 const categories=emoji.getByRole('group',{name:'Emoji categories'});
 check(await categories.getByRole('button').count()===8,'the inline picker has eight category shortcuts');
 await categories.getByRole('button',{name:'Flags'}).click();
 await emoji.getByRole('button',{name:/^flag: japan$/i}).waitFor();
 check((await state()).text==='Ship :'&&await categories.getByRole('button',{name:'Flags'}).getAttribute('aria-pressed')==='true','category browsing leaves the text and caret in the editor');
 await page.keyboard.type('rocket');
 await surface.getByText('Ship :rocket',{exact:true}).waitFor();
 await emoji.getByText('Search results',{exact:true}).waitFor();
 await emoji.locator('[data-emoji-value]').first().and(emoji.getByRole('button',{name:/^rocket$/i})).waitFor();
 check(!(await categories.count()),'inline search replaces categories with a compact result grid');
 check(Math.abs((await emoji.boundingBox()).x-browseLeft)<2,'inline search stays aligned with the trigger');
 await page.keyboard.press('Enter');await surface.getByText('Ship 🚀',{exact:true}).waitFor();
 await page.keyboard.press('ControlOrMeta+z');await surface.getByText('Ship :rocket',{exact:true}).waitFor();
 check(!(await emoji.count()),'undo restores the inline query without reopening the picker');

 await reset('');await page.keyboard.type(':mark');
 await emoji.getByText('Search results',{exact:true}).waitFor();
 check(await emoji.locator('[data-emoji-value]').count()>10,'keyword search matches multiple mark symbols');
 await page.keyboard.press('ArrowDown');
 const first=await emoji.locator('[data-emoji-value]').first().getAttribute('data-emoji-value');
 await page.keyboard.press('ArrowRight');
 const active=await emoji.evaluate(el=>el.contains(document.activeElement)&&document.activeElement.dataset.emojiValue);
 check(active&&active!==first,'arrow keys move focus between candidates');
 await page.keyboard.press('Enter');await emoji.waitFor({state:'hidden'});
 check((await state()).text===active,'Enter inserts the focused candidate');
 if(process.env.OURDOCS_EMOJI_CAPTURE==='1'){
   await mkdir('.preview/emoji',{recursive:true});
   await panel.locator('[data-editor-ui]').evaluate(el=>el.dataset.theme='dark');
   await reset('');await page.keyboard.type(':');await emoji.waitFor();await frames();
   await page.screenshot({path:'.preview/emoji/browse.png',animations:'disabled'});
   await page.keyboard.type('mark');await emoji.getByText('Search results',{exact:true}).waitFor();await frames();
   await page.screenshot({path:'.preview/emoji/search.png',animations:'disabled'});
   await page.keyboard.press('Escape');await emoji.waitFor({state:'hidden'});
 }
 await page.setViewportSize({width:390,height:640});
 await reset('');await page.keyboard.type(':');await emoji.waitFor();await frames();
 check(await categories.evaluate(el=>el.scrollWidth<=el.clientWidth),'all category labels fit on narrow screens');
 if(process.env.OURDOCS_EMOJI_CAPTURE==='1'){
   await page.screenshot({path:'.preview/emoji/narrow.png',animations:'disabled'});
 }
 await page.keyboard.press('Escape');await emoji.waitFor({state:'hidden'});
 await page.setViewportSize({width:1440,height:1000});

 await reset('Selected');
 await page.keyboard.press('Home');
 await page.keyboard.press('Shift+End');
 await page.keyboard.press('ControlOrMeta+k');
 check(await form.getByLabel('Display text').inputValue()==='Selected','the link form starts with the selected text as its label');
 await page.keyboard.press('Escape');await form.waitFor({state:'hidden'});
 await reset('Convert');
 await page.keyboard.press('Home');
 await page.keyboard.press('Shift+End');
 await panel.locator('[data-format-action=code]').click();
 check(await surface.locator('code').textContent()==='Convert','the selection toolbar converts existing text to inline code');

 await page.reload();await surface.waitFor();await chooseBlockType(panel,'paragraph');
 await reset();
 await page.keyboard.type('/bullet');await menu.locator('[data-command-id=bulleted-list]').click({timeout:5000});
 await menu.waitFor({state:'hidden'});
 await page.keyboard.type('Item /inline');
 const listCodeOption=menu.getByRole('option',{name:'Inline code',exact:true});
 await listCodeOption.waitFor();await page.keyboard.press('Enter');
 const listCodeForm=panel.getByRole('dialog',{name:'Inline code',exact:true});
 const listCodeField=listCodeForm.getByRole('textbox',{name:'Code',exact:true});
 await listCodeField.waitFor();await listCodeField.fill('value');await listCodeField.press('Enter');
 check(await surface.locator('li code').textContent()==='value','inline code preserves the enclosing list item');
 await chooseBlockType(panel,'paragraph');

 await page.setViewportSize({width:800,height:360});
 await reset();
 await page.keyboard.type('/');await menu.waitFor();await frames();
 const desktop = await menu.boundingBox(), desktopMode = await menu.getAttribute('data-positioning');
 check(desktopMode === 'viewport' && desktop.y >= 7 && desktop.y + desktop.height <= 353,
   'the full slash menu fits inside a short viewport: '+JSON.stringify({desktop,desktopMode}));
 const scrollBefore = await page.evaluate(() => scrollY);
 await page.mouse.move(2, 180);
 await page.mouse.wheel(0, 240);
 await frames();
 check(await page.evaluate(() => scrollY) === scrollBefore, 'wheel scrolling leaves the page stationary behind the slash menu');
 const list = menu.locator('.ui-menu-items');
 const listBox = await list.boundingBox();
 await page.mouse.move(listBox.x + listBox.width - 12, listBox.y + listBox.height / 2);
 await page.mouse.wheel(0, 240);
 await page.waitForFunction(list => list.scrollTop > 0, await list.elementHandle());
 await list.evaluate(element => { element.scrollTop = element.scrollHeight; });
 await page.mouse.wheel(0, 240);
 await frames();
 check(await page.evaluate(() => scrollY) === scrollBefore, 'an overflowing slash list scrolls internally and contains scrolling at its boundary');
 await page.keyboard.type('h2');
 await menu.getByRole('option', {name:'Heading 2', exact:true}).waitFor();
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});

 await page.setViewportSize({width:390,height:540});
 await reset();
 await page.keyboard.type('/');await menu.waitFor();await frames();
 const placement=()=>menu.evaluate(el=>{
   const box=el.getBoundingClientRect();
   return {mode:el.dataset.positioning,top:box.top,bottom:box.bottom,height:box.height,viewport:innerHeight};
 });
 const full=await placement();
 const sheetBorder = await menu.evaluate(el => {
   const style = getComputedStyle(el);
   return { width: style.borderTopWidth, shadow: style.boxShadow };
 });
 assert.deepEqual(sheetBorder, { width: '1px', shadow: 'none' }, 'the sheet has only its shared border');

 await page.keyboard.press('h');await frames();
 await page.keyboard.press('2');await menu.getByRole('option').filter({hasText:'Heading 2'}).waitFor();await frames();
 const filtered=await placement();
 check(filtered.height<full.height,'filtering shrinks the slash menu: '+JSON.stringify({full,filtered}));
 check(filtered.mode==='sheet'&&filtered.top>=0&&Math.abs(filtered.bottom-filtered.viewport)<2,'filtered slash menu stays docked to the bottom: '+JSON.stringify({full,filtered}));
 await page.keyboard.press('Escape');await menu.waitFor({state:'hidden'});
 await page.setViewportSize({width:1440,height:1000});
 await reset();
 await page.keyboard.type('/table');await menu.locator('[data-command-id=table]').click({timeout:5000});
 const cell=surface.locator('[data-table-cell]').first();
 await cell.locator('p').click();
 await page.keyboard.type('Cell /link');await menu.locator('[data-command-id=inline-link]').click();
 await form.getByLabel('Display text').fill('source');
 await form.getByLabel('Link address',{exact:true}).fill('https://example.com/source');
 await form.getByRole('button',{name:'Apply link'}).click();
 check(await cell.locator('a').textContent()==='source','inline insertion stays within the active table cell');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Slash input sessions passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
