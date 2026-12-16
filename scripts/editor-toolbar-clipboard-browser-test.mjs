import assert from 'node:assert/strict';
import {chromium,webkit} from 'playwright';
const engine=process.env.OURDOCS_EDITOR_BROWSER||'chromium',compatibility=process.env.OURDOCS_EDITOR_POLYFILL==='1';
const browser=await({chromium,webkit}[engine]).launch({headless:true}),context=await browser.newContext();
if(compatibility)await context.addInitScript(()=>Object.defineProperty(window,'EditContext',{value:undefined,configurable:true}));
await context.addInitScript(()=>{
 window.__toolbarClipboard={written:[],read:[],fail:false,pending:false,release:null};
 Object.defineProperty(navigator,'clipboard',{configurable:true,value:{
  async write(items){const store=window.__toolbarClipboard;if(store.pending)await new Promise(resolve=>store.release=resolve);if(store.fail)throw new DOMException('Denied','NotAllowedError');store.written=await Promise.all(items.map(async item=>Object.fromEntries(await Promise.all(item.types.map(async type=>[type,await(await item.getType(type)).text()])))));},
  async read(){const store=window.__toolbarClipboard;if(store.pending)await new Promise(resolve=>store.release=resolve);if(store.fail)throw new DOMException('Denied','NotAllowedError');return store.read.map(data=>({types:Object.keys(data),getType:async type=>new Blob([data[type]],{type})}));},
 }});
});
const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const panel=page.locator('[data-editor-panel="editor.left"]'),surface=panel.locator('.blocks-surface'),toolbar=panel.getByRole('toolbar');
const frames=()=>page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
const state=()=>surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).state);
let assertions=0;const check=(value,message)=>{assert.ok(value,message);assertions++;};
async function select(anchor,focus=anchor){await surface.evaluate((el,{anchor,focus})=>{el.focus();document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'select',anchor,focus,start:0,end:0,text:''}));},{anchor,focus});await frames();}
async function action(name){await toolbar.getByRole('button',{name,exact:true}).click();await page.waitForFunction(()=>!document.querySelector('[data-editor-panel="editor.left"] [data-clipboard-action]:disabled'));await frames();}
try{
 await page.goto(process.env.OURDOCS_EDITOR_URL||'http://127.0.0.1:4501');await surface.waitFor();
 await surface.click();await page.keyboard.press('ControlOrMeta+a');await page.keyboard.insertText('Alpha beta');await select(0,5);await toolbar.waitFor();
 check(await toolbar.getByRole('button',{name:'Turn into',exact:true}).count()===0,'text selection toolbar omits block type conversion');
 check(await toolbar.locator('[data-clipboard-action]').count()===3,'selection toolbar exposes cut copy and paste');
 await toolbar.getByRole('button',{name:'Bold',exact:true}).click();await frames();
 await action('Copy');const copied=await page.evaluate(()=>window.__toolbarClipboard.written[0]);
 await page.locator('[data-toast-id="clipboard:copy"][data-toast-tone="success"]').getByText('Copied',{exact:true}).waitFor();
 check(copied['text/plain']==='Alpha'&&copied['text/html'].includes('<strong>Alpha</strong>'),'copy exports the selected fragment in plain and rich formats');
 check((await state()).text==='Alpha beta'&&(await state()).anchor===0&&(await state()).focus===5,'copy leaves the document and selection unchanged');
 await page.evaluate(()=>window.__toolbarClipboard.fail=true);await action('Cut');
 check((await state()).text==='Alpha beta','failed clipboard write never deletes the selection');
 check(await panel.getByRole('alert').isVisible(),'clipboard failures expose actionable feedback');
 await page.evaluate(()=>window.__toolbarClipboard.fail=false);await action('Cut');
 check((await state()).text===' beta','successful cut removes exactly the exported text');
 await page.keyboard.press('ControlOrMeta+z');await frames();check((await state()).text==='Alpha beta','one undo restores a successful cut');
 await select(6,10);await page.evaluate(()=>window.__toolbarClipboard.read=[{'text/html':'<strong>Rich</strong>','text/plain':'Rich'}]);await action('Paste');
 check((await state()).text==='Alpha Rich','paste replaces the captured selection through the rich fragment importer');
 check(await surface.locator('strong').last().innerText()==='Rich','paste preserves applicable rich marks');
 await panel.getByRole('group',{name:'Paste options'}).getByRole('button',{name:'Paste as plain text'}).click();await frames();
 check((await state()).text==='Alpha Rich'&&await surface.locator('strong').last().innerText()==='Alpha','toolbar paste offers the same plain-text alternative as native paste');
 await page.keyboard.press('ControlOrMeta+z');await frames();check((await state()).text==='Alpha beta','one undo restores the replaced text');
 await select(0,5);await page.evaluate(()=>{window.__toolbarClipboard.pending=true;window.__toolbarClipboard.release=null;});
 await toolbar.getByRole('button',{name:'Cut',exact:true}).click();await page.waitForFunction(()=>window.__toolbarClipboard.release!==null&&document.querySelector('[data-editor-panel="editor.left"] [data-clipboard-action=cut]')?.disabled);
 check(await toolbar.getByRole('button',{name:'Cut',exact:true}).isDisabled(),'pending clipboard operations cannot be submitted twice');
 await surface.evaluate(el=>document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id).callback(JSON.stringify({kind:'text',start:2,end:2,text:'X',anchor:3,focus:3})));
 await page.evaluate(()=>{window.__toolbarClipboard.pending=false;window.__toolbarClipboard.release();});await frames();await select(0,6);await toolbar.waitFor();
 await page.waitForFunction(()=>!document.querySelector('[data-editor-panel="editor.left"] [data-clipboard-action]:disabled'));
 check((await state()).text==='AlXpha beta','a changed captured cut range is preserved after asynchronous permission completes');
 await page.evaluate(()=>window.__toolbarClipboard.fail=true);await action('Paste');
 check((await state()).text==='AlXpha beta','failed clipboard read leaves text untouched');
 check(errors.length===0,'no browser errors: '+errors.join('; '));console.log(`Toolbar clipboard passed (${assertions} assertions; ${engine}${compatibility?'; compatibility':''}).`);
}finally{await context.close();await browser.close();}
