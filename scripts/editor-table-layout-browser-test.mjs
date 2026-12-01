import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
import {revealTableControls} from './editor-test-actions.mjs';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4503');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 await surface.evaluate(el=>{const transfer=new DataTransfer();transfer.setData('text/html','<blockquote><p>Outside quote</p></blockquote><pre>outside code</pre><table><tr><td><blockquote><p>Quoted</p><ul><li>First</li><li>Second</li></ul></blockquote></td><td><pre>inside code</pre></td><td><hr></td></tr><tr><td><p>Before</p><blockquote><p>Between</p></blockquote><p>After</p></td><td><blockquote><blockquote><p>Nested</p></blockquote></blockquote></td><td><h2>Heading</h2><p>Body</p></td></tr></table>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:transfer,bubbles:true,cancelable:true}));});
 const cells=surface.locator('[data-table-cell]');await cells.nth(5).waitFor();
 const first=await cells.first().evaluate(el=>{const cell=getComputedStyle(el),content=el.querySelector('.blocks-table-cell-content'),quote=content.querySelector('blockquote'),list=quote.querySelector('ul'),text=quote.querySelector('p');return{quote:[getComputedStyle(quote).marginTop,getComputedStyle(quote).marginBottom],top:quote.getBoundingClientRect().top-el.getBoundingClientRect().top,bottom:content.getBoundingClientRect().bottom-quote.getBoundingClientRect().bottom,paddingTop:parseFloat(cell.paddingTop),gap:list.getBoundingClientRect().top-text.getBoundingClientRect().bottom};});
 check(first.quote.every(value=>value==='0px'),'a quoted cell has no inherited document outer margins');
 check(Math.abs(first.top-first.paddingTop-1)<1&&Math.abs(first.bottom)<1,'the quote occupies the cell content box without extra outer whitespace: '+JSON.stringify(first));
 check(Math.abs(first.gap-12)<1,'spacing inside quoted cell content matches document paragraphs');
 check(await cells.nth(1).locator('pre').evaluate(el=>getComputedStyle(el).marginBottom)==='0px','code cells remove the document pre bottom margin');
 check(await cells.nth(2).locator('.blocks-divider').evaluate(el=>getComputedStyle(el).marginTop==='0px'&&getComputedStyle(el).marginBottom==='0px'),'divider cells remove the document outer margins');
 const flow=await cells.nth(3).locator('.blocks-table-cell-content').evaluate(el=>[...el.children].slice(1).map((node,index)=>node.getBoundingClientRect().top-el.children[index].getBoundingClientRect().bottom));
 check(flow.every(gap=>Math.abs(gap-12)<1),'mixed prose and container siblings share the same twelve-pixel paragraph gap');
 check(await cells.nth(4).locator('blockquote').evaluateAll(nodes=>nodes.every(el=>getComputedStyle(el).marginTop==='0px'&&getComputedStyle(el).marginBottom==='0px')),'nested cell containers do not reintroduce document margins');
 check(await cells.nth(5).locator('h2').evaluate(el=>getComputedStyle(el).marginTop==='0px'&&getComputedStyle(el).marginBottom==='0px'),'headings participate in cell spacing without global heading margins');
 check(await surface.locator(':scope > blockquote').evaluate(el=>getComputedStyle(el).marginBottom)==='0px','document-level quotes have no independent outer margin');
 check(await surface.locator(':scope > .blocks-code-container pre').evaluate(el=>getComputedStyle(el).marginBottom)==='0px','code content adds no separate outer margin');
 const rowSelector=surface.locator('[data-table-axis=row]').first();
 await revealTableControls(rowSelector);
 const gaps=await surface.evaluate(el=>{const block=el.querySelector('[data-table-id]'),table=block.querySelector('table').getBoundingClientRect(),row=block.querySelector('[data-table-axis=row]').getBoundingClientRect(),column=block.querySelector('[data-table-axis=column]').getBoundingClientRect();return{row:table.left-row.right,column:table.top-column.bottom};});
 check(Math.abs(gaps.row-3)<.1&&Math.abs(gaps.column-3)<.1,'row and column selectors use the same smaller three-pixel gap');
 for(const zoom of [1.1,1.25,1.5]){
  await page.evaluate(zoom=>document.documentElement.style.zoom=zoom,zoom);
  await revealTableControls(rowSelector);
  const scaled=await surface.evaluate(el=>{const block=el.querySelector('[data-table-id]'),grid=block.querySelector('table').getBoundingClientRect(),r=block.querySelector('[data-table-axis=row]').getBoundingClientRect(),c=block.querySelector('[data-table-axis=column]').getBoundingClientRect();return{row:grid.left-r.right,column:grid.top-c.bottom};});
  check(Math.abs(scaled.row-3*zoom)<.1&&Math.abs(scaled.column-3*zoom)<.1&&Math.abs(scaled.row-scaled.column)<.04,'selector gaps stay equal under zoom '+zoom+': '+JSON.stringify(scaled));
 }
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Table layout passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
