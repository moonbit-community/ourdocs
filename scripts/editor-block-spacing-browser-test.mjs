import assert from 'node:assert/strict';
import {mkdir} from 'node:fs/promises';
import {chromium,webkit} from 'playwright';

const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium';
const browser=await ({chromium,webkit}[engine]).launch({headless:true});
const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'});
const page=await context.newPage(),errors=[];page.on('pageerror',error=>errors.push(error.message));
const surface=page.locator('[data-editor-panel="editor.left"] .blocks-surface');
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4504');await surface.click();await page.keyboard.press('ControlOrMeta+a');
 const blocks='<p>Paragraph</p><h1>Heading one</h1><p>After heading</p><h2>Heading two</h2><h3>Heading three</h3><blockquote><p>Quoted first</p><p>Quoted second</p></blockquote><p>After quote</p><ul><li>Bullet one</li><li>Bullet two</li></ul><ol><li>Number one</li><li>Number two</li></ol><pre>let value = 1</pre><p>After code</p><hr><p>After divider</p><table><tr><td>Small table</td></tr></table><p>After table</p>';
 await surface.evaluate((el,blocks)=>{const data=new DataTransfer();data.setData('text/html',blocks+'<blockquote>'+blocks+'</blockquote><table><tr><td>'+blocks+'</td></tr></table><p>Final paragraph</p>');el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));},blocks);
 await surface.locator('[data-table-content]').nth(3).waitFor();await frames();
 // Image sizing is attachment-owned; the existing image wrapper is sufficient
 // for this spacing contract and does not need an upload service.
 await surface.evaluate(el=>{for(const scope of [el,el.querySelector(':scope > blockquote:last-of-type'),[...el.querySelectorAll(':scope > [data-table-id]')].at(-1).querySelector('.blocks-table-cell-content')]){const image=document.createElement('div');image.className='blocks-image';image.dataset.spacingImage='';image.style.height='48px';scope.insertBefore(image,scope.lastElementChild);}});
 for(const width of [1440,900]){
  await page.setViewportSize({width,height:1100});await frames();
  const scopes=await surface.locator('.blocks-flow').evaluateAll(nodes=>nodes.map(el=>{const children=[...el.children].filter(node=>!node.hasAttribute('data-trailing-area')&&!node.hasAttribute('data-block-hover-zone'));return{scope:el.matches('blockquote')?'quote':'cell',gap:getComputedStyle(el).getPropertyValue('--blocks-text-block-gap').trim(),edges:children.slice(1).map((node,index)=>({before:children[index].tagName,after:node.tagName,gap:node.getBoundingClientRect().top-children[index].getBoundingClientRect().bottom})),first:children[0]?getComputedStyle(children[0]).marginTop:'0px',last:children.at(-1)?getComputedStyle(children.at(-1)).marginBottom:'0px'};}));
  const root=await surface.evaluate(el=>{const children=[...el.children].filter(node=>!node.hasAttribute('data-trailing-area')&&!node.hasAttribute('data-block-hover-zone'));return children.slice(1).map((node,index)=>({before:children[index].tagName,after:node.tagName,gap:node.getBoundingClientRect().top-children[index].getBoundingClientRect().bottom}));});
  check(root.every(edge=>Math.abs(edge.gap-12)<.1),'all document block kinds share the paragraph gap at '+width+'px: '+JSON.stringify(root));
  check(scopes.every(scope=>scope.gap==='12px'&&scope.edges.every(edge=>Math.abs(edge.gap-12)<.1)),'quotes and cells use the same block gap as document content at '+width+'px: '+JSON.stringify(scopes));
  check(scopes.every(scope=>scope.first==='0px'&&scope.last==='0px'),'containers add no first or last child margins at '+width+'px');
  check(await surface.locator('li + li').evaluateAll(nodes=>nodes.every(node=>Math.abs(node.getBoundingClientRect().top-node.previousElementSibling.getBoundingClientRect().bottom-12)<.1)),'list item spacing agrees with all block spacing at '+width+'px');
  check(await surface.locator('[data-spacing-image]').count()===3,'image block wrappers participate in each flow scope');
 }
 await mkdir('.preview/block-spacing',{recursive:true});await page.screenshot({path:'.preview/block-spacing/'+engine+'.png',fullPage:true});
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log('Block spacing passed ('+assertions+' assertions; '+engine+').');
}finally{await context.close();await browser.close();}
