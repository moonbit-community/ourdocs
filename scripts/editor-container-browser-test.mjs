import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {mkdir} from 'node:fs/promises';
import {resolve} from 'node:path';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',fallback=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'});
if(fallback)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const left=page.locator('[data-editor-panel="editor.left"]'),surface=left.locator('.blocks-surface');
const output=resolve(`.preview/editor-containers-${engine}${fallback?'-fallback':''}`);await mkdir(output,{recursive:true});
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
const tree=()=>left.locator('.panel-footer pre').textContent().then(JSON.parse);
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function converge(){await page.waitForFunction(()=>{const surfaces=[...document.querySelectorAll('.blocks-surface')];return surfaces.length===2&&surfaces[0].innerText===surfaces[1].innerText;});await frames();}
async function fixture(html){await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();await surface.click();await page.keyboard.press('ControlOrMeta+a');await surface.evaluate((el,html)=>{const clipboardData=new DataTransfer();clipboardData.setData('text/html',html);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData,bubbles:true,cancelable:true}));},html);await converge();}
async function select(anchor,focus=anchor){await surface.evaluate((el,{anchor,focus})=>{el.focus({preventScroll:true});document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor,focus,start:0,end:0,text:''}));},{anchor,focus});await frames();}
try{
 for(const remove of ['Backspace','Delete','cut','menu']){
  await fixture('<p>Before</p><blockquote><blockquote><hr></blockquote></blockquote><p>After</p>');
  const original=await tree(),atom=surface.locator('[data-block-atomic=divider]'),id=await atom.getAttribute('data-block-id');if(remove!=='menu')await atom.click();
  if(remove==='cut')await surface.evaluate(el=>el.dispatchEvent(new ClipboardEvent('cut',{clipboardData:new DataTransfer(),bubbles:true,cancelable:true})));
  else if(remove==='menu'){await atom.hover();await left.locator(`[data-block-rail=${JSON.stringify(id)}] button`).click();await left.locator('[data-command-id=delete]').click();}
  else await page.keyboard.press(remove);
  await atom.waitFor({state:'detached'});await converge();
  const paragraph=surface.locator(`[data-block-id=${JSON.stringify(id)}]`);
  check(await paragraph.evaluate(el=>el.matches('p')&&el.textContent===''&&el.parentElement.matches('blockquote')&&el.parentElement.parentElement.matches('blockquote')),remove+' leaves an empty paragraph at the same identity inside both containers');
  check((await state()).focus===7&&(await state()).anchor===7,remove+' puts the caret inside the retained paragraph');
  await page.keyboard.press('ControlOrMeta+z');await converge();check(JSON.stringify(await tree())===JSON.stringify(original),remove+' undoes in one step');
  await page.keyboard.press('ControlOrMeta+Shift+z');await converge();
  await page.keyboard.press('Backspace');await converge();check(await surface.locator('blockquote').count()===1,'a later Backspace exits only the innermost container');
 }
 await fixture('<p>Before</p><blockquote><p>First</p><p>Last</p></blockquote><p>After</p>');
 const original=await tree();await select(13);await page.keyboard.press('Backspace');await converge();
 check(await surface.locator('blockquote').innerText()==='FirstLast','noninitial paragraph merges within its container');
 await page.keyboard.press('ControlOrMeta+z');await converge();check(JSON.stringify(await tree())===JSON.stringify(original),'quoted merge restores both child identities on undo');
 await select(7);await page.keyboard.press('Backspace');await converge();
 check(await surface.locator(':scope > p').allTextContents().then(values=>values.includes('First'))&&await surface.locator('blockquote').innerText()==='Last','first paragraph exits while remaining children keep their container');
 await fixture('<p>Before</p><blockquote><p>Quoted</p></blockquote><p>After</p>');
 const boundary=JSON.stringify(await tree());await select(6);await page.keyboard.press('Delete');await converge();check(JSON.stringify(await tree())===boundary,'forward Delete does not merge an unrelated container');
 const after=(await state()).leaves.at(-1);await select(after.start);await page.keyboard.press('Backspace');await converge();check(JSON.stringify(await tree())===boundary,'Backspace outside a quote does not merge its last child');
 check((await state()).anchor===13&&(await state()).focus===13,'Backspace enters the preceding quote at its text end');
 await fixture('<ul><li>Before</li></ul><p></p><blockquote><p>Quoted</p></blockquote>');
 const empty=(await state()).leaves[1];await select(empty.start);await page.keyboard.press('Backspace');await converge();
 check((await state()).leaves.length===2&&(await state()).focus===6,'deleting an empty paragraph before a quote keeps the caret at the preceding list item end');
 await fixture('<blockquote><p>Quoted</p><hr></blockquote><p></p>');
 const end=(await state()).leaves.at(-1);await select(end.start);await page.keyboard.press('Backspace');await converge();
 check((await state()).anchor===7&&(await state()).focus===8&&await surface.locator('blockquote [data-block-atomic]').getAttribute('data-block-selected')!==null,'Backspace enters a preceding container and selects its final atom');
 await page.keyboard.press('Backspace');await converge();check(await surface.locator('blockquote').count()===1&&await surface.locator('blockquote').innerText()==='Quoted','the next Backspace deletes only that selected atom');
 await fixture('<blockquote><p>Move this</p></blockquote><p>Destination</p>');
 const moveOriginal=await tree(),child=surface.locator('blockquote [data-block-id]'),childId=await child.getAttribute('data-block-id');
 await child.hover();await left.locator(`[data-block-rail=${JSON.stringify(childId)}] button`).click();await left.locator('[data-command-id=move-down]').click();await converge();
 check(await surface.locator('blockquote p').count()===1&&await surface.locator('blockquote p').textContent()==='','moving the only child leaves one empty paragraph in the original quote');
 check(await surface.locator(`:scope > [data-block-id=${JSON.stringify(childId)}]`).textContent()==='Move this','the moved child retains its identity and exact text outside the source container');
 await page.keyboard.press('ControlOrMeta+z');await converge();check(JSON.stringify(await tree())===JSON.stringify(moveOriginal),'one undo restores the moved child and removes only its source placeholder');
 for(const after of [false,true]){
  await fixture('<blockquote><p>Only quoted child</p></blockquote>');
  const original=await tree(),quote=surface.locator(':scope > blockquote'),child=quote.locator('[data-block-id]'),id=await child.getAttribute('data-block-id'),quoteId=await quote.getAttribute('data-quote-id');
  await child.hover();const handle=await left.locator(`[data-block-rail=${JSON.stringify(id)}] button`).boundingBox(),box=await quote.boundingBox();
  await page.mouse.move(handle.x+handle.width/2,handle.y+handle.height/2);await page.mouse.down();await page.mouse.move(box.x+2,after?box.y+box.height+6:box.y-6,{steps:12});await page.locator('.editor-drop-indicator').waitFor();await frames();
  check(await page.locator('.editor-drop-indicator').getAttribute('data-drop-target')===quoteId&&await page.locator('.editor-drop-indicator').getAttribute('data-drop-scope')==='container','drag targets the real container boundary in a quote-only document');
  await page.mouse.up();await converge();
  check(await surface.locator(`:scope > p[data-block-id=${JSON.stringify(id)}]`).textContent()==='Only quoted child','the child moves outside the sole quote');
  check(await quote.locator('p').textContent()===''&&await surface.evaluate(el=>el.firstElementChild.matches('p'))===!after,'the quote retains its empty paragraph on the requested side');
  await page.keyboard.press('ControlOrMeta+z');await converge();check(JSON.stringify(await tree())===JSON.stringify(original),'container-boundary movement is one undo action');
 }
 for(const nested of [false,true]){
  const children='<blockquote><p>Quoted first</p><ul><li>Quoted last</li></ul></blockquote><p>Move past the quote</p>';
  await fixture(nested?'<blockquote>'+children+'</blockquote>':children);
  const scope=nested?surface.locator(':scope > blockquote'):surface;
  const source=scope.locator(':scope > p'),sourceId=await source.getAttribute('data-block-id'),quote=scope.locator(':scope > blockquote'),quoteId=await quote.getAttribute('data-quote-id'),original=await tree();
  async function move(action){await source.hover();await left.locator(`[data-block-rail=${JSON.stringify(sourceId)}] button`).click();await left.locator(`[data-command-id=${action}]`).click();await converge();}
  await move('move-up');
  check(await scope.evaluate(el=>el.firstElementChild.matches('p')),'move up crosses the whole adjacent quote instead of inserting into its children');
  check(await quote.locator('[data-block-id]').allTextContents().then(values=>JSON.stringify(values)===JSON.stringify(['Quoted first','Quoted last']))&&await quote.getAttribute('data-quote-id')===quoteId,'moving past a quote preserves its identity and every child');
  await move('move-down');check(JSON.stringify(await tree())===JSON.stringify(original),'move down crosses the same complete container in the opposite direction');
  const leaf=(await state()).leaves.find(leaf=>leaf.id===sourceId);await select(leaf.start);await page.mouse.move(5,5);await page.keyboard.press('Alt+Shift+ArrowUp');await converge();
  check(await scope.evaluate(el=>el.firstElementChild.matches('p')),'keyboard move up uses the same structural neighbor as the menu');
  await page.keyboard.press('ControlOrMeta+z');await converge();check(JSON.stringify(await tree())===JSON.stringify(original),'one undo restores structural movement without changing quote ancestry');
 }
 await fixture('<blockquote><p>Quote</p></blockquote><ul><li>Parent<ul><li>Child</li></ul></li></ul><p>After</p>');
 const quote=surface.locator(':scope > blockquote'),quoteBox=await quote.boundingBox();
 await page.mouse.move(5,5);await left.locator('[data-block-rail]').waitFor({state:'detached'});await page.mouse.move(quoteBox.x+2,quoteBox.y+8);
 await page.waitForFunction(()=>document.querySelector('[data-editor-panel="editor.left"] [data-drag-handle]')?.dataset.blockType==='quote');
 await left.locator('[data-drag-handle][data-block-type=quote]').click();await left.locator('[data-command-id=move-down]').click();await converge();
 check(await surface.evaluate(el=>el.children[0].matches('ul')&&el.children[1].matches('blockquote')),'moving a container down skips the complete neighboring list subtree');
 const afterParagraph=surface.locator(':scope > p').last(),afterId=await afterParagraph.getAttribute('data-block-id');await afterParagraph.hover();await left.locator(`[data-block-rail=${JSON.stringify(afterId)}] button`).click();await left.locator('[data-command-id=move-up]').click();await converge();
 check(await surface.evaluate(el=>el.children[0].matches('ul')&&el.children[1].matches('p')&&el.children[2].matches('blockquote')),'ordinary prose moves past a complete quote after nested list content');
 for(const sourceHtml of ['<p>Make a child</p>','<ul><li>Make a child</li></ul>']){
  await fixture(sourceHtml+'<ol><li>Parent without children</li></ol>');
  const original=await tree(),source=surface.locator('[data-block-id]').first(),target=surface.locator('ol [data-block-id]').first(),id=await source.getAttribute('data-block-id');
  await source.hover();const handle=await left.locator(`[data-block-rail=${JSON.stringify(id)}] button`).boundingBox(),box=await target.boundingBox();
  const isList=sourceHtml.startsWith('<ul>');
  await page.mouse.move(handle.x+handle.width/2,handle.y+handle.height/2);await page.mouse.down();
  if(isList){
   const from=await source.boundingBox();await page.mouse.move(from.x-12,from.y+from.height/2);
   const row=surface.locator('li[data-drag-source="origin"]');await row.waitFor();
   check(await row.evaluate(el=>{
    const decoration=getComputedStyle(el,'::after');
    const gutter=el.getBoundingClientRect().left-el.closest('ul').getBoundingClientRect().left;
    return gutter>0&&Math.abs(gutter+parseFloat(decoration.left))<1&&decoration.borderTopStyle==='dashed';
   }),'the in-place list frame spans the bullet gutter as well as the text');
  }
  await page.mouse.move(box.x+125,box.y+box.height-2,{steps:12});await page.locator('.editor-drop-indicator').waitFor();await frames();
  const marker=page.locator('.editor-drop-indicator');
  check(await marker.getAttribute('data-drop-placement')===''&&await marker.getAttribute('data-drop-after')==='true','the lower right part of a list item targets its ordinary after slot');
  check(await marker.evaluate(el=>Math.abs(el.getBoundingClientRect().left-el.closest('ol').getBoundingClientRect().left)<1),'the marker includes the list marker gutter');
  await page.mouse.up();await converge();const moved=surface.locator(`[data-block-id=${JSON.stringify(id)}]`);
  check(await moved.evaluate((el,list)=>{
   const block=list?el.closest('ul'):el;
   return block?.previousElementSibling?.matches('ol')&&(list?el.dataset.listDepth==='0':el.matches('p'));
  },isList),'dropping to the right keeps the source type and does not create a child');
  await page.keyboard.press('ControlOrMeta+z');await converge();check(JSON.stringify(await tree())===JSON.stringify(original),'reordering beside a list item undoes in one action');
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));await page.screenshot({path:resolve(output,'container-boundaries.png'),fullPage:true});
 console.log(`Container editing passed (${assertions} assertions; ${engine}${fallback?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
